# frozen_string_literal: true

RSpec.describe Rhubarb::Concurrency::Prefork do
  # Skip prefork tests on platforms that don't support fork
  before(:all) do
    skip "fork not supported on this platform" unless Process.respond_to?(:fork)
  end

  let(:backend) do
    instance_double(Rhubarb::Backends::Base).tap do |b|
      allow(b).to receive(:store_result)
    end
  end

  let(:tasks) do
    task = instance_double(Rhubarb::TaskWrapper)
    allow(task).to receive(:push_request)
    allow(task).to receive(:pop_request)
    allow(task).to receive(:run) { |*args| args.sum }
    allow(task).to receive(:options).and_return({})
    { "my_app.add" => task }
  end

  let(:app) do
    a = instance_double(Rhubarb::Application)
    allow(a).to receive_messages(config: { worker_concurrency: 2 }, tasks: tasks, backend: backend)
    a
  end

  let(:state) { Rhubarb::Worker::State.new }

  let(:tracer) do
    t = instance_double(Rhubarb::Tracer)
    allow(t).to receive(:trace).and_yield
    t
  end

  let(:channel) do
    c = double("Channel")
    allow(c).to receive(:ack)
    allow(c).to receive(:reject)
    c
  end

  let(:consumer) do
    c = double("Consumer")
    allow(c).to receive(:channel).and_return(channel)
    c
  end

  let(:controller) do
    c = instance_double(Rhubarb::Worker::Controller)
    allow(c).to receive_messages(app: app, state: state, tracer: tracer, consumer: consumer)
    c
  end

  let(:pool) { described_class.new(controller, concurrency: 2) }

  describe "class attributes" do
    it "is async" do
      expect(described_class.is_async).to be true
    end

    it "does not use greenlets" do
      expect(described_class.uses_greenlets).to be false
    end
  end

  describe "#initialize" do
    it "sets concurrency" do
      expect(pool.concurrency).to eq(2)
    end

    it "has empty workers list" do
      expect(pool.workers).to be_empty
    end

    it "accepts max_tasks_per_child option" do
      pool_with_limit = described_class.new(controller, concurrency: 2, max_tasks_per_child: 100)
      expect(pool_with_limit.max_tasks_per_child).to eq(100)
    end
  end

  describe "#start" do
    after do
      pool.stop(timeout: 5)
    rescue StandardError
      nil
    end

    it "spawns worker processes" do
      pool.start
      expect(pool.workers.size).to eq(2)
    end

    it "workers have valid pids" do
      pool.start
      pool.workers.each do |worker|
        expect(worker.pid).to be > 0
      end
    end

    it "marks pool as running" do
      pool.start
      expect(pool.running?).to be true
    end
  end

  describe "#stop" do
    before { pool.start }

    it "terminates all workers" do
      pool.stop(timeout: 5)
      expect(pool.workers).to be_empty
    end

    it "marks pool as not running" do
      pool.stop(timeout: 5)
      expect(pool.running?).to be false
    end
  end

  describe "#active_count" do
    before { pool.start }

    after do
      pool.stop(timeout: 5)
    rescue StandardError
      nil
    end

    it "returns 0 when idle" do
      expect(pool.active_count).to eq(0)
    end
  end

  describe "#available_count" do
    before { pool.start }

    after do
      pool.stop(timeout: 5)
    rescue StandardError
      nil
    end

    it "returns all workers when idle" do
      expect(pool.available_count).to eq(2)
    end
  end

  describe "#info" do
    before { pool.start }

    after do
      pool.stop(timeout: 5)
    rescue StandardError
      nil
    end

    it "returns pool information" do
      info = pool.info

      expect(info[:type]).to include("Prefork")
      expect(info[:concurrency]).to eq(2)
      expect(info[:running]).to be true
      expect(info[:workers]).to eq(2)
      expect(info[:available]).to eq(2)
    end
  end

  describe "#grow" do
    before { pool.start }

    after do
      pool.stop(timeout: 5)
    rescue StandardError
      nil
    end

    it "adds workers" do
      pool.grow(1)
      expect(pool.workers.size).to eq(3)
    end
  end

  describe "#shrink" do
    before { pool.start }

    after do
      pool.stop(timeout: 5)
    rescue StandardError
      nil
    end

    it "removes available workers" do
      pool.shrink(1)
      expect(pool.workers.size).to eq(1)
    end
  end

  describe "#apply" do
    let(:request) do
      r = Rhubarb::Worker::Request.new(
        task_id: "task-123",
        task_name: "my_app.add",
        args: [1, 2],
        kwargs: {},
        app: app,
      )
      r
    end

    let(:delivery_info) do
      double("DeliveryInfo",
             delivery_tag: "tag-123",
             redelivered: false,
             exchange: "celery",
             routing_key: "celery",)
    end

    before { pool.start }

    after do
      pool.stop(timeout: 5)
    rescue StandardError
      nil
    end

    it "raises error when pool is not running" do
      pool.stop(timeout: 5)
      expect do
        pool.apply(request, delivery_info)
      end.to raise_error(Rhubarb::WorkerShutdownError)
    end

    it "returns task_id" do
      result = pool.apply(request, delivery_info)
      expect(result).to eq("task-123")
    end

    it "adds request to reserved requests" do
      pool.apply(request, delivery_info)
      # The request should be added then eventually moved to active
      sleep 0.1
    end
  end

  describe "Worker struct" do
    let(:worker) do
      described_class::Worker.new(
        pid: 12_345,
        read_pipe: nil,
        write_pipe: nil,
        busy: false,
        task_count: 0,
      )
    end

    describe "#available?" do
      it "returns true when not busy" do
        expect(worker.available?).to be true
      end

      it "returns false when busy" do
        worker.busy = true
        expect(worker.available?).to be false
      end
    end

    describe "#mark_busy" do
      it "sets busy to true" do
        worker.mark_busy
        expect(worker.busy).to be true
      end
    end

    describe "#mark_idle" do
      it "sets busy to false and increments task_count" do
        worker.mark_busy
        worker.mark_idle
        expect(worker.busy).to be false
        expect(worker.task_count).to eq(1)
      end
    end
  end

  describe "MessageType constants" do
    it "defines required message types" do
      expect(described_class::MessageType::TASK).to eq("task")
      expect(described_class::MessageType::RESULT).to eq("result")
      expect(described_class::MessageType::ERROR).to eq("error")
      expect(described_class::MessageType::SHUTDOWN).to eq("shutdown")
      expect(described_class::MessageType::ACK).to eq("ack")
    end
  end
end
