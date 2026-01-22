# frozen_string_literal: true

require "securerandom"

module Rhubarb
  module Canvas
    # A serializable representation of a task invocation.
    # Similar to Python Celery's Signature.
    #
    # @example
    #   sig = Signature.new('tasks.add', args: [2, 3])
    #   sig.delay  # Execute the task
    #
    #   # Or use the shortcut
    #   sig = app.tasks['add'].s(2, 3)
    #
    class Signature
      attr_reader :task_name, :args, :kwargs, :options, :app

      def initialize(task_name, args: [], kwargs: {}, app: nil, **options)
        @task_name = task_name
        @args = args
        @kwargs = kwargs
        @app = app || Rhubarb.app
        @options = options
        @immutable = options.delete(:immutable) || false
      end

      # Apply the signature asynchronously.
      #
      # @param args [Array] additional positional arguments
      # @param kwargs [Hash] additional keyword arguments
      # @return [Result::AsyncResult]
      def apply_async(args: [], kwargs: {}, **options)
        merged_args = @args + args
        merged_kwargs = @kwargs.merge(kwargs)
        merged_options = @options.merge(options)

        task = @app.tasks[@task_name]
        task.apply_async(args: merged_args, kwargs: merged_kwargs, **merged_options)
      end

      # Shortcut to apply_async.
      #
      # @return [Result::AsyncResult]
      def delay(*args, **kwargs)
        apply_async(args: args, kwargs: kwargs)
      end

      # Create a chain with another signature.
      #
      # @param other [Signature] the next signature in the chain
      # @return [Chain]
      def |(other)
        Chain.new([self, other])
      end

      # Clone this signature with optional modifications.
      #
      # @param args [Array, nil] new args (or nil to keep existing)
      # @param kwargs [Hash, nil] new kwargs (or nil to keep existing)
      # @param options [Hash] new options to merge
      # @return [Signature]
      def clone(args: nil, kwargs: nil, **options)
        Signature.new(
          @task_name,
          args: args || @args.dup,
          kwargs: kwargs || @kwargs.dup,
          app: @app,
          **@options.merge(options)
        )
      end

      # Make this signature immutable.
      #
      # @return [Signature]
      def freeze
        @immutable = true
        self
      end

      # Check if this signature is immutable.
      #
      # @return [Boolean]
      def immutable?
        @immutable
      end

      # Convert to a hash representation.
      #
      # @return [Hash]
      def to_h
        {
          task: @task_name,
          args: @args,
          kwargs: @kwargs,
          options: @options,
          immutable: @immutable
        }
      end

      # Create a signature from a hash.
      #
      # @param hash [Hash] the hash representation
      # @param app [Application, nil] the application
      # @return [Signature]
      def self.from_h(hash, app: nil)
        new(
          hash[:task] || hash["task"],
          args: hash[:args] || hash["args"] || [],
          kwargs: hash[:kwargs] || hash["kwargs"] || {},
          app: app,
          immutable: hash[:immutable] || hash["immutable"] || false,
          **(hash[:options] || hash["options"] || {})
        )
      end

      def to_s
        "#<Rhubarb::Canvas::Signature task=#{@task_name}>"
      end

      alias inspect to_s
    end
  end
end
