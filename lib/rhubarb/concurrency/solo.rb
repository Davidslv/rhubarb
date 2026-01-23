# frozen_string_literal: true

module Rhubarb
  module Concurrency
    # Solo pool - executes tasks synchronously in the main thread.
    # Useful for debugging and testing.
    #
    # @example
    #   pool = Solo.new(controller)
    #   pool.apply(request, delivery_info)  # executes immediately
    #
    class Solo < BasePool
      self.is_async = false
      self.uses_greenlets = false

      def initialize(controller, **_options)
        super(controller, concurrency: 1)
        @active = false
      end

      # Apply a task for immediate execution.
      #
      # @param request [Request] the task request
      # @param delivery_info [Object] AMQP delivery info
      # @return [Object] the task result
      def apply(request, delivery_info)
        @mutex.synchronize do
          raise WorkerShutdownError, "Pool is not running" unless @running

          @active = true
          @controller.state.active_requests.add(request)
        end

        begin
          execute_task(request, delivery_info)
        ensure
          @mutex.synchronize do
            @active = false
            @controller.state.active_requests.remove(request)
            @controller.state.increment_total(request.task_name)
          end
        end
      end

      # Get the number of active workers.
      #
      # @return [Integer]
      def active_count
        @active ? 1 : 0
      end

      protected

      def on_start
        # Nothing to do for solo pool
      end

      def on_stop(timeout:)
        # Nothing to do for solo pool
      end
    end
  end
end
