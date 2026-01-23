# frozen_string_literal: true

RSpec.describe Rhubarb::Backends::Disabled do
  let(:app) do
    instance_double(
      Rhubarb::Application,
      config: {
        result_backend: nil,
        result_serializer: :json,
        result_expires: 3600,
        result_extended: false,
      },
    )
  end

  let(:backend) { described_class.new(app) }

  describe "class attributes" do
    it "does not support native join" do
      expect(described_class.supports_native_join).to be false
    end

    it "does not support autoexpire" do
      expect(described_class.supports_autoexpire).to be false
    end

    it "is not persistent" do
      expect(described_class.persistent).to be false
    end
  end

  describe "#store_result" do
    it "is a no-op" do
      expect { backend.store_result("task-1", "result", "SUCCESS") }.not_to raise_error
    end
  end

  describe "#get_task_meta" do
    it "always returns PENDING status" do
      meta = backend.get_task_meta("any-task")
      expect(meta["status"]).to eq("PENDING")
      expect(meta["result"]).to be_nil
    end
  end

  describe "#get_state" do
    it "always returns PENDING" do
      expect(backend.get_state("any-task")).to eq("PENDING")
    end
  end

  describe "#get_result" do
    it "always returns nil" do
      expect(backend.get_result("any-task")).to be_nil
    end
  end

  describe "#forget" do
    it "is a no-op" do
      expect { backend.forget("task-id") }.not_to raise_error
    end
  end

  describe "#wait_for_result" do
    it "raises BackendError since results cannot be stored" do
      expect do
        backend.wait_for_result("task-id")
      end.to raise_error(Rhubarb::BackendError, /No result backend configured/)
    end
  end

  describe "#save_group" do
    it "is a no-op" do
      expect { backend.save_group("group-id", {}) }.not_to raise_error
    end
  end

  describe "#restore_group" do
    it "always returns nil" do
      expect(backend.restore_group("group-id")).to be_nil
    end
  end

  describe "#delete_group" do
    it "is a no-op" do
      expect { backend.delete_group("group-id") }.not_to raise_error
    end
  end

  describe "#incr" do
    it "raises BackendError since chords require a backend" do
      expect do
        backend.incr("group-id")
      end.to raise_error(Rhubarb::BackendError, /Chords require a result backend/)
    end
  end
end
