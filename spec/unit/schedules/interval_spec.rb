# frozen_string_literal: true

RSpec.describe Rhubarb::Schedules::Interval do
  describe "#initialize" do
    it "creates an interval with seconds" do
      interval = described_class.new(30)
      expect(interval.every).to eq(30)
      expect(interval.unit).to eq(:seconds)
    end

    it "creates an interval with minutes" do
      interval = described_class.new(5, :minutes)
      expect(interval.every).to eq(5)
      expect(interval.unit).to eq(:minutes)
    end

    it "creates an interval with hours" do
      interval = described_class.new(1, :hours)
      expect(interval.every).to eq(1)
      expect(interval.unit).to eq(:hours)
    end

    it "creates an interval with days" do
      interval = described_class.new(1, :days)
      expect(interval.every).to eq(1)
      expect(interval.unit).to eq(:days)
    end

    it "raises for invalid unit" do
      expect { described_class.new(1, :invalid) }.to raise_error(ArgumentError)
    end

    it "raises for non-positive interval" do
      expect { described_class.new(0) }.to raise_error(ArgumentError)
      expect { described_class.new(-1) }.to raise_error(ArgumentError)
    end
  end

  describe ".seconds" do
    it "creates seconds interval" do
      interval = described_class.seconds(30)
      expect(interval.total_seconds).to eq(30)
    end
  end

  describe ".minutes" do
    it "creates minutes interval" do
      interval = described_class.minutes(5)
      expect(interval.total_seconds).to eq(300)
    end
  end

  describe ".hours" do
    it "creates hours interval" do
      interval = described_class.hours(2)
      expect(interval.total_seconds).to eq(7200)
    end
  end

  describe ".days" do
    it "creates days interval" do
      interval = described_class.days(1)
      expect(interval.total_seconds).to eq(86_400)
    end
  end

  describe "#total_seconds" do
    it "calculates total seconds for seconds" do
      expect(described_class.new(30, :seconds).total_seconds).to eq(30)
    end

    it "calculates total seconds for minutes" do
      expect(described_class.new(5, :minutes).total_seconds).to eq(300)
    end

    it "calculates total seconds for hours" do
      expect(described_class.new(2, :hours).total_seconds).to eq(7200)
    end

    it "calculates total seconds for days" do
      expect(described_class.new(1, :days).total_seconds).to eq(86_400)
    end
  end

  describe "#is_due?" do
    it "returns true when never run" do
      interval = described_class.new(30)
      expect(interval.is_due?(nil)).to be true
    end

    it "returns true when enough time has passed" do
      interval = described_class.new(30)
      last_run = Time.now - 31
      expect(interval.is_due?(last_run)).to be true
    end

    it "returns false when not enough time has passed" do
      interval = described_class.new(30)
      last_run = Time.now - 10
      expect(interval.is_due?(last_run)).to be false
    end
  end

  describe "#remaining_estimate" do
    it "returns is_due: true when never run" do
      interval = described_class.new(30)
      result = interval.remaining_estimate(nil)
      expect(result[:is_due]).to be true
      expect(result[:next_run_in]).to eq(0)
    end

    it "returns is_due: true when interval has passed" do
      interval = described_class.new(30)
      result = interval.remaining_estimate(Time.now - 31)
      expect(result[:is_due]).to be true
    end

    it "returns is_due: false with remaining time" do
      interval = described_class.new(30)
      result = interval.remaining_estimate(Time.now - 10)
      expect(result[:is_due]).to be false
      expect(result[:next_run_in]).to be_within(1).of(20)
    end
  end

  describe "#find_next_run" do
    it "returns now when never run" do
      interval = described_class.new(30)
      next_run = interval.find_next_run(nil)
      expect(next_run).to be_within(1).of(Time.now)
    end

    it "returns next run time based on last run" do
      interval = described_class.new(30)
      last_run = Time.now - 10
      next_run = interval.find_next_run(last_run)
      expect(next_run).to be_within(1).of(last_run + 30)
    end
  end

  describe "#to_h" do
    it "converts to hash representation" do
      interval = described_class.new(5, :minutes)
      hash = interval.to_h

      expect(hash[:type]).to eq("interval")
      expect(hash[:every]).to eq(5)
      expect(hash[:unit]).to eq("minutes")
    end
  end

  describe ".from_h" do
    it "creates from hash representation" do
      hash = { type: "interval", every: 5, unit: "minutes" }
      interval = described_class.from_h(hash)

      expect(interval.every).to eq(5)
      expect(interval.unit).to eq(:minutes)
    end

    it "handles string keys" do
      hash = { "type" => "interval", "every" => 30, "unit" => "seconds" }
      interval = described_class.from_h(hash)

      expect(interval.every).to eq(30)
      expect(interval.unit).to eq(:seconds)
    end
  end

  describe "#==" do
    it "returns true for equal intervals" do
      i1 = described_class.new(5, :minutes)
      i2 = described_class.new(5, :minutes)
      expect(i1).to eq(i2)
    end

    it "returns true for equivalent intervals" do
      i1 = described_class.new(60, :seconds)
      i2 = described_class.new(1, :minutes)
      expect(i1).to eq(i2)
    end

    it "returns false for different intervals" do
      i1 = described_class.new(30, :seconds)
      i2 = described_class.new(60, :seconds)
      expect(i1).not_to eq(i2)
    end
  end

  describe "#<=>" do
    it "compares by total seconds" do
      i1 = described_class.new(30, :seconds)
      i2 = described_class.new(1, :minutes)
      expect(i1 < i2).to be true
    end

    it "supports sorting" do
      intervals = [
        described_class.new(1, :hours),
        described_class.new(30, :seconds),
        described_class.new(5, :minutes),
      ]
      sorted = intervals.sort
      expect(sorted.map(&:total_seconds)).to eq([30, 300, 3600])
    end
  end

  describe "#to_s" do
    it "returns human-readable string for singular unit" do
      interval = described_class.new(1, :minute)
      expect(interval.to_s).to eq("<Interval: every 1 minute>")
    end

    it "returns human-readable string for plural unit" do
      interval = described_class.new(5, :minutes)
      expect(interval.to_s).to eq("<Interval: every 5 minutes>")
    end
  end
end
