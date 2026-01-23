# frozen_string_literal: true

require "securerandom"

module Rhubarb
  module Canvas
    # A chain of tasks to be executed sequentially.
    # Each task receives the result of the previous task as its first argument
    # (unless the signature is immutable).
    #
    # @example Basic chain
    #   chain = Chain.new([
    #     add.s(2, 2),
    #     multiply.s(10)
    #   ])
    #   chain.apply_async  # => 40 (2+2=4, 4*10=40)
    #
    # @example Using pipe operator
    #   chain = add.s(2, 2) | multiply.s(10) | subtract.s(5)
    #
    # @example Chain with immutable signature
    #   chain = add.s(2, 2) | log_result.si()  # log_result doesn't receive previous result
    #
    class Chain
      attr_reader :tasks, :app, :id

      def initialize(tasks, app: nil, id: nil)
        @app = app || Rhubarb.app
        @id = id || SecureRandom.uuid
        @tasks = normalize_tasks(tasks)
      end

      # Apply the chain asynchronously.
      # Sets up callbacks so each task triggers the next.
      #
      # @param args [Array] args to pass to the first task
      # @param kwargs [Hash] kwargs to pass to the first task
      # @return [Result::AsyncResult] result for the last task
      def apply_async(args: [], kwargs: {}, **options)
        return nil if @tasks.empty?

        # Clone tasks to avoid modifying originals
        chain_tasks = @tasks.map(&:clone)

        # Link each task to the next one
        chain_tasks.each_cons(2) do |current, next_task|
          current.link(next_task)
        end

        # Apply the first task, which will trigger the chain
        first_task = chain_tasks.first
        first_result = first_task.apply_async(args: args, kwargs: kwargs, **options)

        # Return result for the last task
        last_task = chain_tasks.last
        Result::AsyncResult.new(last_task.id, app: @app, parent: first_result)
      end

      # Shortcut to apply_async.
      #
      # @return [Result::AsyncResult]
      def delay(*args, **kwargs)
        apply_async(args: args, kwargs: kwargs)
      end

      # Execute the chain synchronously.
      #
      # @param args [Array] additional args to pass to the first task
      # @param kwargs [Hash] additional kwargs to pass to the first task
      # @return [Object] the result of the last task
      def apply(args: [], kwargs: {}, **_options)
        return nil if @tasks.empty?

        result = nil

        @tasks.each_with_index do |task, index|
          # For the first task, pass additional args from the caller
          # For subsequent tasks, pass the previous result (unless immutable)
          additional_args = if index.zero?
                              args
                            elsif task.immutable?
                              []
                            else
                              [result]
                            end

          additional_kwargs = index.zero? ? kwargs : {}

          result = task.apply(args: additional_args, kwargs: additional_kwargs)
        end

        result
      end

      # Append a task or chain to this chain.
      #
      # @param other [Signature, Chain] the task to append
      # @return [Chain]
      def |(other)
        case other
        when Chain
          Chain.new(@tasks + other.tasks, app: @app)
        when Signature
          Chain.new(@tasks + [other], app: @app)
        when Group
          # Chain followed by group - execute group after chain completes
          raise ArgumentError, "Cannot directly pipe Chain into Group. Use a Chord instead."
        else
          raise ArgumentError, "Cannot chain with #{other.class}"
        end
      end

      # Prepend a task to this chain.
      #
      # @param task [Signature] the task to prepend
      # @return [Chain]
      def prepend(task)
        task = ensure_signature(task)
        Chain.new([task] + @tasks, app: @app)
      end

      # Get the first task in the chain.
      #
      # @return [Signature, nil]
      def first
        @tasks.first
      end

      # Get the last task in the chain.
      #
      # @return [Signature, nil]
      def last
        @tasks.last
      end

      # Get the number of tasks in the chain.
      #
      # @return [Integer]
      def size
        @tasks.size
      end

      alias length size

      # Check if the chain is empty.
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

      # Flatten the chain to an array of signatures.
      #
      # @return [Array<Signature>]
      def flatten
        @tasks.flat_map(&:flatten)
      end

      # Reverse the chain order.
      #
      # @return [Chain]
      def reverse
        Chain.new(@tasks.reverse, app: @app)
      end

      # Set options on all tasks in the chain.
      #
      # @param options [Hash] options to set
      # @return [Chain] self for chaining
      def set(**options)
        @tasks.each { |t| t.set(**options) }
        self
      end

      # Convert to a hash representation.
      #
      # @return [Hash]
      def to_h
        {
          chain: @tasks.map(&:to_h),
          id: @id,
        }
      end

      # Create a chain from a hash.
      #
      # @param hash [Hash] the hash representation
      # @param app [Application, nil] the application
      # @return [Chain]
      def self.from_h(hash, app: nil)
        hash = hash.transform_keys(&:to_sym) if hash.keys.first.is_a?(String)

        tasks = (hash[:chain] || []).map { |t| Signature.from_h(t, app: app) }
        new(tasks, app: app, id: hash[:id])
      end

      def to_s
        "#<Rhubarb::Canvas::Chain tasks=#{@tasks.size}>"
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
