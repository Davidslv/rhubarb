# frozen_string_literal: true

module Rhubarb
  module Beat
    # BeatService is the main process that runs the scheduler loop.
    # It periodically checks for due tasks and dispatches them.
    #
    # @example Basic usage
    #   service = BeatService.new(app: app)
    #   service.scheduler.add("check-inventory",
    #     task: "inventory.check",
    #     schedule: Schedules::Interval.new(30, :minutes)
    #   )
    #   service.start  # Blocks until stopped
    #
    # @example With configuration
    #   service = BeatService.new(
    #     app: app,
    #     schedule_file: "var/beat-schedule.json",
    #     max_interval: 60
    #   )
    #
    class BeatService
      attr_reader :app, :scheduler, :state

      # Service states
      STATES = %i[stopped starting running stopping].freeze

      # Create a new BeatService.
      #
      # @param app [Application] the Rhubarb application
      # @param scheduler [Scheduler] optional scheduler instance
      # @param schedule_file [String] path to persist schedule state
      # @param max_interval [Numeric] maximum tick interval in seconds
      def initialize(app: nil, scheduler: nil, schedule_file: nil, max_interval: nil)
        @app = app || Rhubarb.app
        @scheduler = scheduler || Scheduler.new(
          app: @app,
          schedule_file: schedule_file,
          max_interval: max_interval || Scheduler::DEFAULT_MAX_INTERVAL
        )
        @state = :stopped
        @should_stop = false
        @tick_count = 0
        @mutex = Mutex.new
        @stop_event = ConditionVariable.new
      end

      # Check if the service is running.
      #
      # @return [Boolean]
      def running?
        @state == :running
      end

      # Check if the service is stopped.
      #
      # @return [Boolean]
      def stopped?
        @state == :stopped
      end

      # Start the beat service.
      # This method blocks until the service is stopped.
      #
      # @return [void]
      def start
        return if running?

        @mutex.synchronize do
          @state = :starting
          @should_stop = false
        end

        setup_signal_handlers

        Rhubarb.logger&.info("Beat: Starting service with #{@scheduler.size} entries")

        @mutex.synchronize do
          @state = :running
        end

        run_loop

        @mutex.synchronize do
          @state = :stopped
        end

        Rhubarb.logger&.info("Beat: Service stopped")
      end

      # Stop the beat service.
      #
      # @param wait [Boolean] whether to wait for the service to stop
      # @param timeout [Numeric] maximum seconds to wait
      # @return [Boolean] true if stopped successfully
      def stop(wait: true, timeout: 10)
        return true if stopped?

        Rhubarb.logger&.info("Beat: Stopping service...")

        @mutex.synchronize do
          @state = :stopping
          @should_stop = true
          @stop_event.broadcast
        end

        if wait
          deadline = Time.now + timeout
          until stopped? || Time.now > deadline
            sleep 0.1
          end
        end

        stopped?
      end

      # Perform a single tick (for testing or manual control).
      #
      # @return [Hash] tick result
      def tick
        result = @scheduler.tick
        @tick_count += 1

        if result[:dispatched].any?
          Rhubarb.logger&.debug("Beat: Dispatched #{result[:dispatched].size} tasks")
        end

        result
      end

      # Load schedule configuration.
      #
      # @param config [Hash] schedule configuration
      # @return [self]
      def load_schedule(config)
        @scheduler.load_schedule(config)
        self
      end

      # Add a schedule entry.
      #
      # @param name [String] entry name
      # @param kwargs [Hash] entry options
      # @return [ScheduleEntry]
      def add(name, **kwargs)
        @scheduler.add(name, **kwargs)
      end

      # Remove a schedule entry.
      #
      # @param name [String] entry name
      # @return [ScheduleEntry, nil]
      def remove(name)
        @scheduler.remove(name)
      end

      # Get service statistics.
      #
      # @return [Hash]
      def stats
        @scheduler.stats.merge(
          state: @state,
          tick_count: @tick_count
        )
      end

      def to_s
        "<BeatService: #{@state} #{@scheduler.size} entries>"
      end

      private

      # Main service loop.
      def run_loop
        while should_continue?
          begin
            result = tick
            sleep_interval = [result[:next_tick], 1].max

            # Sleep with ability to be interrupted
            sleep_with_interrupt(sleep_interval)
          rescue StandardError => e
            Rhubarb.logger&.error("Beat: Error in tick: #{e.message}")
            Rhubarb.logger&.error(e.backtrace.first(5).join("\n"))
            sleep 1
          end
        end
      end

      # Check if the service should continue running.
      #
      # @return [Boolean]
      def should_continue?
        @mutex.synchronize do
          !@should_stop
        end
      end

      # Sleep for a duration but wake up if stop is requested.
      #
      # @param duration [Numeric] seconds to sleep
      def sleep_with_interrupt(duration)
        deadline = Time.now + duration

        @mutex.synchronize do
          while !@should_stop && Time.now < deadline
            remaining = deadline - Time.now
            break if remaining <= 0

            @stop_event.wait(@mutex, [remaining, 1].min)
          end
        end
      end

      # Setup signal handlers for graceful shutdown.
      def setup_signal_handlers
        %w[INT TERM].each do |signal|
          trap(signal) do
            Thread.new { stop(wait: false) }
          end
        end
      rescue ArgumentError
        # Signal not supported on this platform (e.g., Windows)
      end
    end
  end
end
