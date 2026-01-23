# frozen_string_literal: true

module Rhubarb
  module Beat
    # A schedule entry represents a single periodic task in the beat scheduler.
    # It combines a task with a schedule and tracks when it was last run.
    #
    # @example Create a schedule entry
    #   entry = ScheduleEntry.new(
    #     name: "check-inventory",
    #     task: "inventory.check",
    #     schedule: Schedules::Interval.new(30, :minutes),
    #     args: [],
    #     kwargs: { warehouse: "main" }
    #   )
    #
    # @example With crontab schedule
    #   entry = ScheduleEntry.new(
    #     name: "daily-report",
    #     task: "reports.daily",
    #     schedule: Schedules::Crontab.new(minute: 0, hour: 9)
    #   )
    #
    class ScheduleEntry
      attr_reader :name, :task, :schedule, :args, :kwargs, :options
      attr_accessor :last_run_at, :total_run_count

      # Create a new schedule entry.
      #
      # @param name [String] unique name for this entry
      # @param task [String] the task name to execute
      # @param schedule [Schedules::Interval, Schedules::Crontab] the schedule
      # @param args [Array] positional arguments to pass to the task
      # @param kwargs [Hash] keyword arguments to pass to the task
      # @param options [Hash] additional options (queue, expires, etc.)
      # @param enabled [Boolean] whether this entry is active
      # @param last_run_at [Time, nil] when the task was last run
      def initialize(name:, task:, schedule:, args: [], kwargs: {},
                     options: {}, enabled: true, last_run_at: nil)
        @name = name
        @task = task
        @schedule = normalize_schedule(schedule)
        @args = args
        @kwargs = kwargs
        @options = options
        @enabled = enabled
        @last_run_at = last_run_at
        @total_run_count = 0
      end

      # Check if this entry is enabled.
      #
      # @return [Boolean]
      def enabled?
        @enabled
      end

      # Enable this entry.
      #
      # @return [self]
      def enable!
        @enabled = true
        self
      end

      # Disable this entry.
      #
      # @return [self]
      def disable!
        @enabled = false
        self
      end

      # Check if this entry is due to run.
      #
      # @return [Boolean]
      def is_due?
        return false unless enabled?

        estimate = @schedule.remaining_estimate(@last_run_at)
        estimate[:is_due]
      end

      # Get the remaining time until the next run.
      #
      # @return [Hash] with :is_due and :next_run_in keys
      def remaining_estimate
        @schedule.remaining_estimate(@last_run_at)
      end

      # Get the next run time.
      #
      # @return [Time]
      def next_run_at
        if @schedule.respond_to?(:find_next_run)
          if @schedule.is_a?(Schedules::Interval)
            @schedule.find_next_run(@last_run_at)
          else
            @schedule.find_next_run
          end
        else
          Time.now + remaining_estimate[:next_run_in]
        end
      end

      # Record that this entry was run.
      #
      # @param at [Time] when the entry was run (default: now)
      # @return [self]
      def record_run!(at: Time.now)
        @last_run_at = at
        @total_run_count += 1
        self
      end

      # Create a signature for this entry's task.
      #
      # @param app [Application] the Rhubarb application
      # @return [Canvas::Signature]
      def to_signature(app: Rhubarb.app)
        Canvas::Signature.new(
          @task,
          args: @args,
          kwargs: @kwargs,
          app: app,
          **@options,
        )
      end

      # Dispatch this entry's task asynchronously.
      #
      # @param app [Application] the Rhubarb application
      # @return [Result::AsyncResult]
      def apply_async(app: Rhubarb.app)
        sig = to_signature(app: app)
        sig.apply_async
      end

      # Convert to hash representation.
      #
      # @return [Hash]
      def to_h
        {
          name: @name,
          task: @task,
          schedule: @schedule.to_h,
          args: @args,
          kwargs: @kwargs,
          options: @options,
          enabled: @enabled,
          last_run_at: @last_run_at&.iso8601,
          total_run_count: @total_run_count,
        }
      end

      # Create from hash representation.
      #
      # @param hash [Hash] the hash to parse
      # @return [ScheduleEntry]
      def self.from_h(hash)
        hash = hash.transform_keys(&:to_sym)

        schedule = parse_schedule(hash[:schedule])
        last_run_at = hash[:last_run_at] ? Time.parse(hash[:last_run_at]) : nil

        entry = new(
          name: hash[:name],
          task: hash[:task],
          schedule: schedule,
          args: hash[:args] || [],
          kwargs: (hash[:kwargs] || {}).transform_keys(&:to_sym),
          options: (hash[:options] || {}).transform_keys(&:to_sym),
          enabled: hash.fetch(:enabled, true),
          last_run_at: last_run_at,
        )
        entry.instance_variable_set(:@total_run_count, hash[:total_run_count] || 0)
        entry
      end

      # Parse a schedule from hash.
      #
      # @param hash [Hash] the schedule hash
      # @return [Schedules::Interval, Schedules::Crontab]
      def self.parse_schedule(hash)
        return hash unless hash.is_a?(Hash)

        hash = hash.transform_keys(&:to_sym)
        type = hash[:type]&.to_s

        case type
        when "interval"
          Schedules::Interval.from_h(hash)
        when "crontab"
          Schedules::Crontab.from_h(hash)
        else
          raise ArgumentError, "Unknown schedule type: #{type}"
        end
      end

      def to_s
        status = enabled? ? "enabled" : "disabled"
        "<ScheduleEntry: #{@name} (#{status}) task=#{@task} schedule=#{@schedule}>"
      end

      def ==(other)
        return false unless other.is_a?(ScheduleEntry)

        @name == other.name &&
          @task == other.task &&
          @schedule == other.schedule &&
          @args == other.args &&
          @kwargs == other.kwargs
      end

      private

      # Normalize a schedule to an Interval or Crontab object.
      #
      # @param schedule [Object] the schedule
      # @return [Schedules::Interval, Schedules::Crontab]
      def normalize_schedule(schedule)
        case schedule
        when Schedules::Interval, Schedules::Crontab
          schedule
        when Numeric
          # Treat as seconds interval
          Schedules::Interval.new(schedule, :seconds)
        when Hash
          self.class.parse_schedule(schedule)
        else
          raise ArgumentError, "Invalid schedule: #{schedule.inspect}"
        end
      end
    end
  end
end
