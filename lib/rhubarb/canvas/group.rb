# frozen_string_literal: true

module Rhubarb
  module Canvas
    # A group of tasks to be executed in parallel.
    #
    # @example
    #   group = Group.new([
    #     add.s(2, 2),
    #     add.s(4, 4)
    #   ])
    #   result = group.apply_async
    #   result.get  # => [4, 8]
    #
    class Group
      attr_reader :tasks

      def initialize(tasks)
        @tasks = tasks.map do |t|
          t.is_a?(Signature) ? t : Signature.from_h(t)
        end
      end

      # Apply the group asynchronously.
      #
      # @return [Result::GroupResult]
      def apply_async(**options)
        # TODO: Implement actual group execution
        raise NotImplementedError, "Group execution not yet implemented"
      end

      # Shortcut to apply_async.
      def delay
        apply_async
      end

      # Create a chord with a callback.
      #
      # @param callback [Signature] the callback task
      # @return [Chord]
      def |(callback)
        Chord.new(self, callback)
      end

      # Get the number of tasks in the group.
      #
      # @return [Integer]
      def size
        @tasks.size
      end

      alias length size

      def to_s
        "#<Rhubarb::Canvas::Group tasks=#{@tasks.size}>"
      end

      alias inspect to_s
    end
  end
end
