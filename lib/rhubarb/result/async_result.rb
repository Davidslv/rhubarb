# frozen_string_literal: true

module Rhubarb
  module Result
    # Represents the result of an asynchronous task.
    # Similar to Python Celery's AsyncResult.
    #
    # @example
    #   result = add.delay(2, 3)
    #   result.ready?  # => false (still running)
    #   result.get     # => 5 (blocks until ready)
    #   result.ready?  # => true
    #
    class AsyncResult
      # Task states (as symbols for internal use)
      PENDING = :pending
      RECEIVED = :received
      STARTED = :started
      SUCCESS = :success
      FAILURE = :failure
      RETRY = :retry
      REVOKED = :revoked
      REJECTED = :rejected

      READY_STATES = [SUCCESS, FAILURE, REVOKED, REJECTED].freeze
      UNREADY_STATES = [PENDING, RECEIVED, STARTED, RETRY].freeze
      PROPAGATE_STATES = [FAILURE, REVOKED].freeze

      attr_reader :task_id, :app, :parent

      def initialize(task_id, app: nil, backend: nil, parent: nil)
        @task_id = task_id
        @app = app || Rhubarb.app
        @backend = backend || @app.backend
        @parent = parent
        @cache = nil
      end

      alias id task_id

      # Get the backend.
      #
      # @return [Backends::Base]
      def backend
        @backend ||= @app.backend
      end

      # Get the task state.
      #
      # @return [Symbol] the current state
      def state
        meta = get_meta
        normalize_state(meta["status"])
      end

      alias status state

      # Check if the task has completed (success or failure).
      #
      # @return [Boolean]
      def ready?
        READY_STATES.include?(state)
      end

      # Check if the task succeeded.
      #
      # @return [Boolean]
      def successful?
        state == SUCCESS
      end

      # Check if the task failed.
      #
      # @return [Boolean]
      def failed?
        state == FAILURE
      end

      # Get the task result, blocking if necessary.
      #
      # @param timeout [Float, nil] maximum time to wait in seconds
      # @param propagate [Boolean] whether to raise exceptions
      # @param interval [Float] polling interval in seconds
      # @return [Object] the task result
      # @raise [ResultTimeoutError] if timeout is exceeded
      # @raise [Exception] if the task failed and propagate is true
      def get(timeout: nil, propagate: true, interval: 0.5)
        result = backend.wait_for_result(
          @task_id,
          timeout: timeout,
          interval: interval,
          propagate: propagate
        )

        # Cache the result
        @cache = { "status" => "SUCCESS", "result" => result }

        result
      end

      alias result get

      # Wait for the task to complete without returning result.
      #
      # @param timeout [Float, nil] maximum time to wait
      # @param interval [Float] polling interval
      # @return [self]
      def wait(timeout: nil, interval: 0.5)
        deadline = timeout ? Time.now + timeout : nil

        loop do
          return self if ready?

          if deadline && Time.now > deadline
            raise ResultTimeoutError.new(@task_id, timeout)
          end

          sleep(interval)
        end
      end

      # Get metadata about the task.
      #
      # @return [Hash]
      def info
        meta = get_meta
        {
          task_id: @task_id,
          status: meta["status"],
          result: meta["result"],
          date_done: meta["date_done"],
          traceback: meta["traceback"]
        }
      end

      # Get children results (for chained tasks).
      #
      # @return [Array<AsyncResult>]
      def children
        meta = get_meta
        (meta["children"] || []).map do |child_id|
          self.class.new(child_id, app: @app)
        end
      end

      # Forget this result (remove from backend).
      def forget
        backend.forget(@task_id)
        @cache = nil
      end

      # Revoke this task.
      #
      # @param terminate [Boolean] whether to terminate if running
      # @param signal [String] signal to send if terminating
      def revoke(terminate: false, signal: "TERM")
        # TODO: Implement task revocation via control command
        # For now, just mark as revoked in backend
        backend.mark_as_revoked(@task_id, reason: "revoked")
      end

      # Collect results from this task and its children.
      #
      # @param intermediate [Boolean] include intermediate results
      # @param callback [Proc, nil] callback for each result
      # @return [Array] results
      def collect(intermediate: false, &callback)
        results = []

        results << get unless intermediate

        children.each do |child|
          child_results = child.collect(intermediate: intermediate, &callback)
          results.concat(child_results)
        end

        callback&.call(results)
        results
      end

      # Iterate over results as they become ready.
      #
      # @param timeout [Float, nil] max time per result
      # @param interval [Float] polling interval
      # @yield [result] each result
      def iterate(timeout: nil, interval: 0.5)
        return enum_for(:iterate, timeout: timeout, interval: interval) unless block_given?

        pending = [self] + children

        until pending.empty?
          pending.each do |result|
            if result.ready?
              yield result.get(propagate: false)
              pending.delete(result)
            end
          end

          sleep(interval) unless pending.empty?
        end
      end

      def to_s
        "#<Rhubarb::Result::AsyncResult id=#{@task_id} state=#{state}>"
      end

      alias inspect to_s

      # Equality based on task_id.
      def ==(other)
        other.is_a?(self.class) && other.task_id == @task_id
      end

      alias eql? ==

      def hash
        @task_id.hash
      end

      private

      def get_meta
        return @cache if @cache && READY_STATES.include?(normalize_state(@cache["status"]))

        @cache = backend.get_task_meta(@task_id)
      end

      def normalize_state(state)
        return PENDING if state.nil?

        state.to_s.downcase.to_sym
      end
    end
  end
end
