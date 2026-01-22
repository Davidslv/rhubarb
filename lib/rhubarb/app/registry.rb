# frozen_string_literal: true

module Rhubarb
  # Registry for storing and looking up registered tasks.
  # Similar to Python Celery's TaskRegistry.
  class TaskRegistry
    include Enumerable

    def initialize
      @tasks = {}
      @mutex = Mutex.new
    end

    # Register a task.
    #
    # @param name [String] the task name
    # @param task [Object] the task object (must respond to :call or :run)
    # @return [Object] the registered task
    def register(name, task)
      name = name.to_s
      @mutex.synchronize do
        @tasks[name] = task
      end
      task
    end

    # Unregister a task.
    #
    # @param name [String] the task name
    # @return [Object, nil] the unregistered task, or nil if not found
    def unregister(name)
      name = name.to_s
      @mutex.synchronize do
        @tasks.delete(name)
      end
    end

    # Get a task by name.
    #
    # @param name [String] the task name
    # @return [Object] the task
    # @raise [TaskNotFoundError] if task is not registered
    def [](name)
      name = name.to_s
      @mutex.synchronize do
        @tasks[name] or raise TaskNotFoundError, name
      end
    end

    # Get a task by name, returning nil if not found.
    #
    # @param name [String] the task name
    # @return [Object, nil] the task or nil
    def get(name)
      name = name.to_s
      @mutex.synchronize { @tasks[name] }
    end

    # Check if a task is registered.
    #
    # @param name [String] the task name
    # @return [Boolean]
    def registered?(name)
      name = name.to_s
      @mutex.synchronize { @tasks.key?(name) }
    end

    alias key? registered?
    alias has_key? registered?
    alias include? registered?

    # Get all registered task names.
    #
    # @return [Array<String>]
    def names
      @mutex.synchronize { @tasks.keys }
    end

    alias keys names

    # Get all registered tasks.
    #
    # @return [Array<Object>]
    def values
      @mutex.synchronize { @tasks.values }
    end

    # Get the number of registered tasks.
    #
    # @return [Integer]
    def size
      @mutex.synchronize { @tasks.size }
    end

    alias length size

    # Check if the registry is empty.
    #
    # @return [Boolean]
    def empty?
      @mutex.synchronize { @tasks.empty? }
    end

    # Clear all registered tasks.
    def clear
      @mutex.synchronize { @tasks.clear }
    end

    # Iterate over all registered tasks.
    #
    # @yield [name, task] each registered task
    def each(&block)
      to_h.each(&block)
    end

    # Get all tasks as a hash.
    #
    # @return [Hash{String => Object}]
    def to_h
      @mutex.synchronize { @tasks.dup }
    end

    alias to_hash to_h

    # Filter tasks by a pattern.
    #
    # @param pattern [Regexp, String] pattern to match task names
    # @return [Hash{String => Object}] matching tasks
    def filter(pattern)
      pattern = Regexp.new(pattern) if pattern.is_a?(String)
      to_h.select { |name, _| pattern.match?(name) }
    end

    # Get tasks by module/class prefix.
    #
    # @param prefix [String] the prefix to match
    # @return [Hash{String => Object}]
    def by_prefix(prefix)
      prefix = "#{prefix}." unless prefix.end_with?(".")
      to_h.select { |name, _| name.start_with?(prefix) }
    end
  end
end
