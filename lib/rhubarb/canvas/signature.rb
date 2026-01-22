# frozen_string_literal: true

require "securerandom"

module Rhubarb
  module Canvas
    # A serializable representation of a task invocation.
    # Similar to Python Celery's Signature.
    #
    # @example Basic usage
    #   sig = Signature.new('tasks.add', args: [2, 3])
    #   sig.delay  # Execute the task
    #
    # @example Using the shortcut
    #   sig = app.tasks['add'].s(2, 3)
    #
    # @example Setting options
    #   sig = add.s(2, 3).set(countdown: 10, expires: 3600)
    #
    # @example Chaining tasks
    #   chain = add.s(2, 2) | multiply.s(10)  # => 40
    #
    # @example Adding callbacks
    #   sig = add.s(2, 2).link(log_result.s).link_error(handle_error.s)
    #
    class Signature
      attr_reader :task_name, :args, :kwargs, :options, :app
      attr_accessor :id

      def initialize(task_name, args: [], kwargs: {}, app: nil, **options)
        @task_name = task_name
        @args = args || []
        @kwargs = kwargs || {}
        @app = app || Rhubarb.app
        @options = normalize_options(options)
        @immutable = @options.delete(:immutable) || false
        @id = @options[:task_id] || SecureRandom.uuid
        @callbacks = []
        @errbacks = []
        @chord_size = nil
      end

      # Set options for this signature.
      #
      # @param options [Hash] options to set
      # @return [Signature] self for chaining
      def set(**options)
        @options.merge!(normalize_options(options))
        self
      end

      # Apply the signature asynchronously.
      #
      # @param args [Array] additional positional arguments
      # @param kwargs [Hash] additional keyword arguments
      # @return [Result::AsyncResult]
      def apply_async(args: [], kwargs: {}, **options)
        merged_args = resolve_args(args)
        merged_kwargs = @kwargs.merge(kwargs)
        merged_options = @options.merge(options)

        # Add callbacks and errbacks to options
        if @callbacks.any?
          merged_options[:link] = @callbacks.map(&:to_h)
        end

        if @errbacks.any?
          merged_options[:link_error] = @errbacks.map(&:to_h)
        end

        task = @app.tasks[@task_name]
        raise UnknownTaskError, "Task not registered: #{@task_name}" unless task

        task.apply_async(
          args: merged_args,
          kwargs: merged_kwargs,
          task_id: @id,
          **merged_options
        )
      end

      # Shortcut to apply_async.
      #
      # @return [Result::AsyncResult]
      def delay(*args, **kwargs)
        apply_async(args: args, kwargs: kwargs)
      end

      # Execute the task synchronously.
      #
      # @param args [Array] additional positional arguments
      # @param kwargs [Hash] additional keyword arguments
      # @return [Object] the result
      def apply(args: [], kwargs: {}, **options)
        merged_args = resolve_args(args)
        merged_kwargs = @kwargs.merge(kwargs)

        task = @app.tasks[@task_name]
        raise UnknownTaskError, "Task not registered: #{@task_name}" unless task

        if merged_kwargs.empty?
          task.run(*merged_args)
        else
          task.run(*merged_args, **merged_kwargs)
        end
      end

      # Add a callback to be executed on success.
      #
      # @param callback [Signature] the callback signature
      # @return [Signature] self for chaining
      def link(callback)
        callback = ensure_signature(callback)
        @callbacks << callback
        self
      end

      # Add an errback to be executed on failure.
      #
      # @param errback [Signature] the errback signature
      # @return [Signature] self for chaining
      def link_error(errback)
        errback = ensure_signature(errback)
        @errbacks << errback
        self
      end

      # Get the callbacks.
      #
      # @return [Array<Signature>]
      def callbacks
        @callbacks.dup
      end

      # Get the errbacks.
      #
      # @return [Array<Signature>]
      def errbacks
        @errbacks.dup
      end

      # Create a chain with another signature.
      #
      # @param other [Signature, Chain] the next signature in the chain
      # @return [Chain]
      def |(other)
        case other
        when Chain
          Chain.new([self] + other.tasks)
        when Signature
          Chain.new([self, other])
        else
          raise ArgumentError, "Cannot chain with #{other.class}"
        end
      end

      # Clone this signature with optional modifications.
      #
      # @param args [Array, nil] new args (or nil to keep existing)
      # @param kwargs [Hash, nil] new kwargs (or nil to keep existing)
      # @param options [Hash] new options to merge
      # @return [Signature]
      def clone(args: nil, kwargs: nil, **options)
        sig = Signature.new(
          @task_name,
          args: args || @args.dup,
          kwargs: kwargs || @kwargs.dup,
          app: @app,
          immutable: @immutable,
          **@options.merge(options)
        )
        sig.id = SecureRandom.uuid # New ID for the clone
        @callbacks.each { |cb| sig.link(cb.clone) }
        @errbacks.each { |eb| sig.link_error(eb.clone) }
        sig
      end

      # Create an immutable clone (si = signature immutable).
      #
      # @return [Signature]
      def si(*args, **kwargs)
        sig = clone(args: @args + args, kwargs: @kwargs.merge(kwargs))
        sig.freeze
        sig
      end

      # Partial application - prepend args to existing args.
      #
      # @param args [Array] args to prepend
      # @param kwargs [Hash] kwargs to merge
      # @return [Signature]
      def s(*args, **kwargs)
        clone(args: @args + args, kwargs: @kwargs.merge(kwargs))
      end

      # Make this signature immutable.
      # Immutable signatures don't receive results from previous tasks in chains.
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

      # Set chord size (for internal use by Chord).
      #
      # @param size [Integer] number of tasks in the chord header
      # @return [self]
      def set_chord_size(size)
        @chord_size = size
        self
      end

      # Get the chord size.
      #
      # @return [Integer, nil]
      def chord_size
        @chord_size
      end

      # Flatten this signature (for canvas operations).
      #
      # @return [Array<Signature>]
      def flatten
        [self]
      end

      # Get the underlying task.
      #
      # @return [TaskWrapper, nil]
      def task
        @app.tasks[@task_name]
      end

      # Convert to a hash representation.
      #
      # @return [Hash]
      def to_h
        hash = {
          task: @task_name,
          args: @args,
          kwargs: @kwargs,
          options: @options,
          immutable: @immutable
        }
        hash[:id] = @id if @id
        hash[:callbacks] = @callbacks.map(&:to_h) if @callbacks.any?
        hash[:errbacks] = @errbacks.map(&:to_h) if @errbacks.any?
        hash[:chord_size] = @chord_size if @chord_size
        hash
      end

      # Create a signature from a hash.
      #
      # @param hash [Hash] the hash representation
      # @param app [Application, nil] the application
      # @return [Signature]
      def self.from_h(hash, app: nil)
        hash = hash.transform_keys(&:to_sym) if hash.keys.first.is_a?(String)

        sig = new(
          hash[:task],
          args: hash[:args] || [],
          kwargs: hash[:kwargs] || {},
          app: app,
          immutable: hash[:immutable] || false,
          **(hash[:options] || {})
        )

        sig.id = hash[:id] if hash[:id]

        (hash[:callbacks] || []).each do |cb|
          sig.link(from_h(cb, app: app))
        end

        (hash[:errbacks] || []).each do |eb|
          sig.link_error(from_h(eb, app: app))
        end

        sig.set_chord_size(hash[:chord_size]) if hash[:chord_size]

        sig
      end

      def to_s
        "#<Rhubarb::Canvas::Signature task=#{@task_name} args=#{@args.inspect}>"
      end

      alias inspect to_s

      # Equality based on task_name and args.
      def ==(other)
        return false unless other.is_a?(Signature)

        @task_name == other.task_name &&
          @args == other.args &&
          @kwargs == other.kwargs
      end

      private

      # Normalize options (convert common aliases).
      def normalize_options(options)
        opts = options.dup

        # Celery-compatible aliases
        opts[:countdown] = opts.delete(:eta_offset) if opts[:eta_offset]
        opts[:task_id] = opts.delete(:id) if opts[:id] && !opts[:task_id]

        opts
      end

      # Resolve args, merging with additional args.
      def resolve_args(additional_args)
        if @immutable
          @args.dup
        else
          @args + additional_args
        end
      end

      # Ensure a value is a Signature.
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
