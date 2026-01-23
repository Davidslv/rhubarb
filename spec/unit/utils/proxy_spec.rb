# frozen_string_literal: true

RSpec.describe Rhubarb::Utils::Proxy do
  describe "#__evaluate__" do
    it "evaluates the thunk lazily" do
      evaluated = false
      proxy = described_class.new do
        evaluated = true
        "result"
      end

      expect(evaluated).to be false
      expect(proxy.__evaluate__).to eq("result")
      expect(evaluated).to be true
    end

    it "caches the result" do
      call_count = 0
      proxy = described_class.new do
        call_count += 1
        "result"
      end

      3.times { proxy.__evaluate__ }
      expect(call_count).to eq(1)
    end
  end

  describe "#__evaluated__?" do
    it "returns false before evaluation" do
      proxy = described_class.new { "result" }
      expect(proxy.__evaluated__?).to be false
    end

    it "returns true after evaluation" do
      proxy = described_class.new { "result" }
      proxy.__evaluate__
      expect(proxy.__evaluated__?).to be true
    end
  end

  describe "method delegation" do
    it "delegates methods to the target" do
      proxy = described_class.new { "hello" }
      expect(proxy.upcase).to eq("HELLO")
      expect(proxy.length).to eq(5)
    end

    it "works with arrays" do
      proxy = described_class.new { [1, 2, 3] }
      expect(proxy.sum).to eq(6)
      expect(proxy.map { |x| x * 2 }).to eq([2, 4, 6])
    end

    it "works with hashes" do
      proxy = described_class.new { { a: 1, b: 2 } }
      expect(proxy[:a]).to eq(1)
      expect(proxy.keys).to eq([:a, :b])
    end
  end

  describe "#is_a?" do
    it "returns true for the target's class" do
      proxy = described_class.new { "hello" }
      expect(proxy.is_a?(String)).to be true
    end
  end

  describe "#==" do
    it "compares with the target value" do
      proxy = described_class.new { 42 }
      expect(proxy == 42).to be true
      expect(proxy == 43).to be false
    end
  end

  describe "#nil?" do
    it "returns true for nil target" do
      proxy = described_class.new { nil }
      expect(proxy.nil?).to be true
    end

    it "returns false for non-nil target" do
      proxy = described_class.new { "hello" }
      expect(proxy.nil?).to be false
    end
  end
end

RSpec.describe Rhubarb::Utils::CachedProxy do
  describe "#value" do
    it "evaluates and caches the value" do
      call_count = 0
      proxy = described_class.new do
        call_count += 1
        "result"
      end

      expect(call_count).to eq(0)
      expect(proxy.value).to eq("result")
      expect(call_count).to eq(1)
      expect(proxy.value).to eq("result")
      expect(call_count).to eq(1)
    end
  end

  describe "#evaluated?" do
    it "tracks evaluation state" do
      proxy = described_class.new { "result" }

      expect(proxy.evaluated?).to be false
      proxy.value
      expect(proxy.evaluated?).to be true
    end
  end

  describe "#reset!" do
    it "allows re-evaluation" do
      call_count = 0
      proxy = described_class.new do
        call_count += 1
        "result"
      end

      proxy.value
      expect(call_count).to eq(1)

      proxy.reset!
      expect(proxy.evaluated?).to be false

      proxy.value
      expect(call_count).to eq(2)
    end
  end
end
