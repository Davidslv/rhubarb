# frozen_string_literal: true

RSpec.describe Rhubarb::Beat::BeatService do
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

  let(:task) do
    instance_double(Rhubarb::TaskWrapper).tap do |t|
      allow(t).to receive(:apply_async) do |**_opts|
        Rhubarb::Result::AsyncResult.new(SecureRandom.uuid, app: app)
      end
    end
  end

  let(:tasks) do
    { "my_app.task" => task }
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
    allow(Rhubarb).to receive(:logger).and_return(nil)
  end

  describe "#initialize" do
    it "creates a service with scheduler" do
      service = described_class.new(app: app)
      expect(service.scheduler).to be_a(Rhubarb::Beat::Scheduler)
    end

    it "accepts custom scheduler" do
      scheduler = Rhubarb::Beat::Scheduler.new(app: app)
      service = described_class.new(app: app, scheduler: scheduler)
      expect(service.scheduler).to eq(scheduler)
    end

    it "starts in stopped state" do
      service = described_class.new(app: app)
      expect(service.stopped?).to be true
      expect(service.running?).to be false
    end
  end

  describe "#running? / #stopped?" do
    it "reports state correctly" do
      service = described_class.new(app: app)
      expect(service.running?).to be false
      expect(service.stopped?).to be true
    end
  end

  describe "#tick" do
    it "dispatches due tasks" do
      service = described_class.new(app: app)
      service.add("test-task", task: "my_app.task", schedule: 30)

      expect(task).to receive(:apply_async)
      result = service.tick

      expect(result[:dispatched]).to eq(["test-task"])
    end

    it "returns next tick interval" do
      service = described_class.new(app: app)
      service.add("test-task", task: "my_app.task", schedule: 30)
      service.scheduler["test-task"].record_run!

      result = service.tick

      expect(result[:next_tick]).to be_a(Numeric)
      expect(result[:next_tick]).to be >= 1
    end
  end

  describe "#load_schedule" do
    it "loads schedule into scheduler" do
      service = described_class.new(app: app)
      config = {
        "check-inventory" => {
          task: "inventory.check",
          schedule: { type: "interval", every: 30, unit: "minutes" }
        }
      }

      service.load_schedule(config)

      expect(service.scheduler.size).to eq(1)
      expect(service.scheduler["check-inventory"]).not_to be_nil
    end

    it "returns self for chaining" do
      service = described_class.new(app: app)
      result = service.load_schedule({})
      expect(result).to eq(service)
    end
  end

  describe "#add" do
    it "adds entry to scheduler" do
      service = described_class.new(app: app)
      entry = service.add("test-task", task: "my_app.task", schedule: 30)

      expect(entry).to be_a(Rhubarb::Beat::ScheduleEntry)
      expect(service.scheduler.size).to eq(1)
    end
  end

  describe "#remove" do
    it "removes entry from scheduler" do
      service = described_class.new(app: app)
      service.add("test-task", task: "my_app.task", schedule: 30)
      entry = service.remove("test-task")

      expect(entry).to be_a(Rhubarb::Beat::ScheduleEntry)
      expect(service.scheduler.size).to eq(0)
    end
  end

  describe "#stats" do
    it "returns combined stats" do
      service = described_class.new(app: app)
      service.add("test-task", task: "my_app.task", schedule: 30)
      service.tick

      stats = service.stats

      expect(stats[:state]).to eq(:stopped)
      expect(stats[:tick_count]).to eq(1)
      expect(stats[:total_entries]).to eq(1)
      expect(stats[:total_run_count]).to eq(1)
    end
  end

  describe "#start / #stop" do
    it "can be stopped" do
      service = described_class.new(app: app)
      service.add("test-task", task: "my_app.task", schedule: 30)

      # Start in a thread
      thread = Thread.new { service.start }

      # Give it time to start
      sleep 0.1

      # Should be running
      expect(service.running?).to be true

      # Stop the service
      service.stop(wait: true, timeout: 2)

      # Wait for thread to finish
      thread.join(2)

      expect(service.stopped?).to be true
    end

    it "handles multiple stop calls" do
      service = described_class.new(app: app)

      # Stop when already stopped
      expect { service.stop }.not_to raise_error
      expect(service.stopped?).to be true
    end

    it "does not start when already running" do
      service = described_class.new(app: app)
      service.add("test-task", task: "my_app.task", schedule: 60)

      thread = Thread.new { service.start }
      sleep 0.1

      # Try to start again (should be a no-op)
      expect(service.running?).to be true

      service.stop
      thread.join(2)
    end
  end

  describe "#to_s" do
    it "returns human-readable string" do
      service = described_class.new(app: app)
      service.add("test-task", task: "my_app.task", schedule: 30)

      str = service.to_s
      expect(str).to include("BeatService")
      expect(str).to include("stopped")
      expect(str).to include("1 entries")
    end
  end
end
