# frozen_string_literal: true

require "json"
require "fileutils"

module Rhubarb
  module Beat
    # Scheduler manages periodic task schedules and determines when tasks should run.
    # It persists schedule state to allow resuming after restarts.
    #
    # @example Basic usage
    #   scheduler = Scheduler.new(app: app)
    #   scheduler.add("check-inventory", task: "inventory.check",
    #                 schedule: Schedules::Interval.new(30, :minutes))
    #
    # @example With schedule file
    #   scheduler = Scheduler.new(app: app, schedule_file: "config/schedule.json")
    #
    class Scheduler
      # Default tick interval in seconds
      DEFAULT_MAX_INTERVAL = 300

      attr_reader :app, :entries, :max_interval, :schedule_file

      # Create a new Scheduler.
      #
      # @param app [Application] the Rhubarb application
      # @param max_interval [Numeric] maximum seconds between ticks
      # @param schedule_file [String, nil] path to persist schedule state
      # @param sync_every [Integer] sync state every N tasks
      def initialize(app: nil, max_interval: DEFAULT_MAX_INTERVAL,
                     schedule_file: nil, sync_every: 3)
        @app = app || Rhubarb.app
        @max_interval = max_interval
        @schedule_file = schedule_file
        @sync_every = sync_every
        @entries = {}
        @tick_count = 0
        @mutex = Mutex.new

        load_state if @schedule_file && File.exist?(@schedule_file)
      end

      # Add a schedule entry.
      #
      # @param name [String] unique name for the entry
      # @param task [String] the task name
      # @param schedule [Object] the schedule (Interval, Crontab, or seconds)
      # @param args [Array] positional arguments
      # @param kwargs [Hash] keyword arguments
      # @param enabled [Boolean] whether the entry is enabled
      # @param options [Hash] task options
      # @return [ScheduleEntry]
      def add(name, task:, schedule:, args: [], kwargs: {}, enabled: true, **options)
        @mutex.synchronize do
          entry = ScheduleEntry.new(
            name: name,
            task: task,
            schedule: schedule,
            args: args,
            kwargs: kwargs,
            enabled: enabled,
            options: options
          )

          # Preserve last_run_at if updating existing entry
          if @entries[name]
            entry.last_run_at = @entries[name].last_run_at
            entry.instance_variable_set(:@total_run_count, @entries[name].total_run_count)
          end

          @entries[name] = entry
        end
      end

      # Remove a schedule entry.
      #
      # @param name [String] the entry name
      # @return [ScheduleEntry, nil]
      def remove(name)
        @mutex.synchronize do
          @entries.delete(name)
        end
      end

      # Get a schedule entry by name.
      #
      # @param name [String] the entry name
      # @return [ScheduleEntry, nil]
      def [](name)
        @entries[name]
      end

      # Check if an entry exists.
      #
      # @param name [String] the entry name
      # @return [Boolean]
      def include?(name)
        @entries.key?(name)
      end

      # Get the number of entries.
      #
      # @return [Integer]
      def size
        @entries.size
      end

      # Check if scheduler has no entries.
      #
      # @return [Boolean]
      def empty?
        @entries.empty?
      end

      # Iterate over all entries.
      #
      # @yield [name, entry]
      def each(&block)
        @entries.each(&block)
      end

      # Get all entry names.
      #
      # @return [Array<String>]
      def names
        @entries.keys
      end

      # Perform a scheduler tick.
      # Checks all entries and dispatches due tasks.
      #
      # @return [Hash] with :dispatched and :next_tick keys
      def tick
        dispatched = []
        next_tick = @max_interval

        @mutex.synchronize do
          @entries.each do |name, entry|
            next unless entry.enabled?

            estimate = entry.remaining_estimate

            if estimate[:is_due]
              dispatch_entry(entry)
              dispatched << name

              # After dispatch, get next estimate
              estimate = entry.remaining_estimate
            end

            # Track smallest wait time for next tick
            if estimate[:next_run_in] && estimate[:next_run_in] < next_tick
              next_tick = estimate[:next_run_in]
            end
          end

          @tick_count += 1
          maybe_sync_state
        end

        # Ensure next_tick is at least 1 second
        next_tick = [next_tick, 1].max

        { dispatched: dispatched, next_tick: next_tick }
      end

      # Get entries that are currently due.
      #
      # @return [Array<ScheduleEntry>]
      def due_entries
        @entries.values.select(&:is_due?)
      end

      # Get the next entry that will be due.
      #
      # @return [ScheduleEntry, nil]
      def next_due_entry
        @entries.values
          .select(&:enabled?)
          .min_by { |e| e.remaining_estimate[:next_run_in] || Float::INFINITY }
      end

      # Get all entries sorted by next run time.
      #
      # @return [Array<ScheduleEntry>]
      def entries_by_next_run
        @entries.values
          .select(&:enabled?)
          .sort_by { |e| e.remaining_estimate[:next_run_in] || Float::INFINITY }
      end

      # Load schedule from a configuration hash.
      #
      # @param config [Hash] schedule configuration
      def load_schedule(config)
        config.each do |name, entry_config|
          entry_config = entry_config.transform_keys(&:to_sym)

          add(
            name.to_s,
            task: entry_config[:task],
            schedule: parse_schedule_config(entry_config[:schedule]),
            args: entry_config[:args] || [],
            kwargs: (entry_config[:kwargs] || {}).transform_keys(&:to_sym),
            **(entry_config[:options] || {}).transform_keys(&:to_sym)
          )
        end
      end

      # Save current state to the schedule file.
      #
      # @return [Boolean] true if saved successfully
      def save_state
        return false unless @schedule_file

        state = {
          saved_at: Time.now.iso8601,
          entries: @entries.transform_values(&:to_h)
        }

        FileUtils.mkdir_p(File.dirname(@schedule_file))
        File.write(@schedule_file, JSON.pretty_generate(state))
        true
      rescue StandardError => e
        Rhubarb.logger&.error("Failed to save scheduler state: #{e.message}")
        false
      end

      # Load state from the schedule file.
      #
      # @return [Boolean] true if loaded successfully
      def load_state
        return false unless @schedule_file && File.exist?(@schedule_file)

        state = JSON.parse(File.read(@schedule_file))
        entries_data = state["entries"] || {}

        entries_data.each do |name, entry_data|
          entry = ScheduleEntry.from_h(entry_data)
          @entries[name] = entry
        end

        Rhubarb.logger&.info("Loaded scheduler state with #{@entries.size} entries")
        true
      rescue StandardError => e
        Rhubarb.logger&.error("Failed to load scheduler state: #{e.message}")
        false
      end

      # Clear all entries.
      #
      # @return [self]
      def clear
        @mutex.synchronize do
          @entries.clear
        end
        self
      end

      # Get scheduler statistics.
      #
      # @return [Hash]
      def stats
        enabled_count = @entries.values.count(&:enabled?)
        total_runs = @entries.values.sum(&:total_run_count)

        {
          total_entries: @entries.size,
          enabled_entries: enabled_count,
          disabled_entries: @entries.size - enabled_count,
          total_tick_count: @tick_count,
          total_run_count: total_runs
        }
      end

      def to_s
        "<Scheduler: #{@entries.size} entries>"
      end

      private

      # Dispatch a schedule entry.
      #
      # @param entry [ScheduleEntry] the entry to dispatch
      def dispatch_entry(entry)
        Rhubarb.logger&.info("Beat: Dispatching #{entry.name} (#{entry.task})")

        begin
          entry.apply_async(app: @app)
          entry.record_run!
        rescue StandardError => e
          Rhubarb.logger&.error("Beat: Failed to dispatch #{entry.name}: #{e.message}")
        end
      end

      # Sync state to file periodically.
      def maybe_sync_state
        return unless @schedule_file
        return unless (@tick_count % @sync_every).zero?

        save_state
      end

      # Parse a schedule from configuration.
      #
      # @param config [Object] schedule config
      # @return [Schedules::Interval, Schedules::Crontab]
      def parse_schedule_config(config)
        case config
        when Schedules::Interval, Schedules::Crontab
          config
        when Numeric
          Schedules::Interval.new(config, :seconds)
        when Hash
          config = config.transform_keys(&:to_sym)
          type = config[:type]&.to_s || infer_schedule_type(config)

          case type
          when "interval"
            Schedules::Interval.from_h(config)
          when "crontab"
            Schedules::Crontab.from_h(config)
          else
            raise ArgumentError, "Unknown schedule type: #{type}"
          end
        else
          raise ArgumentError, "Invalid schedule config: #{config.inspect}"
        end
      end

      # Infer schedule type from config keys.
      #
      # @param config [Hash] the config
      # @return [String]
      def infer_schedule_type(config)
        if config.key?(:every) || config.key?(:unit)
          "interval"
        elsif config.key?(:minute) || config.key?(:hour) || config.key?(:day_of_week)
          "crontab"
        else
          raise ArgumentError, "Cannot infer schedule type from: #{config.inspect}"
        end
      end
    end
  end
end
