# frozen_string_literal: true

module Rhubarb
  module Worker
    # The main worker controller.
    # Coordinates bootsteps, consumer, pool, and task execution.
    #
    # @example
    #   controller = Controller.new(app)
    #   controller.start
    #   # Worker is now running and processing tasks
    #   controller.stop
    #
    class Controller
      # Default bootsteps for the worker
      DEFAULT_STEPS = [
        Concurrency::PoolStep,
        ConsumerStep
      ].freeze

      attr_reader :app, :state, :consumer, :pool, :tracer, :blueprint,
                  :hostname, :queues, :concurrency

      def initialize(app, **options)
        @app = app
        @hostname = options[:hostname] || default_hostname
        @queues = Array(options[:queues] || default_queues)
        @concurrency = options[:concurrency] || default_concurrency
        @pool_class = options[:pool] || default_pool_class

        @state = State.new
        @tracer = Tracer.new(app)
        @consumer = Consumer.new(self)
        @pool = @pool_class.new(self, concurrency: @concurrency)

        @blueprint = build_blueprint(options[:steps])
        @running = false
        @should_stop = false
        @mutex = Mutex.new
      end

      # Start the worker.
      #
      # @return [self]
      def start
        @mutex.synchronize do
          return self if @running

          Rhubarb.logger&.info { "Starting worker: #{@hostname}" }
          Rhubarb.logger&.info { "Queues: #{@queues.join(', ')}" }
          Rhubarb.logger&.info { "Concurrency: #{@concurrency}" }

          # Finalize the app
          @app.finalize!

          # Apply and start the blueprint
          @blueprint.apply(self)
          @blueprint.start(self)

          @running = true
          @should_stop = false

          emit_worker_ready

          Rhubarb.logger&.info { "Worker ready" }
        end

        self
      end

      # Stop the worker gracefully.
      #
      # @param timeout [Float] seconds to wait for graceful shutdown
      # @return [self]
      def stop(timeout: 30)
        @mutex.synchronize do
          return self unless @running

          @should_stop = true
          Rhubarb.logger&.info { "Stopping worker..." }

          emit_worker_shutdown

          # Stop the blueprint (stops consumer, then pool)
          @blueprint.stop(self)

          @running = false

          Rhubarb.logger&.info { "Worker stopped" }
        end

        self
      end

      # Run the worker in the foreground.
      # Blocks until stopped via signal or stop().
      #
      # @return [self]
      def run
        start

        # Set up signal handlers
        setup_signals

        # Wait for shutdown
        while @running && !@should_stop
          sleep 1
        end

        self
      end

      # Check if the worker is running.
      #
      # @return [Boolean]
      def running?
        @running
      end

      # Check if the worker should stop.
      #
      # @return [Boolean]
      def should_stop?
        @should_stop
      end

      # Request graceful shutdown.
      def request_shutdown
        @should_stop = true
      end

      # Revoke a task by ID.
      #
      # @param task_id [String] the task ID to revoke
      # @param terminate [Boolean] whether to terminate running tasks
      def revoke(task_id, terminate: false)
        @state.revoked.add(task_id)

        if terminate
          # Find and terminate active request
          request = @state.active_requests[task_id]
          # Note: Termination requires pool support
          Rhubarb.logger&.info { "Task #{task_id} revoked (terminate=#{terminate})" }
        else
          Rhubarb.logger&.info { "Task #{task_id} revoked" }
        end
      end

      # Get worker statistics.
      #
      # @return [Hash]
      def stats
        {
          hostname: @hostname,
          pid: Process.pid,
          concurrency: @concurrency,
          queues: @queues,
          pool: @pool.info,
          active: @state.active_count,
          reserved: @state.reserved_count,
          total: @state.total
        }
      end

      # Get worker info.
      #
      # @return [Hash]
      def info
        {
          hostname: @hostname,
          pid: Process.pid,
          software: "rhubarb #{Rhubarb::VERSION}",
          queues: @queues,
          concurrency: @concurrency,
          pool: @pool.class.name,
          running: @running
        }
      end

      private

      def build_blueprint(custom_steps)
        steps = custom_steps || DEFAULT_STEPS
        Bootsteps::Blueprint.new(steps, name: "worker")
      end

      def default_hostname
        "#{Socket.gethostname}-#{Process.pid}"
      end

      def default_queues
        [@app.config[:task_default_queue] || "celery"]
      end

      def default_concurrency
        @app.config[:worker_concurrency] || Etc.nprocessors
      end

      def default_pool_class
        pool_type = @app.config[:worker_pool] || :prefork

        case pool_type.to_sym
        when :solo
          Concurrency::Solo
        when :threads, :thread
          Concurrency::ThreadPool
        else
          # Default to thread pool for now (prefork would need more work)
          Concurrency::ThreadPool
        end
      end

      def setup_signals
        Signal.trap("INT") do
          Rhubarb.logger&.info { "Received SIGINT" }
          request_shutdown
        end

        Signal.trap("TERM") do
          Rhubarb.logger&.info { "Received SIGTERM" }
          request_shutdown
        end

        # SIGHUP for warm shutdown (finish current tasks)
        Signal.trap("HUP") do
          Rhubarb.logger&.info { "Received SIGHUP" }
          request_shutdown
        end
      rescue ArgumentError
        # Signal not supported on this platform
      end

      def emit_worker_ready
        Signals::WorkerSignals::WORKER_READY.send(self, hostname: @hostname)
      end

      def emit_worker_shutdown
        Signals::WorkerSignals::WORKER_SHUTDOWN.send(self, hostname: @hostname)
      end
    end
  end
end
