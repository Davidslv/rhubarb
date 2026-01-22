# frozen_string_literal: true

module Rhubarb
  module Schedules
    # Crontab schedule for periodic tasks.
    # Supports cron-like expressions for minute, hour, day of week,
    # day of month, and month of year.
    #
    # @example Every minute
    #   Crontab.new  # minute="*", hour="*", etc.
    #
    # @example Every hour at minute 0
    #   Crontab.new(minute: 0)
    #
    # @example Every day at midnight
    #   Crontab.new(minute: 0, hour: 0)
    #
    # @example Every Monday at 9:30 AM
    #   Crontab.new(minute: 30, hour: 9, day_of_week: 1)
    #
    # @example Every 15 minutes
    #   Crontab.new(minute: "*/15")
    #
    # @example First day of every month at noon
    #   Crontab.new(minute: 0, hour: 12, day_of_month: 1)
    #
    class Crontab
      # Valid ranges for each field
      RANGES = {
        minute: 0..59,
        hour: 0..23,
        day_of_week: 0..6,      # 0 = Sunday (or 7)
        day_of_month: 1..31,
        month_of_year: 1..12
      }.freeze

      # Day name mappings
      DAY_NAMES = {
        "sun" => 0, "sunday" => 0,
        "mon" => 1, "monday" => 1,
        "tue" => 2, "tuesday" => 2,
        "wed" => 3, "wednesday" => 3,
        "thu" => 4, "thursday" => 4,
        "fri" => 5, "friday" => 5,
        "sat" => 6, "saturday" => 6
      }.freeze

      # Month name mappings
      MONTH_NAMES = {
        "jan" => 1, "january" => 1,
        "feb" => 2, "february" => 2,
        "mar" => 3, "march" => 3,
        "apr" => 4, "april" => 4,
        "may" => 5,
        "jun" => 6, "june" => 6,
        "jul" => 7, "july" => 7,
        "aug" => 8, "august" => 8,
        "sep" => 9, "september" => 9,
        "oct" => 10, "october" => 10,
        "nov" => 11, "november" => 11,
        "dec" => 12, "december" => 12
      }.freeze

      attr_reader :minute, :hour, :day_of_week, :day_of_month, :month_of_year

      # Create a new Crontab schedule.
      #
      # @param minute [String, Integer, Array] minute(s) to run (0-59)
      # @param hour [String, Integer, Array] hour(s) to run (0-23)
      # @param day_of_week [String, Integer, Array] day(s) of week (0-6, 0=Sunday)
      # @param day_of_month [String, Integer, Array] day(s) of month (1-31)
      # @param month_of_year [String, Integer, Array] month(s) of year (1-12)
      def initialize(minute: "*", hour: "*", day_of_week: "*",
                     day_of_month: "*", month_of_year: "*")
        @minute = parse_field(minute, :minute)
        @hour = parse_field(hour, :hour)
        @day_of_week = parse_field(day_of_week, :day_of_week)
        @day_of_month = parse_field(day_of_month, :day_of_month)
        @month_of_year = parse_field(month_of_year, :month_of_year)
      end

      # Check if the schedule is due at the given time.
      #
      # @param time [Time] the time to check (default: now)
      # @return [Boolean] true if the schedule is due
      def is_due?(time = Time.now)
        matches_minute?(time) &&
          matches_hour?(time) &&
          matches_day_of_week?(time) &&
          matches_day_of_month?(time) &&
          matches_month_of_year?(time)
      end

      # Calculate the remaining time until the next run.
      #
      # @param last_run_at [Time] when the task last ran
      # @return [Hash] with :is_due and :next_run_in keys
      def remaining_estimate(last_run_at = nil)
        now = Time.now

        if is_due?(now)
          # Check if we already ran this minute
          if last_run_at && same_minute?(last_run_at, now)
            next_time = find_next_run(now + 60)
            { is_due: false, next_run_in: next_time - now }
          else
            { is_due: true, next_run_in: 0 }
          end
        else
          next_time = find_next_run(now)
          { is_due: false, next_run_in: [next_time - now, 0].max }
        end
      end

      # Find the next time this schedule will be due.
      #
      # @param from [Time] starting time
      # @param max_iterations [Integer] maximum iterations to prevent infinite loops
      # @return [Time] next due time
      def find_next_run(from = Time.now, max_iterations: 366 * 24 * 60)
        # Start from the next minute
        candidate = Time.new(from.year, from.month, from.day, from.hour, from.min, 0) + 60

        max_iterations.times do
          return candidate if is_due?(candidate)

          candidate += 60
        end

        # If we can't find a match, return far future
        from + (365 * 24 * 60 * 60)
      end

      # Returns human-readable description.
      #
      # @return [String]
      def to_s
        parts = []
        parts << "minute=#{format_field(@minute, :minute)}"
        parts << "hour=#{format_field(@hour, :hour)}"
        parts << "day_of_week=#{format_field(@day_of_week, :day_of_week)}"
        parts << "day_of_month=#{format_field(@day_of_month, :day_of_month)}"
        parts << "month_of_year=#{format_field(@month_of_year, :month_of_year)}"
        "<Crontab: #{parts.join(', ')}>"
      end

      # Convert to hash representation.
      #
      # @return [Hash]
      def to_h
        {
          type: "crontab",
          minute: format_field(@minute, :minute),
          hour: format_field(@hour, :hour),
          day_of_week: format_field(@day_of_week, :day_of_week),
          day_of_month: format_field(@day_of_month, :day_of_month),
          month_of_year: format_field(@month_of_year, :month_of_year)
        }
      end

      # Create from hash representation.
      #
      # @param hash [Hash] the hash to parse
      # @return [Crontab]
      def self.from_h(hash)
        hash = hash.transform_keys(&:to_sym)
        new(
          minute: hash[:minute] || "*",
          hour: hash[:hour] || "*",
          day_of_week: hash[:day_of_week] || "*",
          day_of_month: hash[:day_of_month] || "*",
          month_of_year: hash[:month_of_year] || "*"
        )
      end

      def ==(other)
        return false unless other.is_a?(Crontab)

        @minute == other.minute &&
          @hour == other.hour &&
          @day_of_week == other.day_of_week &&
          @day_of_month == other.day_of_month &&
          @month_of_year == other.month_of_year
      end

      private

      # Parse a cron field value into a set of valid values.
      #
      # @param value [String, Integer, Array] the field value
      # @param field [Symbol] the field name (for range validation)
      # @return [Set] set of valid values
      def parse_field(value, field)
        range = RANGES[field]

        case value
        when "*", nil
          Set.new(range.to_a)
        when Integer
          validate_in_range!(value, field)
          Set.new([normalize_value(value, field)])
        when Array
          values = value.flat_map { |v| parse_field(v, field).to_a }
          Set.new(values)
        when String
          parse_string_field(value, field)
        when Range
          validate_in_range!(value.min, field)
          validate_in_range!(value.max, field)
          Set.new(value.to_a.map { |v| normalize_value(v, field) })
        when Set
          value
        else
          raise ArgumentError, "Invalid value for #{field}: #{value.inspect}"
        end
      end

      # Parse a string cron field.
      #
      # @param value [String] the field value
      # @param field [Symbol] the field name
      # @return [Set] set of valid values
      def parse_string_field(value, field)
        range = RANGES[field]

        # Handle wildcards
        return Set.new(range.to_a) if value == "*"

        # Handle comma-separated values
        if value.include?(",")
          values = value.split(",").flat_map { |v| parse_string_field(v.strip, field).to_a }
          return Set.new(values)
        end

        # Handle step values (*/5, 0-30/5)
        if value.include?("/")
          base, step = value.split("/")
          step = step.to_i

          if base == "*"
            values = range.step(step).to_a
          else
            # Range with step (e.g., "0-30/5")
            start_val, end_val = parse_range(base, field)
            values = (start_val..end_val).step(step).to_a
          end
          return Set.new(values.map { |v| normalize_value(v, field) })
        end

        # Handle ranges (1-5)
        if value.include?("-")
          start_val, end_val = parse_range(value, field)
          return Set.new((start_val..end_val).map { |v| normalize_value(v, field) })
        end

        # Handle named values (mon, jan, etc.)
        if field == :day_of_week && DAY_NAMES.key?(value.downcase)
          return Set.new([DAY_NAMES[value.downcase]])
        end

        if field == :month_of_year && MONTH_NAMES.key?(value.downcase)
          return Set.new([MONTH_NAMES[value.downcase]])
        end

        # Single numeric value
        num = value.to_i
        validate_in_range!(num, field)
        Set.new([normalize_value(num, field)])
      end

      # Parse a range string (e.g., "1-5").
      #
      # @param value [String] the range string
      # @param field [Symbol] the field name
      # @return [Array<Integer>] [start, end]
      def parse_range(value, field)
        parts = value.split("-")
        start_val = parse_single_value(parts[0], field)
        end_val = parse_single_value(parts[1], field)
        validate_in_range!(start_val, field)
        validate_in_range!(end_val, field)
        [start_val, end_val]
      end

      # Parse a single value (number or name).
      #
      # @param value [String] the value
      # @param field [Symbol] the field name
      # @return [Integer]
      def parse_single_value(value, field)
        value = value.strip

        if field == :day_of_week && DAY_NAMES.key?(value.downcase)
          return DAY_NAMES[value.downcase]
        end

        if field == :month_of_year && MONTH_NAMES.key?(value.downcase)
          return MONTH_NAMES[value.downcase]
        end

        value.to_i
      end

      # Normalize a value (e.g., day_of_week 7 -> 0).
      #
      # @param value [Integer] the value
      # @param field [Symbol] the field name
      # @return [Integer]
      def normalize_value(value, field)
        # Sunday can be 0 or 7
        return 0 if field == :day_of_week && value == 7

        value
      end

      # Validate that a value is within the valid range.
      #
      # @param value [Integer] the value
      # @param field [Symbol] the field name
      def validate_in_range!(value, field)
        range = RANGES[field]
        # Allow 7 for day_of_week (Sunday)
        return if field == :day_of_week && value == 7
        return if range.cover?(value)

        raise ArgumentError, "Value #{value} out of range for #{field} (#{range})"
      end

      # Format a field set back to string representation.
      #
      # @param set [Set] the field values
      # @param field [Symbol] the field name
      # @return [String]
      def format_field(set, field)
        range = RANGES[field]
        return "*" if set == Set.new(range.to_a)

        sorted = set.to_a.sort
        return sorted.first.to_s if sorted.size == 1

        # Try to detect ranges
        ranges = []
        current_range = [sorted.first]

        sorted[1..].each do |val|
          if val == current_range.last + 1
            current_range << val
          else
            ranges << format_range(current_range)
            current_range = [val]
          end
        end
        ranges << format_range(current_range)

        ranges.join(",")
      end

      # Format a range of consecutive values.
      #
      # @param values [Array] consecutive values
      # @return [String]
      def format_range(values)
        if values.size == 1
          values.first.to_s
        elsif values.size == 2
          values.join(",")
        else
          "#{values.first}-#{values.last}"
        end
      end

      def matches_minute?(time)
        @minute.include?(time.min)
      end

      def matches_hour?(time)
        @hour.include?(time.hour)
      end

      def matches_day_of_week?(time)
        @day_of_week.include?(time.wday)
      end

      def matches_day_of_month?(time)
        @day_of_month.include?(time.day)
      end

      def matches_month_of_year?(time)
        @month_of_year.include?(time.month)
      end

      def same_minute?(time1, time2)
        time1.year == time2.year &&
          time1.month == time2.month &&
          time1.day == time2.day &&
          time1.hour == time2.hour &&
          time1.min == time2.min
      end
    end
  end
end
