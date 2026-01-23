# frozen_string_literal: true

require "securerandom"
require "socket"

module Rhubarb
  module Events
    # Event types for task lifecycle
    TASK_EVENTS = [
      :task_sent,
      :task_received,
      :task_started,
      :task_succeeded,
      :task_failed,
      :task_rejected,
      :task_revoked,
      :task_retried,
    ].freeze

    # Event types for workers
    WORKER_EVENTS = [
      :worker_online,
      :worker_heartbeat,
      :worker_offline,
    ].freeze

    # All event types
    ALL_EVENTS = (TASK_EVENTS + WORKER_EVENTS).freeze

    # Event dispatcher for publishing task and worker events.
    # Events can be sent to the broker for monitoring tools like Flower.
    #
    # @example Send task event
    #   Events.dispatcher.send_task_event(:task_started, task_id: "123", name: "my_task")
    #
    # @example Subscribe to events
    #   Events.dispatcher.on(:task_succeeded) do |event|
    #     puts "Task #{event[:uuid]} succeeded!"
    #   end
    #
    class Dispatcher
      attr_reader :app, :hostname, :pid, :clock
      attr_accessor :enabled

      def initialize(app: nil, enabled: true)
        @app = app || Rhubarb.app
        @enabled = enabled
        @hostname = begin
          Socket.gethostname
        rescue StandardError
          "localhost"
        end
        @pid = Process.pid
        @clock = 0
        @mutex = Mutex.new
        @handlers = Hash.new { |h, k| h[k] = [] }
        @groups = Hash.new { |h, k| h[k] = Set.new }
      end

      # Subscribe to an event type.
      #
      # @param event_type [Symbol] the event type
      # @yield [event] called when event occurs
      # @return [Proc] the handler (for unsubscribing)
      def on(event_type, &handler)
        @mutex.synchronize do
          @handlers[event_type] << handler
        end
        handler
      end

      # Unsubscribe from an event type.
      #
      # @param event_type [Symbol] the event type
      # @param handler [Proc] the handler to remove
      def off(event_type, handler)
        @mutex.synchronize do
          @handlers[event_type].delete(handler)
        end
      end

      # Subscribe to all events.
      #
      # @yield [event_type, event] called for any event
      def on_all(&handler)
        ALL_EVENTS.each { |type| on(type, &handler) }
      end

      # Send a task event.
      #
      # @param event_type [Symbol] one of TASK_EVENTS
      # @param task_id [String] the task ID
      # @param name [String] the task name
      # @param kwargs [Hash] additional event data
      def send_task_event(event_type, task_id:, name:, **kwargs)
        return unless @enabled

        event = build_task_event(event_type, task_id: task_id, name: name, **kwargs)
        dispatch(event_type, event)
      end

      # Send task-sent event.
      def task_sent(task_id:, name:, args: nil, kwargs: nil, **options)
        send_task_event(:task_sent,
                        task_id: task_id,
                        name: name,
                        args: args,
                        kwargs: kwargs,
                        **options,)
      end

      # Send task-received event.
      def task_received(task_id:, name:, args: nil, kwargs: nil, **options)
        send_task_event(:task_received,
                        task_id: task_id,
                        name: name,
                        args: args,
                        kwargs: kwargs,
                        **options,)
      end

      # Send task-started event.
      def task_started(task_id:, name:, **options)
        send_task_event(:task_started,
                        task_id: task_id,
                        name: name,
                        **options,)
      end

      # Send task-succeeded event.
      def task_succeeded(task_id:, name:, result: nil, runtime: nil, **options)
        send_task_event(:task_succeeded,
                        task_id: task_id,
                        name: name,
                        result: result,
                        runtime: runtime,
                        **options,)
      end

      # Send task-failed event.
      def task_failed(task_id:, name:, exception:, traceback: nil, **options)
        send_task_event(:task_failed,
                        task_id: task_id,
                        name: name,
                        exception: exception.class.name,
                        traceback: traceback || exception.backtrace&.first(10)&.join("\n"),
                        **options,)
      end

      # Send task-rejected event.
      def task_rejected(task_id:, name:, requeue: false, **options)
        send_task_event(:task_rejected,
                        task_id: task_id,
                        name: name,
                        requeue: requeue,
                        **options,)
      end

      # Send task-revoked event.
      def task_revoked(task_id:, name:, terminated: false, signum: nil, **options)
        send_task_event(:task_revoked,
                        task_id: task_id,
                        name: name,
                        terminated: terminated,
                        signum: signum,
                        **options,)
      end

      # Send task-retried event.
      def task_retried(task_id:, name:, exception:, **options)
        send_task_event(:task_retried,
                        task_id: task_id,
                        name: name,
                        exception: exception.class.name,
                        **options,)
      end

      # Send a worker event.
      #
      # @param event_type [Symbol] one of WORKER_EVENTS
      # @param kwargs [Hash] event data
      def send_worker_event(event_type, **kwargs)
        return unless @enabled

        event = build_worker_event(event_type, **kwargs)
        dispatch(event_type, event)
      end

      # Send worker-online event.
      def worker_online(freq: 2.0, **options)
        send_worker_event(:worker_online, freq: freq, **options)
      end

      # Send worker-heartbeat event.
      def worker_heartbeat(freq: 2.0, active: 0, processed: 0, **options)
        send_worker_event(:worker_heartbeat,
                          freq: freq,
                          active: active,
                          processed: processed,
                          **options,)
      end

      # Send worker-offline event.
      def worker_offline(**options)
        send_worker_event(:worker_offline, **options)
      end

      # Get the next logical clock value.
      #
      # @return [Integer]
      def tick
        @mutex.synchronize do
          @clock += 1
        end
      end

      # Enable event sending.
      def enable!
        @enabled = true
      end

      # Disable event sending.
      def disable!
        @enabled = false
      end

      # Group tasks for batch event tracking.
      #
      # @param group_id [String] the group ID
      # @param task_ids [Array<String>] task IDs in the group
      def group_tasks(group_id, task_ids)
        @mutex.synchronize do
          @groups[group_id] = Set.new(task_ids)
        end
      end

      # Check if a task is part of a group.
      #
      # @param task_id [String] the task ID
      # @return [String, nil] group ID or nil
      def find_group(task_id)
        @mutex.synchronize do
          @groups.each do |group_id, task_ids|
            return group_id if task_ids.include?(task_id)
          end
          nil
        end
      end

      private

      # Build a task event.
      def build_task_event(type, task_id:, name:, **kwargs)
        {
          type: type.to_s.tr("_", "-"),
          uuid: task_id,
          name: name,
          hostname: @hostname,
          pid: @pid,
          clock: tick,
          utcoffset: utc_offset,
          timestamp: Time.now.to_f,
          local_received: Time.now.to_f,
        }.merge(kwargs.compact)
      end

      # Build a worker event.
      def build_worker_event(type, **kwargs)
        {
          type: type.to_s.tr("_", "-"),
          hostname: @hostname,
          pid: @pid,
          clock: tick,
          utcoffset: utc_offset,
          timestamp: Time.now.to_f,
          sw_ident: "rhubarb",
          sw_ver: Rhubarb::VERSION,
          sw_sys: RUBY_PLATFORM,
        }.merge(kwargs.compact)
      end

      # Dispatch event to handlers.
      def dispatch(event_type, event)
        handlers = @mutex.synchronize { @handlers[event_type].dup }

        handlers.each do |handler|
          handler.call(event)
        rescue StandardError => e
          Rhubarb.logger&.error("Event handler error: #{e.message}")
        end

        # Also publish to broker if configured
        publish_to_broker(event_type, event)
      end

      # Publish event to message broker.
      def publish_to_broker(event_type, event)
        # Would publish to celeryev exchange
        # For now, just log
        Rhubarb.logger&.debug("Event: #{event_type} #{event[:uuid] || event[:hostname]}")
      end

      # Get UTC offset in hours.
      def utc_offset
        Time.now.utc_offset / 3600
      end
    end

    # Event receiver for consuming events from the broker.
    class Receiver
      attr_reader :app, :handlers

      def initialize(app: nil)
        @app = app || Rhubarb.app
        @handlers = Hash.new { |h, k| h[k] = [] }
        @running = false
      end

      # Subscribe to event type.
      def on(event_type, &handler)
        @handlers[event_type] << handler
        handler
      end

      # Start receiving events.
      def start
        @running = true
        # Would subscribe to celeryev exchange
        Rhubarb.logger&.info("Event receiver started")
      end

      # Stop receiving events.
      def stop
        @running = false
        Rhubarb.logger&.info("Event receiver stopped")
      end

      def running?
        @running
      end

      # Process a received event.
      def process(event)
        event_type = event[:type]&.tr("-", "_")&.to_sym
        return unless event_type

        @handlers[event_type].each do |handler|
          handler.call(event)
        rescue StandardError => e
          Rhubarb.logger&.error("Event handler error: #{e.message}")
        end
      end
    end

    class << self
      # Get the global event dispatcher.
      def dispatcher
        @dispatcher ||= Dispatcher.new
      end

      # Set the global event dispatcher.
      attr_writer :dispatcher

      # Shortcut to send task event.
      def send(event_type, **kwargs)
        dispatcher.send_task_event(event_type, **kwargs)
      end
    end
  end
end
