# frozen_string_literal: true

RSpec.describe Rhubarb::Task::Retry do
  describe ".should_retry?" do
    it "returns true by default" do
      exc = StandardError.new("error")
      expect(described_class.should_retry?(exc)).to be true
    end

    it "returns false for excluded errors" do
      exc = ArgumentError.new("bad arg")
      options = { dont_retry_errors: [ArgumentError] }
      expect(described_class.should_retry?(exc, options)).to be false
    end

    it "returns true only for specified errors" do
      options = { retry_errors: [IOError] }

      io_error = IOError.new("io error")
      expect(described_class.should_retry?(io_error, options)).to be true

      std_error = StandardError.new("error")
      expect(described_class.should_retry?(std_error, options)).to be false
    end

    it "checks inheritance for retry_errors" do
      options = { retry_errors: [StandardError] }
      exc = RuntimeError.new("runtime")
      expect(described_class.should_retry?(exc, options)).to be true
    end
  end

  describe ".calculate_delay" do
    it "returns default delay without backoff" do
      delay = described_class.calculate_delay(0, {})
      expect(delay).to eq(180) # Default 3 minutes
    end

    it "returns countdown if specified" do
      delay = described_class.calculate_delay(0, countdown: 60)
      expect(delay).to eq(60)
    end

    it "calculates exponential backoff" do
      options = { backoff: true, default_retry_delay: 10 }

      delay0 = described_class.calculate_delay(0, options.merge(retry_backoff_jitter: false))
      delay1 = described_class.calculate_delay(1, options.merge(retry_backoff_jitter: false))
      delay2 = described_class.calculate_delay(2, options.merge(retry_backoff_jitter: false))

      expect(delay0).to eq(10)  # 10 * 2^0
      expect(delay1).to eq(20)  # 10 * 2^1
      expect(delay2).to eq(40)  # 10 * 2^2
    end

    it "respects max backoff" do
      options = {
        backoff: true,
        default_retry_delay: 10,
        retry_backoff_max: 50,
        retry_backoff_jitter: false,
      }

      delay = described_class.calculate_delay(5, options)
      expect(delay).to eq(50) # Capped at max
    end

    it "adds jitter when enabled" do
      options = {
        backoff: true,
        default_retry_delay: 100,
        retry_backoff_jitter: true,
      }

      delays = 10.times.map { described_class.calculate_delay(0, options) }
      # With jitter, not all delays should be exactly the same
      expect(delays.uniq.size).to be > 1
    end
  end

  describe "DEFAULTS" do
    it "has expected default values" do
      expect(described_class::DEFAULTS[:max_retries]).to eq(3)
      expect(described_class::DEFAULTS[:default_retry_delay]).to eq(180)
      expect(described_class::DEFAULTS[:retry_backoff]).to be false
      expect(described_class::DEFAULTS[:retry_backoff_max]).to eq(600)
    end
  end
end
