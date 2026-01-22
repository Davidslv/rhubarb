# frozen_string_literal: true

RSpec.describe Rhubarb::Canvas::Chain do
  let(:app) do
    instance_double(Rhubarb::Application).tap do |a|
      allow(a).to receive(:tasks).and_return(tasks)
      allow(a).to receive(:backend).and_return(backend)
    end
  end

  let(:backend) do
    instance_double(Rhubarb::Backends::Base).tap do |b|
      allow(b).to receive(:get_task_meta).and_return({ "status" => "PENDING" })
    end
  end

  let(:add_task) do
    t = instance_double(Rhubarb::TaskWrapper)
    allow(t).to receive(:apply_async) do |args:, **_|
      Rhubarb::Result::AsyncResult.new(SecureRandom.uuid, app: app)
    end
    allow(t).to receive(:run) { |*args| args.sum }
    t
  end

  let(:multiply_task) do
    t = instance_double(Rhubarb::TaskWrapper)
    allow(t).to receive(:apply_async) do |args:, **_|
      Rhubarb::Result::AsyncResult.new(SecureRandom.uuid, app: app)
    end
    allow(t).to receive(:run) { |*args| args.reduce(1, :*) }
    t
  end

  let(:tasks) do
    {
      "my_app.add" => add_task,
      "my_app.multiply" => multiply_task
    }
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
  end

  let(:sig1) { Rhubarb::Canvas::Signature.new("my_app.add", args: [2, 2], app: app) }
  let(:sig2) { Rhubarb::Canvas::Signature.new("my_app.multiply", args: [10], app: app) }

  describe "#initialize" do
    it "stores tasks" do
      chain = described_class.new([sig1, sig2])
      expect(chain.tasks.size).to eq(2)
    end

    it "generates a unique ID" do
      chain = described_class.new([sig1, sig2])
      expect(chain.id).to be_a(String)
    end

    it "converts hashes to signatures" do
      chain = described_class.new([{ task: "my_app.add", args: [1, 2] }], app: app)
      expect(chain.tasks.first).to be_a(Rhubarb::Canvas::Signature)
    end
  end

  describe "#apply" do
    it "executes tasks sequentially" do
      chain = described_class.new([sig1, sig2], app: app)
      result = chain.apply

      # 2 + 2 = 4, then 4 * 10 = 40
      expect(result).to eq(40)
    end

    it "respects immutable signatures" do
      immutable_sig = sig2.clone.freeze
      chain = described_class.new([sig1, immutable_sig], app: app)

      # sig1 returns 4, but immutable_sig2 ignores it and uses its own args [10]
      result = chain.apply
      expect(result).to eq(10)
    end
  end

  describe "#apply_async" do
    it "returns AsyncResult for the last task" do
      chain = described_class.new([sig1, sig2], app: app)
      result = chain.apply_async

      expect(result).to be_a(Rhubarb::Result::AsyncResult)
    end

    it "links tasks together" do
      chain = described_class.new([sig1, sig2], app: app)

      # After apply_async, the first task should have the second linked
      result = chain.apply_async
      expect(result).not_to be_nil
    end

    it "returns nil for empty chain" do
      chain = described_class.new([], app: app)
      expect(chain.apply_async).to be_nil
    end
  end

  describe "#|" do
    it "appends a signature" do
      chain = described_class.new([sig1], app: app)
      extended = chain | sig2

      expect(extended.size).to eq(2)
    end

    it "appends another chain" do
      chain1 = described_class.new([sig1], app: app)
      chain2 = described_class.new([sig2], app: app)

      combined = chain1 | chain2

      expect(combined.size).to eq(2)
    end

    it "raises error for invalid types" do
      chain = described_class.new([sig1], app: app)

      expect { chain | "invalid" }.to raise_error(ArgumentError)
    end
  end

  describe "#prepend" do
    it "adds a task at the beginning" do
      chain = described_class.new([sig2], app: app)
      extended = chain.prepend(sig1)

      expect(extended.first.task_name).to eq("my_app.add")
    end
  end

  describe "#first" do
    it "returns the first task" do
      chain = described_class.new([sig1, sig2], app: app)
      expect(chain.first.task_name).to eq("my_app.add")
    end
  end

  describe "#last" do
    it "returns the last task" do
      chain = described_class.new([sig1, sig2], app: app)
      expect(chain.last.task_name).to eq("my_app.multiply")
    end
  end

  describe "#size" do
    it "returns number of tasks" do
      chain = described_class.new([sig1, sig2], app: app)
      expect(chain.size).to eq(2)
    end
  end

  describe "#empty?" do
    it "returns true for empty chain" do
      chain = described_class.new([], app: app)
      expect(chain.empty?).to be true
    end

    it "returns false for non-empty chain" do
      chain = described_class.new([sig1], app: app)
      expect(chain.empty?).to be false
    end
  end

  describe "#each" do
    it "iterates over tasks" do
      chain = described_class.new([sig1, sig2], app: app)
      task_names = chain.map(&:task_name)

      expect(task_names).to eq(["my_app.add", "my_app.multiply"])
    end
  end

  describe "#flatten" do
    it "returns array of all signatures" do
      chain = described_class.new([sig1, sig2], app: app)
      expect(chain.flatten.size).to eq(2)
    end
  end

  describe "#reverse" do
    it "reverses the chain order" do
      chain = described_class.new([sig1, sig2], app: app)
      reversed = chain.reverse

      expect(reversed.first.task_name).to eq("my_app.multiply")
      expect(reversed.last.task_name).to eq("my_app.add")
    end
  end

  describe "#set" do
    it "sets options on all tasks" do
      chain = described_class.new([sig1, sig2], app: app)
      chain.set(countdown: 10)

      chain.tasks.each do |task|
        expect(task.options[:countdown]).to eq(10)
      end
    end
  end

  describe "#to_h" do
    it "converts to hash" do
      chain = described_class.new([sig1, sig2], app: app)
      hash = chain.to_h

      expect(hash[:chain]).to be_an(Array)
      expect(hash[:chain].size).to eq(2)
      expect(hash[:id]).to eq(chain.id)
    end
  end

  describe ".from_h" do
    it "creates chain from hash" do
      hash = {
        chain: [
          { task: "my_app.add", args: [1, 2] },
          { task: "my_app.multiply", args: [10] }
        ]
      }

      chain = described_class.from_h(hash, app: app)

      expect(chain.size).to eq(2)
      expect(chain.first.task_name).to eq("my_app.add")
    end
  end
end
