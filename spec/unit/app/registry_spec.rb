# frozen_string_literal: true

RSpec.describe Rhubarb::TaskRegistry do
  describe "#register" do
    it "registers a task" do
      registry = described_class.new
      task = double("task")

      registry.register("tasks.add", task)

      expect(registry["tasks.add"]).to eq(task)
    end

    it "converts name to string" do
      registry = described_class.new
      task = double("task")

      registry.register(:add, task)

      expect(registry["add"]).to eq(task)
    end
  end

  describe "#unregister" do
    it "removes a registered task" do
      registry = described_class.new
      task = double("task")
      registry.register("tasks.add", task)

      unregistered = registry.unregister("tasks.add")

      expect(unregistered).to eq(task)
      expect(registry.registered?("tasks.add")).to be false
    end

    it "returns nil for unregistered task" do
      registry = described_class.new

      expect(registry.unregister("unknown")).to be_nil
    end
  end

  describe "#[]" do
    it "returns the registered task" do
      registry = described_class.new
      task = double("task")
      registry.register("tasks.add", task)

      expect(registry["tasks.add"]).to eq(task)
    end

    it "raises TaskNotFoundError for unknown task" do
      registry = described_class.new

      expect { registry["unknown"] }.to raise_error(Rhubarb::TaskNotFoundError)
    end
  end

  describe "#get" do
    it "returns the task or nil" do
      registry = described_class.new
      task = double("task")
      registry.register("tasks.add", task)

      expect(registry.get("tasks.add")).to eq(task)
      expect(registry.get("unknown")).to be_nil
    end
  end

  describe "#registered?" do
    it "returns true for registered tasks" do
      registry = described_class.new
      registry.register("tasks.add", double("task"))

      expect(registry.registered?("tasks.add")).to be true
    end

    it "returns false for unknown tasks" do
      registry = described_class.new

      expect(registry.registered?("unknown")).to be false
    end
  end

  describe "#names" do
    it "returns all registered task names" do
      registry = described_class.new
      registry.register("tasks.add", double("task"))
      registry.register("tasks.multiply", double("task"))

      expect(registry.names).to contain_exactly("tasks.add", "tasks.multiply")
    end
  end

  describe "#size" do
    it "returns the number of registered tasks" do
      registry = described_class.new
      3.times { |i| registry.register("task#{i}", double("task")) }

      expect(registry.size).to eq(3)
    end
  end

  describe "#empty?" do
    it "returns true for empty registry" do
      registry = described_class.new

      expect(registry.empty?).to be true
    end

    it "returns false for non-empty registry" do
      registry = described_class.new
      registry.register("task", double("task"))

      expect(registry.empty?).to be false
    end
  end

  describe "#clear" do
    it "removes all registered tasks" do
      registry = described_class.new
      3.times { |i| registry.register("task#{i}", double("task")) }

      registry.clear

      expect(registry.empty?).to be true
    end
  end

  describe "#each" do
    it "iterates over name-task pairs" do
      registry = described_class.new
      task1 = double("task1")
      task2 = double("task2")
      registry.register("task1", task1)
      registry.register("task2", task2)

      pairs = []
      registry.each { |name, task| pairs << [name, task] }

      expect(pairs).to contain_exactly(["task1", task1], ["task2", task2])
    end
  end

  describe "#filter" do
    it "returns tasks matching pattern" do
      registry = described_class.new
      registry.register("tasks.math.add", double("task"))
      registry.register("tasks.math.multiply", double("task"))
      registry.register("tasks.string.concat", double("task"))

      result = registry.filter(/math/)

      expect(result.keys).to contain_exactly("tasks.math.add", "tasks.math.multiply")
    end
  end

  describe "#by_prefix" do
    it "returns tasks with given prefix" do
      registry = described_class.new
      registry.register("math.add", double("task"))
      registry.register("math.multiply", double("task"))
      registry.register("string.concat", double("task"))

      result = registry.by_prefix("math")

      expect(result.keys).to contain_exactly("math.add", "math.multiply")
    end
  end
end
