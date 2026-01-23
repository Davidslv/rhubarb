# frozen_string_literal: true

module Rhubarb
  module Utils
    # A directed graph for dependency resolution.
    # Used by the bootsteps system to determine startup order.
    #
    # @example
    #   graph = DependencyGraph.new
    #   graph.add_node(:a)
    #   graph.add_node(:b)
    #   graph.add_edge(:b, :a)  # b depends on a
    #   graph.topsort  # => [:a, :b]
    #
    class DependencyGraph
      # Raised when a circular dependency is detected.
      class CyclicDependencyError < StandardError
        attr_reader :cycle

        def initialize(cycle)
          @cycle = cycle
          super("Cyclic dependency detected: #{cycle.join(" -> ")}")
        end
      end

      def initialize
        @nodes = {}
        @edges = Hash.new { |h, k| h[k] = Set.new }
        @reverse_edges = Hash.new { |h, k| h[k] = Set.new }
      end

      # Add a node to the graph.
      #
      # @param name [Symbol, String] the node identifier
      # @param data [Object] optional data associated with the node
      # @return [self]
      def add_node(name, data = nil)
        @nodes[name] = data
        self
      end

      # Remove a node from the graph.
      #
      # @param name [Symbol, String] the node identifier
      # @return [self]
      def remove_node(name)
        @nodes.delete(name)
        @edges.delete(name)
        @reverse_edges.delete(name)

        # Remove edges pointing to this node
        @edges.each_value { |deps| deps.delete(name) }
        @reverse_edges.each_value { |deps| deps.delete(name) }

        self
      end

      # Add a directed edge (dependency).
      #
      # @param from [Symbol, String] the dependent node
      # @param to [Symbol, String] the dependency (must complete first)
      # @return [self]
      def add_edge(from, to)
        @edges[from].add(to)
        @reverse_edges[to].add(from)
        self
      end

      # Remove a directed edge.
      #
      # @param from [Symbol, String] the dependent node
      # @param to [Symbol, String] the dependency
      # @return [self]
      def remove_edge(from, to)
        @edges[from].delete(to)
        @reverse_edges[to].delete(from)
        self
      end

      # Get the dependencies of a node.
      #
      # @param name [Symbol, String] the node
      # @return [Set] the dependencies
      def dependencies(name)
        @edges[name].dup
      end

      # Get the dependents of a node (nodes that depend on this one).
      #
      # @param name [Symbol, String] the node
      # @return [Set] the dependents
      def dependents(name)
        @reverse_edges[name].dup
      end

      # Get all nodes in the graph.
      #
      # @return [Array] the node names
      def nodes
        @nodes.keys
      end

      # Get the data associated with a node.
      #
      # @param name [Symbol, String] the node
      # @return [Object] the associated data
      def [](name)
        @nodes[name]
      end

      # Check if the graph contains a node.
      #
      # @param name [Symbol, String] the node
      # @return [Boolean]
      def include?(name)
        @nodes.key?(name)
      end

      # Perform a topological sort.
      # Returns nodes in dependency order (dependencies first).
      #
      # @return [Array] nodes in topological order
      # @raise [CyclicDependencyError] if a cycle is detected
      def topsort
        visited = {}
        result = []
        temp_mark = {}

        @nodes.each_key do |node|
          visit(node, visited, temp_mark, result) unless visited[node]
        end

        result
      end

      # Get nodes with no dependencies (root nodes).
      #
      # @return [Array] root nodes
      def roots
        @nodes.keys.select { |node| @edges[node].empty? }
      end

      # Get nodes with no dependents (leaf nodes).
      #
      # @return [Array] leaf nodes
      def leaves
        @nodes.keys.select { |node| @reverse_edges[node].empty? }
      end

      # Check if the graph is empty.
      #
      # @return [Boolean]
      def empty?
        @nodes.empty?
      end

      # Get the number of nodes.
      #
      # @return [Integer]
      def size
        @nodes.size
      end

      # Create a copy of the graph.
      #
      # @return [DependencyGraph]
      def dup
        graph = self.class.new
        @nodes.each { |name, data| graph.add_node(name, data) }
        @edges.each { |from, deps| deps.each { |to| graph.add_edge(from, to) } }
        graph
      end

      # Get a string representation.
      #
      # @return [String]
      def to_s
        lines = ["DependencyGraph(#{size} nodes):"]
        topsort.each do |node|
          deps = @edges[node]
          lines << if deps.empty?
                     "  #{node}"
                   else
                     "  #{node} -> #{deps.to_a.join(", ")}"
                   end
        end
        lines.join("\n")
      rescue CyclicDependencyError
        lines << "  (contains cycles)"
        lines.join("\n")
      end

      alias inspect to_s

      private

      def visit(node, visited, temp_mark, result)
        return if visited[node]

        if temp_mark[node]
          # Build cycle path for error message
          cycle = find_cycle(node)
          raise CyclicDependencyError, cycle
        end

        temp_mark[node] = true

        @edges[node].each do |dep|
          visit(dep, visited, temp_mark, result)
        end

        temp_mark.delete(node)
        visited[node] = true
        result << node
      end

      def find_cycle(start)
        visited = Set.new
        path = []

        dfs_cycle(start, visited, path, start)
        path << start
        path
      end

      def dfs_cycle(node, visited, path, target)
        return true if node == target && !path.empty?
        return false if visited.include?(node)

        visited.add(node)
        path << node

        @edges[node].each do |dep|
          return true if dfs_cycle(dep, visited, path, target)
        end

        path.pop
        false
      end
    end
  end
end
