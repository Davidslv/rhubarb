# frozen_string_literal: true

require "securerandom"

module Rhubarb
  module Canvas
    # A group of tasks to be executed in parallel.
    # All tasks in the group are executed simultaneously and their results
    # are collected into an array.
    #
    # @example Basic group
    #   group = Group.new([
    #     add.s(2, 2),
    #     add.s(4, 4)
    #   ])
    #   result = group.apply_async
    #   result.get  # => [4, 8]
    #
    # @example Creating a chord
    #   group = Group.new([add.s(1, 1), add.s(2, 2)])
    #   chord = group | sum.s()  # sum receives [2, 4] => 6
    #
    class Group
      attr_reader :tasks, :app, :id

      def initialize(tasks, app: nil, id: nil)
        @app = app || Rhubarb.app
        @id = id || SecureRandom.uuid
        @tasks = normalize_tasks(tasks)
      end

      # Apply the group asynchronously.
      # All tasks are dispatched in parallel.
      #
      # @param args [Array] args to pass to all tasks
      # @param kwargs [Hash] kwargs to pass to all tasks
      # @return [Result::GroupResult]
      def apply_async(args: [], kwargs: {}, **options)
        return Result::GroupResult.new(@id, [], app: @app) if @tasks.empty?

        # Clone tasks and dispatch them
        results = @tasks.map do |task|
          task_clone = task.clone
          task_clone.id = SecureRandom.uuid
          task_clone.apply_async(args: args, kwargs: kwargs, **options)
        end

        group_result = Result::GroupResult.new(@id, results, app: @app)

        # Save group to backend for later restoration
        group_result.save

        group_result
      end

      # Shortcut to apply_async.
      #
      # @return [Result::GroupResult]
      def delay(*args, **kwargs)
        apply_async(args: args, kwargs: kwargs)
      end

      # Execute the group synchronously.
      #
      # @param args [Array] args to pass to all tasks
      # @param kwargs [Hash] kwargs to pass to all tasks
      # @return [Array] all results
      def apply(args: [], kwargs: {}, **options)
        @tasks.map do |task|
          task.apply(args: args, kwargs: kwargs, **options)
        end
      end

      # Create a chord with a callback.
      # The callback receives all group results as its argument.
      #
      # @param callback [Signature] the callback task
      # @return [Chord]
      def |(callback)
        case callback
        when Signature
          Chord.new(self, callback)
        when Chain
          # Group followed by chain - callback is first task in chain
          Chord.new(self, callback.first).tap do |chord|
            # Link remaining chain tasks
            callback.tasks[1..].each { |t| chord.body.link(t) }
          end
        else
          raise ArgumentError, "Cannot pipe Group into #{callback.class}"
        end
      end

      # Skew task execution times.
      # Distributes task start times evenly over the given interval.
      #
      # @param step [Float] seconds between each task
      # @param max [Float, nil] maximum delay
      # @return [Group] self for chaining
      def skew(step: 1.0, max: nil)
        @tasks.each_with_index do |task, index|
          delay = step * index
          delay = max if max && delay > max
          task.set(countdown: delay)
        end
        self
      end

      # Get the number of tasks in the group.
      #
      # @return [Integer]
      def size
        @tasks.size
      end

      alias length size

      # Check if the group is empty.
      #
      # @return [Boolean]
      def empty?
        @tasks.empty?
      end

      # Iterate over tasks.
      def each(&block)
        @tasks.each(&block)
      end

      include Enumerable

      # Get a task by index.
      #
      # @param index [Integer] the index
      # @return [Signature]
      def [](index)
        @tasks[index]
      end

      # Flatten the group to an array of signatures.
      #
      # @return [Array<Signature>]
      def flatten
        @tasks.flat_map(&:flatten)
      end

      # Set options on all tasks in the group.
      #
      # @param options [Hash] options to set
      # @return [Group] self for chaining
      def set(**options)
        @tasks.each { |t| t.set(**options) }
        self
      end

      # Add a task to the group.
      #
      # @param task [Signature] the task to add
      # @return [Group] self for chaining
      def add(task)
        @tasks << ensure_signature(task)
        self
      end

      alias << add

      # Concatenate two groups.
      #
      # @param other [Group] the other group
      # @return [Group] new combined group
      def +(other)
        raise ArgumentError, "Expected Group, got #{other.class}" unless other.is_a?(Group)

        Group.new(@tasks + other.tasks, app: @app)
      end

      # Convert to a hash representation.
      #
      # @return [Hash]
      def to_h
        {
          group: @tasks.map(&:to_h),
          id: @id
        }
      end

      # Create a group from a hash.
      #
      # @param hash [Hash] the hash representation
      # @param app [Application, nil] the application
      # @return [Group]
      def self.from_h(hash, app: nil)
        hash = hash.transform_keys(&:to_sym) if hash.keys.first.is_a?(String)

        tasks = (hash[:group] || []).map { |t| Signature.from_h(t, app: app) }
        new(tasks, app: app, id: hash[:id])
      end

      def to_s
        "#<Rhubarb::Canvas::Group tasks=#{@tasks.size}>"
      end

      alias inspect to_s

      private

      def normalize_tasks(tasks)
        tasks.map { |t| ensure_signature(t) }
      end

      def ensure_signature(value)
        case value
        when Signature
          value
        when Hash
          Signature.from_h(value, app: @app)
        else
          raise ArgumentError, "Expected Signature or Hash, got #{value.class}"
        end
      end
    end
  end
end
