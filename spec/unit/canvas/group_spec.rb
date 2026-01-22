# frozen_string_literal: true

RSpec.describe Rhubarb::Canvas::Group do
  let(:app) do
    instance_double(Rhubarb::Application).tap do |a|
      allow(a).to receive(:tasks).and_return(tasks)
      allow(a).to receive(:backend).and_return(backend)
    end
  end

  let(:backend) do
    instance_double(Rhubarb::Backends::Base).tap do |b|
      allow(b).to receive(:get_task_meta).and_return({ "status" => "PENDING" })
      allow(b).to receive(:save_group)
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

  let(:tasks) { { "my_app.add" => add_task } }

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
  end

  let(:sig1) { Rhubarb::Canvas::Signature.new("my_app.add", args: [1, 1], app: app) }
  let(:sig2) { Rhubarb::Canvas::Signature.new("my_app.add", args: [2, 2], app: app) }
  let(:sig3) { Rhubarb::Canvas::Signature.new("my_app.add", args: [3, 3], app: app) }

  describe "#initialize" do
    it "stores tasks" do
      group = described_class.new([sig1, sig2])
      expect(group.tasks.size).to eq(2)
    end

    it "generates a unique ID" do
      group = described_class.new([sig1, sig2])
      expect(group.id).to be_a(String)
    end

    it "converts hashes to signatures" do
      group = described_class.new([{ task: "my_app.add", args: [1, 2] }], app: app)
      expect(group.tasks.first).to be_a(Rhubarb::Canvas::Signature)
    end
  end

  describe "#apply" do
    it "executes all tasks and returns results" do
      group = described_class.new([sig1, sig2, sig3], app: app)
      results = group.apply

      expect(results).to eq([2, 4, 6]) # 1+1, 2+2, 3+3
    end

    it "returns empty array for empty group" do
      group = described_class.new([], app: app)
      expect(group.apply).to eq([])
    end
  end

  describe "#apply_async" do
    it "returns GroupResult" do
      group = described_class.new([sig1, sig2], app: app)
      result = group.apply_async

      expect(result).to be_a(Rhubarb::Result::GroupResult)
      expect(result.size).to eq(2)
    end

    it "saves group to backend" do
      group = described_class.new([sig1, sig2], app: app)

      expect(backend).to receive(:save_group)
      group.apply_async
    end

    it "returns empty GroupResult for empty group" do
      group = described_class.new([], app: app)
      result = group.apply_async

      expect(result.size).to eq(0)
    end
  end

  describe "#|" do
    it "creates a chord with a callback" do
      sum_task = instance_double(Rhubarb::TaskWrapper)
      allow(tasks).to receive(:[]).with("my_app.sum").and_return(sum_task)

      group = described_class.new([sig1, sig2], app: app)
      callback = Rhubarb::Canvas::Signature.new("my_app.sum", app: app)

      chord = group | callback

      expect(chord).to be_a(Rhubarb::Canvas::Chord)
      expect(chord.header).to eq(group)
      expect(chord.body.task_name).to eq("my_app.sum")
    end
  end

  describe "#skew" do
    it "distributes countdown times across tasks" do
      group = described_class.new([sig1, sig2, sig3], app: app)
      group.skew(step: 1.0)

      expect(group.tasks[0].options[:countdown]).to eq(0.0)
      expect(group.tasks[1].options[:countdown]).to eq(1.0)
      expect(group.tasks[2].options[:countdown]).to eq(2.0)
    end

    it "respects max delay" do
      group = described_class.new([sig1, sig2, sig3], app: app)
      group.skew(step: 5.0, max: 8.0)

      expect(group.tasks[0].options[:countdown]).to eq(0.0)
      expect(group.tasks[1].options[:countdown]).to eq(5.0)
      expect(group.tasks[2].options[:countdown]).to eq(8.0) # capped at max
    end
  end

  describe "#size" do
    it "returns number of tasks" do
      group = described_class.new([sig1, sig2], app: app)
      expect(group.size).to eq(2)
    end
  end

  describe "#empty?" do
    it "returns true for empty group" do
      group = described_class.new([], app: app)
      expect(group.empty?).to be true
    end

    it "returns false for non-empty group" do
      group = described_class.new([sig1], app: app)
      expect(group.empty?).to be false
    end
  end

  describe "#each" do
    it "iterates over tasks" do
      group = described_class.new([sig1, sig2], app: app)
      count = 0
      group.each { count += 1 }
      expect(count).to eq(2)
    end
  end

  describe "#[]" do
    it "returns task by index" do
      group = described_class.new([sig1, sig2], app: app)
      expect(group[0]).to eq(sig1)
      expect(group[1]).to eq(sig2)
    end
  end

  describe "#add" do
    it "adds a task to the group" do
      group = described_class.new([sig1], app: app)
      group.add(sig2)

      expect(group.size).to eq(2)
    end

    it "supports << operator" do
      group = described_class.new([sig1], app: app)
      group << sig2

      expect(group.size).to eq(2)
    end
  end

  describe "#+" do
    it "concatenates two groups" do
      group1 = described_class.new([sig1], app: app)
      group2 = described_class.new([sig2, sig3], app: app)

      combined = group1 + group2

      expect(combined.size).to eq(3)
    end
  end

  describe "#set" do
    it "sets options on all tasks" do
      group = described_class.new([sig1, sig2], app: app)
      group.set(queue: "high_priority")

      group.tasks.each do |task|
        expect(task.options[:queue]).to eq("high_priority")
      end
    end
  end

  describe "#flatten" do
    it "returns array of all signatures" do
      group = described_class.new([sig1, sig2], app: app)
      expect(group.flatten.size).to eq(2)
    end
  end

  describe "#to_h" do
    it "converts to hash" do
      group = described_class.new([sig1, sig2], app: app)
      hash = group.to_h

      expect(hash[:group]).to be_an(Array)
      expect(hash[:group].size).to eq(2)
      expect(hash[:id]).to eq(group.id)
    end
  end

  describe ".from_h" do
    it "creates group from hash" do
      hash = {
        group: [
          { task: "my_app.add", args: [1, 1] },
          { task: "my_app.add", args: [2, 2] }
        ]
      }

      group = described_class.from_h(hash, app: app)

      expect(group.size).to eq(2)
    end
  end
end
