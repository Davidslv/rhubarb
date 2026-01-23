# frozen_string_literal: true

RSpec.describe Rhubarb::Result::AsyncResult do
  let(:mock_backend) do
    instance_double(Rhubarb::Backends::Base)
  end

  let(:app) do
    instance_double(Rhubarb::Application, backend: mock_backend)
  end

  let(:result) { described_class.new("task-123", app: app) }

  describe "state constants" do
    it "defines PENDING" do
      expect(described_class::PENDING).to eq(:pending)
    end

    it "defines SUCCESS" do
      expect(described_class::SUCCESS).to eq(:success)
    end

    it "defines FAILURE" do
      expect(described_class::FAILURE).to eq(:failure)
    end

    it "defines READY_STATES" do
      expect(described_class::READY_STATES).to include(:success, :failure, :revoked, :rejected)
    end
  end

  describe "#initialize" do
    it "stores the task_id" do
      expect(result.task_id).to eq("task-123")
    end

    it "stores the app" do
      expect(result.app).to eq(app)
    end

    it "aliases id to task_id" do
      expect(result.id).to eq("task-123")
    end
  end

  describe "#state" do
    it "returns the current task state" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "SUCCESS" })
      expect(result.state).to eq(:success)
    end

    it "normalizes state to lowercase symbol" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "PENDING" })
      expect(result.state).to eq(:pending)
    end

    it "returns PENDING for nil status" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => nil })
      expect(result.state).to eq(:pending)
    end
  end

  describe "#ready?" do
    it "returns true when task succeeded" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "SUCCESS" })
      expect(result.ready?).to be true
    end

    it "returns true when task failed" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "FAILURE" })
      expect(result.ready?).to be true
    end

    it "returns false when task is pending" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "PENDING" })
      expect(result.ready?).to be false
    end

    it "returns false when task is started" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "STARTED" })
      expect(result.ready?).to be false
    end
  end

  describe "#successful?" do
    it "returns true when state is SUCCESS" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "SUCCESS" })
      expect(result.successful?).to be true
    end

    it "returns false for other states" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "FAILURE" })
      expect(result.successful?).to be false
    end
  end

  describe "#failed?" do
    it "returns true when state is FAILURE" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "FAILURE" })
      expect(result.failed?).to be true
    end

    it "returns false for other states" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "SUCCESS" })
      expect(result.failed?).to be false
    end
  end

  describe "#get" do
    it "returns the result from the backend" do
      allow(mock_backend).to receive(:wait_for_result).and_return(42)
      expect(result.get).to eq(42)
    end

    it "passes timeout option to backend" do
      expect(mock_backend).to receive(:wait_for_result).with(
        "task-123",
        timeout: 10,
        interval: 0.5,
        propagate: true,
      ).and_return(42)

      result.get(timeout: 10)
    end

    it "passes propagate option to backend" do
      expect(mock_backend).to receive(:wait_for_result).with(
        "task-123",
        timeout: nil,
        interval: 0.5,
        propagate: false,
      ).and_return({ "exc_type" => "RuntimeError" })

      result.get(propagate: false)
    end

    it "caches the result after retrieval" do
      allow(mock_backend).to receive(:wait_for_result).and_return(42).once
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "SUCCESS", "result" => 42 })

      result.get
      # Second call should use cache
      expect(result.state).to eq(:success)
    end
  end

  describe "#wait" do
    it "waits for task to complete without returning result" do
      call_count = 0
      allow(mock_backend).to receive(:get_task_meta) do
        call_count += 1
        if call_count >= 3
          { "status" => "SUCCESS" }
        else
          { "status" => "PENDING" }
        end
      end

      returned = result.wait(interval: 0.01)
      expect(returned).to eq(result)
    end

    it "raises ResultTimeoutError if timeout exceeded" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "PENDING" })

      expect do
        result.wait(timeout: 0.1, interval: 0.05)
      end.to raise_error(Rhubarb::ResultTimeoutError)
    end
  end

  describe "#info" do
    it "returns metadata about the task" do
      allow(mock_backend).to receive(:get_task_meta).and_return({
                                                                  "status" => "SUCCESS",
                                                                  "result" => 42,
                                                                  "date_done" => "2024-01-01T00:00:00Z",
                                                                  "traceback" => nil,
                                                                })

      info = result.info
      expect(info[:task_id]).to eq("task-123")
      expect(info[:status]).to eq("SUCCESS")
      expect(info[:result]).to eq(42)
    end
  end

  describe "#children" do
    it "returns AsyncResult instances for child tasks" do
      allow(mock_backend).to receive(:get_task_meta).and_return({
                                                                  "status" => "SUCCESS",
                                                                  "children" => ["child-1", "child-2"],
                                                                })

      children = result.children
      expect(children.size).to eq(2)
      expect(children.first).to be_a(described_class)
      expect(children.first.task_id).to eq("child-1")
    end

    it "returns empty array when no children" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "SUCCESS" })
      expect(result.children).to eq([])
    end
  end

  describe "#forget" do
    it "removes the result from backend" do
      expect(mock_backend).to receive(:forget).with("task-123")
      result.forget
    end
  end

  describe "#revoke" do
    it "marks the task as revoked" do
      expect(mock_backend).to receive(:mark_as_revoked).with("task-123", reason: "revoked")
      result.revoke
    end
  end

  describe "#==" do
    it "returns true for same task_id" do
      other = described_class.new("task-123", app: app)
      expect(result == other).to be true
    end

    it "returns false for different task_id" do
      other = described_class.new("task-456", app: app)
      expect(result == other).to be false
    end

    it "returns false for non-AsyncResult" do
      expect(result == "task-123").to be false
    end
  end

  describe "#hash" do
    it "returns hash based on task_id" do
      other = described_class.new("task-123", app: app)
      expect(result.hash).to eq(other.hash)
    end
  end

  describe "#to_s" do
    it "returns string representation" do
      allow(mock_backend).to receive(:get_task_meta).and_return({ "status" => "PENDING" })
      expect(result.to_s).to include("task-123")
      expect(result.to_s).to include("pending")
    end
  end
end
