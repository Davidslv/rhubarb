# frozen_string_literal: true

RSpec.describe Rhubarb::Utils::RateLimiter do
  describe "#initialize" do
    it "creates a limiter with rate string" do
      limiter = described_class.new("10/s")
      expect(limiter.enabled?).to be true
      expect(limiter.fill_rate).to eq(10.0)
      expect(limiter.capacity).to eq(10.0)
    end

    it "creates a limiter with numeric rate" do
      limiter = described_class.new(5)
      expect(limiter.fill_rate).to eq(5.0)
    end

    it "creates disabled limiter with nil" do
      limiter = described_class.new(nil)
      expect(limiter.enabled?).to be false
    end

    it "parses per-minute rates" do
      limiter = described_class.new("60/m")
      expect(limiter.fill_rate).to eq(1.0) # 60/60 = 1 per second
    end

    it "parses per-hour rates" do
      limiter = described_class.new("3600/h")
      expect(limiter.fill_rate).to eq(1.0) # 3600/3600 = 1 per second
    end

    it "accepts custom capacity" do
      limiter = described_class.new("10/s", capacity: 50)
      expect(limiter.capacity).to eq(50)
    end

    it "raises for invalid rate spec" do
      expect { described_class.new("invalid") }.to raise_error(ArgumentError)
    end

    it "raises for unknown time unit" do
      expect { described_class.new("10/x") }.to raise_error(ArgumentError)
    end
  end

  describe "#acquire" do
    it "returns true when tokens available" do
      limiter = described_class.new("10/s")
      expect(limiter.acquire).to be true
    end

    it "returns true when disabled" do
      limiter = described_class.new(nil)
      expect(limiter.acquire).to be true
    end

    it "consumes tokens" do
      limiter = described_class.new("2/s", capacity: 2)
      expect(limiter.acquire).to be true
      expect(limiter.acquire).to be true
      expect(limiter.acquire).to be false
    end

    it "allows acquiring multiple tokens" do
      limiter = described_class.new("10/s")
      expect(limiter.acquire(5)).to be true
      expect(limiter.available_tokens).to be_within(0.1).of(5)
    end

    it "returns false when not enough tokens" do
      limiter = described_class.new("10/s")
      expect(limiter.acquire(100)).to be false
    end
  end

  describe "#acquire!" do
    it "blocks until token available" do
      limiter = described_class.new("100/s", capacity: 1)
      limiter.acquire # Use the token

      start = Time.now
      result = limiter.acquire!(1, timeout: 0.1)
      elapsed = Time.now - start

      expect(result).to be true
      expect(elapsed).to be < 0.05 # Should get token quickly due to high fill rate
    end

    it "returns false on timeout" do
      limiter = described_class.new("1/s", capacity: 1)
      limiter.acquire # Use the token

      result = limiter.acquire!(1, timeout: 0.01)
      expect(result).to be false
    end
  end

  describe "#time_until_available" do
    it "returns 0 when tokens available" do
      limiter = described_class.new("10/s")
      expect(limiter.time_until_available).to eq(0)
    end

    it "returns time needed to refill" do
      limiter = described_class.new("10/s", capacity: 1)
      limiter.acquire

      time = limiter.time_until_available
      expect(time).to be > 0
      expect(time).to be <= 0.2 # Should be about 0.1s for 10/s rate
    end
  end

  describe "#available_tokens" do
    it "returns current token count" do
      limiter = described_class.new("10/s")
      expect(limiter.available_tokens).to eq(10.0)
    end

    it "returns infinity when disabled" do
      limiter = described_class.new(nil)
      expect(limiter.available_tokens).to eq(Float::INFINITY)
    end

    it "refills over time" do
      limiter = described_class.new("100/s", capacity: 10)
      limiter.acquire(10) # Empty bucket

      sleep 0.05 # Wait for some refill
      expect(limiter.available_tokens).to be > 0
    end
  end

  describe "#reset!" do
    it "restores to full capacity" do
      limiter = described_class.new("10/s")
      limiter.acquire(10)
      expect(limiter.available_tokens).to be < 1

      limiter.reset!
      expect(limiter.available_tokens).to eq(10.0)
    end
  end

  describe "#available?" do
    it "returns true when tokens available" do
      limiter = described_class.new("10/s")
      expect(limiter.available?).to be true
    end

    it "returns false when no tokens" do
      limiter = described_class.new("1/s", capacity: 1)
      limiter.acquire
      expect(limiter.available?).to be false
    end
  end

  describe "#info" do
    it "returns limiter state" do
      limiter = described_class.new("10/s")
      info = limiter.info

      expect(info[:enabled]).to be true
      expect(info[:fill_rate]).to eq(10.0)
      expect(info[:capacity]).to eq(10.0)
      expect(info[:available]).to eq(10.0)
    end

    it "returns disabled info" do
      limiter = described_class.new(nil)
      expect(limiter.info).to eq({ enabled: false })
    end
  end

  describe ".parse_rate_spec" do
    it "parses seconds" do
      rate, cap = described_class.parse_rate_spec("10/s")
      expect(rate).to eq(10.0)
      expect(cap).to eq(10.0)
    end

    it "parses minutes" do
      rate, cap = described_class.parse_rate_spec("60/m")
      expect(rate).to eq(1.0)
      expect(cap).to eq(60.0)
    end

    it "parses hours" do
      rate, cap = described_class.parse_rate_spec("3600/h")
      expect(rate).to eq(1.0)
      expect(cap).to eq(3600.0)
    end

    it "handles decimal rates" do
      rate, _ = described_class.parse_rate_spec("0.5/s")
      expect(rate).to eq(0.5)
    end
  end

  describe "#to_s" do
    it "returns readable string" do
      limiter = described_class.new("10/s")
      expect(limiter.to_s).to include("RateLimiter")
      expect(limiter.to_s).to include("10/s")
    end
  end
end

RSpec.describe Rhubarb::Utils::RateLimiterRegistry do
  describe "#for_task" do
    it "creates limiter for task" do
      registry = described_class.new
      limiter = registry.for_task("my_task", rate: "10/s")
      expect(limiter).to be_a(Rhubarb::Utils::RateLimiter)
    end

    it "reuses existing limiter" do
      registry = described_class.new
      limiter1 = registry.for_task("my_task", rate: "10/s")
      limiter2 = registry.for_task("my_task", rate: "10/s")
      expect(limiter1).to equal(limiter2)
    end

    it "returns disabled limiter when no rate" do
      registry = described_class.new
      limiter = registry.for_task("my_task")
      expect(limiter.enabled?).to be false
    end
  end

  describe "#acquire" do
    it "acquires token for task" do
      registry = described_class.new
      registry.for_task("my_task", rate: "10/s")
      expect(registry.acquire("my_task")).to be true
    end

    it "returns true for unknown task" do
      registry = described_class.new
      expect(registry.acquire("unknown_task")).to be true
    end
  end

  describe "#info" do
    it "returns info for all limiters" do
      registry = described_class.new
      registry.for_task("task1", rate: "10/s")
      registry.for_task("task2", rate: "5/m")

      info = registry.info
      expect(info.keys).to contain_exactly("task1", "task2")
    end
  end

  describe "#clear" do
    it "removes all limiters" do
      registry = described_class.new
      registry.for_task("my_task", rate: "10/s")
      registry.clear
      expect(registry.info).to be_empty
    end
  end
end
