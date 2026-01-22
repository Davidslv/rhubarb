# frozen_string_literal: true

module Rhubarb
  module Utils
    # Token bucket rate limiter for controlling task execution rates.
    # Supports rates like "10/s", "100/m", "1000/h" (per second/minute/hour).
    #
    # @example Basic usage
    #   limiter = RateLimiter.new("10/s")  # 10 tasks per second
    #   if limiter.acquire
    #     # Execute task
    #   else
    #     # Rate limited, retry later
    #   end
    #
    # @example With blocking
    #   limiter = RateLimiter.new("5/m")
    #   limiter.acquire!  # Blocks until token available
    #
    # @example Task rate limiting
    #   task :process_data, rate_limit: "100/m" do |data|
    #     # This task can only run 100 times per minute
    #   end
    #
    class RateLimiter
      # Time unit multipliers in seconds
      UNITS = {
        "s" => 1.0,
        "sec" => 1.0,
        "second" => 1.0,
        "m" => 60.0,
        "min" => 60.0,
        "minute" => 60.0,
        "h" => 3600.0,
        "hour" => 3600.0,
        "d" => 86_400.0,
        "day" => 86_400.0
      }.freeze

      attr_reader :rate, :capacity, :fill_rate

      # Create a new rate limiter.
      #
      # @param rate [String, Numeric, nil] rate specification
      #   - String: "10/s", "100/m", "1000/h" (count per time unit)
      #   - Numeric: tasks per second
      #   - nil: no rate limiting
      # @param capacity [Numeric, nil] bucket capacity (defaults to rate)
      def initialize(rate, capacity: nil)
        @rate_spec = rate
        @enabled = !rate.nil?

        if @enabled
          @fill_rate, @capacity = parse_rate(rate, capacity)
          @tokens = @capacity.to_f
          @last_update = Time.now
          @mutex = Mutex.new
        end
      end

      # Check if rate limiting is enabled.
      #
      # @return [Boolean]
      def enabled?
        @enabled
      end

      # Try to acquire a token (non-blocking).
      #
      # @param tokens [Numeric] number of tokens to acquire
      # @return [Boolean] true if acquired, false if rate limited
      def acquire(tokens = 1)
        return true unless @enabled

        @mutex.synchronize do
          refill_tokens
          if @tokens >= tokens
            @tokens -= tokens
            true
          else
            false
          end
        end
      end

      # Acquire a token, blocking if necessary.
      #
      # @param tokens [Numeric] number of tokens to acquire
      # @param timeout [Numeric, nil] maximum seconds to wait (nil = forever)
      # @return [Boolean] true if acquired, false if timed out
      def acquire!(tokens = 1, timeout: nil)
        return true unless @enabled

        deadline = timeout ? Time.now + timeout : nil

        loop do
          return true if acquire(tokens)

          wait_time = time_until_available(tokens)

          if deadline
            remaining = deadline - Time.now
            return false if remaining <= 0

            wait_time = [wait_time, remaining].min
          end

          sleep(wait_time)
        end
      end

      # Get the time until tokens will be available.
      #
      # @param tokens [Numeric] number of tokens needed
      # @return [Numeric] seconds until available
      def time_until_available(tokens = 1)
        return 0 unless @enabled

        @mutex.synchronize do
          refill_tokens
          needed = tokens - @tokens
          return 0 if needed <= 0

          needed / @fill_rate
        end
      end

      # Get current number of available tokens.
      #
      # @return [Numeric]
      def available_tokens
        return Float::INFINITY unless @enabled

        @mutex.synchronize do
          refill_tokens
          @tokens
        end
      end

      # Reset the bucket to full capacity.
      #
      # @return [self]
      def reset!
        return self unless @enabled

        @mutex.synchronize do
          @tokens = @capacity.to_f
          @last_update = Time.now
        end
        self
      end

      # Check if tokens are currently available.
      #
      # @param tokens [Numeric] number of tokens needed
      # @return [Boolean]
      def available?(tokens = 1)
        return true unless @enabled

        available_tokens >= tokens
      end

      # Get rate limit info.
      #
      # @return [Hash]
      def info
        return { enabled: false } unless @enabled

        @mutex.synchronize do
          refill_tokens
          {
            enabled: true,
            rate_spec: @rate_spec,
            fill_rate: @fill_rate,
            capacity: @capacity,
            available: @tokens,
            utilization: 1.0 - (@tokens / @capacity)
          }
        end
      end

      def to_s
        if @enabled
          "<RateLimiter: #{@rate_spec} (#{available_tokens.round(2)}/#{@capacity} available)>"
        else
          "<RateLimiter: disabled>"
        end
      end

      # Parse a rate specification string.
      #
      # @param rate_spec [String] e.g., "10/s", "100/m"
      # @return [Array<Numeric>] [fill_rate_per_second, capacity]
      def self.parse_rate_spec(rate_spec)
        return [Float::INFINITY, Float::INFINITY] if rate_spec.nil?

        case rate_spec
        when Numeric
          [rate_spec.to_f, rate_spec.to_f]
        when String
          match = rate_spec.match(%r{\A(\d+(?:\.\d+)?)\s*/\s*(\w+)\z})
          raise ArgumentError, "Invalid rate spec: #{rate_spec}" unless match

          count = match[1].to_f
          unit = match[2].downcase

          multiplier = UNITS[unit]
          raise ArgumentError, "Unknown time unit: #{unit}" unless multiplier

          fill_rate = count / multiplier
          [fill_rate, count]
        else
          raise ArgumentError, "Invalid rate: #{rate_spec.inspect}"
        end
      end

      private

      # Parse rate specification.
      #
      # @param rate [String, Numeric] rate spec
      # @param capacity [Numeric, nil] override capacity
      # @return [Array<Numeric>] [fill_rate, capacity]
      def parse_rate(rate, capacity)
        fill_rate, default_capacity = self.class.parse_rate_spec(rate)
        [fill_rate, capacity || default_capacity]
      end

      # Refill tokens based on elapsed time.
      def refill_tokens
        now = Time.now
        elapsed = now - @last_update
        @last_update = now

        @tokens = [@tokens + (elapsed * @fill_rate), @capacity].min
      end
    end

    # Registry for managing rate limiters by task name.
    class RateLimiterRegistry
      def initialize
        @limiters = {}
        @mutex = Mutex.new
      end

      # Get or create a rate limiter for a task.
      #
      # @param task_name [String] the task name
      # @param rate [String, nil] rate specification
      # @return [RateLimiter]
      def for_task(task_name, rate: nil)
        return RateLimiter.new(nil) if rate.nil?

        @mutex.synchronize do
          @limiters[task_name] ||= RateLimiter.new(rate)
        end
      end

      # Check if a task can execute (acquire token).
      #
      # @param task_name [String] the task name
      # @return [Boolean]
      def acquire(task_name)
        limiter = @limiters[task_name]
        return true unless limiter

        limiter.acquire
      end

      # Get info for all rate limiters.
      #
      # @return [Hash]
      def info
        @mutex.synchronize do
          @limiters.transform_values(&:info)
        end
      end

      # Clear all limiters.
      def clear
        @mutex.synchronize do
          @limiters.clear
        end
      end
    end
  end
end
