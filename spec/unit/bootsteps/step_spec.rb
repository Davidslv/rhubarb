# frozen_string_literal: true

RSpec.describe Rhubarb::Bootsteps::Step do
  # Define test step classes
  let(:basic_step) do
    Class.new(described_class) do
      name "basic"
    end
  end

  let(:dependent_step) do
    Class.new(described_class) do
      name "dependent"
      requires "basic"
    end
  end

  let(:conditional_step) do
    Class.new(described_class) do
      name "conditional"
      conditional true

      def self.enabled?(parent)
        parent[:enabled]
      end
    end
  end

  describe "class methods" do
    describe ".name" do
      it "returns the configured name" do
        expect(basic_step.name).to eq("basic")
      end

      it "defaults to class name" do
        step = Class.new(described_class)
        expect(step.name).to be_a(String)
      end
    end

    describe ".requires" do
      it "stores dependencies" do
        expect(dependent_step.requires).to eq(["basic"])
      end

      it "accumulates multiple dependencies" do
        step = Class.new(described_class) do
          requires "a"
          requires "b"
        end
        expect(step.requires).to eq(["a", "b"])
      end
    end

    describe ".conditional?" do
      it "returns false by default" do
        expect(basic_step.conditional?).to be false
      end

      it "returns true when marked conditional" do
        expect(conditional_step.conditional?).to be true
      end
    end

    describe ".enabled?" do
      it "returns true by default" do
        expect(basic_step.enabled?(nil)).to be true
      end

      it "can be overridden" do
        expect(conditional_step.enabled?({ enabled: true })).to be true
        expect(conditional_step.enabled?({ enabled: false })).to be false
      end
    end

    describe ".create" do
      it "creates a new instance" do
        instance = basic_step.create(nil)
        expect(instance).to be_a(described_class)
      end
    end

    describe ".all_dependencies" do
      it "combines requires and last" do
        step = Class.new(described_class) do
          requires "a"
          last "b"
        end
        expect(step.all_dependencies).to contain_exactly("a", "b")
      end
    end
  end

  describe "instance methods" do
    let(:instance) { basic_step.new }

    describe "#start" do
      it "marks step as started" do
        expect(instance.started?).to be false
        instance.start(nil)
        expect(instance.started?).to be true
      end
    end

    describe "#stop" do
      it "marks step as not started" do
        instance.start(nil)
        instance.stop(nil)
        expect(instance.started?).to be false
      end
    end

    describe "#include?" do
      it "delegates to class enabled?" do
        expect(instance.include?(nil)).to be true
      end
    end

    describe "#name" do
      it "returns the class name" do
        expect(instance.name).to eq("basic")
      end
    end

    describe "#requires" do
      it "returns class dependencies" do
        dep_instance = dependent_step.new
        expect(dep_instance.requires).to eq(["basic"])
      end
    end

    describe "#info" do
      it "returns step information" do
        info = instance.info
        expect(info[:name]).to eq("basic")
        expect(info[:started]).to be false
      end
    end
  end
end

RSpec.describe Rhubarb::Bootsteps::StartStopStep do
  let(:step_class) do
    Class.new(described_class) do
      name "startstop"
    end
  end

  describe ".terminable" do
    it "marks step as terminable" do
      step_class.terminable(true)
      expect(step_class.terminable?).to be true
    end
  end

  describe "#terminate" do
    it "calls stop when terminable" do
      instance = step_class.new
      instance.start(nil)
      instance.terminate(nil)
      expect(instance.started?).to be false
    end
  end
end

RSpec.describe Rhubarb::Bootsteps::ThreadedStep do
  let(:step_class) do
    Class.new(described_class) do
      name "threaded"

      def run(_parent)
        sleep 10 # Long-running task
      end
    end
  end

  describe "#start" do
    it "spawns a background thread" do
      instance = step_class.new
      instance.start(nil)
      expect(instance.thread).to be_a(Thread)
      expect(instance.thread.alive?).to be true
      instance.stop(nil)
    end
  end

  describe "#stop" do
    it "terminates the thread" do
      instance = step_class.new
      instance.start(nil)
      instance.stop(nil)
      expect(instance.thread).to be_nil
    end
  end
end
