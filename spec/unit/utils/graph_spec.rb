# frozen_string_literal: true

RSpec.describe Rhubarb::Utils::DependencyGraph do
  let(:graph) { described_class.new }

  describe "#add_node" do
    it "adds a node to the graph" do
      graph.add_node(:a)
      expect(graph.include?(:a)).to be true
    end

    it "stores associated data" do
      graph.add_node(:a, "data")
      expect(graph[:a]).to eq("data")
    end

    it "returns self for chaining" do
      result = graph.add_node(:a)
      expect(result).to eq(graph)
    end
  end

  describe "#remove_node" do
    it "removes a node from the graph" do
      graph.add_node(:a)
      graph.remove_node(:a)
      expect(graph.include?(:a)).to be false
    end

    it "removes edges to the node" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_edge(:b, :a)
      graph.remove_node(:a)
      expect(graph.dependencies(:b)).to be_empty
    end
  end

  describe "#add_edge" do
    it "creates a directed edge" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_edge(:b, :a)
      expect(graph.dependencies(:b)).to include(:a)
    end

    it "tracks reverse edges (dependents)" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_edge(:b, :a)
      expect(graph.dependents(:a)).to include(:b)
    end
  end

  describe "#topsort" do
    it "returns nodes in dependency order" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_node(:c)
      graph.add_edge(:b, :a)  # b depends on a
      graph.add_edge(:c, :b)  # c depends on b

      order = graph.topsort
      expect(order.index(:a)).to be < order.index(:b)
      expect(order.index(:b)).to be < order.index(:c)
    end

    it "handles independent nodes" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_node(:c)

      order = graph.topsort
      expect(order.size).to eq(3)
      expect(order).to include(:a, :b, :c)
    end

    it "raises CyclicDependencyError for cycles" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_edge(:a, :b)
      graph.add_edge(:b, :a)

      expect { graph.topsort }.to raise_error(described_class::CyclicDependencyError)
    end
  end

  describe "#roots" do
    it "returns nodes with no dependencies" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_node(:c)
      graph.add_edge(:b, :a)
      graph.add_edge(:c, :a)

      expect(graph.roots).to contain_exactly(:a)
    end
  end

  describe "#leaves" do
    it "returns nodes with no dependents" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_node(:c)
      graph.add_edge(:b, :a)
      graph.add_edge(:c, :b)

      expect(graph.leaves).to contain_exactly(:c)
    end
  end

  describe "#size" do
    it "returns the number of nodes" do
      graph.add_node(:a)
      graph.add_node(:b)
      expect(graph.size).to eq(2)
    end
  end

  describe "#empty?" do
    it "returns true for empty graph" do
      expect(graph.empty?).to be true
    end

    it "returns false for non-empty graph" do
      graph.add_node(:a)
      expect(graph.empty?).to be false
    end
  end

  describe "#dup" do
    it "creates a copy of the graph" do
      graph.add_node(:a, "data")
      graph.add_node(:b)
      graph.add_edge(:b, :a)

      copy = graph.dup
      expect(copy[:a]).to eq("data")
      expect(copy.dependencies(:b)).to include(:a)

      # Modifications to copy don't affect original
      copy.remove_node(:a)
      expect(graph.include?(:a)).to be true
    end
  end

  describe "CyclicDependencyError" do
    it "includes cycle information" do
      graph.add_node(:a)
      graph.add_node(:b)
      graph.add_node(:c)
      graph.add_edge(:a, :b)
      graph.add_edge(:b, :c)
      graph.add_edge(:c, :a)

      begin
        graph.topsort
        raise "Expected CyclicDependencyError"
      rescue described_class::CyclicDependencyError => e
        expect(e.cycle).to be_an(Array)
        expect(e.message).to include("Cyclic dependency")
      end
    end
  end
end
