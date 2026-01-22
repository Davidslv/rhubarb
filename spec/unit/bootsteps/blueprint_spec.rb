# frozen_string_literal: true

RSpec.describe Rhubarb::Bootsteps::Blueprint do
  # Define test step classes
  let(:step_a) do
    Class.new(Rhubarb::Bootsteps::Step) do
      name "step_a"
    end
  end

  let(:step_b) do
    step_a_ref = step_a
    Class.new(Rhubarb::Bootsteps::Step) do
      name "step_b"
      requires "step_a"
    end
  end

  let(:step_c) do
    Class.new(Rhubarb::Bootsteps::Step) do
      name "step_c"
      requires "step_b"
    end
  end

  let(:parent) { Object.new }

  describe "#initialize" do
    it "stores the step classes" do
      blueprint = described_class.new([step_a])
      expect(blueprint.state).to eq(:initializing)
    end

    it "accepts a name" do
      blueprint = described_class.new([step_a], name: "test")
      expect(blueprint.name).to eq("test")
    end
  end

  describe "#apply" do
    it "creates step instances" do
      blueprint = described_class.new([step_a, step_b])
      blueprint.apply(parent)

      expect(blueprint["step_a"]).to be_a(Rhubarb::Bootsteps::Step)
      expect(blueprint["step_b"]).to be_a(Rhubarb::Bootsteps::Step)
    end

    it "builds the dependency graph" do
      blueprint = described_class.new([step_a, step_b, step_c])
      blueprint.apply(parent)

      order = blueprint.order
      expect(order.index("step_a")).to be < order.index("step_b")
      expect(order.index("step_b")).to be < order.index("step_c")
    end

    it "raises error for missing dependencies" do
      # step_b requires step_a which is not included
      blueprint = described_class.new([step_b])

      expect {
        blueprint.apply(parent)
      }.to raise_error(Rhubarb::ConfigurationError, /requires.*step_a/)
    end
  end

  describe "#start" do
    it "starts steps in dependency order" do
      started = []

      step_a_instance = step_a
      allow_any_instance_of(step_a_instance).to receive(:start) { |s, _| started << s.name }
      allow_any_instance_of(step_b).to receive(:start) { |s, _| started << s.name }

      blueprint = described_class.new([step_a_instance, step_b])
      blueprint.apply(parent)
      blueprint.start(parent)

      expect(started.index("step_a")).to be < started.index("step_b")
    end

    it "updates state to running" do
      blueprint = described_class.new([step_a])
      blueprint.apply(parent)
      blueprint.start(parent)

      expect(blueprint.running?).to be true
      expect(blueprint.state).to eq(:running)
    end
  end

  describe "#stop" do
    it "stops steps in reverse dependency order" do
      stopped = []

      # Create trackable step classes
      step_a_class = Class.new(Rhubarb::Bootsteps::Step) do
        name "step_a"
        define_method(:stop) { |_| stopped << "step_a" }
        define_method(:start) { |_| @started = true }
        define_method(:started?) { @started }
      end

      step_b_class = Class.new(Rhubarb::Bootsteps::Step) do
        name "step_b"
        requires "step_a"
        define_method(:stop) { |_| stopped << "step_b" }
        define_method(:start) { |_| @started = true }
        define_method(:started?) { @started }
      end

      blueprint = described_class.new([step_a_class, step_b_class])
      blueprint.apply(parent)
      blueprint.start(parent)
      blueprint.stop(parent)

      expect(stopped.index("step_b")).to be < stopped.index("step_a")
    end

    it "updates state to terminated" do
      blueprint = described_class.new([step_a])
      blueprint.apply(parent)
      blueprint.start(parent)
      blueprint.stop(parent)

      expect(blueprint.terminated?).to be true
      expect(blueprint.state).to eq(:terminated)
    end
  end

  describe "#[]" do
    it "returns step by name" do
      blueprint = described_class.new([step_a])
      blueprint.apply(parent)

      expect(blueprint["step_a"]).to be_a(Rhubarb::Bootsteps::Step)
    end

    it "returns nil for unknown step" do
      blueprint = described_class.new([step_a])
      blueprint.apply(parent)

      expect(blueprint["unknown"]).to be_nil
    end
  end

  describe "#order" do
    it "returns steps in execution order" do
      blueprint = described_class.new([step_a, step_b, step_c])
      blueprint.apply(parent)

      expect(blueprint.order).to eq(["step_a", "step_b", "step_c"])
    end
  end

  describe "#info" do
    it "returns info for all steps" do
      blueprint = described_class.new([step_a, step_b])
      blueprint.apply(parent)

      info = blueprint.info
      expect(info.size).to eq(2)
      expect(info.first[:name]).to eq("step_a")
    end
  end

  describe "Enumerable" do
    it "iterates over steps in order" do
      blueprint = described_class.new([step_a, step_b])
      blueprint.apply(parent)

      names = blueprint.map(&:name)
      expect(names).to eq(["step_a", "step_b"])
    end
  end
end

RSpec.describe Rhubarb::Bootsteps::Namespace do
  let(:step_class) do
    Class.new(Rhubarb::Bootsteps::Step) do
      name "test_step"
    end
  end

  describe "#initialize" do
    it "stores the name" do
      namespace = described_class.new("worker")
      expect(namespace.name).to eq("worker")
    end
  end

  describe "#add" do
    it "adds step classes" do
      namespace = described_class.new("worker")
      namespace.add(step_class)
      expect(namespace.steps).to include(step_class)
    end
  end

  describe "#remove" do
    it "removes step classes" do
      namespace = described_class.new("worker")
      namespace.add(step_class)
      namespace.remove(step_class)
      expect(namespace.steps).to be_empty
    end
  end

  describe "#blueprint" do
    it "creates a blueprint from the steps" do
      namespace = described_class.new("worker")
      namespace.add(step_class)

      blueprint = namespace.blueprint
      expect(blueprint).to be_a(Rhubarb::Bootsteps::Blueprint)
      expect(blueprint.name).to eq("worker")
    end
  end
end
