# frozen_string_literal: true

RSpec.describe "Concurrency Pool Stress Tests" do
  let(:backend) do
    instance_double(Rhubarb::Backends::Base).tap do |b|
      allow(b).to receive(:store_result)
    end
  end

  let(:task) do
    t = instance_double(Rhubarb::TaskWrapper)
    allow(t).to receive(:push_request)
    allow(t).to receive(:pop_request)
    allow(t).to receive(:run) do |*args|
      sleep(0.01) # Simulate work
      args.sum
    end
    allow(t).to receive(:options).and_return({})
    t
  end

  let(:tasks) { { "my_app.add" => task } }

  let(:app) do
    a = instance_double(Rhubarb::Application)
    allow(a).to receive(:config).and_return({ worker_concurrency: 4 })
    allow(a).to receive(:tasks).and_return(tasks)
    allow(a).to receive(:backend).and_return(backend)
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
    allow(c).to receive(:app).and_return(app)
    allow(c).to receive(:state).and_return(state)
    allow(c).to receive(:tracer).and_return(tracer)
    allow(c).to receive(:consumer).and_return(consumer)
    c
  end

  def make_request(id)
    r = instance_double(Rhubarb::Worker::Request)
    allow(r).to receive(:task_id).and_return("task-#{id}")
    allow(r).to receive(:task_name).and_return("my_app.add")
    allow(r).to receive(:task).and_return(task)
    allow(r).to receive(:args).and_return([1, 2])
    allow(r).to receive(:kwargs).and_return({})
    allow(r).to receive(:to_context).and_return(instance_double(Rhubarb::Task::Context))
    allow(r).to receive(:to_h).and_return({ task_id: "task-#{id}" })
    r
  end

  def make_delivery_info(id)
    double("DeliveryInfo-#{id}",
      delivery_tag: "tag-#{id}",
      redelivered: false,
      exchange: "celery",
      routing_key: "celery"
    )
  end

  describe Rhubarb::Concurrency::ThreadPool do
    let(:pool) { described_class.new(controller, concurrency: 4) }

    before { pool.start }
    after { pool.stop(timeout: 10) }

    it "handles multiple concurrent tasks" do
      futures = 10.times.map do |i|
        pool.apply(make_request(i), make_delivery_info(i))
      end

      # Wait for all futures to complete
      futures.each { |f| f.wait(5) }

      # Verify all completed
      expect(futures.all?(&:fulfilled?)).to be true
    end

    it "maintains accurate active_count under load" do
      # Submit multiple tasks quickly
      20.times { |i| pool.apply(make_request(i), make_delivery_info(i)) }

      # Active count should be between 0 and concurrency
      sleep 0.05
      expect(pool.active_count).to be_between(0, 4)

      # Wait for completion
      sleep 0.5
      expect(pool.active_count).to eq(0)
    end

    it "handles rapid start/stop cycles" do
      5.times do
        pool.stop(timeout: 2)
        expect(pool.running?).to be false
        pool.start
        expect(pool.running?).to be true
      end
    end

    it "returns accurate info under load" do
      10.times { |i| pool.apply(make_request(i), make_delivery_info(i)) }

      info = pool.info
      expect(info[:concurrency]).to eq(4)
      expect(info[:running]).to be true
      expect(info[:type]).to include("ThreadPool")
    end
  end

  describe Rhubarb::Concurrency::Solo do
    let(:pool) { described_class.new(controller) }

    before { pool.start }
    after { pool.stop }

    it "executes tasks sequentially" do
      execution_order = []
      allow(task).to receive(:run) do |*args|
        execution_order << args
        sleep(0.01)
        args.sum
      end

      3.times { |i| pool.apply(make_request(i), make_delivery_info(i)) }

      expect(execution_order.size).to eq(3)
    end

    it "has active_count of 0 or 1" do
      # Solo pool can only have 0 or 1 active
      expect(pool.active_count).to eq(0)
    end

    it "handles rapid start/stop cycles" do
      5.times do
        pool.stop
        expect(pool.running?).to be false
        pool.start
        expect(pool.running?).to be true
      end
    end
  end

  describe Rhubarb::Concurrency::Prefork, skip: !Process.respond_to?(:fork) do
    let(:real_task) do
      # For prefork we need a real task that can be serialized
      t = instance_double(Rhubarb::TaskWrapper)
      allow(t).to receive(:push_request)
      allow(t).to receive(:pop_request)
      allow(t).to receive(:run) { |*args| args.sum }
      allow(t).to receive(:options).and_return({})
      t
    end

    let(:real_tasks) { { "my_app.add" => real_task } }

    let(:real_app) do
      a = instance_double(Rhubarb::Application)
      allow(a).to receive(:config).and_return({ worker_concurrency: 2 })
      allow(a).to receive(:tasks).and_return(real_tasks)
      allow(a).to receive(:backend).and_return(backend)
      a
    end

    let(:real_controller) do
      c = instance_double(Rhubarb::Worker::Controller)
      allow(c).to receive(:app).and_return(real_app)
      allow(c).to receive(:state).and_return(state)
      allow(c).to receive(:tracer).and_return(tracer)
      allow(c).to receive(:consumer).and_return(consumer)
      c
    end

    let(:pool) { described_class.new(real_controller, concurrency: 2) }

    before { pool.start }
    after { pool.stop(timeout: 10) rescue nil }

    it "spawns configured number of workers" do
      expect(pool.workers.size).to eq(2)
    end

    it "all workers start as available" do
      expect(pool.available_count).to eq(2)
    end

    it "handles grow operation" do
      initial_count = pool.workers.size
      pool.grow(1)
      expect(pool.workers.size).to eq(initial_count + 1)
    end

    it "handles shrink operation" do
      initial_count = pool.workers.size
      pool.shrink(1)
      # Wait for worker to terminate
      sleep 0.5
      expect(pool.workers.size).to eq(initial_count - 1)
    end

    it "handles rapid start/stop cycles" do
      3.times do
        pool.stop(timeout: 5)
        expect(pool.running?).to be false
        expect(pool.workers).to be_empty
        pool.start
        expect(pool.running?).to be true
        expect(pool.workers.size).to eq(2)
      end
    end
  end
end

RSpec.describe "Pool Graceful Shutdown" do
  let(:app) do
    a = instance_double(Rhubarb::Application)
    allow(a).to receive(:config).and_return({ worker_concurrency: 2 })
    a
  end

  let(:state) { Rhubarb::Worker::State.new }

  let(:controller) do
    c = instance_double(Rhubarb::Worker::Controller)
    allow(c).to receive(:app).and_return(app)
    allow(c).to receive(:state).and_return(state)
    c
  end

  describe Rhubarb::Concurrency::ThreadPool do
    it "waits for running tasks on shutdown" do
      task_completed = false

      task = instance_double(Rhubarb::TaskWrapper)
      allow(task).to receive(:push_request)
      allow(task).to receive(:pop_request)
      allow(task).to receive(:run) do
        sleep(0.2)
        task_completed = true
        42
      end

      tracer = instance_double(Rhubarb::Tracer)
      allow(tracer).to receive(:trace).and_yield

      channel = double("Channel")
      allow(channel).to receive(:ack)

      allow(controller).to receive(:tracer).and_return(tracer)
      allow(controller).to receive_message_chain(:consumer, :channel).and_return(channel)

      request = instance_double(Rhubarb::Worker::Request)
      allow(request).to receive(:task_id).and_return("task-1")
      allow(request).to receive(:task_name).and_return("slow_task")
      allow(request).to receive(:task).and_return(task)
      allow(request).to receive(:args).and_return([])
      allow(request).to receive(:kwargs).and_return({})
      allow(request).to receive(:to_context).and_return(instance_double(Rhubarb::Task::Context))

      delivery_info = double("DeliveryInfo", delivery_tag: "tag-1")

      pool = described_class.new(controller, concurrency: 2)
      pool.start
      pool.apply(request, delivery_info)

      # Stop should wait for task
      pool.stop(timeout: 5)

      expect(task_completed).to be true
    end
  end
end
