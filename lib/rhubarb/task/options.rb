# frozen_string_literal: true

module Rhubarb
  module Task
    # Task options configuration.
    # Defines the available options for tasks and their defaults.
    module Options
      # Default task options
      DEFAULTS = {
        # Binding
        bind: false,

        # Retry configuration
        max_retries: 3,
        default_retry_delay: 180, # 3 minutes in seconds
        autoretry_for: [],
        retry_backoff: false,
        retry_backoff_max: 600, # 10 minutes
        retry_jitter: true,

        # Rate limiting
        rate_limit: nil,

        # Time limits
        time_limit: nil,
        soft_time_limit: nil,

        # Result handling
        ignore_result: false,
        store_errors_even_if_ignored: false,

        # Acknowledgment
        acks_late: false,
        acks_on_failure_or_timeout: true,
        reject_on_worker_lost: false,

        # Tracking
        track_started: false,

        # Serialization
        serializer: nil, # Use app default

        # Routing
        queue: nil,
        exchange: nil,
        routing_key: nil,

        # Priority
        priority: nil,

        # Expiration
        expires: nil,

        # Compression
        compression: nil,

        # Type checking
        typing: true,

        # Callbacks
        on_success: nil,
        on_failure: nil,
        on_retry: nil
      }.freeze

      class << self
        # Merge user options with defaults.
        #
        # @param options [Hash] user-provided options
        # @return [Hash] merged options
        def merge(options)
          DEFAULTS.merge(options)
        end

        # Validate task options.
        #
        # @param options [Hash] options to validate
        # @raise [ConfigurationError] if options are invalid
        # @return [Hash] validated options
        def validate!(options)
          options = merge(options)

          # Validate max_retries
          if options[:max_retries] && !options[:max_retries].is_a?(Integer)
            raise ConfigurationError, "max_retries must be an integer"
          end

          # Validate time limits
          if options[:time_limit] && options[:soft_time_limit]
            if options[:soft_time_limit] > options[:time_limit]
              raise ConfigurationError, "soft_time_limit cannot be greater than time_limit"
            end
          end

          # Validate rate_limit format
          if options[:rate_limit]
            validate_rate_limit!(options[:rate_limit])
          end

          # Validate autoretry_for
          if options[:autoretry_for] && !options[:autoretry_for].is_a?(Array)
            raise ConfigurationError, "autoretry_for must be an array of exception classes"
          end

          options
        end

        # Parse a rate limit string.
        #
        # @param rate_limit [String, Integer, nil] the rate limit
        # @return [Hash, nil] parsed rate limit { limit: n, period: seconds }
        #
        # @example
        #   parse_rate_limit("10/m")  # => { limit: 10, period: 60 }
        #   parse_rate_limit("100/h") # => { limit: 100, period: 3600 }
        #   parse_rate_limit(10)      # => { limit: 10, period: 1 }
        #
        def parse_rate_limit(rate_limit)
          return nil if rate_limit.nil?
          return { limit: rate_limit, period: 1 } if rate_limit.is_a?(Integer)

          match = rate_limit.to_s.match(/^(\d+)\/([smhd])$/i)
          raise ConfigurationError, "Invalid rate_limit format: #{rate_limit}" unless match

          limit = match[1].to_i
          period = case match[2].downcase
                   when "s" then 1
                   when "m" then 60
                   when "h" then 3600
                   when "d" then 86_400
                   end

          { limit: limit, period: period }
        end

        private

        def validate_rate_limit!(rate_limit)
          parse_rate_limit(rate_limit)
        rescue ConfigurationError
          raise
        rescue StandardError
          raise ConfigurationError, "Invalid rate_limit: #{rate_limit}"
        end
      end
    end
  end
end
