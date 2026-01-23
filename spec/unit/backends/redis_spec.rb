# frozen_string_literal: true

RSpec.describe Rhubarb::Backends::Redis do
  let(:app) do
    instance_double(
      Rhubarb::Application,
      config: {
        result_backend: "redis://localhost:6379/0",
        result_serializer: :json,
        result_expires: 3600,
        result_extended: false,
        result_backend_transport_options: { pool_size: 5, timeout: 3 },
      },
    )
  end

  let(:mock_redis) { instance_double(Redis) }
  let(:mock_pool) do
    pool = instance_double(ConnectionPool)
    allow(pool).to receive(:with).and_yield(mock_redis)
    pool
  end

  let(:backend) do
    b = described_class.new(app)
    allow(b).to receive(:connection_pool).and_return(mock_pool)
    b
  end

  describe "class attributes" do
    it "supports native join" do
      expect(described_class.supports_native_join).to be true
    end

    it "supports autoexpire" do
      expect(described_class.supports_autoexpire).to be true
    end

    it "is persistent" do
      expect(described_class.persistent).to be true
    end
  end

  describe "#initialize" do
    it "parses redis URL" do
      b = described_class.new(app, url: "redis://custom:6380/1")
      expect(b.url).to eq("redis://custom:6380/1")
    end

    it "adds redis:// prefix if missing" do
      b = described_class.new(app, url: "localhost:6379")
      expect(b.url).to eq("redis://localhost:6379")
    end
  end

  describe "#with_connection" do
    it "yields a redis connection from the pool" do
      expect { |b| backend.with_connection(&b) }.to yield_with_args(mock_redis)
    end
  end

  describe "#get_many" do
    it "returns empty hash for empty task_ids" do
      expect(backend.get_many([])).to eq({})
    end

    it "fetches multiple task results at once" do
      task_ids = ["task-1", "task-2"]
      keys = task_ids.map { |id| "celery-task-meta-#{id}" }

      result_1 = JSON.generate({ "status" => "SUCCESS", "result" => 10 })
      result_2 = JSON.generate({ "status" => "SUCCESS", "result" => 20 })

      allow(mock_redis).to receive(:mget).with(*keys).and_return([result_1, result_2])

      results = backend.get_many(task_ids)

      expect(results["task-1"]["status"]).to eq("SUCCESS")
      expect(results["task-1"]["result"]).to eq(10)
      expect(results["task-2"]["status"]).to eq("SUCCESS")
      expect(results["task-2"]["result"]).to eq(20)
    end

    it "skips nil values" do
      task_ids = ["task-1", "task-2"]
      keys = task_ids.map { |id| "celery-task-meta-#{id}" }

      result_1 = JSON.generate({ "status" => "SUCCESS", "result" => 10 })

      allow(mock_redis).to receive(:mget).with(*keys).and_return([result_1, nil])

      results = backend.get_many(task_ids)

      expect(results.keys).to eq(["task-1"])
    end
  end

  describe "#incr" do
    it "increments chord counter atomically" do
      allow(mock_redis).to receive(:incr).with("chord-unlock-group-1").and_return(5)

      result = backend.incr("group-1")
      expect(result).to eq(5)
    end
  end

  describe "#expire" do
    it "sets expiration on a key" do
      expect(mock_redis).to receive(:expire).with("some-key", 3600)
      backend.expire("some-key", 3600)
    end
  end

  describe "#close" do
    it "shuts down the connection pool" do
      # Set the instance variable since close accesses it directly
      backend.instance_variable_set(:@connection_pool, mock_pool)
      allow(mock_pool).to receive(:shutdown)

      backend.close

      expect(mock_pool).to have_received(:shutdown)
    end
  end

  describe "protected methods" do
    describe "#_get" do
      it "fetches value from redis" do
        allow(mock_redis).to receive(:get).with("key").and_return("value")
        expect(backend.send(:_get, "key")).to eq("value")
      end
    end

    describe "#_set" do
      context "with expiration" do
        it "uses setex" do
          expect(mock_redis).to receive(:setex).with("key", 3600, "value")
          backend.send(:_set, "key", "value")
        end
      end

      context "without expiration" do
        let(:app) do
          instance_double(
            Rhubarb::Application,
            config: {
              result_backend: "redis://localhost:6379/0",
              result_serializer: :json,
              result_expires: 0,
              result_extended: false,
              result_backend_transport_options: nil,
            },
          )
        end

        it "uses set" do
          expect(mock_redis).to receive(:set).with("key", "value")
          backend.send(:_set, "key", "value")
        end
      end
    end

    describe "#_delete" do
      it "deletes key from redis" do
        expect(mock_redis).to receive(:del).with("key")
        backend.send(:_delete, "key")
      end
    end
  end
end
