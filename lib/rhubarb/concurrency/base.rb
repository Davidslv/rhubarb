# frozen_string_literal: true

module Rhubarb
  module Concurrency
    # Base class for execution pools.
    # Pools manage how tasks are executed (threads, processes, etc.).
    #
    # @example
    #   pool = ThreadPool.new(controller, concurrency: 4)
    #   pool.start
    #   pool.apply(request, delivery_info)
    #   pool.stop
    #
    class BasePool
      class << self
        # Whether this pool supports async execution.
        attr_accessor :is_async

        # Whether this pool uses greenlets/fibers.
        attr_accessor :uses_greenlets

        # Default task timeout.
        attr_accessor :task_timeout
      end

      self.is_async = true
      self.uses_greenlets = false
      self.task_timeout = nil

      attr_reader :controller, :app, :concurrency, :running

      def initialize(controller, concurrency: nil)
        @controller = controller
        @app = controller.app
        @concurrency = concurrency || default_concurrency
        @running = false
        @mutex = Mutex.new
      end

      # Start the pool.
      #
      # @return [self]
      def start
        @mutex.synchronize do
          return self if @running

          on_start
          @running = true
        end

        Rhubarb.logger&.info { "Pool started with concurrency=#{@concurrency}" }
        self
      end

      # Stop the pool.
      #
      # @param timeout [Float] seconds to wait for graceful shutdown
      # @return [self]
      def stop(timeout: 10)
        @mutex.synchronize do
          return self unless @running

          on_stop(timeout: timeout)
          @running = false
        end

        Rhubarb.logger&.info { "Pool stopped" }
        self
      end

      # Apply a task for execution.
      #
      # @param request [Request] the task request
      # @param delivery_info [Object] AMQP delivery info for acknowledgment
      # @return [Object] depends on pool implementation
      def apply(request, delivery_info)
        raise NotImplementedError, "#{self.class} must implement #apply"
      end

      # Check if the pool is running.
      #
      # @return [Boolean]
      def running?
        @running
      end

      # Get the number of active workers.
      #
      # @return [Integer]
      def active_count
        raise NotImplementedError, "#{self.class} must implement #active_count"
      end

      # Get pool info.
      #
      # @return [Hash]
      def info
        {
          type: self.class.name,
          concurrency: @concurrency,
          running: @running,
          active: active_count,
        }
      end

      protected

      # Called when the pool starts. Override in subclasses.
      def on_start
        # Override in subclass
      end

      # Called when the pool stops. Override in subclasses.
      #
      # @param timeout [Float] seconds to wait
      def on_stop(timeout:)
        # Override in subclass
      end

      # Execute a task with the controller's tracer.
      #
      # @param request [Request] the task request
      # @param delivery_info [Object] AMQP delivery info
      # @return [Object] the task result
      def execute_task(request, delivery_info)
        @controller.tracer.trace(request) do
          # Actually run the task
          task = request.task
          raise UnknownTaskError, "Task not registered: #{request.task_name}" unless task

          # Push request context
          task.push_request(request.to_context)

          begin
            # Run the task
            if request.kwargs.empty?
              task.run(*request.args)
            else
              task.run(*request.args, **request.kwargs)
            end
          ensure
            task.pop_request
          end
        end
      ensure
        # Acknowledge the message
        acknowledge_task(delivery_info)
      end

      # Acknowledge a task.
      #
      # @param delivery_info [Object] AMQP delivery info
      def acknowledge_task(delivery_info)
        return unless delivery_info

        @controller.consumer.channel.ack(delivery_info.delivery_tag)
      rescue StandardError => e
        Rhubarb.logger&.warn { "Failed to acknowledge task: #{e.message}" }
      end

      # Get default concurrency based on CPU count.
      #
      # @return [Integer]
      def default_concurrency
        @app.config[:worker_concurrency] || Etc.nprocessors
      end
    end

    # Bootstep for the execution pool.
    class PoolStep < Bootsteps::StartStopStep
      name "pool"

      def start(controller)
        controller.pool.start
        super
      end

      def stop(controller)
        controller.pool.stop
        super
      end
    end
  end
end
