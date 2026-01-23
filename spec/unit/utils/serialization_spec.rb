# frozen_string_literal: true

RSpec.describe Rhubarb::Utils::Serialization do
  describe ".encode and .decode" do
    context "with JSON serializer" do
      it "round-trips basic types" do
        data = { "string" => "hello", "number" => 42, "float" => 3.14, "null" => nil }
        encoded = described_class.encode(data, serializer: :json)
        decoded = described_class.decode(encoded, serializer: :json)

        expect(decoded).to eq(data)
      end

      it "round-trips arrays" do
        data = [1, 2, 3, "four", nil]
        encoded = described_class.encode(data, serializer: :json)
        decoded = described_class.decode(encoded, serializer: :json)

        expect(decoded).to eq(data)
      end

      it "round-trips nested structures" do
        data = {
          "nested" => {
            "array" => [1, 2, { "deep" => true }],
          },
        }
        encoded = described_class.encode(data, serializer: :json)
        decoded = described_class.decode(encoded, serializer: :json)

        expect(decoded).to eq(data)
      end

      it "serializes symbols to special format" do
        data = { key: :value }
        encoded = described_class.encode(data, serializer: :json)
        decoded = described_class.decode(encoded, serializer: :json)

        expect(decoded["key"]).to eq(:value)
      end

      it "serializes Time objects" do
        time = Time.now
        data = { "time" => time }
        encoded = described_class.encode(data, serializer: :json)
        decoded = described_class.decode(encoded, serializer: :json)

        expect(decoded["time"]).to be_within(0.001).of(time)
      end

      it "serializes Date objects" do
        date = Date.today
        data = { "date" => date }
        encoded = described_class.encode(data, serializer: :json)
        decoded = described_class.decode(encoded, serializer: :json)

        expect(decoded["date"]).to eq(date)
      end

      it "serializes exceptions" do
        error = StandardError.new("test error")
        data = { "error" => error }
        encoded = described_class.encode(data, serializer: :json)
        decoded = described_class.decode(encoded, serializer: :json)

        expect(decoded["error"]).to be_a(StandardError)
        expect(decoded["error"].message).to eq("test error")
      end

      it "handles nil input" do
        expect(described_class.decode(nil, serializer: :json)).to be_nil
      end

      it "handles empty string input" do
        expect(described_class.decode("", serializer: :json)).to be_nil
      end
    end

    context "with Marshal serializer" do
      it "round-trips Ruby objects" do
        data = { key: :value, array: [1, 2, 3] }
        encoded = described_class.encode(data, serializer: :marshal)
        decoded = described_class.decode(encoded, serializer: :marshal)

        expect(decoded).to eq(data)
      end

      it "preserves object types" do
        data = { time: Time.now, range: 1..10 }
        encoded = described_class.encode(data, serializer: :marshal)
        decoded = described_class.decode(encoded, serializer: :marshal)

        expect(decoded[:time]).to be_a(Time)
        expect(decoded[:range]).to be_a(Range)
      end
    end
  end

  describe ".get_serializer" do
    it "returns JSON serializer for :json" do
      serializer = described_class.get_serializer(:json)
      expect(serializer).to eq(Rhubarb::Utils::Serialization::JsonSerializer)
    end

    it "returns Marshal serializer for :marshal" do
      serializer = described_class.get_serializer(:marshal)
      expect(serializer).to eq(Rhubarb::Utils::Serialization::MarshalSerializer)
    end

    it "raises error for unknown serializer" do
      expect { described_class.get_serializer(:unknown) }.to raise_error(Rhubarb::SerializationError)
    end
  end

  describe ".available_serializers" do
    it "returns list of available serializers" do
      expect(described_class.available_serializers).to include(:json, :msgpack, :marshal)
    end
  end
end
