# frozen_string_literal: true

RSpec.describe Rhubarb::Beat::ScheduleEntry do
  let(:app) do
    instance_double(Rhubarb::Application).tap do |a|
      allow(a).to receive(:tasks).and_return({})
    end
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
  end

  describe "#initialize" do
    it "creates an entry with required attributes" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: Rhubarb::Schedules::Interval.new(30),
      )

      expect(entry.name).to eq("test-task")
      expect(entry.task).to eq("my_app.task")
      expect(entry.schedule).to be_a(Rhubarb::Schedules::Interval)
    end

    it "accepts args and kwargs" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 30,
        args: [1, 2],
        kwargs: { x: 10 },
      )

      expect(entry.args).to eq([1, 2])
      expect(entry.kwargs).to eq({ x: 10 })
    end

    it "accepts numeric schedule as seconds interval" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 60,
      )

      expect(entry.schedule).to be_a(Rhubarb::Schedules::Interval)
      expect(entry.schedule.total_seconds).to eq(60)
    end

    it "is enabled by default" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 30,
      )

      expect(entry.enabled?).to be true
    end

    it "accepts enabled: false" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 30,
        enabled: false,
      )

      expect(entry.enabled?).to be false
    end
  end

  describe "#enabled? / #enable! / #disable!" do
    let(:entry) do
      described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 30,
      )
    end

    it "can be disabled" do
      entry.disable!
      expect(entry.enabled?).to be false
    end

    it "can be re-enabled" do
      entry.disable!
      entry.enable!
      expect(entry.enabled?).to be true
    end
  end

  describe "#is_due?" do
    it "returns true for interval when never run" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: Rhubarb::Schedules::Interval.new(30),
      )

      expect(entry.is_due?).to be true
    end

    it "returns false when disabled" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: Rhubarb::Schedules::Interval.new(30),
        enabled: false,
      )

      expect(entry.is_due?).to be false
    end

    it "returns false when interval not passed" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: Rhubarb::Schedules::Interval.new(30),
        last_run_at: Time.now - 10,
      )

      expect(entry.is_due?).to be false
    end
  end

  describe "#remaining_estimate" do
    it "delegates to schedule" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: Rhubarb::Schedules::Interval.new(30),
      )

      result = entry.remaining_estimate
      expect(result).to have_key(:is_due)
      expect(result).to have_key(:next_run_in)
    end
  end

  describe "#record_run!" do
    it "updates last_run_at" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 30,
      )

      before_run = entry.last_run_at
      entry.record_run!
      expect(entry.last_run_at).not_to eq(before_run)
      expect(entry.last_run_at).to be_within(1).of(Time.now)
    end

    it "increments total_run_count" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 30,
      )

      expect(entry.total_run_count).to eq(0)
      entry.record_run!
      expect(entry.total_run_count).to eq(1)
      entry.record_run!
      expect(entry.total_run_count).to eq(2)
    end

    it "accepts custom time" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 30,
      )

      custom_time = Time.now - 100
      entry.record_run!(at: custom_time)
      expect(entry.last_run_at).to eq(custom_time)
    end
  end

  describe "#to_signature" do
    it "creates a signature with task and args" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.add",
        schedule: 30,
        args: [1, 2],
        kwargs: { x: 10 },
      )

      sig = entry.to_signature(app: app)
      expect(sig).to be_a(Rhubarb::Canvas::Signature)
      expect(sig.task_name).to eq("my_app.add")
      expect(sig.args).to eq([1, 2])
      expect(sig.kwargs).to eq({ x: 10 })
    end
  end

  describe "#to_h" do
    it "converts to hash representation" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: Rhubarb::Schedules::Interval.new(5, :minutes),
        args: [1, 2],
        kwargs: { x: 10 },
      )
      entry.record_run!

      hash = entry.to_h

      expect(hash[:name]).to eq("test-task")
      expect(hash[:task]).to eq("my_app.task")
      expect(hash[:schedule][:type]).to eq("interval")
      expect(hash[:args]).to eq([1, 2])
      expect(hash[:kwargs]).to eq({ x: 10 })
      expect(hash[:enabled]).to be true
      expect(hash[:last_run_at]).to be_a(String)
      expect(hash[:total_run_count]).to eq(1)
    end
  end

  describe ".from_h" do
    it "creates from hash representation" do
      hash = {
        name: "test-task",
        task: "my_app.task",
        schedule: { type: "interval", every: 5, unit: "minutes" },
        args: [1, 2],
        kwargs: { x: 10 },
        enabled: true,
        total_run_count: 5,
      }

      entry = described_class.from_h(hash)

      expect(entry.name).to eq("test-task")
      expect(entry.task).to eq("my_app.task")
      expect(entry.schedule.total_seconds).to eq(300)
      expect(entry.args).to eq([1, 2])
      expect(entry.kwargs).to eq({ x: 10 })
      expect(entry.total_run_count).to eq(5)
    end

    it "handles string keys" do
      hash = {
        "name" => "test-task",
        "task" => "my_app.task",
        "schedule" => { "type" => "crontab", "minute" => "30", "hour" => "9" },
      }

      entry = described_class.from_h(hash)

      expect(entry.name).to eq("test-task")
      expect(entry.schedule).to be_a(Rhubarb::Schedules::Crontab)
    end
  end

  describe "#==" do
    it "returns true for equal entries" do
      e1 = described_class.new(name: "test", task: "my_app.task", schedule: 30)
      e2 = described_class.new(name: "test", task: "my_app.task", schedule: 30)
      expect(e1).to eq(e2)
    end

    it "returns false for different names" do
      e1 = described_class.new(name: "test1", task: "my_app.task", schedule: 30)
      e2 = described_class.new(name: "test2", task: "my_app.task", schedule: 30)
      expect(e1).not_to eq(e2)
    end
  end

  describe "#to_s" do
    it "returns human-readable string" do
      entry = described_class.new(
        name: "test-task",
        task: "my_app.task",
        schedule: 30,
      )

      str = entry.to_s
      expect(str).to include("ScheduleEntry")
      expect(str).to include("test-task")
      expect(str).to include("my_app.task")
      expect(str).to include("enabled")
    end
  end
end
