# frozen_string_literal: true

RSpec.describe Rhubarb::Concurrency::ThreadPool do
  let(:app) do
    instance_double(Rhubarb::Application, config: { worker_concurrency: 4 })
  end

  let(:state) { Rhubarb::Worker::State.new }

  let(:tracer) do
    t = instance_double(Rhubarb::Tracer)
    allow(t).to receive(:trace).and_yield
    t
  end

  let(:controller) do
    c = instance_double(Rhubarb::Worker::Controller)
    allow(c).to receive(:app).and_return(app)
    allow(c).to receive(:state).and_return(state)
    allow(c).to receive(:tracer).and_return(tracer)
    allow(c).to receive_message_chain(:consumer, :channel, :ack)
    c
  end

  let(:task) do
    t = instance_double(Rhubarb::TaskWrapper)
    allow(t).to receive(:push_request)
    allow(t).to receive(:pop_request)
    allow(t).to receive(:run).and_return(42)
    t
  end

  let(:request) do
    r = instance_double(Rhubarb::Worker::Request)
    allow(r).to receive(:task_id).and_return("task-123")
    allow(r).to receive(:task_name).and_return("my_app.add")
    allow(r).to receive(:task).and_return(task)
    allow(r).to receive(:args).and_return([1, 2])
    allow(r).to receive(:kwargs).and_return({})
    allow(r).to receive(:to_context).and_return(instance_double(Rhubarb::Task::Context))
    r
  end

  let(:delivery_info) do
    double("DeliveryInfo", delivery_tag: "tag-123")
  end

  let(:pool) { described_class.new(controller, concurrency: 4) }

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
      expect(pool.concurrency).to eq(4)
    end

    it "has no executor before start" do
      expect(pool.executor).to be_nil
    end
  end

  describe "#start" do
    after { pool.stop }

    it "creates thread pool executor" do
      pool.start
      expect(pool.executor).to be_a(Concurrent::ThreadPoolExecutor)
    end

    it "marks pool as running" do
      pool.start
      expect(pool.running?).to be true
    end

    it "returns self for chaining" do
      expect(pool.start).to eq(pool)
    end
  end

  describe "#stop" do
    before { pool.start }

    it "shuts down the executor" do
      pool.stop
      expect(pool.executor).to be_nil
    end

    it "marks pool as not running" do
      pool.stop
      expect(pool.running?).to be false
    end
  end

  describe "#active_count" do
    before { pool.start }
    after { pool.stop }

    it "returns 0 when idle" do
      expect(pool.active_count).to eq(0)
    end
  end

  describe "#apply" do
    before { pool.start }
    after { pool.stop }

    it "raises error when pool is not running" do
      pool.stop
      expect {
        pool.apply(request, delivery_info)
      }.to raise_error(Rhubarb::WorkerShutdownError)
    end

    it "returns a Concurrent::Future" do
      future = pool.apply(request, delivery_info)
      expect(future).to be_a(Concurrent::Future)
      future.wait
    end

    it "adds request to reserved requests" do
      expect(state.reserved_requests).to receive(:add).with(request)
      pool.apply(request, delivery_info)
      sleep 0.1 # Let the task start
    end
  end

  describe "#info" do
    before { pool.start }
    after { pool.stop }

    it "returns pool information" do
      info = pool.info

      expect(info[:type]).to include("ThreadPool")
      expect(info[:concurrency]).to eq(4)
      expect(info[:running]).to be true
      expect(info[:queue_length]).to eq(0)
    end
  end

  describe "#grow" do
    before { pool.start }
    after { pool.stop }

    it "logs a warning about unsupported operation" do
      expect(Rhubarb.logger).to receive(:warn) if Rhubarb.logger
      pool.grow(2)
    end
  end

  describe "#shrink" do
    before { pool.start }
    after { pool.stop }

    it "logs a warning about unsupported operation" do
      expect(Rhubarb.logger).to receive(:warn) if Rhubarb.logger
      pool.shrink(1)
    end
  end
end
