# frozen_string_literal: true

RSpec.describe Rhubarb::AMQP do
  let(:config) do
    {
      broker_url: "amqp://guest:guest@localhost:5672/",
      task_default_queue: "celery",
      task_default_exchange: "celery",
      task_default_exchange_type: :direct,
      task_default_routing_key: "celery",
      task_serializer: :json,
      broker_connection_timeout: 10,
      broker_transport_options: { pool_size: 5 }
    }
  end

  let(:app) do
    instance_double(Rhubarb::Application, config: config)
  end

  let(:mock_connection) { instance_double(Bunny::Session, open?: true) }
  let(:mock_channel) { instance_double(Bunny::Channel, open?: true, close: nil) }
  let(:mock_exchange) { instance_double(Bunny::Exchange) }
  let(:mock_queue) { instance_double(Bunny::Queue) }

  let(:amqp) { described_class.new(app) }

  describe "#initialize" do
    it "stores the app reference" do
      expect(amqp.app).to eq(app)
    end
  end

  describe "#with_channel" do
    before do
      allow(mock_connection).to receive(:create_channel).and_return(mock_channel)
      allow(amqp).to receive(:with_connection).and_yield(mock_connection)
    end

    it "yields a channel from a connection" do
      expect { |b| amqp.with_channel(&b) }.to yield_with_args(mock_channel)
    end

    it "closes the channel after use" do
      expect(mock_channel).to receive(:close)
      amqp.with_channel { |_ch| "work" }
    end
  end

  describe "#create_task_message" do
    it "creates message in Celery protocol v2 format" do
      message = amqp.create_task_message(
        "my_app.add",
        task_id: "task-123",
        args: [1, 2],
        kwargs: { x: 10 }
      )

      expect(message).to be_a(Rhubarb::TaskMessage)
      expect(message.headers["task"]).to eq("my_app.add")
      expect(message.headers["id"]).to eq("task-123")
      expect(message.body[0]).to eq([1, 2])
      expect(message.body[1]).to eq({ x: 10 })
    end

    it "includes language and origin in headers" do
      message = amqp.create_task_message("my_app.add", task_id: "task-123")

      headers = message.headers
      expect(headers["lang"]).to eq("ruby")
      expect(headers["origin"]).to include("ruby@")
    end

    it "supports eta scheduling" do
      eta = Time.now + 3600
      message = amqp.create_task_message("my_app.add", task_id: "task-123", eta: eta)

      headers = message.headers
      expect(headers["eta"]).not_to be_nil
    end

    it "supports expires" do
      expires = Time.now + 7200
      message = amqp.create_task_message("my_app.add", task_id: "task-123", expires: expires)

      headers = message.headers
      expect(headers["expires"]).not_to be_nil
    end

    it "includes chain/chord/callback info when provided" do
      message = amqp.create_task_message(
        "my_app.add",
        task_id: "task-123",
        chain: [{ "task" => "my_app.multiply" }],
        chord: { "task" => "my_app.sum" }
      )

      embed = message.body[2]
      expect(embed["chain"]).to eq([{ "task" => "my_app.multiply" }])
      expect(embed["chord"]).to eq({ "task" => "my_app.sum" })
    end

    it "includes retries count" do
      message = amqp.create_task_message("my_app.add", task_id: "task-123", retries: 2)

      expect(message.headers["retries"]).to eq(2)
    end

    it "sets root_id to task_id if not provided" do
      message = amqp.create_task_message("my_app.add", task_id: "task-123")

      expect(message.headers["root_id"]).to eq("task-123")
    end

    it "sets proper content type in properties" do
      message = amqp.create_task_message("my_app.add", task_id: "task-123")

      expect(message.properties[:content_type]).to eq("application/json")
    end
  end

  describe "#publish_task" do
    before do
      allow(mock_channel).to receive(:direct).and_return(mock_exchange)
      allow(mock_exchange).to receive(:publish)
      allow(mock_connection).to receive(:create_channel).and_return(mock_channel)
      allow(amqp).to receive(:with_connection).and_yield(mock_connection)
    end

    it "generates a task_id if not provided" do
      task_id = amqp.publish_task("my_app.add", args: [1, 2])
      expect(task_id).to match(/\A[0-9a-f-]{36}\z/)
    end

    it "uses provided task_id" do
      task_id = amqp.publish_task("my_app.add", task_id: "custom-id", args: [1, 2])
      expect(task_id).to eq("custom-id")
    end

    it "publishes message to exchange with correct routing key" do
      expect(mock_exchange).to receive(:publish) do |_body, options|
        expect(options[:routing_key]).to eq("celery")
        expect(options[:content_type]).to eq("application/json")
      end

      amqp.publish_task("my_app.add", args: [1, 2])
    end

    it "includes task arguments in the body" do
      expect(mock_exchange).to receive(:publish) do |body, _options|
        parsed = JSON.parse(body)
        expect(parsed[0]).to eq([1, 2])
        expect(parsed[1]).to eq({})
      end

      amqp.publish_task("my_app.add", args: [1, 2])
    end

    it "includes task name in headers" do
      expect(mock_exchange).to receive(:publish) do |_body, options|
        expect(options[:headers]["task"]).to eq("my_app.add")
      end

      amqp.publish_task("my_app.add", args: [1, 2])
    end

    it "includes task_id in headers" do
      expect(mock_exchange).to receive(:publish) do |_body, options|
        expect(options[:headers]["id"]).to eq("my-task-id")
      end

      amqp.publish_task("my_app.add", task_id: "my-task-id")
    end

    it "uses custom exchange when provided" do
      expect(mock_channel).to receive(:direct).with("custom_exchange", durable: true).and_return(mock_exchange)

      amqp.publish_task("my_app.add", exchange: "custom_exchange")
    end

    it "uses custom routing key when provided" do
      expect(mock_exchange).to receive(:publish) do |_body, options|
        expect(options[:routing_key]).to eq("custom.routing.key")
      end

      amqp.publish_task("my_app.add", routing_key: "custom.routing.key")
    end
  end

  describe "#declare_task_queue" do
    before do
      allow(mock_channel).to receive(:direct).and_return(mock_exchange)
      allow(mock_channel).to receive(:queue).and_return(mock_queue)
      allow(mock_queue).to receive(:bind)
    end

    it "declares a queue with durable option" do
      expect(mock_channel).to receive(:queue).with("celery", durable: true)
      amqp.declare_task_queue(mock_channel)
    end

    it "binds queue to exchange" do
      expect(mock_queue).to receive(:bind).with(mock_exchange, routing_key: "celery")
      amqp.declare_task_queue(mock_channel)
    end

    it "returns the queue" do
      result = amqp.declare_task_queue(mock_channel)
      expect(result).to eq(mock_queue)
    end
  end

  describe "#connection_options" do
    it "raises error if broker_url not configured" do
      allow(app).to receive(:config).and_return({ broker_url: nil })

      expect { amqp.connection_options }.to raise_error(Rhubarb::BrokerConnectionError)
    end

    it "includes automatic recovery settings" do
      opts = amqp.connection_options
      expect(opts[:automatically_recover]).to be true
    end

    it "includes heartbeat setting" do
      opts = amqp.connection_options
      expect(opts[:heartbeat]).to eq(120)
    end
  end

  describe "#close" do
    it "shuts down connection pool" do
      mock_pool = instance_double(ConnectionPool)
      allow(mock_pool).to receive(:shutdown)

      amqp.instance_variable_set(:@connection_pool, mock_pool)
      amqp.close

      expect(mock_pool).to have_received(:shutdown)
    end
  end
end

RSpec.describe Rhubarb::TaskMessage do
  describe "#initialize" do
    it "stores all attributes" do
      message = described_class.new(
        headers: { "task" => "add" },
        properties: { content_type: "application/json" },
        body: [[1, 2], {}, {}],
        task_id: "task-123",
        task_name: "my_app.add"
      )

      expect(message.headers).to eq({ "task" => "add" })
      expect(message.task_id).to eq("task-123")
      expect(message.task_name).to eq("my_app.add")
    end
  end

  describe "#to_h" do
    it "converts to hash" do
      message = described_class.new(
        headers: { "task" => "add" },
        properties: { content_type: "application/json" },
        body: [[1, 2], {}, {}],
        task_id: "task-123",
        task_name: "my_app.add"
      )

      hash = message.to_h
      expect(hash[:headers]).to eq({ "task" => "add" })
      expect(hash[:properties]).to eq({ content_type: "application/json" })
      expect(hash[:body]).to eq([[1, 2], {}, {}])
    end
  end
end

RSpec.describe Rhubarb::MessageProtocol do
  describe ".detect_version" do
    it "returns v2 when headers contain task key" do
      version = described_class.detect_version({ "task" => "add" }, nil)
      expect(version).to eq(described_class::PROTOCOL_V2)
    end

    it "returns v1 when headers do not contain task key" do
      version = described_class.detect_version({}, { "task" => "add" })
      expect(version).to eq(described_class::PROTOCOL_V1)
    end

    it "returns v1 when headers is nil" do
      version = described_class.detect_version(nil, { "task" => "add" })
      expect(version).to eq(described_class::PROTOCOL_V1)
    end
  end

  describe ".parse_message" do
    context "with protocol v2" do
      let(:headers) do
        {
          "task" => "my_app.add",
          "id" => "task-123",
          "retries" => 0,
          "root_id" => "root-456"
        }
      end

      let(:body) { [[1, 2], { "x" => 10 }, { "chain" => [] }] }
      let(:properties) { { reply_to: "result-queue" } }

      it "parses task information from headers" do
        result = described_class.parse_message(headers, body, properties)

        expect(result[:task_id]).to eq("task-123")
        expect(result[:task_name]).to eq("my_app.add")
        expect(result[:root_id]).to eq("root-456")
      end

      it "parses args and kwargs from body" do
        result = described_class.parse_message(headers, body, properties)

        expect(result[:args]).to eq([1, 2])
        expect(result[:kwargs]).to eq({ x: 10 })
      end

      it "symbolizes kwargs keys" do
        result = described_class.parse_message(headers, body, properties)

        expect(result[:kwargs].keys.first).to be_a(Symbol)
      end

      it "parses embed from body" do
        result = described_class.parse_message(headers, body, properties)

        expect(result[:chain]).to eq([])
      end
    end

    context "with protocol v1" do
      let(:headers) { {} }
      let(:body) do
        {
          "task" => "my_app.add",
          "id" => "task-123",
          "args" => [1, 2],
          "kwargs" => { "x" => 10 }
        }
      end
      let(:properties) { {} }

      it "parses task information from body" do
        result = described_class.parse_message(headers, body, properties)

        expect(result[:task_id]).to eq("task-123")
        expect(result[:task_name]).to eq("my_app.add")
        expect(result[:args]).to eq([1, 2])
      end
    end
  end
end
