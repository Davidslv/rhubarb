# frozen_string_literal: true

RSpec.describe Rhubarb::Signals::Signal do
  describe "#connect" do
    it "connects a receiver" do
      signal = described_class.new(:test)
      receiver = ->(_sender, **kwargs) { kwargs[:value] }

      signal.connect(receiver)

      expect(signal.connected?(receiver)).to be true
    end

    it "connects a block" do
      signal = described_class.new(:test)
      received = nil

      signal.connect { |_sender, **kwargs| received = kwargs[:value] }
      signal.send(self, value: 42)

      expect(received).to eq(42)
    end

    it "raises error for non-callable receiver" do
      signal = described_class.new(:test)

      expect { signal.connect("not callable") }.to raise_error(ArgumentError)
    end
  end

  describe "#disconnect" do
    it "disconnects a receiver" do
      signal = described_class.new(:test)
      receiver = ->(sender, **kwargs) {}

      signal.connect(receiver)
      result = signal.disconnect(receiver)

      expect(result).to be true
      expect(signal.connected?(receiver)).to be false
    end

    it "returns false if receiver not found" do
      signal = described_class.new(:test)
      receiver = ->(sender, **kwargs) {}

      result = signal.disconnect(receiver)

      expect(result).to be false
    end
  end

  describe "#send" do
    it "calls all connected receivers" do
      signal = described_class.new(:test)
      results = []

      signal.connect { |_, **kwargs| results << "a:#{kwargs[:value]}" }
      signal.connect { |_, **kwargs| results << "b:#{kwargs[:value]}" }

      signal.send(self, value: 42)

      expect(results).to eq(["a:42", "b:42"])
    end

    it "returns list of [receiver, response] tuples" do
      signal = described_class.new(:test)
      signal.connect { |_, **_kwargs| "result1" }
      signal.connect { |_, **_kwargs| "result2" }

      responses = signal.send(self)

      expect(responses.map(&:last)).to eq(["result1", "result2"])
    end

    it "captures exceptions in responses" do
      signal = described_class.new(:test)
      signal.connect { |_, **_kwargs| raise "error" }

      responses = signal.send(self)

      expect(responses.first.last).to be_a(RuntimeError)
    end

    it "filters by sender" do
      signal = described_class.new(:test)
      sender1 = Object.new
      sender2 = Object.new
      results = []

      signal.connect(sender: sender1) { |_, **_kwargs| results << "sender1" }
      signal.connect { |_, **_kwargs| results << "all" }

      signal.send(sender2)

      expect(results).to eq(["all"])
    end
  end

  describe "#send!" do
    it "raises on receiver error" do
      signal = described_class.new(:test)
      signal.connect { |_, **_kwargs| raise "error" }

      expect { signal.send!(self) }.to raise_error(RuntimeError, "error")
    end
  end

  describe "#receivers?" do
    it "returns true when receivers are connected" do
      signal = described_class.new(:test)
      signal.connect { |_, **_kwargs| }

      expect(signal.receivers?).to be true
    end

    it "returns false when no receivers" do
      signal = described_class.new(:test)

      expect(signal.receivers?).to be false
    end
  end

  describe "#receiver_count" do
    it "returns the number of receivers" do
      signal = described_class.new(:test)
      3.times { signal.connect { |_, **_kwargs| } }

      expect(signal.receiver_count).to eq(3)
    end
  end

  describe "#clear" do
    it "removes all receivers" do
      signal = described_class.new(:test)
      3.times { signal.connect { |_, **_kwargs| } }

      signal.clear

      expect(signal.receivers?).to be false
    end
  end

  describe "#connect_via" do
    it "connects with optional sender filter" do
      signal = described_class.new(:test)
      sender = Object.new
      result = nil

      signal.connect_via(sender) { |_, **kwargs| result = kwargs[:value] }

      signal.send(Object.new, value: 1)
      expect(result).to be_nil

      signal.send(sender, value: 2)
      expect(result).to eq(2)
    end
  end
end

RSpec.describe Rhubarb::Signals::TaskSignals do
  it "defines task lifecycle signals" do
    expect(described_class::BEFORE_TASK_PUBLISH).to be_a(Rhubarb::Signals::Signal)
    expect(described_class::AFTER_TASK_PUBLISH).to be_a(Rhubarb::Signals::Signal)
    expect(described_class::TASK_RECEIVED).to be_a(Rhubarb::Signals::Signal)
    expect(described_class::TASK_PRERUN).to be_a(Rhubarb::Signals::Signal)
    expect(described_class::TASK_POSTRUN).to be_a(Rhubarb::Signals::Signal)
    expect(described_class::TASK_SUCCESS).to be_a(Rhubarb::Signals::Signal)
    expect(described_class::TASK_FAILURE).to be_a(Rhubarb::Signals::Signal)
  end
end

RSpec.describe Rhubarb::Signals::WorkerSignals do
  it "defines worker lifecycle signals" do
    expect(described_class::WORKER_INIT).to be_a(Rhubarb::Signals::Signal)
    expect(described_class::WORKER_READY).to be_a(Rhubarb::Signals::Signal)
    expect(described_class::WORKER_SHUTDOWN).to be_a(Rhubarb::Signals::Signal)
  end
end
