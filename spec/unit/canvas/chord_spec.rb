# frozen_string_literal: true

RSpec.describe Rhubarb::Canvas::Chord do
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
    allow(t).to receive(:run) { |*args| args.flatten.sum }
    t
  end

  let(:sum_task) do
    t = instance_double(Rhubarb::TaskWrapper)
    allow(t).to receive(:apply_async) do |args:, **_|
      Rhubarb::Result::AsyncResult.new(SecureRandom.uuid, app: app)
    end
    allow(t).to receive(:run) { |*args| Array(args.first).sum }
    t
  end

  let(:tasks) do
    {
      "my_app.add" => add_task,
      "my_app.sum" => sum_task
    }
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
  end

  let(:sig1) { Rhubarb::Canvas::Signature.new("my_app.add", args: [1, 1], app: app) }
  let(:sig2) { Rhubarb::Canvas::Signature.new("my_app.add", args: [2, 2], app: app) }
  let(:callback) { Rhubarb::Canvas::Signature.new("my_app.sum", app: app) }
  let(:group) { Rhubarb::Canvas::Group.new([sig1, sig2], app: app) }

  describe "#initialize" do
    it "stores header and body" do
      chord = described_class.new(group, callback)

      expect(chord.header).to be_a(Rhubarb::Canvas::Group)
      expect(chord.body).to be_a(Rhubarb::Canvas::Signature)
    end

    it "generates a unique ID" do
      chord = described_class.new(group, callback)
      expect(chord.id).to be_a(String)
    end

    it "accepts array as header" do
      chord = described_class.new([sig1, sig2], callback, app: app)
      expect(chord.header).to be_a(Rhubarb::Canvas::Group)
      expect(chord.header.size).to eq(2)
    end

    it "sets chord_size on body" do
      chord = described_class.new(group, callback)
      expect(chord.body.chord_size).to eq(2)
    end
  end

  describe "#apply" do
    it "executes header tasks and passes results to callback" do
      chord = described_class.new(group, callback, app: app)
      result = chord.apply

      # sig1 = 2, sig2 = 4, sum([2, 4]) = 6
      expect(result).to eq(6)
    end
  end

  describe "#apply_async" do
    it "returns AsyncResult for the callback" do
      chord = described_class.new(group, callback, app: app)
      result = chord.apply_async

      expect(result).to be_a(Rhubarb::Result::AsyncResult)
    end

    it "dispatches header tasks with chord info" do
      chord = described_class.new(group, callback, app: app)

      # Verify tasks are dispatched
      expect(add_task).to receive(:apply_async).twice
      chord.apply_async
    end

    it "saves group to backend" do
      chord = described_class.new(group, callback, app: app)

      expect(backend).to receive(:save_group)
      chord.apply_async
    end
  end

  describe "#|" do
    it "chains another task after the callback" do
      multiply = Rhubarb::Canvas::Signature.new("my_app.multiply", app: app)
      chord = described_class.new(group, callback, app: app)

      extended = chord | multiply

      expect(extended.body.callbacks).to include(multiply)
    end
  end

  describe "#set" do
    it "sets options on the callback" do
      chord = described_class.new(group, callback, app: app)
      chord.set(countdown: 10)

      expect(chord.body.options[:countdown]).to eq(10)
    end
  end

  describe "#set_header" do
    it "sets options on all header tasks" do
      chord = described_class.new(group, callback, app: app)
      chord.set_header(queue: "high_priority")

      chord.header.tasks.each do |task|
        expect(task.options[:queue]).to eq("high_priority")
      end
    end
  end

  describe "#size" do
    it "returns total tasks (header + callback)" do
      chord = described_class.new(group, callback, app: app)
      expect(chord.size).to eq(3) # 2 header + 1 callback
    end
  end

  describe "#header_size" do
    it "returns number of header tasks" do
      chord = described_class.new(group, callback, app: app)
      expect(chord.header_size).to eq(2)
    end
  end

  describe "#add_to_header" do
    it "adds a task to the header" do
      chord = described_class.new(group, callback, app: app)
      sig3 = Rhubarb::Canvas::Signature.new("my_app.add", args: [3, 3], app: app)

      chord.add_to_header(sig3)

      expect(chord.header.size).to eq(3)
      expect(chord.body.chord_size).to eq(3) # Updated
    end
  end

  describe "#flatten" do
    it "returns all signatures" do
      chord = described_class.new(group, callback, app: app)
      signatures = chord.flatten

      expect(signatures.size).to eq(3)
    end
  end

  describe "#to_h" do
    it "converts to hash" do
      chord = described_class.new(group, callback, app: app)
      hash = chord.to_h

      expect(hash[:chord]).to be_a(Hash)
      expect(hash[:chord][:header]).to be_a(Hash)
      expect(hash[:chord][:body]).to be_a(Hash)
      expect(hash[:id]).to eq(chord.id)
    end
  end

  describe ".from_h" do
    it "creates chord from hash" do
      hash = {
        chord: {
          header: {
            group: [
              { task: "my_app.add", args: [1, 1] },
              { task: "my_app.add", args: [2, 2] }
            ]
          },
          body: {
            task: "my_app.sum",
            args: []
          }
        }
      }

      chord = described_class.from_h(hash, app: app)

      expect(chord.header.size).to eq(2)
      expect(chord.body.task_name).to eq("my_app.sum")
    end
  end
end
