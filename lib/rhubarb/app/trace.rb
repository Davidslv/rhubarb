# frozen_string_literal: true

module Rhubarb
  # Task execution tracer.
  # Handles task lifecycle: pre-run, execution, post-run, error handling,
  # result storage, and signal emission.
  #
  # @example
  #   tracer = Tracer.new(app)
  #   result = tracer.trace(request) do
  #     # Task execution here
  #   end
  #
  class Tracer
    attr_reader :app

    def initialize(app)
      @app = app
    end

    # Trace the execution of a task.
    #
    # @param request [Worker::Request] the task request
    # @yield the task body
    # @return [Object] the task result
    def trace(request)
      task_id = request.task_id
      task_name = request.task_name

      # Emit pre-run signal
      emit_prerun(request)

      # Mark as started if tracking is enabled
      mark_started(request) if track_started?(request)

      request.mark_started
      result = nil
      state = :success
      exception = nil
      traceback = nil

      begin
        # Execute the task
        result = yield

        # Handle success
        handle_success(request, result)

      rescue Retry => retry_exc
        # Handle retry request
        state = :retry
        exception = retry_exc.original_exception || retry_exc
        traceback = format_traceback(exception)
        handle_retry(request, retry_exc)

      rescue Reject => reject_exc
        # Handle rejection
        state = :rejected
        exception = reject_exc
        handle_reject(request, reject_exc)

      rescue Ignore
        # Task asked to be ignored, no result storage
        state = :ignored
        return nil

      rescue StandardError => e
        # Handle failure
        state = :failure
        exception = e
        traceback = format_traceback(e)
        handle_failure(request, e, traceback)
      end

      # Emit post-run signal
      emit_postrun(request, result, state)

      result

    rescue StandardError => e
      # Tracer-level error (shouldn't happen often)
      Rhubarb.logger&.error { "Tracer error for #{task_id}: #{e.message}" }
      raise
    end

    private

    def track_started?(request)
      request.task&.options&.dig(:track_started) || @app.config[:task_track_started]
    end

    def mark_started(request)
      return if request.ignore_result?

      @app.backend.mark_as_started(request.task_id, meta: {
        pid: Process.pid,
        hostname: request.hostname
      })
    end

    def handle_success(request, result)
      return if request.ignore_result?

      # Store result
      @app.backend.mark_as_done(
        request.task_id,
        result,
        request: build_request_meta(request)
      )

      # Handle chain/callbacks
      execute_callbacks(request, result)

      # Handle chord
      handle_chord_part(request, result)

      Rhubarb.logger&.debug { "Task #{request.task_id} succeeded" }
    end

    def handle_failure(request, exception, traceback)
      task = request.task

      # Check for auto-retry
      if should_retry?(request, exception)
        schedule_retry(request, exception)
        return
      end

      # Store failure
      unless request.ignore_result?
        @app.backend.mark_as_failure(
          request.task_id,
          exception,
          traceback: traceback,
          request: build_request_meta(request)
        )
      end

      # Execute errbacks
      execute_errbacks(request, exception)

      Rhubarb.logger&.error { "Task #{request.task_id} failed: #{exception.message}" }
    end

    def handle_retry(request, retry_exc)
      countdown = retry_exc.countdown || request.task&.options&.dig(:default_retry_delay) || 180
      max_retries = retry_exc.max_retries || request.task&.options&.dig(:max_retries) || 3

      if request.retries >= max_retries
        # Max retries exceeded, mark as failed
        exc = retry_exc.original_exception || retry_exc
        handle_failure(request, exc, format_traceback(exc))
        return
      end

      schedule_retry(request, retry_exc.original_exception, countdown: countdown)
    end

    def handle_reject(request, reject_exc)
      # Store rejection
      unless request.ignore_result?
        @app.backend.store_result(
          request.task_id,
          { reason: reject_exc.reason },
          Backends::Base::REJECTED,
          request: build_request_meta(request)
        )
      end

      Rhubarb.logger&.info { "Task #{request.task_id} rejected: #{reject_exc.reason}" }
    end

    def should_retry?(request, exception)
      task = request.task
      return false unless task

      max_retries = task.options[:max_retries] || 3
      return false if request.retries >= max_retries

      autoretry_for = task.options[:autoretry_for] || []
      return false if autoretry_for.empty?

      autoretry_for.any? { |klass| exception.is_a?(klass) }
    end

    def schedule_retry(request, exception, countdown: nil)
      task = request.task
      countdown ||= calculate_retry_delay(request, task)

      eta = Time.now + countdown

      # Publish retry
      @app.amqp.publish_task(
        request.task_name,
        task_id: request.task_id,
        args: request.args,
        kwargs: request.kwargs,
        retries: request.retries + 1,
        eta: eta,
        root_id: request.root_id,
        parent_id: request.parent_id
      )

      # Store retry state
      unless request.ignore_result?
        @app.backend.mark_as_retry(
          request.task_id,
          exception,
          request: build_request_meta(request)
        )
      end

      Rhubarb.logger&.info { "Task #{request.task_id} scheduled for retry in #{countdown}s" }
    end

    def calculate_retry_delay(request, task)
      base_delay = task&.options&.dig(:default_retry_delay) || 180

      if task&.options&.dig(:retry_backoff)
        max_delay = task.options[:retry_backoff_max] || 600
        delay = base_delay * (2**request.retries)
        delay = [delay, max_delay].min

        if task.options[:retry_jitter]
          jitter = rand * delay * 0.1
          delay += jitter
        end

        delay
      else
        base_delay
      end
    end

    def execute_callbacks(request, result)
      return unless request.callbacks

      request.callbacks.each do |callback|
        begin
          @app.send_task(
            callback["task"],
            args: [result] + (callback["args"] || []),
            kwargs: callback["kwargs"] || {},
            root_id: request.root_id,
            parent_id: request.task_id
          )
        rescue StandardError => e
          Rhubarb.logger&.error { "Callback error: #{e.message}" }
        end
      end
    end

    def execute_errbacks(request, exception)
      return unless request.errbacks

      request.errbacks.each do |errback|
        begin
          @app.send_task(
            errback["task"],
            args: [request.task_id, exception.class.name, exception.message],
            kwargs: errback["kwargs"] || {},
            root_id: request.root_id,
            parent_id: request.task_id
          )
        rescue StandardError => e
          Rhubarb.logger&.error { "Errback error: #{e.message}" }
        end
      end
    end

    def handle_chord_part(request, result)
      return unless request.group_id && request.chord

      # Increment chord counter
      count = @app.backend.incr(request.group_id)

      # Check if this was the last task in the group
      # Note: This is simplified. Real implementation needs group size tracking.
      chord_callback = request.chord

      Rhubarb.logger&.debug { "Chord #{request.group_id}: #{count} tasks completed" }
    end

    def emit_prerun(request)
      Signals::TaskSignals::TASK_PRERUN.send(
        self,
        task_id: request.task_id,
        task: request.task,
        args: request.args,
        kwargs: request.kwargs
      )
    end

    def emit_postrun(request, result, state)
      Signals::TaskSignals::TASK_POSTRUN.send(
        self,
        task_id: request.task_id,
        task: request.task,
        args: request.args,
        kwargs: request.kwargs,
        retval: result,
        state: state
      )
    end

    def build_request_meta(request)
      {
        task_name: request.task_name,
        args: request.args,
        kwargs: request.kwargs,
        hostname: request.hostname,
        retries: request.retries,
        queue: request.delivery_info&.dig(:routing_key)
      }
    end

    def format_traceback(exception)
      "#{exception.class}: #{exception.message}\n#{exception.backtrace&.join("\n")}"
    end
  end
end
