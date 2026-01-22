# frozen_string_literal: true

require "tempfile"

RSpec.describe Rhubarb::Beat::Scheduler do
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
    it "creates an empty scheduler" do
      scheduler = described_class.new(app: app)
      expect(scheduler.entries).to be_empty
    end

    it "accepts max_interval" do
      scheduler = described_class.new(app: app, max_interval: 60)
      expect(scheduler.max_interval).to eq(60)
    end
  end

  describe "#add" do
    it "adds a schedule entry" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)

      expect(scheduler.size).to eq(1)
      expect(scheduler["test-task"]).to be_a(Rhubarb::Beat::ScheduleEntry)
    end

    it "returns the created entry" do
      scheduler = described_class.new(app: app)
      entry = scheduler.add("test-task", task: "my_app.task", schedule: 30)

      expect(entry).to be_a(Rhubarb::Beat::ScheduleEntry)
      expect(entry.name).to eq("test-task")
    end

    it "preserves last_run_at when updating" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)
      scheduler["test-task"].record_run!
      last_run = scheduler["test-task"].last_run_at

      scheduler.add("test-task", task: "my_app.task", schedule: 60)

      expect(scheduler["test-task"].last_run_at).to eq(last_run)
    end
  end

  describe "#remove" do
    it "removes an entry" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)
      scheduler.remove("test-task")

      expect(scheduler.size).to eq(0)
      expect(scheduler["test-task"]).to be_nil
    end

    it "returns the removed entry" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)
      entry = scheduler.remove("test-task")

      expect(entry).to be_a(Rhubarb::Beat::ScheduleEntry)
    end

    it "returns nil for non-existent entry" do
      scheduler = described_class.new(app: app)
      expect(scheduler.remove("nonexistent")).to be_nil
    end
  end

  describe "#[]" do
    it "returns entry by name" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)

      expect(scheduler["test-task"].name).to eq("test-task")
    end

    it "returns nil for non-existent entry" do
      scheduler = described_class.new(app: app)
      expect(scheduler["nonexistent"]).to be_nil
    end
  end

  describe "#include?" do
    it "returns true for existing entry" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)

      expect(scheduler.include?("test-task")).to be true
    end

    it "returns false for non-existent entry" do
      scheduler = described_class.new(app: app)
      expect(scheduler.include?("nonexistent")).to be false
    end
  end

  describe "#size / #empty?" do
    it "returns correct size" do
      scheduler = described_class.new(app: app)
      expect(scheduler.size).to eq(0)
      expect(scheduler.empty?).to be true

      scheduler.add("task1", task: "my_app.task", schedule: 30)
      expect(scheduler.size).to eq(1)
      expect(scheduler.empty?).to be false

      scheduler.add("task2", task: "my_app.task", schedule: 60)
      expect(scheduler.size).to eq(2)
    end
  end

  describe "#tick" do
    it "dispatches due tasks" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)

      expect(task).to receive(:apply_async)
      result = scheduler.tick

      expect(result[:dispatched]).to eq(["test-task"])
    end

    it "skips disabled tasks" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30, enabled: false)

      expect(task).not_to receive(:apply_async)
      result = scheduler.tick

      expect(result[:dispatched]).to be_empty
    end

    it "skips tasks that are not due" do
      scheduler = described_class.new(app: app)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)
      scheduler["test-task"].record_run!

      expect(task).not_to receive(:apply_async)
      result = scheduler.tick

      expect(result[:dispatched]).to be_empty
    end

    it "returns next tick interval" do
      scheduler = described_class.new(app: app, max_interval: 300)
      scheduler.add("test-task", task: "my_app.task", schedule: 30)
      scheduler["test-task"].record_run!

      result = scheduler.tick

      expect(result[:next_tick]).to be <= 30
      expect(result[:next_tick]).to be >= 1
    end
  end

  describe "#due_entries" do
    it "returns only due entries" do
      scheduler = described_class.new(app: app)
      scheduler.add("due-task", task: "my_app.task", schedule: 30)
      scheduler.add("not-due-task", task: "my_app.task", schedule: 30)
      scheduler["not-due-task"].record_run!

      due = scheduler.due_entries
      expect(due.map(&:name)).to eq(["due-task"])
    end
  end

  describe "#load_schedule" do
    it "loads schedule from config hash" do
      scheduler = described_class.new(app: app)
      config = {
        "check-inventory" => {
          task: "inventory.check",
          schedule: { type: "interval", every: 30, unit: "minutes" },
          args: [1, 2]
        },
        "daily-report" => {
          task: "reports.daily",
          schedule: { type: "crontab", minute: "0", hour: "9" }
        }
      }

      scheduler.load_schedule(config)

      expect(scheduler.size).to eq(2)
      expect(scheduler["check-inventory"].task).to eq("inventory.check")
      expect(scheduler["daily-report"].schedule).to be_a(Rhubarb::Schedules::Crontab)
    end
  end

  describe "#save_state / #load_state" do
    it "persists and restores state" do
      Tempfile.create(["beat-schedule", ".json"]) do |file|
        scheduler1 = described_class.new(app: app, schedule_file: file.path)
        scheduler1.add("test-task", task: "my_app.task", schedule: 30)
        scheduler1["test-task"].record_run!
        scheduler1.save_state

        scheduler2 = described_class.new(app: app, schedule_file: file.path)
        expect(scheduler2.size).to eq(1)
        expect(scheduler2["test-task"].total_run_count).to eq(1)
      end
    end
  end

  describe "#clear" do
    it "removes all entries" do
      scheduler = described_class.new(app: app)
      scheduler.add("task1", task: "my_app.task", schedule: 30)
      scheduler.add("task2", task: "my_app.task", schedule: 60)

      scheduler.clear

      expect(scheduler.empty?).to be true
    end
  end

  describe "#stats" do
    it "returns statistics" do
      scheduler = described_class.new(app: app)
      scheduler.add("enabled-task", task: "my_app.task", schedule: 30)
      scheduler.add("disabled-task", task: "my_app.task", schedule: 30, enabled: false)
      scheduler["enabled-task"].record_run!

      stats = scheduler.stats

      expect(stats[:total_entries]).to eq(2)
      expect(stats[:enabled_entries]).to eq(1)
      expect(stats[:disabled_entries]).to eq(1)
      expect(stats[:total_run_count]).to eq(1)
    end
  end

  describe "#each" do
    it "iterates over entries" do
      scheduler = described_class.new(app: app)
      scheduler.add("task1", task: "my_app.task", schedule: 30)
      scheduler.add("task2", task: "my_app.task", schedule: 60)

      names = []
      scheduler.each { |name, _entry| names << name }

      expect(names).to contain_exactly("task1", "task2")
    end
  end

  describe "#names" do
    it "returns entry names" do
      scheduler = described_class.new(app: app)
      scheduler.add("task1", task: "my_app.task", schedule: 30)
      scheduler.add("task2", task: "my_app.task", schedule: 60)

      expect(scheduler.names).to contain_exactly("task1", "task2")
    end
  end
end
