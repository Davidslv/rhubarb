# frozen_string_literal: true

module Rhubarb
  module Worker
    # Remote control for workers.
    # Allows sending commands to workers via the message broker.
    #
    # @example Inspect active tasks
    #   Control.inspect.active
    #
    # @example Shutdown workers
    #   Control.broadcast.shutdown
    #
    # @example Grow pool
    #   Control.broadcast.pool_grow(n: 2)
    #
    class Control
      # Control commands that can be sent to workers
      COMMANDS = [
        :ping,
        :shutdown,
        :pool_grow,
        :pool_shrink,
        :pool_restart,
        :add_consumer,
        :cancel_consumer,
        :active_queues,
        :stats,
        :dump_conf,
        :report,
        :heartbeat,
        :revoke,
        :rate_limit,
        :time_limit,
        :enable_events,
        :disable_events,
      ].freeze

      # Inspection commands (read-only)
      INSPECT_COMMANDS = [
        :active,
        :reserved,
        :scheduled,
        :revoked,
        :registered,
        :stats,
        :query_task,
        :conf,
        :ping,
        :clock,
        :memdump,
        :objgraph,
      ].freeze

      attr_reader :app

      def initialize(app: nil)
        @app = app || Rhubarb.app
      end

      # Get an inspector for querying worker state.
      #
      # @param destination [Array<String>, nil] specific workers to query
      # @param timeout [Numeric] response timeout
      # @return [Inspector]
      def inspect(destination: nil, timeout: 1.0)
        Inspector.new(app: @app, destination: destination, timeout: timeout)
      end

      # Get a broadcaster for sending commands to workers.
      #
      # @param destination [Array<String>, nil] specific workers to target
      # @return [Broadcast]
      def broadcast(destination: nil)
        Broadcast.new(app: @app, destination: destination)
      end

      # Convenience: ping workers
      #
      # @param destination [Array<String>, nil] specific workers
      # @param timeout [Numeric] response timeout
      # @return [Hash] responses by worker
      def ping(destination: nil, timeout: 1.0)
        inspect(destination: destination, timeout: timeout).ping
      end

      # Convenience: get active tasks
      #
      # @return [Hash] active tasks by worker
      def active(destination: nil, timeout: 1.0)
        inspect(destination: destination, timeout: timeout).active
      end

      # Convenience: shutdown workers
      #
      # @param destination [Array<String>, nil] specific workers
      def shutdown(destination: nil)
        broadcast(destination: destination).shutdown
      end

      # Convenience: revoke a task
      #
      # @param task_id [String] task ID to revoke
      # @param terminate [Boolean] whether to terminate
      # @param signal [String] signal to send
      def revoke(task_id, terminate: false, signal: "TERM", destination: nil)
        broadcast(destination: destination).revoke(
          task_id: task_id,
          terminate: terminate,
          signal: signal,
        )
      end
    end

    # Inspector for querying worker state.
    class Inspector
      attr_reader :app, :destination, :timeout

      def initialize(app:, destination: nil, timeout: 1.0)
        @app = app
        @destination = destination
        @timeout = timeout
      end

      # Ping workers.
      #
      # @return [Hash] responses by worker hostname
      def ping
        send_command(:ping)
      end

      # Get active (currently executing) tasks.
      #
      # @return [Hash] active tasks by worker
      def active
        send_command(:active)
      end

      # Get reserved (prefetched) tasks.
      #
      # @return [Hash] reserved tasks by worker
      def reserved
        send_command(:reserved)
      end

      # Get scheduled (ETA/countdown) tasks.
      #
      # @return [Hash] scheduled tasks by worker
      def scheduled
        send_command(:scheduled)
      end

      # Get revoked task IDs.
      #
      # @return [Hash] revoked IDs by worker
      def revoked
        send_command(:revoked)
      end

      # Get registered tasks.
      #
      # @return [Hash] registered task names by worker
      def registered
        send_command(:registered)
      end

      # Get worker statistics.
      #
      # @return [Hash] stats by worker
      def stats
        send_command(:stats)
      end

      # Query a specific task.
      #
      # @param task_id [String] the task ID
      # @return [Hash] task info by worker
      def query_task(task_id)
        send_command(:query_task, task_id: task_id)
      end

      # Get worker configuration.
      #
      # @return [Hash] config by worker
      def conf
        send_command(:conf)
      end

      private

      # Send an inspection command.
      #
      # @param command [Symbol] command name
      # @param kwargs [Hash] command arguments
      # @return [Hash] responses by worker
      def send_command(command, **kwargs)
        # In a real implementation, this would:
        # 1. Publish to control exchange
        # 2. Wait for replies on reply queue
        # 3. Collect and return responses
        #
        # For now, we'll return local state if available
        local_response(command, **kwargs)
      end

      # Get local worker response (for single-process mode).
      def local_response(command, **kwargs)
        state = Worker.state
        hostname = begin
          Socket.gethostname
        rescue StandardError
          "localhost"
        end

        case command
        when :ping
          { hostname => { "ok" => "pong" } }
        when :active
          { hostname => state.active_requests.map(&:to_h) }
        when :reserved
          { hostname => state.reserved_requests.map(&:to_h) }
        when :scheduled
          { hostname => [] } # Would need scheduler integration
        when :revoked
          { hostname => Worker.revocation.revoked_task_ids }
        when :registered
          { hostname => @app.tasks.keys }
        when :stats
          { hostname => state.stats }
        when :query_task
          task_id = kwargs[:task_id]
          found = state.active_requests.find { |r| r.id == task_id }
          { hostname => found&.to_h }
        when :conf
          { hostname => @app.config.to_h }
        else
          { hostname => { error: "Unknown command: #{command}" } }
        end
      end
    end

    # Broadcaster for sending commands to workers.
    class Broadcast
      attr_reader :app, :destination

      def initialize(app:, destination: nil)
        @app = app
        @destination = destination
      end

      # Ping workers.
      def ping
        send_command(:ping)
      end

      # Shutdown workers gracefully.
      def shutdown
        send_command(:shutdown)
      end

      # Grow the worker pool.
      #
      # @param n [Integer] number of workers to add
      def pool_grow(n: 1)
        send_command(:pool_grow, n: n)
      end

      # Shrink the worker pool.
      #
      # @param n [Integer] number of workers to remove
      def pool_shrink(n: 1)
        send_command(:pool_shrink, n: n)
      end

      # Restart the worker pool.
      def pool_restart
        send_command(:pool_restart)
      end

      # Revoke a task.
      #
      # @param task_id [String] task ID to revoke
      # @param terminate [Boolean] whether to terminate
      # @param signal [String] signal to send
      def revoke(task_id:, terminate: false, signal: "TERM")
        # Add to local revocation registry
        Worker.revocation.revoke(task_id, terminate: terminate, signal: signal.to_sym)

        # Broadcast to other workers
        send_command(:revoke, task_id: task_id, terminate: terminate, signal: signal)
      end

      # Set rate limit for a task.
      #
      # @param task_name [String] the task name
      # @param rate_limit [String] rate limit (e.g., "10/m")
      def rate_limit(task_name:, rate_limit:)
        send_command(:rate_limit, task_name: task_name, rate_limit: rate_limit)
      end

      # Set time limit for a task.
      #
      # @param task_name [String] the task name
      # @param soft [Numeric, nil] soft time limit
      # @param hard [Numeric, nil] hard time limit
      def time_limit(task_name:, soft: nil, hard: nil)
        send_command(:time_limit, task_name: task_name, soft: soft, hard: hard)
      end

      # Enable event sending.
      def enable_events
        send_command(:enable_events)
      end

      # Disable event sending.
      def disable_events
        send_command(:disable_events)
      end

      # Add a consumer to a queue.
      #
      # @param queue [String] queue name
      def add_consumer(queue:)
        send_command(:add_consumer, queue: queue)
      end

      # Cancel a consumer.
      #
      # @param queue [String] queue name
      def cancel_consumer(queue:)
        send_command(:cancel_consumer, queue: queue)
      end

      private

      # Send a broadcast command.
      #
      # @param command [Symbol] command name
      # @param kwargs [Hash] command arguments
      def send_command(command, **kwargs)
        # In a real implementation, this would publish to control exchange
        # For now, we handle locally what we can
        handle_local_command(command, **kwargs)

        Rhubarb.logger&.debug("Control: broadcast #{command} #{kwargs}")
        { command: command, destination: @destination, arguments: kwargs }
      end

      # Handle command locally if possible.
      def handle_local_command(command, **_kwargs)
        case command
        when :revoke
          # Already handled in revoke method
        when :shutdown
          # Would signal controller to stop
          Rhubarb.logger&.info("Control: shutdown requested")
        when :pool_grow, :pool_shrink, :pool_restart
          # Would interact with pool
          Rhubarb.logger&.info("Control: #{command} requested")
        end
      end
    end

    # Command handler for processing received control commands.
    class CommandHandler
      attr_reader :controller

      def initialize(controller)
        @controller = controller
      end

      # Handle a received command.
      #
      # @param command [Symbol, String] command name
      # @param kwargs [Hash] command arguments
      # @return [Hash] command result
      def handle(command, **kwargs)
        command = command.to_sym

        case command
        when :ping
          { ok: "pong" }
        when :shutdown
          @controller.stop
          { ok: "shutting down" }
        when :pool_grow
          n = kwargs[:n] || 1
          @controller.pool&.grow(n)
          { ok: "pool grown by #{n}" }
        when :pool_shrink
          n = kwargs[:n] || 1
          @controller.pool&.shrink(n)
          { ok: "pool shrunk by #{n}" }
        when :pool_restart
          @controller.pool&.restart
          { ok: "pool restarted" }
        when :revoke
          Worker.revocation.revoke(
            kwargs[:task_id],
            terminate: kwargs[:terminate],
            signal: kwargs[:signal],
          )
          { ok: "task revoked" }
        when :rate_limit
          # Would update rate limiter
          { ok: "rate limit updated" }
        when :time_limit
          # Would update time limits
          { ok: "time limit updated" }
        when :enable_events
          @controller.events_enabled = true
          { ok: "events enabled" }
        when :disable_events
          @controller.events_enabled = false
          { ok: "events disabled" }
        else
          { error: "Unknown command: #{command}" }
        end
      end
    end
  end
end
