# frozen_string_literal: true

module Rhubarb
  module Utils
    # Lazy evaluation proxy that defers evaluation until first access.
    # Similar to Python Celery's PromiseProxy.
    #
    # @example
    #   expensive_object = Proxy.new { compute_expensive_object }
    #   # Object is not computed yet
    #   expensive_object.some_method  # Now it's computed
    #
    class Proxy < BasicObject
      def initialize(&block)
        @thunk = block
        @evaluated = false
        @value = nil
        @mutex = ::Mutex.new
      end

      def __evaluate__
        return @value if @evaluated

        @mutex.synchronize do
          return @value if @evaluated

          @value = @thunk.call
          @evaluated = true
          @thunk = nil # Allow GC
          @value
        end
      end

      def __evaluated__?
        @evaluated
      end

      def __target__
        __evaluate__
      end

      def method_missing(method, *args, **kwargs, &block)
        __evaluate__.__send__(method, *args, **kwargs, &block)
      end

      def respond_to_missing?(method, include_private = false)
        __evaluate__.respond_to?(method, include_private)
      end

      def class
        __evaluate__.class
      end

      def is_a?(klass)
        __evaluate__.is_a?(klass)
      end

      def kind_of?(klass)
        __evaluate__.kind_of?(klass)
      end

      def instance_of?(klass)
        __evaluate__.instance_of?(klass)
      end

      def ==(other)
        __evaluate__ == other
      end

      def !=(other)
        __evaluate__ != other
      end

      def !
        !__evaluate__
      end

      def nil?
        __evaluate__.nil?
      end

      def to_s
        __evaluate__.to_s
      end

      def inspect
        if @evaluated
          "#<Rhubarb::Utils::Proxy(evaluated): #{@value.inspect}>"
        else
          "#<Rhubarb::Utils::Proxy(pending)>"
        end
      end

      def hash
        __evaluate__.hash
      end

      def eql?(other)
        __evaluate__.eql?(other)
      end
    end

    # A proxy that caches the result of a callable.
    # Unlike Proxy, this is not a BasicObject subclass and is easier to debug.
    class CachedProxy
      def initialize(&block)
        @thunk = block
        @evaluated = false
        @value = nil
        @mutex = Mutex.new
      end

      def value
        return @value if @evaluated

        @mutex.synchronize do
          return @value if @evaluated

          @value = @thunk.call
          @evaluated = true
          @value
        end
      end

      def evaluated?
        @evaluated
      end

      def reset!
        @mutex.synchronize do
          @evaluated = false
          @value = nil
        end
      end
    end
  end
end
