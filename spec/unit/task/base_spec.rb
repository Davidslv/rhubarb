# frozen_string_literal: true

RSpec.describe Rhubarb::Task::Base do
  let(:test_app) do
    Rhubarb::Application.new("test_app", task_always_eager: true)
  end

  before do
    # Create a fresh class for each test
    stub_const("TestTasks", Class.new do
      include Rhubarb::Task::Base
    end,)
    TestTasks.rhubarb_app = test_app
  end

  describe ".task with def" do
    it "registers a method as a task" do
      TestTasks.class_eval do
        task def add(x, y)
          x + y
        end
      end

      expect(TestTasks.rhubarb_tasks[:add]).to be_a(Rhubarb::TaskWrapper)
    end

    it "registers task with fully qualified name" do
      TestTasks.class_eval do
        task def add(x, y)
          x + y
        end
      end

      expect(test_app.tasks.registered?("TestTasks.add")).to be true
    end

    it "can be called via class method" do
      TestTasks.class_eval do
        task def add(x, y)
          x + y
        end
      end

      result = TestTasks.add.delay(2, 3)
      expect(result.get).to eq(5)
    end
  end

  describe ".task with block" do
    it "registers a block as a task" do
      TestTasks.class_eval do
        task(:multiply) { |x, y| x * y }
      end

      result = TestTasks.multiply.delay(3, 4)
      expect(result.get).to eq(12)
    end
  end

  describe ".task with options" do
    it "passes options to the task wrapper" do
      TestTasks.class_eval do
        task :slow_task, max_retries: 5, rate_limit: "10/m" do |x|
          x * 2
        end
      end

      task = TestTasks.rhubarb_tasks[:slow_task]
      expect(task.options[:max_retries]).to eq(5)
      expect(task.options[:rate_limit]).to eq("10/m")
    end
  end

  describe ".task with bind: true" do
    it "passes task wrapper as first argument" do
      TestTasks.class_eval do
        task :bound_task, bind: true do |self_task, x|
          "#{self_task.name}: #{x}"
        end
      end

      result = TestTasks.bound_task.delay(42)
      expect(result.get).to eq("TestTasks.bound_task: 42")
    end
  end

  describe ".[]" do
    it "returns task by name" do
      TestTasks.class_eval do
        task def add(x, y)
          x + y
        end
      end

      expect(TestTasks[:add]).to eq(TestTasks.rhubarb_tasks[:add])
    end

    it "raises error for unknown task" do
      expect { TestTasks[:unknown] }.to raise_error(Rhubarb::TaskNotFoundError)
    end
  end

  describe "instance methods" do
    describe "#request" do
      it "returns nil outside task execution" do
        TestTasks.class_eval do
          task def get_request
            request
          end
        end

        instance = TestTasks.new
        expect(instance.request).to be_nil
      end
    end
  end
end

RSpec.describe Rhubarb::Task::Context do
  describe "#initialize" do
    it "sets task_id and task_name" do
      context = described_class.new(task_id: "abc123", task_name: "tasks.add")

      expect(context.task_id).to eq("abc123")
      expect(context.id).to eq("abc123")
      expect(context.task_name).to eq("tasks.add")
      expect(context.name).to eq("tasks.add")
    end

    it "defaults args and kwargs to empty" do
      context = described_class.new(task_id: "abc123", task_name: "tasks.add")

      expect(context.args).to eq([])
      expect(context.kwargs).to eq({})
    end

    it "defaults retries to 0" do
      context = described_class.new(task_id: "abc123", task_name: "tasks.add")

      expect(context.retries).to eq(0)
    end
  end

  describe "#is_retry?" do
    it "returns false when retries is 0" do
      context = described_class.new(task_id: "abc123", task_name: "tasks.add", retries: 0)

      expect(context.is_retry?).to be false
    end

    it "returns true when retries > 0" do
      context = described_class.new(task_id: "abc123", task_name: "tasks.add", retries: 1)

      expect(context.is_retry?).to be true
    end
  end

  describe "#is_root?" do
    it "returns true when root_id equals task_id" do
      context = described_class.new(task_id: "abc123", task_name: "tasks.add")

      expect(context.is_root?).to be true
    end

    it "returns false when root_id differs" do
      context = described_class.new(
        task_id: "child123",
        task_name: "tasks.add",
        root_id: "parent123",
      )

      expect(context.is_root?).to be false
    end
  end

  describe "#child" do
    it "creates a child context" do
      parent = described_class.new(
        task_id: "parent123",
        task_name: "tasks.parent",
        headers: { "correlation_id" => "xyz" },
      )

      child = parent.child(task_id: "child456", task_name: "tasks.child")

      expect(child.task_id).to eq("child456")
      expect(child.parent_id).to eq("parent123")
      expect(child.root_id).to eq("parent123")
      expect(child.headers["correlation_id"]).to eq("xyz")
      expect(child.called_directly).to be false
    end
  end

  describe "#to_h" do
    it "returns all attributes as a hash" do
      context = described_class.new(
        task_id: "abc123",
        task_name: "tasks.add",
        args: [1, 2],
        kwargs: { key: "value" },
      )

      hash = context.to_h

      expect(hash[:task_id]).to eq("abc123")
      expect(hash[:task_name]).to eq("tasks.add")
      expect(hash[:args]).to eq([1, 2])
      expect(hash[:kwargs]).to eq({ key: "value" })
    end
  end

  describe "#with" do
    it "creates a new context with updated attributes" do
      context = described_class.new(task_id: "abc123", task_name: "tasks.add", retries: 0)

      updated = context.with(retries: 1)

      expect(context.retries).to eq(0) # Original unchanged
      expect(updated.retries).to eq(1)
      expect(updated.task_id).to eq("abc123")
    end
  end
end

RSpec.describe Rhubarb::Task::Options do
  describe ".merge" do
    it "merges user options with defaults" do
      result = described_class.merge(max_retries: 5)

      expect(result[:max_retries]).to eq(5)
      expect(result[:default_retry_delay]).to eq(180) # Default
    end
  end

  describe ".validate!" do
    it "raises for invalid max_retries" do
      expect do
        described_class.validate!(max_retries: "not a number")
      end.to raise_error(Rhubarb::ConfigurationError)
    end

    it "raises when soft_time_limit > time_limit" do
      expect do
        described_class.validate!(soft_time_limit: 60, time_limit: 30)
      end.to raise_error(Rhubarb::ConfigurationError)
    end

    it "raises for invalid rate_limit format" do
      expect do
        described_class.validate!(rate_limit: "invalid")
      end.to raise_error(Rhubarb::ConfigurationError)
    end

    it "accepts valid options" do
      result = described_class.validate!(
        max_retries: 3,
        rate_limit: "10/m",
        time_limit: 60,
        soft_time_limit: 30,
      )

      expect(result[:max_retries]).to eq(3)
    end
  end

  describe ".parse_rate_limit" do
    it "parses per-second rate" do
      result = described_class.parse_rate_limit("10/s")

      expect(result).to eq({ limit: 10, period: 1 })
    end

    it "parses per-minute rate" do
      result = described_class.parse_rate_limit("60/m")

      expect(result).to eq({ limit: 60, period: 60 })
    end

    it "parses per-hour rate" do
      result = described_class.parse_rate_limit("100/h")

      expect(result).to eq({ limit: 100, period: 3600 })
    end

    it "parses per-day rate" do
      result = described_class.parse_rate_limit("1000/d")

      expect(result).to eq({ limit: 1000, period: 86_400 })
    end

    it "handles integer as per-second" do
      result = described_class.parse_rate_limit(10)

      expect(result).to eq({ limit: 10, period: 1 })
    end

    it "returns nil for nil input" do
      expect(described_class.parse_rate_limit(nil)).to be_nil
    end
  end
end
