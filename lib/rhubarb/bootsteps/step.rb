# frozen_string_literal: true

module Rhubarb
  module Bootsteps
    # Base class for bootsteps.
    # A bootstep is a component that can be started and stopped,
    # with optional dependencies on other bootsteps.
    #
    # @example
    #   class MyStep < Rhubarb::Bootsteps::Step
    #     name "my_step"
    #     requires "connection"
    #
    #     def start(parent)
    #       # Initialize component
    #     end
    #
    #     def stop(parent)
    #       # Cleanup component
    #     end
    #   end
    #
    class Step
      class << self
        # Get or set the step name.
        #
        # @param value [String, Symbol, nil] the name to set
        # @return [String] the step name
        def name(value = nil)
          if value
            @name = value.to_s
          else
            @name ||= to_s.split("::").last.downcase
          end
        end

        # Get or set required dependencies.
        #
        # @param steps [Array<String, Symbol>] dependencies to add
        # @return [Array<String>] all dependencies
        def requires(*steps)
          @requires ||= []
          @requires.concat(steps.map(&:to_s)) unless steps.empty?
          @requires
        end

        # Get or set the last step(s) this should run after.
        #
        # @param steps [Array<String, Symbol>] steps to run after
        # @return [Array<String>] all "last" dependencies
        def last(*steps)
          @last ||= []
          @last.concat(steps.map(&:to_s)) unless steps.empty?
          @last
        end

        # Check if this step is enabled.
        # Override in subclasses to conditionally enable steps.
        #
        # @param parent [Object] the parent object
        # @return [Boolean]
        def enabled?(_parent)
          true
        end

        # Check if this step is conditional.
        #
        # @return [Boolean]
        def conditional?
          @conditional || false
        end

        # Mark this step as conditional.
        #
        # @param value [Boolean]
        def conditional(value = true)
          @conditional = value
        end

        # Create a new step instance with default options.
        #
        # @param parent [Object] the parent object
        # @return [Step]
        def create(_parent)
          new
        end

        # Get all dependencies (requires + last).
        #
        # @return [Array<String>]
        def all_dependencies
          (requires + last).uniq
        end
      end

      attr_reader :started
      alias started? started

      def initialize
        @started = false
      end

      # Called when the step should start.
      # Override in subclasses.
      #
      # @param parent [Object] the parent object (usually the controller)
      def start(_parent)
        @started = true
      end

      # Called when the step should stop.
      # Override in subclasses.
      #
      # @param parent [Object] the parent object
      def stop(_parent)
        @started = false
      end

      # Called to check if the step should include itself.
      # Override for conditional steps.
      #
      # @param parent [Object] the parent object
      # @return [Boolean]
      def include?(parent)
        self.class.enabled?(parent)
      end

      # Get the step name.
      #
      # @return [String]
      def name
        self.class.name
      end

      # Get the required dependencies.
      #
      # @return [Array<String>]
      def requires
        self.class.requires
      end

      # Get info about this step.
      #
      # @return [Hash]
      def info
        {
          name: name,
          requires: requires,
          started: started?,
        }
      end

      def to_s
        "#<#{self.class.name} name=#{name} started=#{started?}>"
      end

      alias inspect to_s
    end

    # A step that starts a thread.
    class StartStopStep < Step
      class << self
        # Mark whether this step should be gracefully terminated.
        #
        # @param value [Boolean]
        def terminable(value = true)
          @terminable = value
        end

        # Check if this step is terminable.
        #
        # @return [Boolean]
        def terminable?
          @terminable != false
        end
      end

      def terminate(parent)
        stop(parent) if self.class.terminable?
      end
    end

    # A step that runs in a background thread.
    class ThreadedStep < StartStopStep
      attr_reader :thread

      def start(parent)
        @thread = Thread.new { run(parent) }
        super
      end

      def stop(parent)
        @thread&.kill
        @thread&.join(5)
        @thread = nil
        super
      end

      # Override this method to define the background work.
      #
      # @param parent [Object] the parent object
      def run(parent)
        raise NotImplementedError, "#{self.class} must implement #run"
      end
    end
  end
end
