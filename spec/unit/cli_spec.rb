# frozen_string_literal: true

require "rhubarb/cli"

RSpec.describe Rhubarb::CLI::Main do
  let(:cli) { described_class.new }

  before do
    allow(Rhubarb).to receive_messages(app: instance_double(Rhubarb::Application, config: double(to_h: {})), logger: nil)
    allow(Rhubarb).to receive(:configure).and_yield(double.as_null_object)
  end

  describe "class structure" do
    it "is a Thor class" do
      expect(described_class).to be < Thor
    end

    it "has common class options" do
      options = described_class.class_options
      expect(options).to have_key(:app)
      expect(options).to have_key(:config)
      expect(options).to have_key(:broker)
      expect(options).to have_key(:verbose)
      expect(options).to have_key(:quiet)
    end
  end

  describe "commands" do
    it "has worker command" do
      expect(described_class.commands).to have_key("worker")
    end

    it "has beat command" do
      expect(described_class.commands).to have_key("beat")
    end

    it "has call command" do
      expect(described_class.commands).to have_key("call")
    end

    it "has inspect_cmd command mapped to inspect" do
      expect(described_class.commands).to have_key("inspect_cmd")
    end

    it "has control command" do
      expect(described_class.commands).to have_key("control")
    end

    it "has status command" do
      expect(described_class.commands).to have_key("status")
    end

    it "has version command" do
      expect(described_class.commands).to have_key("version")
    end

    it "has console command" do
      expect(described_class.commands).to have_key("console")
    end
  end

  describe "#version" do
    it "outputs the version" do
      expect { cli.invoke(:version) }.to output(/Rhubarb/).to_stdout
    end
  end

  describe "worker command options" do
    let(:worker_command) { described_class.commands["worker"] }

    it "has concurrency option" do
      expect(worker_command.options).to have_key(:concurrency)
    end

    it "has pool option" do
      expect(worker_command.options).to have_key(:pool)
    end

    it "has queues option" do
      expect(worker_command.options).to have_key(:queues)
    end

    it "has hostname option" do
      expect(worker_command.options).to have_key(:hostname)
    end

    it "has loglevel option" do
      expect(worker_command.options).to have_key(:loglevel)
    end

    it "has autoscale option" do
      expect(worker_command.options).to have_key(:autoscale)
    end

    it "has prefetch_multiplier option" do
      expect(worker_command.options).to have_key(:prefetch_multiplier)
    end
  end

  describe "beat command options" do
    let(:beat_command) { described_class.commands["beat"] }

    it "has schedule option" do
      expect(beat_command.options).to have_key(:schedule)
    end

    it "has schedule_filename option" do
      expect(beat_command.options).to have_key(:schedule_filename)
    end

    it "has max_interval option" do
      expect(beat_command.options).to have_key(:max_interval)
    end
  end

  describe "call command options" do
    let(:call_command) { described_class.commands["call"] }

    it "has args option" do
      expect(call_command.options).to have_key(:args)
    end

    it "has kwargs option" do
      expect(call_command.options).to have_key(:kwargs)
    end

    it "has countdown option" do
      expect(call_command.options).to have_key(:countdown)
    end

    it "has eta option" do
      expect(call_command.options).to have_key(:eta)
    end

    it "has queue option" do
      expect(call_command.options).to have_key(:queue)
    end

    it "has wait option" do
      expect(call_command.options).to have_key(:wait)
    end
  end

  describe "inspect command options" do
    let(:inspect_command) { described_class.commands["inspect_cmd"] }

    it "has destination option" do
      expect(inspect_command.options).to have_key(:destination)
    end

    it "has timeout option" do
      expect(inspect_command.options).to have_key(:timeout)
    end

    it "has json option" do
      expect(inspect_command.options).to have_key(:json)
    end
  end

  describe "control command options" do
    let(:control_command) { described_class.commands["control"] }

    it "has destination option" do
      expect(control_command.options).to have_key(:destination)
    end

    it "has terminate option" do
      expect(control_command.options).to have_key(:terminate)
    end

    it "has signal option" do
      expect(control_command.options).to have_key(:signal)
    end
  end

  describe "private methods" do
    describe "#build_worker_options" do
      let(:cli_with_options) do
        cli = described_class.new
        cli.instance_variable_set(:@options, {
                                    concurrency: 4,
                                    pool: "prefork",
                                    queues: "high,low,default",
                                    hostname: "worker1",
                                    prefetch_multiplier: 2,
                                    max_tasks_per_child: 100,
                                    autoscale: "8,2",
                                  })
        cli
      end

      it "builds correct worker options" do
        opts = cli_with_options.send(:build_worker_options)

        expect(opts[:concurrency]).to eq(4)
        expect(opts[:pool]).to eq(:prefork)
        expect(opts[:queues]).to eq(["high", "low", "default"])
        expect(opts[:hostname]).to eq("worker1")
        expect(opts[:prefetch_multiplier]).to eq(2)
        expect(opts[:max_tasks_per_child]).to eq(100)
        expect(opts[:autoscale]).to eq({ max: 8, min: 2 })
      end

      it "handles threads pool type" do
        cli = described_class.new
        cli.instance_variable_set(:@options, { pool: "threads" })
        opts = cli.send(:build_worker_options)
        expect(opts[:pool]).to eq(:threads)
      end

      it "handles solo pool type" do
        cli = described_class.new
        cli.instance_variable_set(:@options, { pool: "solo" })
        opts = cli.send(:build_worker_options)
        expect(opts[:pool]).to eq(:solo)
      end
    end

    describe "#build_beat_options" do
      let(:cli_with_options) do
        cli = described_class.new
        cli.instance_variable_set(:@options, {
                                    schedule: "config/schedule.yml",
                                    schedule_filename: "var/beat-state.json",
                                    max_interval: 60,
                                  })
        cli
      end

      it "builds correct beat options" do
        opts = cli_with_options.send(:build_beat_options)

        expect(opts[:schedule_file]).to eq("var/beat-state.json")
        expect(opts[:max_interval]).to eq(60)
      end
    end

    describe "#build_call_options" do
      let(:cli_with_options) do
        cli = described_class.new
        cli.instance_variable_set(:@options, {
                                    countdown: 30,
                                    queue: "high",
                                    priority: 1,
                                    expires: 3600,
                                  })
        cli
      end

      it "builds correct call options" do
        opts = cli_with_options.send(:build_call_options)

        expect(opts[:countdown]).to eq(30)
        expect(opts[:queue]).to eq("high")
        expect(opts[:priority]).to eq(1)
        expect(opts[:expires]).to eq(3600)
      end
    end

    describe "#parse_json" do
      let(:cli_instance) { described_class.new }

      it "parses valid JSON array" do
        result = cli_instance.send(:parse_json, "[1, 2, 3]", "args")
        expect(result).to eq([1, 2, 3])
      end

      it "parses valid JSON object" do
        result = cli_instance.send(:parse_json, '{"key": "value"}', "kwargs")
        expect(result).to eq({ key: "value" })
      end

      it "exits on invalid JSON" do
        expect { cli_instance.send(:parse_json, "not json", "args") }.to raise_error(SystemExit)
      end
    end
  end

  describe "command mappings" do
    it "maps inspect to inspect_cmd" do
      expect(described_class.map["inspect"]).to eq(:inspect_cmd)
    end

    it "maps -v to version" do
      expect(described_class.map["-v"]).to eq(:version)
    end

    it "maps --version to version" do
      expect(described_class.map["--version"]).to eq(:version)
    end
  end
end
