# frozen_string_literal: true

RSpec.describe Rhubarb::Backends::Base do
  let(:app) do
    instance_double(
      Rhubarb::Application,
      config: {
        result_backend: "redis://localhost:6379/0",
        result_serializer: :json,
        result_expires: 3600,
        result_extended: false,
      },
    )
  end

  let(:backend) do
    # Create a concrete implementation for testing
    Class.new(described_class) do
      def initialize(app, url: nil)
        super
        @storage = {}
      end

      def _get(key)
        @storage[key]
      end

      def _set(key, value)
        @storage[key] = value
      end

      def _delete(key)
        @storage.delete(key)
      end
    end.new(app)
  end

  describe "class attributes" do
    it "has supports_native_join defaulting to false" do
      expect(described_class.supports_native_join).to be false
    end

    it "has supports_autoexpire defaulting to false" do
      expect(described_class.supports_autoexpire).to be false
    end

    it "has persistent defaulting to true" do
      expect(described_class.persistent).to be true
    end
  end

  describe "task state constants" do
    it "defines PENDING" do
      expect(described_class::PENDING).to eq("PENDING")
    end

    it "defines SUCCESS" do
      expect(described_class::SUCCESS).to eq("SUCCESS")
    end

    it "defines FAILURE" do
      expect(described_class::FAILURE).to eq("FAILURE")
    end

    it "defines REVOKED" do
      expect(described_class::REVOKED).to eq("REVOKED")
    end

    it "defines READY_STATES" do
      expect(described_class::READY_STATES).to include("SUCCESS", "FAILURE", "REVOKED", "REJECTED")
    end
  end

  describe "#store_result" do
    it "stores task result with metadata" do
      backend.store_result("task-123", 42, "SUCCESS")

      meta = backend.get_task_meta("task-123")
      expect(meta["status"]).to eq("SUCCESS")
      expect(meta["result"]).to eq(42)
      expect(meta["date_done"]).not_to be_nil
    end

    it "stores traceback when provided" do
      backend.store_result("task-456", nil, "FAILURE", traceback: "Error trace")

      meta = backend.get_task_meta("task-456")
      expect(meta["traceback"]).to eq("Error trace")
    end
  end

  describe "#mark_as_started" do
    it "stores task as STARTED with metadata" do
      backend.mark_as_started("task-789", meta: { pid: 12_345 })

      expect(backend.get_state("task-789")).to eq("STARTED")
    end
  end

  describe "#mark_as_done" do
    it "stores task as SUCCESS with result" do
      backend.mark_as_done("task-abc", { answer: 42 })

      expect(backend.get_state("task-abc")).to eq("SUCCESS")
      expect(backend.get_result("task-abc")).to eq({ "answer" => 42 })
    end
  end

  describe "#mark_as_failure" do
    it "stores task as FAILURE with exception info" do
      exc = StandardError.new("Something went wrong")
      backend.mark_as_failure("task-fail", exc)

      expect(backend.get_state("task-fail")).to eq("FAILURE")
      result = backend.get_result("task-fail")
      expect(result["exc_type"]).to eq("StandardError")
      expect(result["exc_message"]).to eq("Something went wrong")
    end
  end

  describe "#mark_as_revoked" do
    it "stores task as REVOKED with reason" do
      backend.mark_as_revoked("task-revoke", reason: "User requested")

      expect(backend.get_state("task-revoke")).to eq("REVOKED")
      result = backend.get_result("task-revoke")
      expect(result["reason"]).to eq("User requested")
      expect(result["terminated"]).to be true
    end
  end

  describe "#get_task_meta" do
    it "returns PENDING for unknown tasks" do
      meta = backend.get_task_meta("unknown-task")

      expect(meta["status"]).to eq("PENDING")
      expect(meta["result"]).to be_nil
    end

    it "returns stored metadata for known tasks" do
      backend.mark_as_done("known-task", "result-value")

      meta = backend.get_task_meta("known-task")
      expect(meta["status"]).to eq("SUCCESS")
      expect(meta["result"]).to eq("result-value")
    end
  end

  describe "#forget" do
    it "removes task result" do
      backend.mark_as_done("forget-task", "value")
      expect(backend.get_state("forget-task")).to eq("SUCCESS")

      backend.forget("forget-task")
      expect(backend.get_state("forget-task")).to eq("PENDING")
    end
  end

  describe "#wait_for_result" do
    it "returns immediately if task is ready" do
      backend.mark_as_done("ready-task", "done-value")

      result = backend.wait_for_result("ready-task")
      expect(result).to eq("done-value")
    end

    it "raises ResultTimeoutError if timeout exceeded" do
      expect do
        backend.wait_for_result("pending-task", timeout: 0.1, interval: 0.05)
      end.to raise_error(Rhubarb::ResultTimeoutError)
    end

    it "propagates failure exceptions by default" do
      exc = StandardError.new("Task failed")
      backend.mark_as_failure("failed-task", exc)

      expect do
        backend.wait_for_result("failed-task")
      end.to raise_error(StandardError, "Task failed")
    end

    it "returns result without propagation when propagate: false" do
      exc = StandardError.new("Task failed")
      backend.mark_as_failure("failed-task-2", exc)

      result = backend.wait_for_result("failed-task-2", propagate: false)
      expect(result["exc_type"]).to eq("StandardError")
    end
  end

  describe "#save_group and #restore_group" do
    it "saves and restores group metadata" do
      group_data = { "id" => "group-123", "result" => ["task-1", "task-2"] }
      backend.save_group("group-123", group_data)

      restored = backend.restore_group("group-123")
      expect(restored["id"]).to eq("group-123")
      expect(restored["result"]).to eq(["task-1", "task-2"])
    end

    it "returns nil for unknown groups" do
      expect(backend.restore_group("unknown-group")).to be_nil
    end
  end

  describe "#delete_group" do
    it "removes group metadata" do
      backend.save_group("delete-group", { "id" => "delete-group" })
      backend.delete_group("delete-group")

      expect(backend.restore_group("delete-group")).to be_nil
    end
  end

  describe "#incr" do
    it "raises NotImplementedError in base class" do
      expect do
        backend.incr("group-id")
      end.to raise_error(NotImplementedError)
    end
  end

  describe "key generation" do
    it "generates correct task key prefix" do
      expect(described_class::TASK_KEYPREFIX).to eq("celery-task-meta-")
    end

    it "generates correct group key prefix" do
      expect(described_class::GROUP_KEYPREFIX).to eq("celery-taskset-meta-")
    end
  end
end
