# frozen_string_literal: true

RSpec.describe Rhubarb::Canvas::Stamping do
  let(:app) do
    instance_double(Rhubarb::Application).tap do |a|
      allow(a).to receive(:tasks).and_return({})
    end
  end

  before do
    allow(Rhubarb).to receive(:app).and_return(app)
  end

  describe "SignatureStamping" do
    let(:sig) { Rhubarb::Canvas::Signature.new("my_app.add", app: app) }

    describe "#stamp" do
      it "adds stamps" do
        sig.stamp(correlation_id: "abc-123", tenant_id: "tenant-1")

        expect(sig.stamps[:correlation_id]).to eq("abc-123")
        expect(sig.stamps[:tenant_id]).to eq("tenant-1")
      end

      it "returns self for chaining" do
        expect(sig.stamp(key: "value")).to eq(sig)
      end

      it "merges with existing stamps" do
        sig.stamp(key1: "value1")
        sig.stamp(key2: "value2")

        expect(sig.stamps[:key1]).to eq("value1")
        expect(sig.stamps[:key2]).to eq("value2")
      end
    end

    describe "#stamps" do
      it "returns empty hash by default" do
        expect(sig.stamps).to eq({})
      end

      it "returns copy of stamps" do
        sig.stamp(key: "value")
        stamps = sig.stamps
        stamps[:other] = "other"

        expect(sig.stamps).not_to have_key(:other)
      end
    end

    describe "#clear_stamps" do
      it "removes all stamps" do
        sig.stamp(key1: "value1", key2: "value2")
        sig.clear_stamps

        expect(sig.stamps).to be_empty
      end
    end

    describe "#stamp?" do
      it "returns true if stamp exists" do
        sig.stamp(key: "value")
        expect(sig.stamp?(:key)).to be true
      end

      it "returns false if stamp does not exist" do
        expect(sig.stamp?(:key)).to be false
      end
    end

    describe "#get_stamp" do
      it "returns stamp value" do
        sig.stamp(key: "value")
        expect(sig.get_stamp(:key)).to eq("value")
      end

      it "returns nil for missing stamp" do
        expect(sig.get_stamp(:missing)).to be_nil
      end
    end
  end

  describe "CanvasStamping" do
    let(:sig1) { Rhubarb::Canvas::Signature.new("my_app.add", args: [1], app: app) }
    let(:sig2) { Rhubarb::Canvas::Signature.new("my_app.add", args: [2], app: app) }

    describe "Chain#stamp" do
      it "stamps all tasks in chain" do
        chain = Rhubarb::Canvas::Chain.new([sig1, sig2], app: app)
        chain.stamp(correlation_id: "chain-123")

        expect(sig1.stamps[:correlation_id]).to eq("chain-123")
        expect(sig2.stamps[:correlation_id]).to eq("chain-123")
      end
    end

    describe "Group#stamp" do
      it "stamps all tasks in group" do
        group = Rhubarb::Canvas::Group.new([sig1, sig2], app: app)
        group.stamp(tenant_id: "tenant-1")

        expect(sig1.stamps[:tenant_id]).to eq("tenant-1")
        expect(sig2.stamps[:tenant_id]).to eq("tenant-1")
      end
    end

    describe "Chord#stamp" do
      let(:callback) { Rhubarb::Canvas::Signature.new("my_app.sum", app: app) }
      let(:group) { Rhubarb::Canvas::Group.new([sig1, sig2], app: app) }

      it "stamps header and body" do
        chord = Rhubarb::Canvas::Chord.new(group, callback, app: app)
        chord.stamp(request_id: "req-123")

        expect(sig1.stamps[:request_id]).to eq("req-123")
        expect(sig2.stamps[:request_id]).to eq("req-123")
        expect(callback.stamps[:request_id]).to eq("req-123")
      end
    end
  end

  describe "StampVisitor" do
    describe "#visit" do
      it "can be overridden" do
        visitor = Class.new(described_class::StampVisitor) do
          def visit(_signature, stamps)
            stamps[:visited] = true
          end
        end.new

        stamps = {}
        sig = Rhubarb::Canvas::Signature.new("my_app.add", app: app)
        visitor.visit(sig, stamps)

        expect(stamps[:visited]).to be true
      end
    end
  end

  describe "CorrelationVisitor" do
    let(:visitor) { described_class::CorrelationVisitor.new }

    it "sets correlation_id if missing" do
      sig = Rhubarb::Canvas::Signature.new("my_app.add", app: app)
      stamps = {}

      visitor.visit(sig, stamps)

      expect(stamps[:correlation_id]).to eq(sig.id)
    end

    it "preserves existing correlation_id" do
      sig = Rhubarb::Canvas::Signature.new("my_app.add", app: app)
      stamps = { correlation_id: "existing-id" }

      visitor.visit(sig, stamps)

      expect(stamps[:correlation_id]).to eq("existing-id")
    end
  end

  describe "StampManager" do
    let(:manager) { described_class::StampManager.new }

    describe "#add_visitor" do
      it "adds a visitor" do
        visitor = described_class::StampVisitor.new
        manager.add_visitor(visitor)

        expect(manager.visitors).to include(visitor)
      end
    end

    describe "#remove_visitor" do
      it "removes a visitor" do
        visitor = described_class::StampVisitor.new
        manager.add_visitor(visitor)
        manager.remove_visitor(visitor)

        expect(manager.visitors).not_to include(visitor)
      end
    end

    describe "#apply" do
      it "applies all visitors to a signature" do
        visitor = Class.new(described_class::StampVisitor) do
          def visit(_signature, stamps)
            stamps[:processed] = true
          end
        end.new

        manager.add_visitor(visitor)
        sig = Rhubarb::Canvas::Signature.new("my_app.add", app: app)

        stamps = manager.apply(sig)

        expect(stamps[:processed]).to be true
      end

      it "passes initial stamps to visitors" do
        visitor = Class.new(described_class::StampVisitor) do
          def visit(_signature, stamps)
            stamps[:seen_initial] = stamps[:initial] == true
          end
        end.new

        manager.add_visitor(visitor)
        sig = Rhubarb::Canvas::Signature.new("my_app.add", app: app)

        stamps = manager.apply(sig, initial: true)

        expect(stamps[:seen_initial]).to be true
      end
    end

    describe "#process" do
      let(:sig1) { Rhubarb::Canvas::Signature.new("my_app.add", app: app) }
      let(:sig2) { Rhubarb::Canvas::Signature.new("my_app.add", app: app) }

      it "processes a chain" do
        visitor = Class.new(described_class::StampVisitor) do
          def visit(_signature, stamps)
            stamps[:count] ||= 0
            stamps[:count] += 1
          end
        end.new

        manager.add_visitor(visitor)
        chain = Rhubarb::Canvas::Chain.new([sig1, sig2], app: app)

        manager.process(chain, {})

        # Each signature should have been visited and stamped
        expect(sig1.stamps).not_to be_empty
        expect(sig2.stamps).not_to be_empty
      end

      it "processes a group" do
        visitor = described_class::CorrelationVisitor.new
        manager.add_visitor(visitor)

        group = Rhubarb::Canvas::Group.new([sig1, sig2], app: app)
        manager.process(group, correlation_id: "group-123")

        expect(sig1.stamps[:correlation_id]).to eq("group-123")
        expect(sig2.stamps[:correlation_id]).to eq("group-123")
      end
    end
  end

  describe ".propagate_headers" do
    it "propagates headers to child" do
      parent_headers = {
        correlation_id: "parent-123",
        tenant_id: "tenant-1",
        task_id: "should-not-propagate",
      }

      sig = Rhubarb::Canvas::Signature.new("my_app.add", app: app)
      described_class.propagate_headers(parent_headers, sig)

      expect(sig.stamps[:correlation_id]).to eq("parent-123")
      expect(sig.stamps[:tenant_id]).to eq("tenant-1")
      expect(sig.stamps).not_to have_key(:task_id)
    end

    it "respects exclude list" do
      parent_headers = {
        key1: "value1",
        key2: "value2",
      }

      sig = Rhubarb::Canvas::Signature.new("my_app.add", app: app)
      described_class.propagate_headers(parent_headers, sig, exclude: [:key2])

      expect(sig.stamps[:key1]).to eq("value1")
      expect(sig.stamps).not_to have_key(:key2)
    end
  end

  describe ".extract_stamps" do
    it "extracts stamps from context" do
      context = double("Context",
                       correlation_id: "corr-123",
                       root_id: "root-123",
                       parent_id: nil,
                       group_id: nil,
                       chord_id: nil,
                       trace_id: nil,
                       span_id: nil,)
      allow(context).to receive_messages(respond_to?: true, headers: {})

      stamps = described_class.extract_stamps(context)

      expect(stamps[:correlation_id]).to eq("corr-123")
      expect(stamps[:root_id]).to eq("root-123")
    end
  end

  describe ".merge_stamps" do
    it "merges stamps into options headers" do
      options = { queue: "default" }
      stamps = { correlation_id: "abc-123" }

      result = described_class.merge_stamps(options, stamps)

      expect(result[:headers]["correlation_id"]).to eq("abc-123")
      expect(result[:queue]).to eq("default")
    end

    it "preserves existing headers" do
      options = { headers: { "existing" => "value" } }
      stamps = { new_key: "new_value" }

      result = described_class.merge_stamps(options, stamps)

      expect(result[:headers]["existing"]).to eq("value")
      expect(result[:headers]["new_key"]).to eq("new_value")
    end

    it "returns options unchanged if stamps are empty" do
      options = { queue: "default" }

      result = described_class.merge_stamps(options, {})

      expect(result).to eq(options)
    end
  end
end
