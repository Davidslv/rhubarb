# frozen_string_literal: true

RSpec.describe Rhubarb::Application do
  describe "#initialize" do
    it "creates an application with default name" do
      app = described_class.new

      expect(app.main).to eq("rhubarb")
    end

    it "creates an application with custom name" do
      app = described_class.new("myapp")

      expect(app.main).to eq("myapp")
    end

    it "accepts configuration options" do
      app = described_class.new(broker_url: "amqp://localhost")

      expect(app.config[:broker_url]).to eq("amqp://localhost")
    end
  end

  describe "#configure" do
    it "yields the configuration object" do
      app = described_class.new

      app.configure do |config|
        config.broker_url = "amqp://localhost"
        config.result_backend = "redis://localhost"
      end

      expect(app.config[:broker_url]).to eq("amqp://localhost")
      expect(app.config[:result_backend]).to eq("redis://localhost")
    end

    it "returns self for chaining" do
      app = described_class.new

      result = app.configure { |c| c.broker_url = "amqp://localhost" }

      expect(result).to eq(app)
    end
  end

  describe "#task" do
    it "registers a task with a block" do
      app = described_class.new("test")

      app.task(:add) { |x, y| x + y }

      expect(app.tasks.registered?("test.add")).to be true
    end

    it "returns a TaskWrapper" do
      app = described_class.new("test")

      result = app.task(:add) { |x, y| x + y }

      expect(result).to be_a(Rhubarb::TaskWrapper)
    end

    it "can execute the task" do
      app = described_class.new("test")
      app.task(:add) { |x, y| x + y }

      result = app.tasks["test.add"].call(2, 3)

      expect(result).to eq(5)
    end
  end

  describe "#finalize!" do
    it "validates configuration" do
      app = described_class.new
      app.config[:task_serializer] = :invalid

      expect { app.finalize! }.to raise_error(Rhubarb::ConfigurationError)
    end

    it "sets finalized flag" do
      app = described_class.new

      app.finalize!

      expect(app.finalized?).to be true
    end

    it "is idempotent" do
      app = described_class.new
      call_count = 0
      allow(app.config).to receive(:validate!) {
        call_count += 1
        app.config
      }

      app.finalize!
      app.finalize!

      expect(call_count).to eq(1)
    end
  end

  describe "#broker_url" do
    it "returns the configured broker URL" do
      app = described_class.new(broker_url: "amqp://localhost")

      expect(app.broker_url).to eq("amqp://localhost")
    end
  end

  describe "#result_backend" do
    it "returns the configured result backend" do
      app = described_class.new(result_backend: "redis://localhost")

      expect(app.result_backend).to eq("redis://localhost")
    end
  end

  describe "#task_always_eager?" do
    it "returns false by default" do
      app = described_class.new

      expect(app.task_always_eager?).to be false
    end

    it "returns true when configured" do
      app = described_class.new(task_always_eager: true)

      expect(app.task_always_eager?).to be true
    end
  end

  describe "#signature" do
    it "creates a signature for a task" do
      app = described_class.new("test")
      app.task(:add) { |x, y| x + y }

      sig = app.signature("test.add", args: [2, 3])

      expect(sig).to be_a(Rhubarb::Canvas::Signature)
      expect(sig.task_name).to eq("test.add")
    end
  end
end

RSpec.describe Rhubarb::TaskWrapper do
  let(:app) { Rhubarb::Application.new("test", task_always_eager: true) }

  describe "#call and #run" do
    it "executes the task" do
      task = described_class.new("test.add", app: app) { |x, y| x + y }

      expect(task.call(2, 3)).to eq(5)
      expect(task.run(2, 3)).to eq(5)
    end

    it "passes self when bind: true" do
      task = described_class.new("test.add", app: app, bind: true) { |self_task, _x| self_task.name }

      expect(task.call(1)).to eq("test.add")
    end
  end

  describe "#delay" do
    it "executes eagerly when task_always_eager" do
      task = described_class.new("test.add", app: app) { |x, y| x + y }

      result = task.delay(2, 3)

      expect(result).to be_a(Rhubarb::Result::EagerResult)
      expect(result.get).to eq(5)
    end
  end

  describe "#apply_async" do
    context "with eager execution" do
      it "returns EagerResult with success" do
        task = described_class.new("test.add", app: app) { |x, y| x + y }

        result = task.apply_async(args: [2, 3])

        expect(result.successful?).to be true
        expect(result.get).to eq(5)
      end

      it "returns EagerResult with failure" do
        app.config[:task_eager_propagates] = false
        task = described_class.new("test.fail", app: app) { raise "error" }

        result = task.apply_async(args: [])

        expect(result.failed?).to be true
        expect(result.result).to be_a(RuntimeError)
      end

      it "propagates errors when configured" do
        app.config[:task_eager_propagates] = true
        task = described_class.new("test.fail", app: app) { raise "error" }

        expect { task.apply_async(args: []) }.to raise_error(RuntimeError, "error")
      end
    end
  end

  describe "#s" do
    it "creates a signature" do
      task = described_class.new("test.add", app: app) { |x, y| x + y }

      sig = task.s(2, 3)

      expect(sig).to be_a(Rhubarb::Canvas::Signature)
      expect(sig.args).to eq([2, 3])
    end
  end

  describe "#request" do
    it "returns nil outside task execution" do
      task = described_class.new("test.add", app: app) { |x, y| x + y }

      expect(task.request).to be_nil
    end

    it "returns context during execution" do
      captured_request = nil
      task = described_class.new("test.add", app: app, bind: true) do |self_task, x|
        captured_request = self_task.request
        x
      end

      task.apply_async(args: [42])

      expect(captured_request).to be_a(Rhubarb::Task::Context)
      expect(captured_request.task_name).to eq("test.add")
    end
  end

  describe "#retry" do
    it "raises Retry exception" do
      task = described_class.new("test.add", app: app) { |x, y| x + y }

      expect { task.retry(countdown: 60) }.to raise_error(Rhubarb::Retry)
    end
  end
end
