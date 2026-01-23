# frozen_string_literal: true

RSpec.describe Rhubarb::Utils::ThreadLocal do
  after do
    # Clean up thread-local storage
    Thread.current.keys.grep(/^rhubarb_/).each do |key|
      Thread.current[key] = nil
    end
  end

  describe ".[]= and .[]" do
    it "stores and retrieves thread-local values" do
      described_class[:test_key] = "value"

      expect(described_class[:test_key]).to eq("value")
    end

    it "isolates values between threads" do
      described_class[:test_key] = "main_thread"

      other_value = nil
      Thread.new do
        described_class[:test_key] = "other_thread"
        other_value = described_class[:test_key]
      end.join

      expect(described_class[:test_key]).to eq("main_thread")
      expect(other_value).to eq("other_thread")
    end
  end

  describe ".delete" do
    it "removes the value" do
      described_class[:test_key] = "value"
      described_class.delete(:test_key)

      expect(described_class[:test_key]).to be_nil
    end
  end

  describe ".fetch" do
    it "returns the value if present" do
      described_class[:test_key] = "value"

      expect(described_class.fetch(:test_key)).to eq("value")
    end

    it "returns default if not present" do
      expect(described_class.fetch(:missing, "default")).to eq("default")
    end
  end
end

RSpec.describe Rhubarb::Utils::LocalStack do
  describe "#push and #pop" do
    it "follows LIFO order" do
      stack = described_class.new
      stack.push("first")
      stack.push("second")
      stack.push("third")

      expect(stack.pop).to eq("third")
      expect(stack.pop).to eq("second")
      expect(stack.pop).to eq("first")
      expect(stack.pop).to be_nil
    end
  end

  describe "#top" do
    it "returns the top item without removing it" do
      stack = described_class.new
      stack.push("item")

      expect(stack.top).to eq("item")
      expect(stack.top).to eq("item")
      expect(stack.size).to eq(1)
    end

    it "returns nil for empty stack" do
      stack = described_class.new

      expect(stack.top).to be_nil
    end
  end

  describe "#empty?" do
    it "returns true for empty stack" do
      stack = described_class.new

      expect(stack.empty?).to be true
    end

    it "returns false for non-empty stack" do
      stack = described_class.new
      stack.push("item")

      expect(stack.empty?).to be false
    end
  end

  describe "#size" do
    it "returns the number of items" do
      stack = described_class.new
      3.times { |i| stack.push(i) }

      expect(stack.size).to eq(3)
    end
  end

  describe "#clear" do
    it "removes all items" do
      stack = described_class.new
      3.times { |i| stack.push(i) }
      stack.clear

      expect(stack.empty?).to be true
    end
  end

  describe "thread isolation" do
    it "maintains separate stacks per thread" do
      stack = described_class.new
      stack.push("main")

      other_top = nil
      Thread.new do
        stack.push("other")
        other_top = stack.top
      end.join

      expect(stack.top).to eq("main")
      expect(other_top).to eq("other")
    end
  end
end

RSpec.describe Rhubarb::Utils::LocalValue do
  describe "#value" do
    it "returns the stored value" do
      local = described_class.new
      local.value = "test"

      expect(local.value).to eq("test")
    end

    it "returns default when not set" do
      local = described_class.new("default")

      expect(local.value).to eq("default")
    end

    it "calls factory for default" do
      call_count = 0
      local = described_class.new do
        call_count += 1
        "computed"
      end

      expect(local.value).to eq("computed")
      expect(local.value).to eq("computed")
      expect(call_count).to eq(1)
    end
  end

  describe "#reset!" do
    it "clears the value" do
      local = described_class.new("default")
      local.value = "set"
      local.reset!

      expect(local.set?).to be false
    end
  end

  describe "thread isolation" do
    it "maintains separate values per thread" do
      local = described_class.new("default")
      local.value = "main"

      other_value = nil
      Thread.new do
        other_value = local.value
        local.value = "other"
        other_value = local.value
      end.join

      expect(local.value).to eq("main")
      expect(other_value).to eq("other")
    end
  end
end
