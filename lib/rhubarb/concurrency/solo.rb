# frozen_string_literal: true

require "concurrent"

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

      def initialize(controller, **options)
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

    # Thread pool - executes tasks in a thread pool.
    #
    # @example
    #   pool = ThreadPool.new(controller, concurrency: 4)
    #   pool.apply(request, delivery_info)
    #
    class ThreadPool < BasePool
      self.is_async = true
      self.uses_greenlets = false

      def initialize(controller, concurrency: nil)
        super
        @executor = nil
        @active_count = Concurrent::AtomicFixnum.new(0)
      end

      # Apply a task for execution in the thread pool.
      #
      # @param request [Request] the task request
      # @param delivery_info [Object] AMQP delivery info
      # @return [Concurrent::Future] the future
      def apply(request, delivery_info)
        raise WorkerShutdownError, "Pool is not running" unless @running

        @controller.state.reserved_requests.add(request)

        Concurrent::Future.execute(executor: @executor) do
          begin
            @active_count.increment
            @controller.state.reserved_requests.remove(request)
            @controller.state.active_requests.add(request)

            execute_task(request, delivery_info)
          ensure
            @active_count.decrement
            @controller.state.active_requests.remove(request)
            @controller.state.increment_total(request.task_name)
          end
        end
      end

      # Get the number of active workers.
      #
      # @return [Integer]
      def active_count
        @active_count.value
      end

      protected

      def on_start
        @executor = Concurrent::ThreadPoolExecutor.new(
          min_threads: 1,
          max_threads: @concurrency,
          max_queue: @concurrency * 10,
          fallback_policy: :caller_runs
        )
      end

      def on_stop(timeout:)
        @executor&.shutdown
        @executor&.wait_for_termination(timeout)
        @executor&.kill unless @executor&.shutdown?
        @executor = nil
      end
    end
  end
end
