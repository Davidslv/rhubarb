# frozen_string_literal: true

RSpec.describe Rhubarb::Result::GroupResult do
  # Create a simple in-memory backend for testing
  let(:mock_backend_class) do
    Class.new do
      class << self
        attr_accessor :supports_native_join
      end
      self.supports_native_join = false

      def delete_group(group_id); end
      def save_group(group_id, result); end
      def restore_group(_group_id) = nil
      def get_many(_task_ids) = {}
    end
  end

  let(:mock_backend) { mock_backend_class.new }

  let(:app) do
    instance_double(Rhubarb::Application, backend: mock_backend)
  end

  let(:result1) do
    r = instance_double(Rhubarb::Result::AsyncResult, task_id: "task-1")
    allow(r).to receive_messages(ready?: false, successful?: false, failed?: false, get: 10)
    allow(r).to receive(:forget)
    allow(r).to receive(:revoke)
    r
  end

  let(:result2) do
    r = instance_double(Rhubarb::Result::AsyncResult, task_id: "task-2")
    allow(r).to receive_messages(ready?: false, successful?: false, failed?: false, get: 20)
    allow(r).to receive(:forget)
    allow(r).to receive(:revoke)
    r
  end

  let(:results) { [result1, result2] }
  let(:group_result) { described_class.new("group-123", results, app: app) }

  describe "#initialize" do
    it "stores the group_id" do
      expect(group_result.group_id).to eq("group-123")
    end

    it "stores the results" do
      expect(group_result.results).to eq(results)
    end

    it "aliases id to group_id" do
      expect(group_result.id).to eq("group-123")
    end
  end

  describe "#backend" do
    it "returns the app's backend" do
      expect(group_result.backend).to eq(mock_backend)
    end
  end

  describe "#get" do
    before do
      allow(result1).to receive(:ready?).and_return(true)
      allow(result2).to receive(:ready?).and_return(true)
    end

    it "returns results from all tasks" do
      results = group_result.get
      expect(results).to eq([10, 20])
    end

    it "passes options to individual results" do
      expect(result1).to receive(:get).with(timeout: 10, propagate: false, interval: 1.0)
      expect(result2).to receive(:get).with(timeout: 10, propagate: false, interval: 1.0)

      group_result.get(timeout: 10, propagate: false, interval: 1.0)
    end
  end

  describe "#ready?" do
    it "returns true when all tasks are ready" do
      allow(result1).to receive(:ready?).and_return(true)
      allow(result2).to receive(:ready?).and_return(true)

      expect(group_result.ready?).to be true
    end

    it "returns false when any task is not ready" do
      allow(result1).to receive(:ready?).and_return(true)
      allow(result2).to receive(:ready?).and_return(false)

      expect(group_result.ready?).to be false
    end
  end

  describe "#successful?" do
    it "returns true when all tasks succeeded" do
      allow(result1).to receive(:successful?).and_return(true)
      allow(result2).to receive(:successful?).and_return(true)

      expect(group_result.successful?).to be true
    end

    it "returns false when any task did not succeed" do
      allow(result1).to receive(:successful?).and_return(true)
      allow(result2).to receive(:successful?).and_return(false)

      expect(group_result.successful?).to be false
    end
  end

  describe "#failed?" do
    it "returns true when any task failed" do
      allow(result1).to receive(:failed?).and_return(false)
      allow(result2).to receive(:failed?).and_return(true)

      expect(group_result.failed?).to be true
    end

    it "returns false when no task failed" do
      allow(result1).to receive(:failed?).and_return(false)
      allow(result2).to receive(:failed?).and_return(false)

      expect(group_result.failed?).to be false
    end
  end

  describe "#waiting?" do
    it "returns true when not ready" do
      allow(result1).to receive(:ready?).and_return(false)
      expect(group_result.waiting?).to be true
    end

    it "returns false when ready" do
      allow(result1).to receive(:ready?).and_return(true)
      allow(result2).to receive(:ready?).and_return(true)
      expect(group_result.waiting?).to be false
    end
  end

  describe "#completed_count" do
    it "returns the number of completed tasks" do
      allow(result1).to receive(:ready?).and_return(true)
      allow(result2).to receive(:ready?).and_return(false)

      expect(group_result.completed_count).to eq(1)
    end
  end

  describe "#wait" do
    it "waits until all tasks are ready" do
      call_count = 0
      allow(result1).to receive(:ready?) do
        call_count > 1
      end
      allow(result2).to receive(:ready?) do
        call_count > 2
      end

      # Simulate progress with each poll
      original_sleep = Kernel.method(:sleep)
      allow_any_instance_of(Object).to receive(:sleep) do |_, _interval|
        call_count += 1
        original_sleep.call(0.001) # Speed up test
      end

      returned = group_result.wait(interval: 0.01)
      expect(returned).to eq(group_result)
    end

    it "raises ResultTimeoutError if timeout exceeded" do
      allow(result1).to receive(:ready?).and_return(false)

      expect do
        group_result.wait(timeout: 0.1, interval: 0.05)
      end.to raise_error(Rhubarb::ResultTimeoutError)
    end
  end

  describe "Enumerable" do
    it "includes Enumerable" do
      expect(described_class.ancestors).to include(Enumerable)
    end

    it "iterates over results" do
      collected = group_result.map { |r| r }
      expect(collected).to eq(results)
    end
  end

  describe "#size" do
    it "returns the number of tasks" do
      expect(group_result.size).to eq(2)
    end

    it "aliases length to size" do
      expect(group_result.length).to eq(2)
    end
  end

  describe "#[]" do
    it "returns result at index" do
      expect(group_result[0]).to eq(result1)
      expect(group_result[1]).to eq(result2)
    end
  end

  describe "#forget" do
    it "forgets all results" do
      expect(result1).to receive(:forget)
      expect(result2).to receive(:forget)
      expect(mock_backend).to receive(:delete_group).with("group-123")

      group_result.forget
    end
  end

  describe "#revoke" do
    it "revokes all tasks" do
      expect(result1).to receive(:revoke).with(terminate: false)
      expect(result2).to receive(:revoke).with(terminate: false)

      group_result.revoke
    end

    it "supports terminate option" do
      expect(result1).to receive(:revoke).with(terminate: true)
      expect(result2).to receive(:revoke).with(terminate: true)

      group_result.revoke(terminate: true)
    end
  end

  describe "#join" do
    before do
      allow(result1).to receive(:ready?).and_return(true)
      allow(result2).to receive(:ready?).and_return(true)
    end

    it "returns results in completion order" do
      results = group_result.join
      expect(results).to eq([10, 20])
    end

    it "calls callback for each result" do
      callback_calls = []
      group_result.join do |task_id, value|
        callback_calls << [task_id, value]
      end

      expect(callback_calls).to include(["task-1", 10])
      expect(callback_calls).to include(["task-2", 20])
    end
  end

  describe "#join_native" do
    # NOTE: Native join with Redis backend is tested in integration tests.
    # Here we test the fallback behavior when backend doesn't support native join.

    context "when backend does not support native join" do
      it "falls back to regular join" do
        allow(result1).to receive(:ready?).and_return(true)
        allow(result2).to receive(:ready?).and_return(true)

        results = group_result.join_native
        expect(results).to eq([10, 20])
      end
    end
  end

  describe "#save" do
    it "saves group to backend" do
      expect(mock_backend).to receive(:save_group).with("group-123", {
                                                          "id" => "group-123",
                                                          "result" => ["task-1", "task-2"],
                                                        })

      group_result.save
    end
  end

  describe ".restore" do
    it "restores group from backend" do
      allow(mock_backend).to receive(:restore_group).with("group-123").and_return({
                                                                                    "id" => "group-123",
                                                                                    "result" => ["task-1", "task-2"],
                                                                                  })

      # Need to stub Rhubarb.app for the default case
      allow(Rhubarb).to receive(:app).and_return(app)

      restored = described_class.restore("group-123", app: app)

      expect(restored).to be_a(described_class)
      expect(restored.group_id).to eq("group-123")
      expect(restored.size).to eq(2)
    end

    it "returns nil when group not found" do
      allow(mock_backend).to receive(:restore_group).and_return(nil)
      allow(Rhubarb).to receive(:app).and_return(app)

      expect(described_class.restore("unknown-group", app: app)).to be_nil
    end
  end

  describe "#to_h" do
    it "converts to hash representation" do
      hash = group_result.to_h
      expect(hash["id"]).to eq("group-123")
      expect(hash["result"]).to eq(["task-1", "task-2"])
    end
  end

  describe "#to_s" do
    it "returns string representation" do
      str = group_result.to_s
      expect(str).to include("group-123")
      expect(str).to include("size=2")
    end
  end
end
