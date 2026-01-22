# frozen_string_literal: true

module Rhubarb
  module Canvas
    # A chord: a group of tasks with a callback.
    # The callback is executed after all tasks in the group complete.
    #
    # @example
    #   chord = Chord.new(
    #     Group.new([add.s(2, 2), add.s(4, 4)]),
    #     sum.s
    #   )
    #   result = chord.apply_async
    #   result.get  # => 12 (sum of [4, 8])
    #
    class Chord
      attr_reader :header, :body

      def initialize(header, body)
        @header = header.is_a?(Group) ? header : Group.new(header)
        @body = body.is_a?(Signature) ? body : Signature.from_h(body)
      end

      # Apply the chord asynchronously.
      #
      # @return [Result::AsyncResult]
      def apply_async(**options)
        # TODO: Implement actual chord execution
        raise NotImplementedError, "Chord execution not yet implemented"
      end

      # Shortcut to apply_async.
      def delay
        apply_async
      end

      def to_s
        "#<Rhubarb::Canvas::Chord header=#{@header.size} tasks>"
      end

      alias inspect to_s
    end
  end
end
