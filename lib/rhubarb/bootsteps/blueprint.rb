# frozen_string_literal: true

require_relative "../utils/graph"

module Rhubarb
  module Bootsteps
    # A blueprint manages a collection of bootsteps with dependencies.
    # It builds a dependency graph and executes steps in the correct order.
    #
    # @example
    #   blueprint = Blueprint.new([StepA, StepB, StepC])
    #   blueprint.start(controller)
    #   # ... later ...
    #   blueprint.stop(controller)
    #
    class Blueprint
      # States for the blueprint
      STATES = %i[initializing starting running closing terminated].freeze

      attr_reader :name, :state, :steps, :graph

      def initialize(step_classes, name: "default")
        @name = name
        @step_classes = step_classes
        @steps = {}
        @graph = Utils::DependencyGraph.new
        @state = :initializing
        @mutex = Mutex.new
      end

      # Apply the blueprint to a parent object.
      # Creates step instances and builds the dependency graph.
      #
      # @param parent [Object] the parent object
      # @return [self]
      def apply(parent)
        @mutex.synchronize do
          build_graph(parent)
        end
        self
      end

      # Start all steps in dependency order.
      #
      # @param parent [Object] the parent object
      # @return [self]
      def start(parent)
        @mutex.synchronize do
          @state = :starting

          order = @graph.topsort
          order.each do |step_name|
            step = @steps[step_name]
            next unless step

            begin
              step.start(parent)
              Rhubarb.logger&.debug { "Started bootstep: #{step_name}" }
            rescue StandardError => e
              Rhubarb.logger&.error { "Failed to start bootstep #{step_name}: #{e.message}" }
              raise
            end
          end

          @state = :running
        end
        self
      end

      # Stop all steps in reverse dependency order.
      #
      # @param parent [Object] the parent object
      # @return [self]
      def stop(parent)
        @mutex.synchronize do
          @state = :closing

          order = @graph.topsort.reverse
          order.each do |step_name|
            step = @steps[step_name]
            next unless step&.started?

            begin
              step.stop(parent)
              Rhubarb.logger&.debug { "Stopped bootstep: #{step_name}" }
            rescue StandardError => e
              Rhubarb.logger&.error { "Failed to stop bootstep #{step_name}: #{e.message}" }
              # Continue stopping other steps
            end
          end

          @state = :terminated
        end
        self
      end

      # Restart all steps.
      #
      # @param parent [Object] the parent object
      # @return [self]
      def restart(parent)
        stop(parent)
        start(parent)
      end

      # Get a step by name.
      #
      # @param name [String, Symbol] the step name
      # @return [Step, nil]
      def [](name)
        @steps[name.to_s]
      end

      # Check if the blueprint is running.
      #
      # @return [Boolean]
      def running?
        @state == :running
      end

      # Check if the blueprint is terminated.
      #
      # @return [Boolean]
      def terminated?
        @state == :terminated
      end

      # Get the execution order of steps.
      #
      # @return [Array<String>]
      def order
        @graph.topsort
      end

      # Get info about all steps.
      #
      # @return [Array<Hash>]
      def info
        order.map do |step_name|
          step = @steps[step_name]
          step&.info
        end.compact
      end

      # Iterate over steps in order.
      #
      # @yield [Step] each step
      def each(&block)
        order.each do |step_name|
          step = @steps[step_name]
          yield step if step
        end
      end

      include Enumerable

      def to_s
        "#<Blueprint name=#{@name} state=#{@state} steps=#{@steps.size}>"
      end

      alias inspect to_s

      private

      def build_graph(parent)
        # First pass: create enabled steps
        @step_classes.each do |step_class|
          step = step_class.create(parent)
          next unless step.include?(parent)

          step_name = step.name
          @steps[step_name] = step
          @graph.add_node(step_name, step)
        end

        # Second pass: add dependency edges
        @steps.each do |step_name, step|
          step.class.all_dependencies.each do |dep_name|
            if @steps.key?(dep_name)
              @graph.add_edge(step_name, dep_name)
            elsif !step.class.conditional?
              raise ConfigurationError, "Step '#{step_name}' requires '#{dep_name}' which is not registered"
            end
          end
        end

        # Validate no cycles
        @graph.topsort
      end
    end

    # A namespace for organizing related bootsteps.
    class Namespace
      attr_reader :name, :steps

      def initialize(name)
        @name = name
        @steps = []
      end

      # Add a step class to this namespace.
      #
      # @param step_class [Class] the step class
      # @return [self]
      def add(step_class)
        @steps << step_class
        self
      end

      # Remove a step class from this namespace.
      #
      # @param step_class [Class] the step class
      # @return [self]
      def remove(step_class)
        @steps.delete(step_class)
        self
      end

      # Create a blueprint from this namespace.
      #
      # @return [Blueprint]
      def blueprint
        Blueprint.new(@steps, name: @name)
      end
    end
  end
end
