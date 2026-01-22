# frozen_string_literal: true

module Rhubarb
  module Task
    # Retry functionality for tasks with exponential backoff.
    # Provides methods for retrying failed tasks with configurable
    # delays, max retries, and exception handling.
    #
    # @example Basic retry
    #   task def fetch_data(url)
    #     response = HTTP.get(url)
    #     response.body
    #   rescue HTTP::TimeoutError => e
    #     retry_task(exc: e, countdown: 60)
    #   end
    #
    # @example With exponential backoff
    #   task def process_payment(order_id)
    #     PaymentGateway.charge(order_id)
    #   rescue PaymentGateway::RateLimitError => e
    #     retry_task(exc: e, backoff: true)
    #   end
    #
    module Retry
      # Default retry settings
      DEFAULTS = {
        max_retries: 3,
        default_retry_delay: 180,        # 3 minutes
        retry_backoff: false,
        retry_backoff_max: 600,          # 10 minutes max
        retry_backoff_jitter: true,
        retry_errors: nil,               # Retry all errors
        dont_retry_errors: []            # Never retry these
      }.freeze

      # Mixin for task classes
      module TaskMethods
        # Retry the current task.
        #
        # @param exc [Exception, nil] the exception that caused the retry
        # @param countdown [Numeric, nil] seconds to wait before retry
        # @param eta [Time, nil] absolute time for retry
        # @param max_retries [Integer, nil] maximum retries (overrides task setting)
        # @param backoff [Boolean] use exponential backoff
        # @param throw [Boolean] raise Retry exception after scheduling
        # @param kwargs [Hash] additional options
        # @raise [MaxRetriesExceeded] if max retries reached
        # @raise [Retry] if throw: true
        def retry_task(exc: nil, countdown: nil, eta: nil, max_retries: nil,
                       backoff: nil, throw: true, **kwargs)
          request = current_request
          raise "No active request context" unless request

          task_options = request.task&.options || {}
          max_retries ||= task_options[:max_retries] || DEFAULTS[:max_retries]
          current_retries = request.retries || 0

          # Check if we've exceeded max retries
          if current_retries >= max_retries
            raise MaxRetriesExceeded.new(
              "Task #{request.task_name} has exceeded max retries (#{max_retries})",
              task_name: request.task_name,
              task_id: request.id,
              retries: current_retries,
              exception: exc
            )
          end

          # Calculate delay
          delay = calculate_retry_delay(
            countdown: countdown,
            eta: eta,
            backoff: backoff,
            retries: current_retries,
            task_options: task_options
          )

          # Schedule the retry
          schedule_retry(
            request: request,
            delay: delay,
            retries: current_retries + 1,
            exc: exc,
            **kwargs
          )

          # Raise Retry exception to signal task framework
          raise Rhubarb::Retry.new(
            exc: exc,
            when: delay.is_a?(Time) ? delay : Time.now + delay,
            task_id: request.id
          ) if throw
        end

        alias retry retry_task

        private

        # Calculate the retry delay.
        #
        # @param countdown [Numeric, nil] explicit countdown
        # @param eta [Time, nil] explicit ETA
        # @param backoff [Boolean, nil] use exponential backoff
        # @param retries [Integer] current retry count
        # @param task_options [Hash] task options
        # @return [Numeric, Time] delay in seconds or absolute time
        def calculate_retry_delay(countdown:, eta:, backoff:, retries:, task_options:)
          return eta if eta

          if countdown
            countdown
          elsif backoff.nil? ? task_options[:retry_backoff] : backoff
            calculate_backoff_delay(retries, task_options)
          else
            task_options[:default_retry_delay] || DEFAULTS[:default_retry_delay]
          end
        end

        # Calculate exponential backoff delay.
        #
        # @param retries [Integer] current retry count
        # @param task_options [Hash] task options
        # @return [Numeric] delay in seconds
        def calculate_backoff_delay(retries, task_options)
          base_delay = task_options[:default_retry_delay] || DEFAULTS[:default_retry_delay]
          max_delay = task_options[:retry_backoff_max] || DEFAULTS[:retry_backoff_max]
          jitter = task_options.fetch(:retry_backoff_jitter, DEFAULTS[:retry_backoff_jitter])

          # Exponential: base * 2^retries
          delay = base_delay * (2**retries)
          delay = [delay, max_delay].min

          # Add jitter (±25%)
          if jitter
            jitter_range = delay * 0.25
            delay += rand(-jitter_range..jitter_range)
          end

          [delay, 0].max
        end

        # Schedule the retry.
        #
        # @param request [Request] the current request
        # @param delay [Numeric, Time] when to retry
        # @param retries [Integer] retry count for new task
        # @param exc [Exception, nil] the exception
        # @param kwargs [Hash] additional options
        def schedule_retry(request:, delay:, retries:, exc:, **kwargs)
          sig = Canvas::Signature.new(
            request.task_name,
            args: request.args,
            kwargs: request.kwargs,
            app: request.app
          )

          options = {
            retries: retries,
            task_id: request.id  # Keep same task ID for tracking
          }

          if delay.is_a?(Time)
            options[:eta] = delay
          else
            options[:countdown] = delay
          end

          options.merge!(kwargs)

          Rhubarb.logger&.info(
            "Task #{request.task_name}[#{request.id}] retrying in " \
            "#{delay.is_a?(Time) ? delay : "#{delay}s"} (attempt #{retries})"
          )

          sig.apply_async(**options)
        end

        # Get the current request context.
        #
        # @return [Request, nil]
        def current_request
          Thread.current[:rhubarb_request]
        end
      end

      # Determine if an exception should trigger a retry.
      #
      # @param exc [Exception] the exception
      # @param task_options [Hash] task options
      # @return [Boolean]
      def self.should_retry?(exc, task_options = {})
        retry_errors = task_options[:retry_errors]
        dont_retry = task_options[:dont_retry_errors] || DEFAULTS[:dont_retry_errors]

        # Never retry these
        return false if dont_retry.any? { |klass| exc.is_a?(klass) }

        # If retry_errors specified, only retry those
        if retry_errors
          return retry_errors.any? { |klass| exc.is_a?(klass) }
        end

        # Default: retry all errors
        true
      end

      # Calculate retry delay with all options.
      #
      # @param retries [Integer] current retry count
      # @param options [Hash] options
      # @return [Numeric] delay in seconds
      def self.calculate_delay(retries, options = {})
        if options[:backoff] || options[:retry_backoff]
          base = options[:default_retry_delay] || DEFAULTS[:default_retry_delay]
          max = options[:retry_backoff_max] || DEFAULTS[:retry_backoff_max]
          jitter = options.fetch(:retry_backoff_jitter, DEFAULTS[:retry_backoff_jitter])

          delay = base * (2**retries)
          delay = [delay, max].min

          if jitter
            jitter_range = delay * 0.25
            delay += rand(-jitter_range..jitter_range)
          end

          [delay, 0].max
        else
          options[:countdown] || options[:default_retry_delay] || DEFAULTS[:default_retry_delay]
        end
      end
    end
  end
end
