# frozen_string_literal: true

RSpec.describe Rhubarb::Utils::LimitedSet do
  describe "#add" do
    it "adds items to the set" do
      set = described_class.new(maxlen: 100)
      set.add("item1")
      set.add("item2")

      expect(set.include?("item1")).to be true
      expect(set.include?("item2")).to be true
    end

    it "respects maxlen" do
      set = described_class.new(maxlen: 3)
      5.times { |i| set.add("item#{i}") }

      expect(set.size).to eq(3)
      # Oldest items should be removed
      expect(set.include?("item0")).to be false
      expect(set.include?("item1")).to be false
      expect(set.include?("item4")).to be true
    end

    it "supports << operator" do
      set = described_class.new(maxlen: 10)
      set << "item"

      expect(set.include?("item")).to be true
    end
  end

  describe "#include?" do
    context "with expiration" do
      it "returns false for expired items" do
        set = described_class.new(maxlen: 100, expires: 0.1)
        set.add("item")

        expect(set.include?("item")).to be true
        sleep(0.15)
        expect(set.include?("item")).to be false
      end
    end
  end

  describe "#delete" do
    it "removes items from the set" do
      set = described_class.new(maxlen: 100)
      set.add("item")
      set.delete("item")

      expect(set.include?("item")).to be false
    end
  end

  describe "#clear" do
    it "removes all items" do
      set = described_class.new(maxlen: 100)
      3.times { |i| set.add("item#{i}") }
      set.clear

      expect(set.empty?).to be true
    end
  end

  describe "#to_a" do
    it "returns all items as an array" do
      set = described_class.new(maxlen: 100)
      set.add("a")
      set.add("b")

      expect(set.to_a).to contain_exactly("a", "b")
    end
  end
end

RSpec.describe Rhubarb::Utils::LRUCache do
  describe "#[]= and #[]" do
    it "stores and retrieves values" do
      cache = described_class.new(maxsize: 10)
      cache[:key] = "value"

      expect(cache[:key]).to eq("value")
    end

    it "returns nil for missing keys" do
      cache = described_class.new(maxsize: 10)

      expect(cache[:missing]).to be_nil
    end
  end

  describe "LRU eviction" do
    it "evicts least recently used items" do
      cache = described_class.new(maxsize: 3)
      cache[:a] = 1
      cache[:b] = 2
      cache[:c] = 3

      # Access :a to make it recently used
      cache[:a]

      # Add new item, should evict :b (least recently used)
      cache[:d] = 4

      expect(cache[:a]).to eq(1)
      expect(cache[:b]).to be_nil
      expect(cache[:c]).to eq(3)
      expect(cache[:d]).to eq(4)
    end
  end

  describe "#fetch" do
    it "returns the value if present" do
      cache = described_class.new(maxsize: 10)
      cache[:key] = "value"

      expect(cache.fetch(:key)).to eq("value")
    end

    it "returns default if key is missing" do
      cache = described_class.new(maxsize: 10)

      expect(cache.fetch(:missing, "default")).to eq("default")
    end

    it "yields block if key is missing" do
      cache = described_class.new(maxsize: 10)

      expect(cache.fetch(:missing) { "computed" }).to eq("computed")
    end
  end

  describe "#key?" do
    it "returns true for existing keys" do
      cache = described_class.new(maxsize: 10)
      cache[:key] = "value"

      expect(cache.key?(:key)).to be true
    end

    it "returns false for missing keys" do
      cache = described_class.new(maxsize: 10)

      expect(cache.key?(:missing)).to be false
    end
  end

  describe "#delete" do
    it "removes the key" do
      cache = described_class.new(maxsize: 10)
      cache[:key] = "value"
      cache.delete(:key)

      expect(cache.key?(:key)).to be false
    end
  end

  describe "#clear" do
    it "removes all entries" do
      cache = described_class.new(maxsize: 10)
      cache[:a] = 1
      cache[:b] = 2
      cache.clear

      expect(cache.empty?).to be true
    end
  end
end

RSpec.describe Rhubarb::Utils::Counter do
  describe "#increment" do
    it "increments the count" do
      counter = described_class.new
      counter.increment(:key)
      counter.increment(:key)

      expect(counter[:key]).to eq(2)
    end

    it "accepts an amount" do
      counter = described_class.new
      counter.increment(:key, 5)

      expect(counter[:key]).to eq(5)
    end
  end

  describe "#decrement" do
    it "decrements the count" do
      counter = described_class.new
      counter.increment(:key, 10)
      counter.decrement(:key, 3)

      expect(counter[:key]).to eq(7)
    end
  end

  describe "#total" do
    it "returns the sum of all counts" do
      counter = described_class.new
      counter.increment(:a, 5)
      counter.increment(:b, 3)

      expect(counter.total).to eq(8)
    end
  end

  describe "#most_common" do
    it "returns entries sorted by count descending" do
      counter = described_class.new
      counter[:a] = 5
      counter[:b] = 10
      counter[:c] = 3

      expect(counter.most_common.map(&:first)).to eq(%i[b a c])
    end

    it "limits results with n parameter" do
      counter = described_class.new
      counter[:a] = 5
      counter[:b] = 10
      counter[:c] = 3

      expect(counter.most_common(2).size).to eq(2)
    end
  end
end
