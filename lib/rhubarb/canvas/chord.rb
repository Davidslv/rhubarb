# frozen_string_literal: true

require "securerandom"

module Rhubarb
  module Canvas
    # A chord: a group of tasks with a callback.
    # The callback is executed after all tasks in the group complete,
    # receiving all results as its first argument.
    #
    # @example Basic chord
    #   chord = Chord.new(
    #     Group.new([add.s(2, 2), add.s(4, 4)]),
    #     sum.s
    #   )
    #   result = chord.apply_async
    #   result.get  # => 12 (sum of [4, 8])
    #
    # @example Using pipe operator
    #   chord = group([add.s(1, 1), add.s(2, 2)]) | sum.s()
    #
    # @example Chord with chain callback
    #   chord = group([add.s(1, 1), add.s(2, 2)]) | (sum.s() | multiply.s(10))
    #
    class Chord
      attr_reader :header, :body, :app, :id

      def initialize(header, body, app: nil, id: nil)
        @app = app || Rhubarb.app
        @id = id || SecureRandom.uuid
        @header = normalize_header(header)
        @body = normalize_body(body)

        # Set chord size on the body signature
        @body.set_chord_size(@header.size)
      end

      # Apply the chord asynchronously.
      # Dispatches all header tasks, then sets up the callback.
      #
      # @return [Result::AsyncResult] result for the callback
      def apply_async(**options)
        return @body.apply_async(**options) if @header.empty?

        # Clone the body to avoid modifying the original
        callback = @body.clone

        # Prepare chord unlock info for each header task
        chord_info = {
          chord_id: @id,
          chord_size: @header.size,
          callback: callback.to_h,
        }

        # Dispatch all header tasks with chord info
        results = @header.tasks.map do |task|
          task_clone = task.clone
          task_clone.id = SecureRandom.uuid
          task_clone.set(chord: chord_info)
          task_clone.apply_async(**options)
        end

        # Create group result for tracking
        group_result = Result::GroupResult.new(@header.id, results, app: @app)
        group_result.save

        # Return async result for the callback
        Result::AsyncResult.new(callback.id, app: @app, parent: group_result)
      end

      # Shortcut to apply_async.
      #
      # @return [Result::AsyncResult]
      def delay
        apply_async
      end

      # Execute the chord synchronously.
      #
      # @return [Object] the result of the callback
      def apply(**options)
        # Execute all header tasks
        header_results = @header.apply(**options)

        # Execute the callback with all results
        @body.apply(args: [header_results], **options)
      end

      # Chain another task after the chord callback.
      #
      # @param other [Signature, Chain] the next task
      # @return [Chord] new chord with extended callback
      def |(other)
        case other
        when Signature
          new_body = @body.clone
          new_body.link(other)
          Chord.new(@header, new_body, app: @app)
        when Chain
          new_body = @body.clone
          other.tasks.each { |t| new_body.link(t) }
          Chord.new(@header, new_body, app: @app)
        else
          raise ArgumentError, "Cannot pipe Chord into #{other.class}"
        end
      end

      # Set options on the callback.
      #
      # @param options [Hash] options to set
      # @return [Chord] self for chaining
      def set(**options)
        @body.set(**options)
        self
      end

      # Set options on all header tasks.
      #
      # @param options [Hash] options to set
      # @return [Chord] self for chaining
      def set_header(**options)
        @header.set(**options)
        self
      end

      # Get the total number of tasks (header + callback).
      #
      # @return [Integer]
      def size
        @header.size + 1
      end

      # Get the number of tasks in the header.
      #
      # @return [Integer]
      def header_size
        @header.size
      end

      # Add a task to the header.
      #
      # @param task [Signature] the task to add
      # @return [Chord] self for chaining
      def add_to_header(task)
        @header.add(task)
        @body.set_chord_size(@header.size)
        self
      end

      # Flatten to array of signatures.
      #
      # @return [Array<Signature>]
      def flatten
        @header.flatten + @body.flatten
      end

      # Convert to a hash representation.
      #
      # @return [Hash]
      def to_h
        {
          chord: {
            header: @header.to_h,
            body: @body.to_h,
          },
          id: @id,
        }
      end

      # Create a chord from a hash.
      #
      # @param hash [Hash] the hash representation
      # @param app [Application, nil] the application
      # @return [Chord]
      def self.from_h(hash, app: nil)
        hash = hash.transform_keys(&:to_sym) if hash.keys.first.is_a?(String)

        chord_data = hash[:chord] || hash
        chord_data = chord_data.transform_keys(&:to_sym) if chord_data.keys.first.is_a?(String)

        header = Group.from_h(chord_data[:header], app: app)
        body = Signature.from_h(chord_data[:body], app: app)

        new(header, body, app: app, id: hash[:id])
      end

      def to_s
        "#<Rhubarb::Canvas::Chord header=#{@header.size} tasks callback=#{@body.task_name}>"
      end

      alias inspect to_s

      private

      def normalize_header(header)
        case header
        when Group
          header
        when Array
          Group.new(header, app: @app)
        else
          raise ArgumentError, "Header must be a Group or Array, got #{header.class}"
        end
      end

      def normalize_body(body)
        case body
        when Signature
          body
        when Hash
          Signature.from_h(body, app: @app)
        else
          raise ArgumentError, "Body must be a Signature or Hash, got #{body.class}"
        end
      end
    end
  end
end
