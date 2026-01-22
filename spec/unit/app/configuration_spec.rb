# frozen_string_literal: true

RSpec.describe Rhubarb::Configuration do
  describe "#[]= and #[]" do
    it "stores and retrieves values" do
      config = described_class.new
      config[:broker_url] = "amqp://localhost"

      expect(config[:broker_url]).to eq("amqp://localhost")
    end

    it "normalizes keys to symbols" do
      config = described_class.new
      config["broker_url"] = "amqp://localhost"

      expect(config[:broker_url]).to eq("amqp://localhost")
    end

    it "returns defaults for unset keys" do
      config = described_class.new

      expect(config[:task_serializer]).to eq(:json)
      expect(config[:broker_pool_limit]).to eq(10)
    end
  end

  describe "#fetch" do
    it "returns the value if set" do
      config = described_class.new
      config[:key] = "value"

      expect(config.fetch(:key)).to eq("value")
    end

    it "returns default if not set" do
      config = described_class.new

      expect(config.fetch(:unknown, "default")).to eq("default")
    end

    it "yields block if not set" do
      config = described_class.new

      expect(config.fetch(:unknown) { "computed" }).to eq("computed")
    end
  end

  describe "#key?" do
    it "returns true for explicitly set keys" do
      config = described_class.new
      config[:custom] = "value"

      expect(config.key?(:custom)).to be true
    end

    it "returns false for keys only in defaults" do
      config = described_class.new

      expect(config.key?(:task_serializer)).to be false
    end
  end

  describe "#update" do
    it "sets multiple values at once" do
      config = described_class.new
      config.update(broker_url: "amqp://localhost", result_backend: "redis://localhost")

      expect(config[:broker_url]).to eq("amqp://localhost")
      expect(config[:result_backend]).to eq("redis://localhost")
    end
  end

  describe "#to_h" do
    it "merges settings with defaults" do
      config = described_class.new
      config[:broker_url] = "amqp://localhost"

      hash = config.to_h

      expect(hash[:broker_url]).to eq("amqp://localhost")
      expect(hash[:task_serializer]).to eq(:json)
    end
  end

  describe "#settings" do
    it "returns only explicitly set values" do
      config = described_class.new
      config[:broker_url] = "amqp://localhost"

      expect(config.settings.keys).to eq([:broker_url])
    end
  end

  describe "#reset!" do
    it "clears all settings" do
      config = described_class.new
      config[:broker_url] = "amqp://localhost"
      config.reset!

      expect(config.key?(:broker_url)).to be false
      expect(config[:broker_url]).to be_nil
    end
  end

  describe "#delete" do
    it "reverts to default" do
      config = described_class.new
      config[:task_serializer] = :msgpack
      config.delete(:task_serializer)

      expect(config[:task_serializer]).to eq(:json)
    end
  end

  describe "method-style access" do
    it "allows getting values via method call" do
      config = described_class.new
      config[:broker_url] = "amqp://localhost"

      expect(config.broker_url).to eq("amqp://localhost")
    end

    it "allows setting values via assignment" do
      config = described_class.new
      config.broker_url = "amqp://localhost"

      expect(config[:broker_url]).to eq("amqp://localhost")
    end
  end

  describe "#on_change" do
    it "notifies on value changes" do
      config = described_class.new
      changes = []

      config.on_change { |key, old_val, new_val| changes << [key, old_val, new_val] }
      config[:broker_url] = "amqp://localhost"

      expect(changes).to eq([[:broker_url, nil, "amqp://localhost"]])
    end

    it "does not notify when value is the same" do
      config = described_class.new
      config[:broker_url] = "amqp://localhost"

      changes = []
      config.on_change { |key, old_val, new_val| changes << [key, old_val, new_val] }
      config[:broker_url] = "amqp://localhost"

      expect(changes).to be_empty
    end
  end

  describe "#validate!" do
    it "raises error for invalid serializer" do
      config = described_class.new
      config[:task_serializer] = :invalid

      expect { config.validate! }.to raise_error(Rhubarb::ConfigurationError)
    end

    it "accepts valid serializers" do
      config = described_class.new
      config[:task_serializer] = :json

      expect { config.validate! }.not_to raise_error
    end
  end

  describe "#load_from_object" do
    it "loads from a hash" do
      config = described_class.new
      config.load_from_object({ broker_url: "amqp://localhost", result_backend: "redis://localhost" })

      expect(config[:broker_url]).to eq("amqp://localhost")
      expect(config[:result_backend]).to eq("redis://localhost")
    end
  end
end
