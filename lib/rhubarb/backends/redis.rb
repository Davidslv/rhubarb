# frozen_string_literal: true

require "redis"
require "connection_pool"

module Rhubarb
  module Backends
    # Redis result backend.
    # Stores task results in Redis with optional TTL.
    class Redis < Base
      self.supports_native_join = true
      self.supports_autoexpire = true
      self.persistent = true

      DEFAULT_URL = "redis://localhost:6379/0"

      def initialize(app, url: nil)
        super
        @url = parse_url(@url || app.config[:result_backend] || DEFAULT_URL)
        @connection_pool = nil
        @mutex = Mutex.new
      end

      # Get a Redis connection from the pool.
      #
      # @yield [Redis] connection
      def with_connection(&block)
        connection_pool.with(&block)
      end

      # Get the connection pool.
      #
      # @return [ConnectionPool]
      def connection_pool
        @mutex.synchronize do
          @connection_pool ||= create_connection_pool
        end
      end

      # Get multiple task results at once.
      #
      # @param task_ids [Array<String>] task IDs
      # @return [Hash{String => Hash}] task_id => meta
      def get_many(task_ids)
        return {} if task_ids.empty?

        keys = task_ids.map { |id| get_key_for_task(id) }

        with_connection do |redis|
          values = redis.mget(*keys)

          task_ids.zip(values).each_with_object({}) do |(task_id, value), result|
            result[task_id] = decode_result(value) if value
          end
        end
      end

      # Increment chord counter atomically.
      #
      # @param group_id [String] the group ID
      # @return [Integer] the new count
      def incr(group_id)
        key = get_key_for_chord(group_id)

        with_connection do |redis|
          redis.incr(key)
        end
      end

      # Set expiration on a key.
      #
      # @param key [String] the key
      # @param seconds [Integer] TTL in seconds
      def expire(key, seconds)
        with_connection do |redis|
          redis.expire(key, seconds)
        end
      end

      # Close connections.
      def close
        @mutex.synchronize do
          @connection_pool&.shutdown(&:close)
          @connection_pool = nil
        end
      end

      protected

      def _get(key)
        with_connection { |redis| redis.get(key) }
      end

      def _set(key, value)
        expires = result_expires

        with_connection do |redis|
          if expires && expires > 0
            redis.setex(key, expires.to_i, value)
          else
            redis.set(key, value)
          end
        end
      end

      def _delete(key)
        with_connection { |redis| redis.del(key) }
      end

      private

      def parse_url(url)
        # Handle redis:// URLs and simple URLs
        return url if url.is_a?(Hash)

        url = "redis://#{url}" unless url.include?("://")
        url
      end

      def create_connection_pool
        pool_size = @app.config[:result_backend_transport_options]&.dig(:pool_size) || 10
        timeout = @app.config[:result_backend_transport_options]&.dig(:timeout) || 5

        ConnectionPool.new(size: pool_size, timeout: timeout) do
          ::Redis.new(url: @url)
        end
      end
    end
  end
end
