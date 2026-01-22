# frozen_string_literal: true

RSpec.describe Rhubarb::Canvas::Signature do
  let(:backend) do
    instance_double(Rhubarb::Backends::Base).tap do |b|
      allow(b).to receive(:get_task_meta).and_return({ "status" => "PENDING" })
    end
  end

  let(:task) do
    t = instance_double(Rhubarb::TaskWrapper)
    allow(t).to receive(:apply_async) do |**opts|
      Rhubarb::Result::AsyncResult.new(opts[:task_id] || "task-123", app: app)
    end
    allow(t).to receive(:run) { |*args| args.sum }
    t
  end

  let(:app) do
    a = instance_double(Rhubarb::Application)
    allow(a).to receive(:tasks).and_return({ "my_app.add" => task, "my_app.log" => task, "my_app.handle_error" => task, "my_app.multiply" => task })
    allow(a).to receive(:backend).and_return(backend)
    a
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
  end

  describe "#initialize" do
    it "stores task_name" do
      sig = described_class.new("my_app.add")
      expect(sig.task_name).to eq("my_app.add")
    end

    it "stores args" do
      sig = described_class.new("my_app.add", args: [1, 2])
      expect(sig.args).to eq([1, 2])
    end

    it "stores kwargs" do
      sig = described_class.new("my_app.add", kwargs: { x: 10 })
      expect(sig.kwargs).to eq({ x: 10 })
    end

    it "generates a unique ID" do
      sig = described_class.new("my_app.add")
      expect(sig.id).to be_a(String)
      expect(sig.id.length).to eq(36) # UUID length
    end

    it "stores options" do
      sig = described_class.new("my_app.add", countdown: 10)
      expect(sig.options[:countdown]).to eq(10)
    end
  end

  describe "#set" do
    it "sets options" do
      sig = described_class.new("my_app.add")
      sig.set(countdown: 10, expires: 3600)
      expect(sig.options[:countdown]).to eq(10)
      expect(sig.options[:expires]).to eq(3600)
    end

    it "returns self for chaining" do
      sig = described_class.new("my_app.add")
      expect(sig.set(countdown: 10)).to eq(sig)
    end
  end

  describe "#apply_async" do
    it "calls task.apply_async with merged args" do
      sig = described_class.new("my_app.add", args: [1, 2], app: app)

      expect(task).to receive(:apply_async).with(
        hash_including(args: [1, 2, 3], kwargs: {}, task_id: sig.id)
      )

      sig.apply_async(args: [3])
    end

    it "raises UnknownTaskError for unregistered tasks" do
      allow(app).to receive(:tasks).and_return({})
      sig = described_class.new("unknown.task", app: app)

      expect { sig.apply_async }.to raise_error(Rhubarb::UnknownTaskError)
    end
  end

  describe "#delay" do
    it "calls apply_async with args" do
      sig = described_class.new("my_app.add", args: [1, 2], app: app)

      expect(task).to receive(:apply_async)

      sig.delay(3)
    end
  end

  describe "#apply" do
    it "executes the task synchronously" do
      sig = described_class.new("my_app.add", args: [1, 2], app: app)

      result = sig.apply(args: [3])
      expect(result).to eq(6) # 1 + 2 + 3
    end
  end

  describe "#link" do
    it "adds a callback" do
      sig = described_class.new("my_app.add", app: app)
      callback = described_class.new("my_app.log", app: app)

      sig.link(callback)

      expect(sig.callbacks).to include(callback)
    end

    it "returns self for chaining" do
      sig = described_class.new("my_app.add", app: app)
      callback = described_class.new("my_app.log", app: app)

      expect(sig.link(callback)).to eq(sig)
    end
  end

  describe "#link_error" do
    it "adds an errback" do
      sig = described_class.new("my_app.add", app: app)
      errback = described_class.new("my_app.handle_error", app: app)

      sig.link_error(errback)

      expect(sig.errbacks).to include(errback)
    end
  end

  describe "#|" do
    it "creates a chain with another signature" do
      sig1 = described_class.new("my_app.add", args: [1, 2], app: app)
      sig2 = described_class.new("my_app.multiply", args: [10], app: app)

      chain = sig1 | sig2

      expect(chain).to be_a(Rhubarb::Canvas::Chain)
      expect(chain.size).to eq(2)
    end
  end

  describe "#clone" do
    it "creates a copy with new ID" do
      sig = described_class.new("my_app.add", args: [1, 2], app: app)
      clone = sig.clone

      expect(clone.task_name).to eq(sig.task_name)
      expect(clone.args).to eq(sig.args)
      expect(clone.id).not_to eq(sig.id)
    end

    it "allows overriding args" do
      sig = described_class.new("my_app.add", args: [1, 2], app: app)
      clone = sig.clone(args: [3, 4])

      expect(clone.args).to eq([3, 4])
    end
  end

  describe "#si" do
    it "creates an immutable signature" do
      sig = described_class.new("my_app.add", args: [1, 2], app: app)
      immutable = sig.si(3)

      expect(immutable.immutable?).to be true
      expect(immutable.args).to eq([1, 2, 3])
    end
  end

  describe "#s" do
    it "creates a clone with additional args" do
      sig = described_class.new("my_app.add", args: [1], app: app)
      partial = sig.s(2, 3)

      expect(partial.args).to eq([1, 2, 3])
      expect(partial.id).not_to eq(sig.id)
    end
  end

  describe "#freeze" do
    it "makes the signature immutable" do
      sig = described_class.new("my_app.add", app: app)

      expect(sig.immutable?).to be false
      sig.freeze
      expect(sig.immutable?).to be true
    end
  end

  describe "#to_h" do
    it "converts to hash" do
      sig = described_class.new("my_app.add", args: [1, 2], kwargs: { x: 10 }, app: app)
      hash = sig.to_h

      expect(hash[:task]).to eq("my_app.add")
      expect(hash[:args]).to eq([1, 2])
      expect(hash[:kwargs]).to eq({ x: 10 })
    end

    it "includes callbacks and errbacks" do
      sig = described_class.new("my_app.add", app: app)
      callback = described_class.new("my_app.log", app: app)
      errback = described_class.new("my_app.handle_error", app: app)

      sig.link(callback).link_error(errback)
      hash = sig.to_h

      expect(hash[:callbacks]).to be_an(Array)
      expect(hash[:errbacks]).to be_an(Array)
    end
  end

  describe ".from_h" do
    it "creates signature from hash" do
      hash = { task: "my_app.add", args: [1, 2], kwargs: { x: 10 } }
      sig = described_class.from_h(hash, app: app)

      expect(sig.task_name).to eq("my_app.add")
      expect(sig.args).to eq([1, 2])
      expect(sig.kwargs).to eq({ x: 10 })
    end

    it "handles string keys" do
      hash = { "task" => "my_app.add", "args" => [1, 2] }
      sig = described_class.from_h(hash, app: app)

      expect(sig.task_name).to eq("my_app.add")
    end
  end

  describe "#task" do
    it "returns the underlying task" do
      sig = described_class.new("my_app.add", app: app)

      expect(sig.task).to eq(task)
    end
  end

  describe "#flatten" do
    it "returns array containing self" do
      sig = described_class.new("my_app.add", app: app)

      expect(sig.flatten).to eq([sig])
    end
  end
end
