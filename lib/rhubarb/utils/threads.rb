# frozen_string_literal: true

module Rhubarb
  module Utils
    # Thread-local storage helper.
    # Provides a simple interface for storing thread-local values.
    module ThreadLocal
      def self.[](key)
        Thread.current[:"rhubarb_#{key}"]
      end

      def self.[]=(key, value)
        Thread.current[:"rhubarb_#{key}"] = value
      end

      def self.delete(key)
        Thread.current[:"rhubarb_#{key}"] = nil
      end

      def self.fetch(key, default = nil)
        Thread.current[:"rhubarb_#{key}"] || default
      end
    end

    # A thread-local stack implementation.
    # Similar to Python Celery's LocalStack.
    #
    # @example
    #   stack = LocalStack.new
    #   stack.push("first")
    #   stack.push("second")
    #   stack.top  # => "second"
    #   stack.pop  # => "second"
    #   stack.top  # => "first"
    #
    class LocalStack
      def initialize
        @key = :"rhubarb_local_stack_#{object_id}"
      end

      def push(obj)
        stack << obj
        obj
      end

      def pop
        stack.pop
      end

      def top
        stack.last
      end

      def empty?
        stack.empty?
      end

      def size
        stack.size
      end

      def clear
        Thread.current[@key] = []
      end

      def to_a
        stack.dup
      end

      private

      def stack
        Thread.current[@key] ||= []
      end
    end

    # A thread-local value container with a default factory.
    # Similar to Python's threading.local() but with a default value.
    #
    # @example
    #   counter = LocalValue.new { 0 }
    #   counter.value  # => 0
    #   counter.value += 1
    #   counter.value  # => 1
    #   # In another thread:
    #   counter.value  # => 0 (separate value)
    #
    class LocalValue
      def initialize(default = nil, &factory)
        @key = :"rhubarb_local_value_#{object_id}"
        @default = default
        @factory = factory
      end

      def value
        if Thread.current.key?(@key)
          Thread.current[@key]
        elsif @factory
          Thread.current[@key] = @factory.call
        else
          @default
        end
      end

      def value=(new_value)
        Thread.current[@key] = new_value
      end

      def reset!
        Thread.current[@key] = nil
      end

      def set?
        Thread.current.key?(@key) && !Thread.current[@key].nil?
      end
    end

    # Simple mutex wrapper for synchronized access
    class Synchronized
      def initialize
        @mutex = Mutex.new
      end

      def synchronize(&block)
        @mutex.synchronize(&block)
      end

      def with_lock(&block)
        @mutex.synchronize(&block)
      end
    end
  end
end
