# frozen_string_literal: true

module Rhubarb
  module Canvas
    # A chain of tasks to be executed sequentially.
    # Each task receives the result of the previous task as its first argument.
    #
    # @example
    #   chain = Chain.new([
    #     add.s(2, 2),
    #     multiply.s(10)
    #   ])
    #   chain.apply_async  # => 40 (2+2=4, 4*10=40)
    #
    class Chain
      attr_reader :tasks

      def initialize(tasks)
        @tasks = tasks.map do |t|
          t.is_a?(Signature) ? t : Signature.from_h(t)
        end
      end

      # Apply the chain asynchronously.
      #
      # @return [Result::AsyncResult]
      def apply_async(**options)
        # TODO: Implement actual chain execution
        # For now, just apply the first task
        raise NotImplementedError, "Chain execution not yet implemented"
      end

      # Shortcut to apply_async.
      def delay
        apply_async
      end

      # Append a task to the chain.
      #
      # @param other [Signature, Chain] the task to append
      # @return [Chain]
      def |(other)
        case other
        when Chain
          Chain.new(@tasks + other.tasks)
        when Signature
          Chain.new(@tasks + [other])
        else
          raise ArgumentError, "Cannot chain with #{other.class}"
        end
      end

      # Get the number of tasks in the chain.
      #
      # @return [Integer]
      def size
        @tasks.size
      end

      alias length size

      def to_s
        "#<Rhubarb::Canvas::Chain tasks=#{@tasks.size}>"
      end

      alias inspect to_s
    end
  end
end
