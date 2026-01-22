# frozen_string_literal: true

require "concurrent"

module Rhubarb
  module Concurrency
    # Thread pool - executes tasks in a thread pool.
    # Uses concurrent-ruby's ThreadPoolExecutor for thread management.
    #
    # @example
    #   pool = ThreadPool.new(controller, concurrency: 4)
    #   pool.start
    #   pool.apply(request, delivery_info)
    #   pool.stop
    #
    class ThreadPool < BasePool
      self.is_async = true
      self.uses_greenlets = false

      attr_reader :executor

      def initialize(controller, concurrency: nil, max_queue: nil)
        super(controller, concurrency: concurrency)
        @executor = nil
        @active_count = Concurrent::AtomicFixnum.new(0)
        @max_queue = max_queue || @concurrency * 10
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

      # Get pool info with additional thread pool details.
      #
      # @return [Hash]
      def info
        base = super
        if @executor
          base.merge(
            queue_length: @executor.queue_length,
            completed_tasks: @executor.completed_task_count
          )
        else
          base
        end
      end

      # Grow the pool by increasing max_threads.
      #
      # @param count [Integer] number of threads to add
      def grow(count = 1)
        return unless @executor

        new_max = @executor.max_length + count
        # concurrent-ruby doesn't support dynamic resizing of max_threads
        # Log a warning instead
        Rhubarb.logger&.warn { "ThreadPool doesn't support dynamic grow. Restart pool with new concurrency." }
      end

      # Shrink the pool by decreasing max_threads.
      #
      # @param count [Integer] number of threads to remove
      def shrink(count = 1)
        return unless @executor

        Rhubarb.logger&.warn { "ThreadPool doesn't support dynamic shrink. Restart pool with new concurrency." }
      end

      protected

      def on_start
        @executor = Concurrent::ThreadPoolExecutor.new(
          min_threads: 1,
          max_threads: @concurrency,
          max_queue: @max_queue,
          fallback_policy: :caller_runs
        )
      end

      def on_stop(timeout:)
        return unless @executor

        @executor.shutdown
        unless @executor.wait_for_termination(timeout)
          @executor.kill
        end
        @executor = nil
      end
    end
  end
end
