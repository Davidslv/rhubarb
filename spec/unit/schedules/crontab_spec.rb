# frozen_string_literal: true

RSpec.describe Rhubarb::Schedules::Crontab do
  describe "#initialize" do
    it "creates a crontab with default values (every minute)" do
      crontab = described_class.new
      expect(crontab.minute).to eq(Set.new(0..59))
      expect(crontab.hour).to eq(Set.new(0..23))
      expect(crontab.day_of_week).to eq(Set.new(0..6))
      expect(crontab.day_of_month).to eq(Set.new(1..31))
      expect(crontab.month_of_year).to eq(Set.new(1..12))
    end

    it "accepts integer values" do
      crontab = described_class.new(minute: 30, hour: 9)
      expect(crontab.minute).to eq(Set.new([30]))
      expect(crontab.hour).to eq(Set.new([9]))
    end

    it "accepts array values" do
      crontab = described_class.new(minute: [0, 15, 30, 45])
      expect(crontab.minute).to eq(Set.new([0, 15, 30, 45]))
    end

    it "accepts range values" do
      crontab = described_class.new(hour: 9..17)
      expect(crontab.hour).to eq(Set.new(9..17))
    end

    it "accepts step expressions" do
      crontab = described_class.new(minute: "*/15")
      expect(crontab.minute).to eq(Set.new([0, 15, 30, 45]))
    end

    it "accepts range with step" do
      crontab = described_class.new(minute: "0-30/10")
      expect(crontab.minute).to eq(Set.new([0, 10, 20, 30]))
    end

    it "accepts comma-separated values" do
      crontab = described_class.new(hour: "9,12,18")
      expect(crontab.hour).to eq(Set.new([9, 12, 18]))
    end

    it "accepts day names" do
      crontab = described_class.new(day_of_week: "mon")
      expect(crontab.day_of_week).to eq(Set.new([1]))
    end

    it "accepts month names" do
      crontab = described_class.new(month_of_year: "jan")
      expect(crontab.month_of_year).to eq(Set.new([1]))
    end

    it "normalizes Sunday (7) to 0" do
      crontab = described_class.new(day_of_week: 7)
      expect(crontab.day_of_week).to eq(Set.new([0]))
    end

    it "raises for out of range values" do
      expect { described_class.new(minute: 60) }.to raise_error(ArgumentError)
      expect { described_class.new(hour: 25) }.to raise_error(ArgumentError)
    end
  end

  describe "#is_due?" do
    it "returns true when all fields match" do
      # Create a crontab that matches the current time
      now = Time.now
      crontab = described_class.new(
        minute: now.min,
        hour: now.hour,
        day_of_week: now.wday,
        day_of_month: now.day,
        month_of_year: now.month,
      )
      expect(crontab.is_due?(now)).to be true
    end

    it "returns false when minute doesn't match" do
      now = Time.now
      other_minute = (now.min + 1) % 60
      crontab = described_class.new(minute: other_minute)
      expect(crontab.is_due?(now)).to be false
    end

    it "returns false when hour doesn't match" do
      now = Time.now
      other_hour = (now.hour + 1) % 24
      crontab = described_class.new(minute: now.min, hour: other_hour)
      expect(crontab.is_due?(now)).to be false
    end

    it "wildcard matches all values" do
      crontab = described_class.new # All wildcards
      expect(crontab.is_due?).to be true
    end
  end

  describe "#remaining_estimate" do
    it "returns is_due: true when due" do
      crontab = described_class.new # Every minute
      result = crontab.remaining_estimate
      expect(result[:is_due]).to be true
    end

    it "returns is_due: false with next_run_in when not due" do
      # Create a crontab for a specific minute that's not now
      now = Time.now
      next_minute = (now.min + 2) % 60
      crontab = described_class.new(minute: next_minute)

      result = crontab.remaining_estimate
      # Should not be due if we're not at that minute
      if now.min != next_minute
        expect(result[:is_due]).to be false
        expect(result[:next_run_in]).to be > 0
      end
    end

    it "doesn't run again in the same minute" do
      crontab = described_class.new # Every minute
      last_run = Time.now

      result = crontab.remaining_estimate(last_run)
      expect(result[:is_due]).to be false
    end
  end

  describe "#find_next_run" do
    it "finds the next matching time" do
      now = Time.new(2024, 1, 15, 10, 30, 0)
      crontab = described_class.new(minute: 45)

      next_run = crontab.find_next_run(now)
      expect(next_run.min).to eq(45)
      expect(next_run).to be > now
    end

    it "handles hour rollover" do
      now = Time.new(2024, 1, 15, 10, 50, 0)
      crontab = described_class.new(minute: 15)

      next_run = crontab.find_next_run(now)
      expect(next_run.min).to eq(15)
      expect(next_run.hour).to eq(11)
    end
  end

  describe "#to_h" do
    it "converts to hash representation" do
      crontab = described_class.new(minute: 30, hour: 9)
      hash = crontab.to_h

      expect(hash[:type]).to eq("crontab")
      expect(hash[:minute]).to eq("30")
      expect(hash[:hour]).to eq("9")
    end
  end

  describe ".from_h" do
    it "creates from hash representation" do
      hash = { type: "crontab", minute: "30", hour: "9" }
      crontab = described_class.from_h(hash)

      expect(crontab.minute).to eq(Set.new([30]))
      expect(crontab.hour).to eq(Set.new([9]))
    end

    it "handles string keys" do
      hash = { "type" => "crontab", "minute" => "*/15" }
      crontab = described_class.from_h(hash)

      expect(crontab.minute).to eq(Set.new([0, 15, 30, 45]))
    end
  end

  describe "#==" do
    it "returns true for equal crontabs" do
      c1 = described_class.new(minute: 30, hour: 9)
      c2 = described_class.new(minute: 30, hour: 9)
      expect(c1).to eq(c2)
    end

    it "returns false for different crontabs" do
      c1 = described_class.new(minute: 30)
      c2 = described_class.new(minute: 45)
      expect(c1).not_to eq(c2)
    end
  end

  describe "#to_s" do
    it "returns human-readable string" do
      crontab = described_class.new(minute: 30, hour: 9)
      expect(crontab.to_s).to include("Crontab")
      expect(crontab.to_s).to include("minute=30")
      expect(crontab.to_s).to include("hour=9")
    end
  end
end
