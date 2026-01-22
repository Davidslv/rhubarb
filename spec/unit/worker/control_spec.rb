# frozen_string_literal: true

RSpec.describe Rhubarb::Worker::Control do
  let(:app) do
    instance_double(Rhubarb::Application).tap do |a|
      allow(a).to receive(:tasks).and_return({})
      allow(a).to receive(:config).and_return(double(to_h: {}))
    end
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
    allow(Rhubarb).to receive(:logger).and_return(nil)
  end

  describe "#initialize" do
    it "creates control with app" do
      control = described_class.new(app: app)
      expect(control.app).to eq(app)
    end
  end

  describe "#inspect" do
    it "returns an Inspector" do
      control = described_class.new(app: app)
      inspector = control.inspect
      expect(inspector).to be_a(Rhubarb::Worker::Inspector)
    end

    it "accepts destination and timeout" do
      control = described_class.new(app: app)
      inspector = control.inspect(destination: ["worker1"], timeout: 5.0)
      expect(inspector.destination).to eq(["worker1"])
      expect(inspector.timeout).to eq(5.0)
    end
  end

  describe "#broadcast" do
    it "returns a Broadcast" do
      control = described_class.new(app: app)
      broadcast = control.broadcast
      expect(broadcast).to be_a(Rhubarb::Worker::Broadcast)
    end
  end

  describe "#ping" do
    it "pings workers" do
      control = described_class.new(app: app)
      result = control.ping
      expect(result).to be_a(Hash)
      expect(result.values.first).to include("ok" => "pong")
    end
  end

  describe "#revoke" do
    it "revokes a task" do
      control = described_class.new(app: app)
      result = control.revoke("task-123", terminate: true)
      expect(Rhubarb::Worker.revocation.revoked?("task-123")).to be true
    end
  end
end

RSpec.describe Rhubarb::Worker::Inspector do
  let(:app) do
    instance_double(Rhubarb::Application).tap do |a|
      allow(a).to receive(:tasks).and_return({ "my_task" => double })
      allow(a).to receive(:config).and_return(double(to_h: { key: "value" }))
    end
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
    allow(Rhubarb).to receive(:logger).and_return(nil)
    Rhubarb::Worker.revocation.clear
  end

  let(:inspector) { described_class.new(app: app) }

  describe "#ping" do
    it "returns pong response" do
      result = inspector.ping
      expect(result.values.first).to eq({ "ok" => "pong" })
    end
  end

  describe "#active" do
    it "returns active requests" do
      result = inspector.active
      expect(result.values.first).to be_an(Array)
    end
  end

  describe "#registered" do
    it "returns registered task names" do
      result = inspector.registered
      expect(result.values.first).to include("my_task")
    end
  end

  describe "#revoked" do
    it "returns revoked task IDs" do
      Rhubarb::Worker.revocation.revoke("task-123")
      result = inspector.revoked
      expect(result.values.first).to include("task-123")
    end
  end

  describe "#conf" do
    it "returns configuration" do
      result = inspector.conf
      expect(result.values.first).to eq({ key: "value" })
    end
  end
end

RSpec.describe Rhubarb::Worker::Broadcast do
  let(:app) do
    instance_double(Rhubarb::Application)
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
    allow(Rhubarb).to receive(:logger).and_return(nil)
    Rhubarb::Worker.revocation.clear
  end

  let(:broadcast) { described_class.new(app: app) }

  describe "#ping" do
    it "sends ping command" do
      result = broadcast.ping
      expect(result[:command]).to eq(:ping)
    end
  end

  describe "#shutdown" do
    it "sends shutdown command" do
      result = broadcast.shutdown
      expect(result[:command]).to eq(:shutdown)
    end
  end

  describe "#pool_grow" do
    it "sends pool_grow command" do
      result = broadcast.pool_grow(n: 2)
      expect(result[:command]).to eq(:pool_grow)
      expect(result[:arguments][:n]).to eq(2)
    end
  end

  describe "#pool_shrink" do
    it "sends pool_shrink command" do
      result = broadcast.pool_shrink(n: 1)
      expect(result[:command]).to eq(:pool_shrink)
    end
  end

  describe "#revoke" do
    it "revokes task and broadcasts" do
      result = broadcast.revoke(task_id: "task-123", terminate: true, signal: "KILL")
      expect(result[:command]).to eq(:revoke)
      expect(Rhubarb::Worker.revocation.revoked?("task-123")).to be true
    end
  end

  describe "#rate_limit" do
    it "sends rate_limit command" do
      result = broadcast.rate_limit(task_name: "my_task", rate_limit: "10/m")
      expect(result[:command]).to eq(:rate_limit)
      expect(result[:arguments][:task_name]).to eq("my_task")
    end
  end
end

RSpec.describe Rhubarb::Worker::CommandHandler do
  let(:controller) do
    double("Controller").tap do |c|
      allow(c).to receive(:stop)
      allow(c).to receive(:pool).and_return(nil)
      allow(c).to receive(:events_enabled=)
    end
  end

  let(:handler) { described_class.new(controller) }

  before do
    allow(Rhubarb).to receive(:logger).and_return(nil)
    Rhubarb::Worker.revocation.clear
  end

  describe "#handle" do
    it "handles ping" do
      result = handler.handle(:ping)
      expect(result[:ok]).to eq("pong")
    end

    it "handles shutdown" do
      expect(controller).to receive(:stop)
      result = handler.handle(:shutdown)
      expect(result[:ok]).to eq("shutting down")
    end

    it "handles revoke" do
      result = handler.handle(:revoke, task_id: "task-123", terminate: false, signal: "TERM")
      expect(result[:ok]).to eq("task revoked")
      expect(Rhubarb::Worker.revocation.revoked?("task-123")).to be true
    end

    it "handles enable_events" do
      result = handler.handle(:enable_events)
      expect(result[:ok]).to eq("events enabled")
    end

    it "returns error for unknown command" do
      result = handler.handle(:unknown_command)
      expect(result[:error]).to include("Unknown command")
    end
  end
end
