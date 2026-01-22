# frozen_string_literal: true

module Rhubarb
  # The main Rhubarb application class.
  # Similar to Python Celery's Celery class.
  #
  # @example
  #   app = Rhubarb::Application.new(
  #     broker_url: 'amqp://localhost',
  #     result_backend: 'redis://localhost'
  #   )
  #
  #   app.task(:add) { |x, y| x + y }
  #
  #   result = app.send_task('add', args: [2, 3])
  #   result.get  # => 5
  #
  class Application
    attr_reader :main, :config, :tasks, :finalized

    def initialize(main = nil, **config_options)
      @main = main || "rhubarb"
      @config = Configuration.new
      @tasks = TaskRegistry.new
      @finalized = false
      @mutex = Mutex.new

      # Apply initial configuration
      config_options.each { |k, v| @config[k] = v }
    end

    # Configure the application with a block.
    #
    # @yield [Configuration] the configuration object
    # @return [self]
    def configure
      yield @config if block_given?
      self
    end

    # Register a task with the application.
    #
    # @param name [String, Symbol] the task name
    # @param options [Hash] task options
    # @yield the task body
    # @return [TaskWrapper] the registered task wrapper
    #
    # @example
    #   app.task(:add, bind: true) do |self_task, x, y|
    #     x + y
    #   end
    #
    def task(name, **options, &block)
      name = normalize_task_name(name)
      task_class = create_task_class(name, options, &block)
      tasks.register(name, task_class)
      task_class
    end

    # Send a task by name.
    #
    # @param name [String] the task name
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @param options [Hash] task execution options
    # @return [Result::AsyncResult] the async result
    def send_task(name, args: [], kwargs: {}, **options)
      task_instance = tasks[name]
      task_instance.apply_async(args: args, kwargs: kwargs, **options)
    end

    # Create a signature for a task.
    #
    # @param name [String] the task name
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @param options [Hash] task options
    # @return [Canvas::Signature] the task signature
    def signature(name, args: [], kwargs: {}, **options)
      Canvas::Signature.new(name, args: args, kwargs: kwargs, app: self, **options)
    end

    # Finalize the application (load all tasks, etc.).
    # This is called automatically when needed.
    #
    # @return [self]
    def finalize!
      return self if @finalized

      @mutex.synchronize do
        return self if @finalized

        # Validate configuration
        @config.validate!

        @finalized = true
      end

      self
    end

    # Check if the application is finalized.
    #
    # @return [Boolean]
    def finalized?
      @finalized
    end

    # Get the broker URL.
    #
    # @return [String, nil]
    def broker_url
      config[:broker_url]
    end

    # Get the result backend URL.
    #
    # @return [String, nil]
    def result_backend
      config[:result_backend]
    end

    # Check if tasks should be executed eagerly (synchronously).
    #
    # @return [Boolean]
    def task_always_eager?
      config[:task_always_eager]
    end

    # Get the default task serializer.
    #
    # @return [Symbol]
    def task_serializer
      config[:task_serializer]
    end

    # Get the default result serializer.
    #
    # @return [Symbol]
    def result_serializer
      config[:result_serializer]
    end

    # Get the timezone setting.
    #
    # @return [String]
    def timezone
      config[:timezone]
    end

    # String representation.
    def to_s
      "#<Rhubarb::Application:#{main}>"
    end

    alias inspect to_s

    private

    def normalize_task_name(name)
      name = name.to_s
      return name if name.include?(".")

      "#{@main}.#{name}"
    end

    def create_task_class(name, options, &block)
      app = self
      task_block = block

      TaskWrapper.new(name, app: app, **options, &task_block)
    end
  end

  # A wrapper around a task that provides the task API.
  # This is what gets registered in the task registry.
  class TaskWrapper
    attr_reader :name, :app, :options

    DEFAULT_OPTIONS = {
      bind: false,
      max_retries: 3,
      default_retry_delay: 180, # 3 minutes
      rate_limit: nil,
      time_limit: nil,
      soft_time_limit: nil,
      ignore_result: false,
      store_errors_even_if_ignored: false,
      acks_late: false,
      track_started: false,
      typing: true,
      autoretry_for: [],
      retry_backoff: false,
      retry_backoff_max: 600,
      retry_jitter: true
    }.freeze

    def initialize(name, app:, **options, &block)
      @name = name
      @app = app
      @options = DEFAULT_OPTIONS.merge(options)
      @block = block
      @request_stack = Utils::LocalStack.new
    end

    # Execute the task synchronously.
    #
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @return [Object] the task result
    def call(*args, **kwargs)
      run(*args, **kwargs)
    end

    # Execute the task synchronously.
    #
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @return [Object] the task result
    def run(*args, **kwargs)
      if @options[:bind]
        @block.call(self, *args, **kwargs)
      elsif kwargs.empty?
        @block.call(*args)
      else
        @block.call(*args, **kwargs)
      end
    end

    # Apply the task asynchronously.
    #
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @param options [Hash] execution options
    # @return [Result::AsyncResult] the async result
    def apply_async(args: [], kwargs: {}, **options)
      if @app.task_always_eager?
        apply_eager(args: args, kwargs: kwargs, **options)
      else
        apply_remote(args: args, kwargs: kwargs, **options)
      end
    end

    # Shortcut to apply_async.
    #
    # @param args [Array] positional arguments
    # @return [Result::AsyncResult]
    def delay(*args, **kwargs)
      apply_async(args: args, kwargs: kwargs)
    end

    # Create a signature for this task.
    #
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @return [Canvas::Signature]
    def s(*args, **kwargs)
      signature(args: args, kwargs: kwargs)
    end

    # Create a signature for this task.
    #
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @param options [Hash] task options
    # @return [Canvas::Signature]
    def signature(args: [], kwargs: {}, **options)
      Canvas::Signature.new(@name, args: args, kwargs: kwargs, app: @app, **options)
    end

    alias si signature

    # Get the current request context.
    #
    # @return [Task::Context, nil]
    def request
      @request_stack.top
    end

    # Push a request context onto the stack.
    #
    # @param context [Task::Context] the context
    def push_request(context)
      @request_stack.push(context)
    end

    # Pop a request context from the stack.
    #
    # @return [Task::Context, nil]
    def pop_request
      @request_stack.pop
    end

    # Retry the current task.
    #
    # @param exc [Exception, nil] the exception that caused the retry
    # @param countdown [Integer, nil] seconds to wait before retry
    # @param max_retries [Integer, nil] maximum retry attempts
    # @raise [Retry] always raises to signal retry
    def retry(exc: nil, countdown: nil, max_retries: nil)
      raise Retry.new(exc: exc, countdown: countdown, max_retries: max_retries)
    end

    # String representation.
    def to_s
      "#<Rhubarb::TaskWrapper:#{@name}>"
    end

    alias inspect to_s

    private

    def apply_eager(args:, kwargs:, **_options)
      # Execute synchronously and return an EagerResult
      task_id = generate_task_id
      context = Task::Context.new(
        task_id: task_id,
        task_name: @name,
        args: args,
        kwargs: kwargs
      )

      push_request(context)
      begin
        result = run(*args, **kwargs)
        Result::EagerResult.new(task_id, result, state: :success)
      rescue StandardError => e
        if @app.config[:task_eager_propagates]
          raise
        else
          Result::EagerResult.new(task_id, e, state: :failure)
        end
      ensure
        pop_request
      end
    end

    def apply_remote(args:, kwargs:, **options)
      # TODO: Implement actual remote task sending via broker
      # For now, raise an error indicating broker is not configured
      raise BrokerConnectionError, "Broker not configured. Set broker_url or use task_always_eager: true"
    end

    def generate_task_id
      SecureRandom.uuid
    end
  end
end
