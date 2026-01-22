# frozen_string_literal: true

module Rhubarb
  module Result
    # Result for eagerly (synchronously) executed tasks.
    # Used when task_always_eager is true.
    #
    # @example
    #   app.config.task_always_eager = true
    #   result = add.delay(2, 3)  # Executes immediately
    #   result.get  # => 5 (already computed)
    #
    class EagerResult
      attr_reader :task_id, :result, :state

      def initialize(task_id, result, state: :success)
        @task_id = task_id
        @result = result
        @state = state.to_sym
      end

      alias id task_id
      alias status state

      # Always ready since execution was synchronous.
      #
      # @return [Boolean] true
      def ready?
        true
      end

      # Check if the task succeeded.
      #
      # @return [Boolean]
      def successful?
        @state == :success
      end

      # Check if the task failed.
      #
      # @return [Boolean]
      def failed?
        @state == :failure
      end

      # Get the result.
      #
      # @param propagate [Boolean] whether to raise exceptions
      # @return [Object] the result
      def get(timeout: nil, propagate: true, **_options)
        if failed? && propagate && @result.is_a?(Exception)
          raise @result
        end

        @result
      end

      # Wait does nothing for eager results.
      #
      # @return [self]
      def wait(**_options)
        self
      end

      # Get metadata about the task.
      #
      # @return [Hash]
      def info
        {
          task_id: @task_id,
          state: @state,
          result: @result
        }
      end

      # Forget does nothing for eager results.
      def forget
        # No-op for eager results
      end

      # Revoke does nothing for eager results (already executed).
      def revoke(**_options)
        # No-op for eager results
      end

      def to_s
        "#<Rhubarb::Result::EagerResult id=#{@task_id} state=#{@state}>"
      end

      alias inspect to_s
    end
  end
end
