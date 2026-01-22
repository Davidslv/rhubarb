# frozen_string_literal: true

module Rhubarb
  module Utils
    # A set with a maximum size and optional expiration.
    # When the set is full, the oldest entries are removed.
    # Similar to Python Celery's LimitedSet.
    #
    # @example
    #   set = LimitedSet.new(maxlen: 100, expires: 3600)
    #   set.add("task_id_1")
    #   set.include?("task_id_1")  # => true
    #
    class LimitedSet
      include Enumerable

      DEFAULT_MAXLEN = 10_000
      DEFAULT_EXPIRES = nil # No expiration by default

      def initialize(maxlen: DEFAULT_MAXLEN, expires: DEFAULT_EXPIRES)
        @maxlen = maxlen
        @expires = expires
        @data = {}
        @mutex = Mutex.new
      end

      def add(item)
        @mutex.synchronize do
          now = Time.now.to_f
          @data[item] = now
          purge_expired(now) if @expires
          purge_oldest if @data.size > @maxlen
        end
        self
      end

      alias << add

      def delete(item)
        @mutex.synchronize do
          @data.delete(item)
        end
      end

      def include?(item)
        @mutex.synchronize do
          return false unless @data.key?(item)

          if @expires
            now = Time.now.to_f
            if now - @data[item] > @expires
              @data.delete(item)
              return false
            end
          end
          true
        end
      end

      alias member? include?

      def size
        @mutex.synchronize do
          purge_expired(Time.now.to_f) if @expires
          @data.size
        end
      end

      alias length size

      def empty?
        size.zero?
      end

      def clear
        @mutex.synchronize do
          @data.clear
        end
      end

      def each(&block)
        to_a.each(&block)
      end

      def to_a
        @mutex.synchronize do
          purge_expired(Time.now.to_f) if @expires
          @data.keys
        end
      end

      def to_set
        Set.new(to_a)
      end

      private

      def purge_expired(now)
        @data.delete_if { |_, timestamp| now - timestamp > @expires }
      end

      def purge_oldest
        # Remove oldest entries until we're under maxlen
        while @data.size > @maxlen
          oldest_key = @data.min_by { |_, v| v }&.first
          @data.delete(oldest_key) if oldest_key
        end
      end
    end

    # A simple LRU (Least Recently Used) cache.
    # Similar to Python's functools.lru_cache.
    #
    # @example
    #   cache = LRUCache.new(maxsize: 100)
    #   cache[:key] = "value"
    #   cache[:key]  # => "value"
    #
    class LRUCache
      include Enumerable

      DEFAULT_MAXSIZE = 1000

      def initialize(maxsize: DEFAULT_MAXSIZE)
        @maxsize = maxsize
        @data = {}
        @mutex = Mutex.new
      end

      def [](key)
        @mutex.synchronize do
          return nil unless @data.key?(key)

          # Move to end (most recently used)
          value = @data.delete(key)
          @data[key] = value
          value
        end
      end

      def []=(key, value)
        @mutex.synchronize do
          @data.delete(key) if @data.key?(key)
          @data[key] = value
          evict_oldest if @data.size > @maxsize
        end
        value
      end

      def fetch(key, default = nil)
        @mutex.synchronize do
          if @data.key?(key)
            value = @data.delete(key)
            @data[key] = value
            value
          elsif block_given?
            yield
          else
            default
          end
        end
      end

      def delete(key)
        @mutex.synchronize do
          @data.delete(key)
        end
      end

      def key?(key)
        @mutex.synchronize do
          @data.key?(key)
        end
      end

      alias has_key? key?
      alias include? key?

      def size
        @mutex.synchronize { @data.size }
      end

      alias length size

      def empty?
        @mutex.synchronize { @data.empty? }
      end

      def clear
        @mutex.synchronize { @data.clear }
      end

      def keys
        @mutex.synchronize { @data.keys }
      end

      def values
        @mutex.synchronize { @data.values }
      end

      def each(&block)
        to_a.each(&block)
      end

      def to_a
        @mutex.synchronize { @data.to_a }
      end

      def to_h
        @mutex.synchronize { @data.dup }
      end

      private

      def evict_oldest
        while @data.size > @maxsize
          @data.shift
        end
      end
    end

    # A simple counter that tracks counts by key.
    # Similar to Python's collections.Counter.
    class Counter
      include Enumerable

      def initialize
        @data = Hash.new(0)
        @mutex = Mutex.new
      end

      def increment(key, amount = 1)
        @mutex.synchronize do
          @data[key] += amount
        end
      end

      alias incr increment

      def decrement(key, amount = 1)
        @mutex.synchronize do
          @data[key] -= amount
        end
      end

      alias decr decrement

      def [](key)
        @mutex.synchronize { @data[key] }
      end

      def []=(key, value)
        @mutex.synchronize { @data[key] = value }
      end

      def delete(key)
        @mutex.synchronize { @data.delete(key) }
      end

      def total
        @mutex.synchronize { @data.values.sum }
      end

      def size
        @mutex.synchronize { @data.size }
      end

      def clear
        @mutex.synchronize { @data.clear }
      end

      def each(&block)
        to_h.each(&block)
      end

      def to_h
        @mutex.synchronize { @data.dup }
      end

      def most_common(n = nil)
        sorted = to_h.sort_by { |_, v| -v }
        n ? sorted.first(n) : sorted
      end
    end
  end
end
