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
      # Task states
      PENDING = :pending
      STARTED = :started
      SUCCESS = :success
      FAILURE = :failure
      RETRY = :retry
      REVOKED = :revoked

      READY_STATES = [SUCCESS, FAILURE, REVOKED].freeze
      UNREADY_STATES = [PENDING, STARTED, RETRY].freeze
      PROPAGATE_STATES = [FAILURE, REVOKED].freeze

      attr_reader :task_id, :app, :parent, :backend

      def initialize(task_id, app: nil, backend: nil, parent: nil)
        @task_id = task_id
        @app = app || Rhubarb.app
        @backend = backend
        @parent = parent
        @result_cache = nil
        @state_cache = nil
      end

      alias id task_id

      # Get the task state.
      #
      # @return [Symbol] the current state
      def state
        @state_cache || fetch_state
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
        wait(timeout: timeout, interval: interval)

        if failed? && propagate
          raise @result_cache if @result_cache.is_a?(Exception)
        end

        @result_cache
      end

      alias result get

      # Wait for the task to complete.
      #
      # @param timeout [Float, nil] maximum time to wait
      # @param interval [Float] polling interval
      # @return [self]
      def wait(timeout: nil, interval: 0.5)
        return self if ready?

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
        {
          task_id: @task_id,
          state: state,
          result: @result_cache
        }
      end

      # Forget this result (remove from backend).
      def forget
        # TODO: Implement backend forget
      end

      # Revoke this task.
      #
      # @param terminate [Boolean] whether to terminate if running
      # @param signal [String] signal to send if terminating
      def revoke(terminate: false, signal: "TERM")
        # TODO: Implement task revocation
      end

      def to_s
        "#<Rhubarb::Result::AsyncResult id=#{@task_id} state=#{state}>"
      end

      alias inspect to_s

      private

      def fetch_state
        # TODO: Implement actual backend state fetching
        @state_cache || PENDING
      end
    end
  end
end
