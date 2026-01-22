# frozen_string_literal: true

module Rhubarb
  module Schedules
    # Interval schedule for periodic tasks.
    # Runs at a fixed interval (every N seconds).
    #
    # @example Every 30 seconds
    #   Interval.new(30)
    #
    # @example Every 5 minutes
    #   Interval.new(5, :minutes)
    #
    # @example Every hour
    #   Interval.new(1, :hours)
    #
    # @example Using helper methods
    #   Interval.seconds(30)
    #   Interval.minutes(5)
    #   Interval.hours(1)
    #
    class Interval
      # Conversion factors to seconds
      UNITS = {
        seconds: 1,
        second: 1,
        minutes: 60,
        minute: 60,
        hours: 3600,
        hour: 3600,
        days: 86_400,
        day: 86_400
      }.freeze

      attr_reader :every, :unit, :relative

      # Create a new Interval schedule.
      #
      # @param every [Numeric] the interval value
      # @param unit [Symbol] the unit (:seconds, :minutes, :hours, :days)
      # @param relative [Boolean] if true, schedule relative to last run time
      def initialize(every, unit = :seconds, relative: false)
        @every = every
        @unit = unit.to_sym
        @relative = relative

        unless UNITS.key?(@unit)
          raise ArgumentError, "Unknown unit: #{unit}. Valid units: #{UNITS.keys.join(', ')}"
        end

        if @every <= 0
          raise ArgumentError, "Interval must be positive, got: #{every}"
        end
      end

      # Create an interval of N seconds.
      #
      # @param n [Numeric] number of seconds
      # @return [Interval]
      def self.seconds(n)
        new(n, :seconds)
      end

      # Create an interval of N minutes.
      #
      # @param n [Numeric] number of minutes
      # @return [Interval]
      def self.minutes(n)
        new(n, :minutes)
      end

      # Create an interval of N hours.
      #
      # @param n [Numeric] number of hours
      # @return [Interval]
      def self.hours(n)
        new(n, :hours)
      end

      # Create an interval of N days.
      #
      # @param n [Numeric] number of days
      # @return [Interval]
      def self.days(n)
        new(n, :days)
      end

      # Get the interval in seconds.
      #
      # @return [Numeric] interval in seconds
      def total_seconds
        @every * UNITS[@unit]
      end

      # Check if the schedule is due.
      #
      # @param last_run_at [Time, nil] when the task last ran
      # @return [Boolean] true if the schedule is due
      def is_due?(last_run_at = nil)
        return true if last_run_at.nil?

        elapsed = Time.now - last_run_at
        elapsed >= total_seconds
      end

      # Calculate the remaining time until the next run.
      #
      # @param last_run_at [Time, nil] when the task last ran
      # @return [Hash] with :is_due and :next_run_in keys
      def remaining_estimate(last_run_at = nil)
        if last_run_at.nil?
          return { is_due: true, next_run_in: 0 }
        end

        elapsed = Time.now - last_run_at
        remaining = total_seconds - elapsed

        if remaining <= 0
          { is_due: true, next_run_in: 0 }
        else
          { is_due: false, next_run_in: remaining }
        end
      end

      # Find the next time this schedule will be due.
      #
      # @param last_run_at [Time, nil] when the task last ran
      # @return [Time] next due time
      def find_next_run(last_run_at = nil)
        if last_run_at.nil?
          return Time.now
        end

        next_run = last_run_at + total_seconds
        [next_run, Time.now].max
      end

      # Returns human-readable description.
      #
      # @return [String]
      def to_s
        unit_str = @every == 1 ? @unit.to_s.chomp("s") : @unit.to_s
        "<Interval: every #{@every} #{unit_str}>"
      end

      # Convert to hash representation.
      #
      # @return [Hash]
      def to_h
        {
          type: "interval",
          every: @every,
          unit: @unit.to_s,
          relative: @relative
        }
      end

      # Create from hash representation.
      #
      # @param hash [Hash] the hash to parse
      # @return [Interval]
      def self.from_h(hash)
        hash = hash.transform_keys(&:to_sym)
        new(
          hash[:every],
          hash[:unit]&.to_sym || :seconds,
          relative: hash[:relative] || false
        )
      end

      def ==(other)
        return false unless other.is_a?(Interval)

        total_seconds == other.total_seconds && @relative == other.relative
      end

      # Support for comparison and sorting
      def <=>(other)
        return nil unless other.is_a?(Interval)

        total_seconds <=> other.total_seconds
      end

      include Comparable
    end
  end
end
