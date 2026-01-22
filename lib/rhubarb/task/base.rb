# frozen_string_literal: true

require "securerandom"

module Rhubarb
  module Task
    # Task mixin for creating task classes.
    # Include this module in your class to define tasks.
    #
    # @example
    #   class MathTasks
    #     include Rhubarb::Task
    #
    #     task def add(x, y)
    #       x + y
    #     end
    #
    #     task :multiply, bind: true do |self_task, x, y|
    #       self_task.request.id # Access request context
    #       x * y
    #     end
    #   end
    #
    #   # Call tasks
    #   MathTasks.add.delay(2, 3)
    #   MathTasks.multiply.delay(2, 3)
    #
    module Base
      def self.included(base)
        base.extend(ClassMethods)
        base.include(InstanceMethods)
      end

      module ClassMethods
        # Get the application associated with this task class.
        #
        # @return [Application]
        def rhubarb_app
          @rhubarb_app ||= Rhubarb.app
        end

        # Set the application for this task class.
        #
        # @param app [Application]
        def rhubarb_app=(app)
          @rhubarb_app = app
        end

        # Get all registered tasks for this class.
        #
        # @return [Hash{Symbol => TaskWrapper}]
        def rhubarb_tasks
          @rhubarb_tasks ||= {}
        end

        # Register a method as a task.
        #
        # @param method_name [Symbol, String] the method name
        # @param options [Hash] task options
        # @yield optional block for the task body
        # @return [Symbol] the method name (for method chaining with `def`)
        #
        # @example With a method
        #   task def add(x, y)
        #     x + y
        #   end
        #
        # @example With a block
        #   task :multiply do |x, y|
        #     x * y
        #   end
        #
        def task(method_name = nil, **options, &block)
          if block_given?
            # Block-based task definition
            raise ArgumentError, "Method name required for block-based tasks" unless method_name

            register_task(method_name, options, &block)
          elsif method_name.is_a?(Symbol) || method_name.is_a?(String)
            # Method-based task definition (called after def)
            register_task(method_name, options)
          else
            raise ArgumentError, "Invalid task definition"
          end

          method_name
        end

        # Get a task by name.
        #
        # @param name [Symbol, String] the task name
        # @return [TaskWrapper]
        def [](name)
          rhubarb_tasks[name.to_sym] || raise(TaskNotFoundError, "#{self.name}.#{name}")
        end

        # Access a task via method call.
        # This allows: MathTasks.add.delay(1, 2)
        def method_missing(method, *args, **kwargs, &block)
          if rhubarb_tasks.key?(method)
            rhubarb_tasks[method]
          else
            super
          end
        end

        def respond_to_missing?(method, include_private = false)
          rhubarb_tasks.key?(method) || super
        end

        private

        def register_task(method_name, options, &block)
          method_name = method_name.to_sym
          task_name = generate_task_name(method_name)

          # Create task wrapper
          wrapper = if block
                      create_block_task(task_name, options, &block)
                    else
                      create_method_task(method_name, task_name, options)
                    end

          # Store in class tasks
          rhubarb_tasks[method_name] = wrapper

          # Register with app
          rhubarb_app.tasks.register(task_name, wrapper)

          wrapper
        end

        def generate_task_name(method_name)
          "#{name || "Anonymous"}.#{method_name}"
        end

        def create_block_task(task_name, options, &block)
          app = rhubarb_app
          TaskWrapper.new(task_name, app: app, **options, &block)
        end

        def create_method_task(method_name, task_name, options)
          klass = self
          app = rhubarb_app

          # Create a wrapper that calls the instance method
          task_proc = if options[:bind]
                        proc do |task_wrapper, *args, **kwargs|
                          instance = klass.new
                          instance.instance_variable_set(:@_rhubarb_task, task_wrapper)
                          if kwargs.empty?
                            instance.send(method_name, *args)
                          else
                            instance.send(method_name, *args, **kwargs)
                          end
                        end
                      else
                        proc do |*args, **kwargs|
                          instance = klass.new
                          if kwargs.empty?
                            instance.send(method_name, *args)
                          else
                            instance.send(method_name, *args, **kwargs)
                          end
                        end
                      end

          TaskWrapper.new(task_name, app: app, bind: options[:bind], **options, &task_proc)
        end
      end

      module InstanceMethods
        # Get the current task wrapper (when bind: true).
        #
        # @return [TaskWrapper, nil]
        def rhubarb_task
          @_rhubarb_task
        end

        # Get the current request context.
        #
        # @return [Context, nil]
        def request
          rhubarb_task&.request
        end

        # Retry the current task.
        #
        # @param exc [Exception, nil] the exception that caused the retry
        # @param countdown [Integer, nil] seconds to wait before retry
        # @param max_retries [Integer, nil] maximum retry attempts
        def retry_task(exc: nil, countdown: nil, max_retries: nil)
          rhubarb_task&.retry(exc: exc, countdown: countdown, max_retries: max_retries)
        end
      end
    end
  end
end
