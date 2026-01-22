# frozen_string_literal: true

RSpec.describe Rhubarb::Worker::State do
  let(:state) { described_class.new }
  let(:mock_request) do
    instance_double(Rhubarb::Worker::Request, task_id: "task-123")
  end

  describe "#initialize" do
    it "creates empty request sets" do
      expect(state.active_count).to eq(0)
      expect(state.reserved_count).to eq(0)
    end
  end

  describe "#active_requests" do
    it "allows adding requests" do
      state.active_requests.add(mock_request)
      expect(state.active_count).to eq(1)
    end

    it "allows removing requests" do
      state.active_requests.add(mock_request)
      state.active_requests.remove(mock_request)
      expect(state.active_count).to eq(0)
    end
  end

  describe "#revoked?" do
    it "returns false for non-revoked tasks" do
      expect(state.revoked?("task-123")).to be false
    end

    it "returns true for revoked tasks" do
      state.revoked.add("task-123")
      expect(state.revoked?("task-123")).to be true
    end
  end

  describe "#increment_total" do
    it "increments total count" do
      state.increment_total
      state.increment_total
      expect(state.total).to eq(2)
    end

    it "tracks per-task counts" do
      state.increment_total("my_app.add")
      state.increment_total("my_app.add")
      state.increment_total("my_app.multiply")

      expect(state.total("my_app.add")).to eq(2)
      expect(state.total("my_app.multiply")).to eq(1)
    end
  end

  describe "#clear" do
    it "resets all state" do
      state.active_requests.add(mock_request)
      state.revoked.add("task-456")
      state.increment_total

      state.clear

      expect(state.active_count).to eq(0)
      expect(state.revoked?("task-456")).to be false
      expect(state.total).to eq(0)
    end
  end

  describe "#snapshot" do
    it "returns current state" do
      state.active_requests.add(mock_request)
      state.increment_total

      snapshot = state.snapshot

      expect(snapshot[:active].size).to eq(1)
      expect(snapshot[:total]).to eq(1)
    end
  end
end

RSpec.describe Rhubarb::Worker::RequestSet do
  let(:set) { described_class.new }
  let(:request1) { instance_double(Rhubarb::Worker::Request, task_id: "task-1") }
  let(:request2) { instance_double(Rhubarb::Worker::Request, task_id: "task-2") }

  describe "#add" do
    it "adds a request" do
      set.add(request1)
      expect(set.size).to eq(1)
    end

    it "supports << operator" do
      set << request1
      expect(set.include?(request1)).to be true
    end
  end

  describe "#remove" do
    it "removes a request" do
      set.add(request1)
      set.remove(request1)
      expect(set.empty?).to be true
    end
  end

  describe "#[]" do
    it "returns request by task_id" do
      set.add(request1)
      expect(set["task-1"]).to eq(request1)
    end

    it "returns nil for unknown task_id" do
      expect(set["unknown"]).to be_nil
    end
  end

  describe "#each" do
    it "iterates over requests" do
      set.add(request1)
      set.add(request2)

      task_ids = set.map(&:task_id)
      expect(task_ids).to contain_exactly("task-1", "task-2")
    end
  end

  describe "#to_a" do
    it "returns array of requests" do
      set.add(request1)
      set.add(request2)

      expect(set.to_a).to contain_exactly(request1, request2)
    end
  end
end

RSpec.describe Rhubarb::Worker::RevokedSet do
  let(:set) { described_class.new(max_size: 3, expires: nil) }

  describe "#add" do
    it "adds a task_id" do
      set.add("task-1")
      expect(set.include?("task-1")).to be true
    end
  end

  describe "#include?" do
    it "returns false for non-revoked tasks" do
      expect(set.include?("task-1")).to be false
    end

    it "returns true for revoked tasks" do
      set.add("task-1")
      expect(set.include?("task-1")).to be true
    end
  end

  describe "max_size" do
    it "trims oldest entries when exceeded" do
      set.add("task-1")
      sleep 0.01
      set.add("task-2")
      sleep 0.01
      set.add("task-3")
      sleep 0.01
      set.add("task-4")

      expect(set.size).to eq(3)
      expect(set.include?("task-1")).to be false  # oldest removed
      expect(set.include?("task-4")).to be true   # newest kept
    end
  end

  describe "expiration" do
    let(:expiring_set) { described_class.new(max_size: 100, expires: 0.1) }

    it "expires old entries" do
      expiring_set.add("task-1")
      sleep 0.15
      expect(expiring_set.include?("task-1")).to be false
    end
  end

  describe "#remove" do
    it "removes a task_id" do
      set.add("task-1")
      set.remove("task-1")
      expect(set.include?("task-1")).to be false
    end
  end

  describe "#clear" do
    it "removes all entries" do
      set.add("task-1")
      set.add("task-2")
      set.clear
      expect(set.size).to eq(0)
    end
  end
end

RSpec.describe Rhubarb::Worker::Counter do
  let(:counter) { described_class.new }

  describe "#increment" do
    it "increments total" do
      counter.increment
      counter.increment
      expect(counter.total).to eq(2)
    end

    it "increments per-task count" do
      counter.increment("task_a")
      counter.increment("task_a")
      counter.increment("task_b")

      expect(counter.get("task_a")).to eq(2)
      expect(counter.get("task_b")).to eq(1)
    end
  end

  describe "#get" do
    it "returns total when no task_name" do
      counter.increment
      expect(counter.get).to eq(1)
    end

    it "returns per-task count when task_name given" do
      counter.increment("task_a")
      expect(counter.get("task_a")).to eq(1)
    end

    it "returns 0 for unknown tasks" do
      expect(counter.get("unknown")).to eq(0)
    end
  end

  describe "#per_task" do
    it "returns all per-task counts" do
      counter.increment("task_a")
      counter.increment("task_b")

      expect(counter.per_task).to eq({ "task_a" => 1, "task_b" => 1 })
    end
  end

  describe "#clear" do
    it "resets all counts" do
      counter.increment("task_a")
      counter.clear

      expect(counter.total).to eq(0)
      expect(counter.per_task).to be_empty
    end
  end
end
