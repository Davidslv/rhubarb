# frozen_string_literal: true

RSpec.describe Rhubarb::Events::Dispatcher do
  let(:app) do
    instance_double(Rhubarb::Application)
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
    allow(Rhubarb).to receive(:logger).and_return(nil)
  end

  describe "#initialize" do
    it "creates enabled dispatcher by default" do
      dispatcher = described_class.new
      expect(dispatcher.enabled).to be true
    end

    it "can be created disabled" do
      dispatcher = described_class.new(enabled: false)
      expect(dispatcher.enabled).to be false
    end

    it "sets hostname and pid" do
      dispatcher = described_class.new
      expect(dispatcher.hostname).to be_a(String)
      expect(dispatcher.pid).to eq(Process.pid)
    end
  end

  describe "#on / #off" do
    it "subscribes to event type" do
      dispatcher = described_class.new
      events = []
      handler = dispatcher.on(:task_started) { |e| events << e }

      dispatcher.task_started(task_id: "123", name: "my_task")

      expect(events.size).to eq(1)
      expect(events.first[:uuid]).to eq("123")
    end

    it "unsubscribes from event type" do
      dispatcher = described_class.new
      events = []
      handler = dispatcher.on(:task_started) { |e| events << e }
      dispatcher.off(:task_started, handler)

      dispatcher.task_started(task_id: "123", name: "my_task")

      expect(events).to be_empty
    end
  end

  describe "#send_task_event" do
    it "builds and dispatches task event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:task_started) { |e| events << e }

      dispatcher.send_task_event(:task_started, task_id: "123", name: "my_task")

      expect(events.size).to eq(1)
      event = events.first
      expect(event[:type]).to eq("task-started")
      expect(event[:uuid]).to eq("123")
      expect(event[:name]).to eq("my_task")
      expect(event[:hostname]).to be_a(String)
      expect(event[:timestamp]).to be_a(Float)
    end

    it "does nothing when disabled" do
      dispatcher = described_class.new(enabled: false)
      events = []
      dispatcher.on(:task_started) { |e| events << e }

      dispatcher.send_task_event(:task_started, task_id: "123", name: "my_task")

      expect(events).to be_empty
    end
  end

  describe "#task_sent" do
    it "sends task-sent event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:task_sent) { |e| events << e }

      dispatcher.task_sent(task_id: "123", name: "my_task", args: [1, 2])

      expect(events.first[:type]).to eq("task-sent")
      expect(events.first[:args]).to eq([1, 2])
    end
  end

  describe "#task_received" do
    it "sends task-received event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:task_received) { |e| events << e }

      dispatcher.task_received(task_id: "123", name: "my_task")

      expect(events.first[:type]).to eq("task-received")
    end
  end

  describe "#task_started" do
    it "sends task-started event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:task_started) { |e| events << e }

      dispatcher.task_started(task_id: "123", name: "my_task")

      expect(events.first[:type]).to eq("task-started")
    end
  end

  describe "#task_succeeded" do
    it "sends task-succeeded event with result" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:task_succeeded) { |e| events << e }

      dispatcher.task_succeeded(task_id: "123", name: "my_task", result: 42, runtime: 1.5)

      expect(events.first[:type]).to eq("task-succeeded")
      expect(events.first[:result]).to eq(42)
      expect(events.first[:runtime]).to eq(1.5)
    end
  end

  describe "#task_failed" do
    it "sends task-failed event with exception" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:task_failed) { |e| events << e }

      exc = RuntimeError.new("boom")
      dispatcher.task_failed(task_id: "123", name: "my_task", exception: exc)

      expect(events.first[:type]).to eq("task-failed")
      expect(events.first[:exception]).to eq("RuntimeError")
    end
  end

  describe "#task_retried" do
    it "sends task-retried event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:task_retried) { |e| events << e }

      exc = IOError.new("timeout")
      dispatcher.task_retried(task_id: "123", name: "my_task", exception: exc)

      expect(events.first[:type]).to eq("task-retried")
    end
  end

  describe "#task_revoked" do
    it "sends task-revoked event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:task_revoked) { |e| events << e }

      dispatcher.task_revoked(task_id: "123", name: "my_task", terminated: true, signum: "TERM")

      expect(events.first[:type]).to eq("task-revoked")
      expect(events.first[:terminated]).to be true
    end
  end

  describe "#send_worker_event" do
    it "builds and dispatches worker event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:worker_online) { |e| events << e }

      dispatcher.send_worker_event(:worker_online, freq: 2.0)

      expect(events.first[:type]).to eq("worker-online")
      expect(events.first[:sw_ident]).to eq("rhubarb")
    end
  end

  describe "#worker_online" do
    it "sends worker-online event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:worker_online) { |e| events << e }

      dispatcher.worker_online(freq: 5.0)

      expect(events.first[:type]).to eq("worker-online")
      expect(events.first[:freq]).to eq(5.0)
    end
  end

  describe "#worker_heartbeat" do
    it "sends worker-heartbeat event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:worker_heartbeat) { |e| events << e }

      dispatcher.worker_heartbeat(active: 5, processed: 100)

      expect(events.first[:type]).to eq("worker-heartbeat")
      expect(events.first[:active]).to eq(5)
      expect(events.first[:processed]).to eq(100)
    end
  end

  describe "#worker_offline" do
    it "sends worker-offline event" do
      dispatcher = described_class.new
      events = []
      dispatcher.on(:worker_offline) { |e| events << e }

      dispatcher.worker_offline

      expect(events.first[:type]).to eq("worker-offline")
    end
  end

  describe "#tick" do
    it "increments logical clock" do
      dispatcher = described_class.new
      expect(dispatcher.tick).to eq(1)
      expect(dispatcher.tick).to eq(2)
      expect(dispatcher.tick).to eq(3)
    end
  end

  describe "#enable! / #disable!" do
    it "enables event sending" do
      dispatcher = described_class.new(enabled: false)
      dispatcher.enable!
      expect(dispatcher.enabled).to be true
    end

    it "disables event sending" do
      dispatcher = described_class.new
      dispatcher.disable!
      expect(dispatcher.enabled).to be false
    end
  end

  describe "#group_tasks" do
    it "tracks task groups" do
      dispatcher = described_class.new
      dispatcher.group_tasks("group-123", ["task-1", "task-2", "task-3"])

      expect(dispatcher.find_group("task-1")).to eq("group-123")
      expect(dispatcher.find_group("task-2")).to eq("group-123")
      expect(dispatcher.find_group("unknown")).to be_nil
    end
  end

  describe "error handling" do
    it "catches handler errors" do
      dispatcher = described_class.new
      dispatcher.on(:task_started) { raise "boom" }

      # Should not raise
      expect { dispatcher.task_started(task_id: "123", name: "my_task") }.not_to raise_error
    end
  end
end

RSpec.describe Rhubarb::Events::Receiver do
  before do
    allow(Rhubarb).to receive(:logger).and_return(nil)
  end

  describe "#on" do
    it "subscribes to event type" do
      receiver = described_class.new
      events = []
      receiver.on(:task_started) { |e| events << e }

      receiver.process(type: "task-started", uuid: "123")

      expect(events.size).to eq(1)
    end
  end

  describe "#start / #stop" do
    it "manages running state" do
      receiver = described_class.new
      expect(receiver.running?).to be false

      receiver.start
      expect(receiver.running?).to be true

      receiver.stop
      expect(receiver.running?).to be false
    end
  end

  describe "#process" do
    it "dispatches event to handlers" do
      receiver = described_class.new
      events = []
      receiver.on(:task_succeeded) { |e| events << e }

      receiver.process(type: "task-succeeded", uuid: "123", result: 42)

      expect(events.first[:result]).to eq(42)
    end

    it "handles missing type" do
      receiver = described_class.new
      expect { receiver.process({}) }.not_to raise_error
    end
  end
end

RSpec.describe Rhubarb::Events do
  describe ".dispatcher" do
    it "returns global dispatcher" do
      expect(described_class.dispatcher).to be_a(Rhubarb::Events::Dispatcher)
    end

    it "returns same instance" do
      expect(described_class.dispatcher).to equal(described_class.dispatcher)
    end
  end
end
