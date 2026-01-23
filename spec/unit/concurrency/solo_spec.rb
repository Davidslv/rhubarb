# frozen_string_literal: true

RSpec.describe Rhubarb::Concurrency::Solo do
  let(:app) do
    instance_double(Rhubarb::Application, config: { worker_concurrency: 1 })
  end

  let(:state) { Rhubarb::Worker::State.new }

  let(:tracer) do
    t = instance_double(Rhubarb::Tracer)
    allow(t).to receive(:trace).and_yield
    t
  end

  let(:task) do
    t = instance_double(Rhubarb::TaskWrapper)
    allow(t).to receive(:push_request)
    allow(t).to receive(:pop_request)
    allow(t).to receive(:run).and_return(42)
    t
  end

  let(:controller) do
    c = instance_double(Rhubarb::Worker::Controller)
    allow(c).to receive_messages(app: app, state: state, tracer: tracer)
    allow(c).to receive_message_chain(:consumer, :channel, :ack)
    c
  end

  let(:request) do
    r = instance_double(Rhubarb::Worker::Request)
    allow(r).to receive_messages(task_id: "task-123", task_name: "my_app.add", task: task, args: [1, 2], kwargs: {}, to_context: instance_double(Rhubarb::Task::Context))
    r
  end

  let(:delivery_info) do
    double("DeliveryInfo", delivery_tag: "tag-123")
  end

  let(:pool) { described_class.new(controller) }

  describe "class attributes" do
    it "is not async" do
      expect(described_class.is_async).to be false
    end

    it "does not use greenlets" do
      expect(described_class.uses_greenlets).to be false
    end
  end

  describe "#initialize" do
    it "sets concurrency to 1" do
      expect(pool.concurrency).to eq(1)
    end
  end

  describe "#start" do
    it "marks pool as running" do
      pool.start
      expect(pool.running?).to be true
    end

    it "returns self for chaining" do
      expect(pool.start).to eq(pool)
    end
  end

  describe "#stop" do
    it "marks pool as not running" do
      pool.start
      pool.stop
      expect(pool.running?).to be false
    end
  end

  describe "#active_count" do
    it "returns 0 when idle" do
      pool.start
      expect(pool.active_count).to eq(0)
    end
  end

  describe "#apply" do
    before do
      pool.start
    end

    it "raises error when pool is not running" do
      pool.stop
      expect do
        pool.apply(request, delivery_info)
      end.to raise_error(Rhubarb::WorkerShutdownError)
    end
  end

  describe "#info" do
    it "returns pool information" do
      pool.start
      info = pool.info

      expect(info[:type]).to include("Solo")
      expect(info[:concurrency]).to eq(1)
      expect(info[:running]).to be true
      expect(info[:active]).to eq(0)
    end
  end
end

RSpec.describe Rhubarb::Concurrency::BasePool do
  let(:app) do
    instance_double(Rhubarb::Application, config: {})
  end

  let(:controller) do
    c = instance_double(Rhubarb::Worker::Controller)
    allow(c).to receive(:app).and_return(app)
    c
  end

  # Create concrete implementation for testing
  let(:pool_class) do
    Class.new(described_class) do
      def apply(_request, _delivery_info)
        :applied
      end

      def active_count
        0
      end
    end
  end

  let(:pool) { pool_class.new(controller) }

  describe "class attributes" do
    it "has is_async default to true" do
      expect(described_class.is_async).to be true
    end

    it "has uses_greenlets default to false" do
      expect(described_class.uses_greenlets).to be false
    end
  end

  describe "#initialize" do
    it "stores controller reference" do
      expect(pool.controller).to eq(controller)
    end

    it "calculates default concurrency" do
      expect(pool.concurrency).to be_a(Integer)
      expect(pool.concurrency).to be > 0
    end
  end

  describe "#start" do
    it "marks as running" do
      pool.start
      expect(pool.running?).to be true
    end

    it "returns self for chaining" do
      expect(pool.start).to eq(pool)
    end
  end

  describe "#stop" do
    it "marks as not running" do
      pool.start
      pool.stop
      expect(pool.running?).to be false
    end
  end

  describe "#info" do
    it "returns pool information" do
      info = pool.info

      expect(info[:concurrency]).to be_a(Integer)
      expect(info[:running]).to be false
      expect(info[:active]).to eq(0)
    end
  end
end
