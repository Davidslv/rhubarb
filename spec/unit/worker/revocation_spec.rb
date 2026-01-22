# frozen_string_literal: true

RSpec.describe Rhubarb::Worker::Revocation do
  let(:revocation) { described_class.new }

  before do
    allow(Rhubarb).to receive(:logger).and_return(nil)
  end

  describe "#revoke" do
    it "adds task ID to revoked list" do
      revocation.revoke("task-123")
      expect(revocation.revoked?("task-123")).to be true
    end

    it "sets terminate flag" do
      revocation.revoke("task-123", terminate: true, signal: :KILL)
      info = revocation.get("task-123")
      expect(info[:terminate]).to be true
      expect(info[:signal]).to eq("KILL")
    end

    it "sets expiry" do
      revocation.revoke("task-123", expires: 1)
      expect(revocation.revoked?("task-123")).to be true

      sleep 1.1
      expect(revocation.revoked?("task-123")).to be false
    end
  end

  describe "#revoke_by_stamp" do
    it "revokes by stamp value" do
      revocation.revoke_by_stamp(:tenant_id, "tenant-123")

      expect(revocation.revoked?("task-1", stamps: { tenant_id: "tenant-123" })).to be true
      expect(revocation.revoked?("task-2", stamps: { tenant_id: "tenant-456" })).to be false
    end
  end

  describe "#revoked?" do
    it "returns false for non-revoked task" do
      expect(revocation.revoked?("unknown-task")).to be false
    end

    it "checks by ID first" do
      revocation.revoke("task-123")
      expect(revocation.revoked?("task-123")).to be true
    end

    it "checks by stamps" do
      revocation.revoke_by_stamp(:group_id, "group-123")
      expect(revocation.revoked?("any-task", stamps: { group_id: "group-123" })).to be true
    end
  end

  describe "#get" do
    it "returns revocation info" do
      revocation.revoke("task-123", terminate: true)
      info = revocation.get("task-123")

      expect(info[:terminate]).to be true
      expect(info[:revoked_at]).to be_a(Time)
    end

    it "returns nil for non-revoked task" do
      expect(revocation.get("unknown")).to be_nil
    end

    it "returns nil for expired revocation" do
      revocation.revoke("task-123", expires: 0.01)
      sleep 0.02
      expect(revocation.get("task-123")).to be_nil
    end
  end

  describe "#termination_info" do
    it "returns termination info when terminate is true" do
      revocation.revoke("task-123", terminate: true, signal: :KILL)
      info = revocation.termination_info("task-123")

      expect(info[:terminate]).to be true
      expect(info[:signal]).to eq("KILL")
    end

    it "returns nil when not terminating" do
      revocation.revoke("task-123", terminate: false)
      expect(revocation.termination_info("task-123")).to be_nil
    end
  end

  describe "#restore" do
    it "removes revocation" do
      revocation.revoke("task-123")
      result = revocation.restore("task-123")

      expect(result).to be true
      expect(revocation.revoked?("task-123")).to be false
    end

    it "returns false for non-revoked task" do
      expect(revocation.restore("unknown")).to be false
    end
  end

  describe "#clear" do
    it "removes all revocations" do
      revocation.revoke("task-1")
      revocation.revoke("task-2")
      revocation.clear

      expect(revocation.size).to eq(0)
    end
  end

  describe "#size" do
    it "returns count of active revocations" do
      expect(revocation.size).to eq(0)

      revocation.revoke("task-1")
      revocation.revoke("task-2")

      expect(revocation.size).to eq(2)
    end
  end

  describe "#revoked_task_ids" do
    it "returns list of revoked IDs" do
      revocation.revoke("task-1")
      revocation.revoke("task-2")

      expect(revocation.revoked_task_ids).to contain_exactly("task-1", "task-2")
    end
  end

  describe "#to_h / #load" do
    it "exports and imports revocations" do
      revocation.revoke("task-123", terminate: true)
      data = revocation.to_h

      new_revocation = described_class.new
      new_revocation.load(data)

      expect(new_revocation.revoked?("task-123")).to be true
      expect(new_revocation.get("task-123")[:terminate]).to be true
    end
  end

  describe "capacity management" do
    it "enforces max entries" do
      small_revocation = described_class.new(max_entries: 10)

      15.times { |i| small_revocation.revoke("task-#{i}") }

      # Should have removed oldest entries
      expect(small_revocation.size).to be <= 10
    end
  end
end
