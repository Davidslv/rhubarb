# frozen_string_literal: true

RSpec.describe Rhubarb::Worker::Request do
  let(:app) do
    instance_double(Rhubarb::Application, tasks: {})
  end

  let(:request) do
    described_class.new(
      task_id: "task-123",
      task_name: "my_app.add",
      args: [1, 2],
      kwargs: { x: 10 },
      retries: 0,
      app: app,
    )
  end

  describe "#initialize" do
    it "stores task_id" do
      expect(request.task_id).to eq("task-123")
    end

    it "stores task_name" do
      expect(request.task_name).to eq("my_app.add")
    end

    it "stores args" do
      expect(request.args).to eq([1, 2])
    end

    it "stores kwargs" do
      expect(request.kwargs).to eq({ x: 10 })
    end

    it "defaults retries to 0" do
      r = described_class.new(task_id: "t", task_name: "t", app: app)
      expect(r.retries).to eq(0)
    end

    it "sets root_id to task_id by default" do
      expect(request.root_id).to eq("task-123")
    end
  end

  describe "#expired?" do
    it "returns false when no expires set" do
      expect(request.expired?).to be false
    end

    it "returns true when expired" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        expires: Time.now - 1,
        app: app,
      )
      expect(r.expired?).to be true
    end

    it "returns false when not yet expired" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        expires: Time.now + 3600,
        app: app,
      )
      expect(r.expired?).to be false
    end
  end

  describe "#scheduled?" do
    it "returns false when no eta set" do
      expect(request.scheduled?).to be false
    end

    it "returns true when eta is in the future" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        eta: Time.now + 3600,
        app: app,
      )
      expect(r.scheduled?).to be true
    end

    it "returns false when eta is in the past" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        eta: Time.now - 1,
        app: app,
      )
      expect(r.scheduled?).to be false
    end
  end

  describe "#eta_seconds" do
    it "returns nil when no eta" do
      expect(request.eta_seconds).to be_nil
    end

    it "returns seconds until eta" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        eta: Time.now + 10,
        app: app,
      )
      expect(r.eta_seconds).to be_within(1).of(10)
    end

    it "returns 0 when eta is past" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        eta: Time.now - 10,
        app: app,
      )
      expect(r.eta_seconds).to eq(0)
    end
  end

  describe "#acknowledge" do
    it "marks request as acknowledged" do
      expect(request.acknowledged?).to be false
      request.acknowledge
      expect(request.acknowledged?).to be true
    end
  end

  describe "#mark_started" do
    it "records start time" do
      expect(request.time_start).to be_nil
      request.mark_started
      expect(request.time_start).to be_a(Time)
    end
  end

  describe "#duration" do
    it "returns nil when not started" do
      expect(request.duration).to be_nil
    end

    it "returns elapsed time since start" do
      request.mark_started
      sleep 0.01
      expect(request.duration).to be > 0
    end
  end

  describe "#soft_time_limit" do
    it "returns first element of timelimit" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        timelimit: [30, 60],
        app: app,
      )
      expect(r.soft_time_limit).to eq(30)
    end

    it "returns nil when no timelimit" do
      expect(request.soft_time_limit).to be_nil
    end
  end

  describe "#hard_time_limit" do
    it "returns second element of timelimit" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        timelimit: [30, 60],
        app: app,
      )
      expect(r.hard_time_limit).to eq(60)
    end
  end

  describe "#correlation_id" do
    it "returns task_id by default" do
      expect(request.correlation_id).to eq("task-123")
    end

    it "returns header value if present" do
      r = described_class.new(
        task_id: "t",
        task_name: "t",
        headers: { "correlation_id" => "corr-456" },
        app: app,
      )
      expect(r.correlation_id).to eq("corr-456")
    end
  end

  describe "#to_context" do
    it "creates a Task::Context" do
      context = request.to_context
      expect(context).to be_a(Rhubarb::Task::Context)
      expect(context.task_id).to eq("task-123")
      expect(context.args).to eq([1, 2])
    end
  end

  describe ".from_message" do
    let(:message_data) do
      {
        task_id: "msg-task-123",
        task_name: "my_app.process",
        args: [1, 2, 3],
        kwargs: { key: "value" },
        retries: 1,
        eta: nil,
        expires: nil,
        root_id: "root-123",
        parent_id: "parent-123",
        headers: {},
      }
    end

    it "creates request from message data" do
      request = described_class.from_message(message_data, app: app)

      expect(request.task_id).to eq("msg-task-123")
      expect(request.task_name).to eq("my_app.process")
      expect(request.args).to eq([1, 2, 3])
      expect(request.retries).to eq(1)
    end
  end

  describe "#to_h" do
    it "converts to hash" do
      hash = request.to_h

      expect(hash[:task_id]).to eq("task-123")
      expect(hash[:task_name]).to eq("my_app.add")
      expect(hash[:args]).to eq([1, 2])
    end
  end

  describe "#==" do
    it "compares by task_id" do
      other = described_class.new(
        task_id: "task-123",
        task_name: "other_task",
        app: app,
      )
      expect(request == other).to be true
    end

    it "returns false for different task_id" do
      other = described_class.new(
        task_id: "task-456",
        task_name: "my_app.add",
        app: app,
      )
      expect(request == other).to be false
    end
  end

  describe "#hash" do
    it "uses task_id for hashing" do
      other = described_class.new(
        task_id: "task-123",
        task_name: "other",
        app: app,
      )
      expect(request.hash).to eq(other.hash)
    end
  end
end
