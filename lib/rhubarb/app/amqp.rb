# frozen_string_literal: true

require "bunny"
require "securerandom"
require "connection_pool"

module Rhubarb
  # AMQP messaging layer using Bunny.
  # Handles connection management, message creation, and publishing.
  class AMQP
    # Default exchange and queue settings
    DEFAULT_EXCHANGE = "celery"
    DEFAULT_EXCHANGE_TYPE = :direct
    DEFAULT_QUEUE = "celery"
    DEFAULT_ROUTING_KEY = "celery"
    DEFAULT_DELIVERY_MODE = 2 # Persistent

    attr_reader :app

    def initialize(app)
      @app = app
      @connection_pool = nil
      @channel_pool = nil
      @mutex = Mutex.new
    end

    # Get or create a connection pool.
    #
    # @return [ConnectionPool]
    def connection_pool
      @mutex.synchronize do
        @connection_pool ||= create_connection_pool
      end
    end

    # Get a connection from the pool.
    #
    # @yield [Bunny::Session] connection
    def with_connection(&block)
      connection_pool.with(&block)
    end

    # Get a channel from a connection.
    #
    # @yield [Bunny::Channel] channel
    def with_channel
      with_connection do |conn|
        ch = conn.create_channel
        begin
          yield ch
        ensure
          ch.close if ch.open?
        end
      end
    end

    # Publish a task message.
    #
    # @param task_name [String] the task name
    # @param task_id [String] unique task ID
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @param options [Hash] publishing options
    # @return [String] the task ID
    def publish_task(task_name, task_id: nil, args: [], kwargs: {}, **options)
      task_id ||= SecureRandom.uuid

      message = create_task_message(
        task_name,
        task_id: task_id,
        args: args,
        kwargs: kwargs,
        **options,
      )

      publish_message(message, **options)

      task_id
    end

    # Create a task message following Celery protocol v2.
    #
    # @param task_name [String] the task name
    # @param task_id [String] unique task ID
    # @param args [Array] positional arguments
    # @param kwargs [Hash] keyword arguments
    # @param options [Hash] additional options
    # @return [TaskMessage]
    def create_task_message(task_name, task_id:, args: [], kwargs: {}, **options)
      Time.now.utc

      # Protocol v2 headers
      headers = {
        "lang" => "ruby",
        "task" => task_name,
        "id" => task_id,
        "shadow" => options[:shadow],
        "eta" => options[:eta]&.iso8601,
        "expires" => options[:expires]&.iso8601,
        "group" => options[:group_id],
        "group_index" => options[:group_index],
        "retries" => options[:retries] || 0,
        "timelimit" => [options[:soft_time_limit], options[:time_limit]],
        "root_id" => options[:root_id] || task_id,
        "parent_id" => options[:parent_id],
        "argsrepr" => args.inspect,
        "kwargsrepr" => kwargs.inspect,
        "origin" => origin_name,
        "ignore_result" => options[:ignore_result] || false,
      }.compact

      # Add custom headers
      headers.merge!(options[:headers]) if options[:headers]

      # Protocol v2 body: [args, kwargs, embed]
      embed = {
        "callbacks" => options[:callbacks],
        "errbacks" => options[:errbacks],
        "chain" => options[:chain],
        "chord" => options[:chord],
      }.compact

      body = [args, kwargs, embed.empty? ? {} : embed]

      # Message properties
      properties = {
        content_type: content_type_for_serializer,
        content_encoding: "utf-8",
        correlation_id: task_id,
        reply_to: options[:reply_to],
        priority: options[:priority],
        delivery_mode: options[:delivery_mode] || DEFAULT_DELIVERY_MODE,
        headers: headers,
      }.compact

      TaskMessage.new(
        headers: headers,
        properties: properties,
        body: body,
        task_id: task_id,
        task_name: task_name,
      )
    end

    # Publish a message to the broker.
    #
    # @param message [TaskMessage] the message to publish
    # @param options [Hash] publishing options
    def publish_message(message, **options)
      exchange_name = options[:exchange] || app.config[:task_default_exchange] || DEFAULT_EXCHANGE
      routing_key = options[:routing_key] || app.config[:task_default_routing_key] || DEFAULT_ROUTING_KEY

      serialized_body = serialize_body(message.body)

      with_channel do |channel|
        exchange = channel.direct(exchange_name, durable: true)

        exchange.publish(
          serialized_body,
          routing_key: routing_key,
          **message.properties,
        )
      end

      # Emit after_task_publish signal
      Signals::TaskSignals::AFTER_TASK_PUBLISH.send(
        self,
        body: message.body,
        exchange: exchange_name,
        routing_key: routing_key,
      )
    end

    # Declare the default task queue.
    #
    # @param channel [Bunny::Channel] the channel
    # @return [Bunny::Queue]
    def declare_task_queue(channel)
      queue_name = app.config[:task_default_queue] || DEFAULT_QUEUE
      exchange_name = app.config[:task_default_exchange] || DEFAULT_EXCHANGE
      routing_key = app.config[:task_default_routing_key] || DEFAULT_ROUTING_KEY

      exchange = channel.direct(exchange_name, durable: true)
      queue = channel.queue(queue_name, durable: true)
      queue.bind(exchange, routing_key: routing_key)

      queue
    end

    # Parse the broker URL.
    #
    # @return [Hash] parsed connection options
    def connection_options
      url = app.config[:broker_url]
      raise BrokerConnectionError, "broker_url not configured" unless url

      opts = {
        automatically_recover: true,
        recovery_attempts: app.config[:broker_connection_max_retries] || 100,
        recovery_interval: 1.0,
        heartbeat: app.config[:broker_heartbeat] || 120,
        connection_timeout: app.config[:broker_connection_timeout] || 4.0,
      }

      # Bunny can parse AMQP URLs directly
      opts[:host] = url unless url.start_with?("amqp://", "amqps://")

      opts
    end

    # Close all connections.
    def close
      @mutex.synchronize do
        @connection_pool&.shutdown { |conn| conn.close if conn.open? }
        @connection_pool = nil
      end
    end

    private

    def create_connection_pool
      pool_size = app.config[:broker_pool_limit] || 10
      url = app.config[:broker_url]

      ConnectionPool.new(size: pool_size, timeout: 5) do
        conn = Bunny.new(url, **connection_options)
        conn.start
        conn
      end
    end

    def serialize_body(body)
      serializer = app.config[:task_serializer] || :json
      Utils::Serialization.encode(body, serializer: serializer)
    end

    def content_type_for_serializer
      case app.config[:task_serializer]&.to_sym
      when :json then "application/json"
      when :msgpack then "application/x-msgpack"
      when :marshal then "application/x-ruby-marshal"
      else "application/json"
      end
    end

    def origin_name
      "ruby@#{begin
        Socket.gethostname
      rescue StandardError
        "unknown"
      end}"
    end
  end

  # Represents a task message ready to be published.
  class TaskMessage
    attr_reader :headers, :properties, :body, :task_id, :task_name

    def initialize(headers:, properties:, body:, task_id:, task_name:)
      @headers = headers
      @properties = properties
      @body = body
      @task_id = task_id
      @task_name = task_name
    end

    # Convert to protocol v2 dict format.
    #
    # @return [Hash]
    def to_h
      {
        headers: @headers,
        properties: @properties,
        body: @body,
      }
    end
  end

  # Message protocol helpers for parsing incoming messages.
  module MessageProtocol
    PROTOCOL_V1 = 1
    PROTOCOL_V2 = 2

    class << self
      # Detect protocol version from message.
      #
      # @param headers [Hash] message headers
      # @param body [Object] message body
      # @return [Integer] protocol version
      def detect_version(headers, _body)
        # Protocol v2 has task info in headers
        return PROTOCOL_V2 if headers&.key?("task")

        # Protocol v1 has task info in body
        PROTOCOL_V1
      end

      # Parse a message into task request data.
      #
      # @param headers [Hash] message headers
      # @param body [Object] decoded message body
      # @param properties [Hash] message properties
      # @return [Hash] parsed request data
      def parse_message(headers, body, properties)
        version = detect_version(headers, body)

        case version
        when PROTOCOL_V2
          parse_v2(headers, body, properties)
        when PROTOCOL_V1
          parse_v1(body, properties)
        else
          raise SerializationError, "Unknown protocol version"
        end
      end

      private

      def parse_v2(headers, body, properties)
        args, kwargs, embed = body

        {
          task_id: headers["id"],
          task_name: headers["task"],
          args: args || [],
          kwargs: symbolize_keys(kwargs || {}),
          retries: headers["retries"] || 0,
          eta: headers["eta"] ? Time.parse(headers["eta"]) : nil,
          expires: headers["expires"] ? Time.parse(headers["expires"]) : nil,
          root_id: headers["root_id"],
          parent_id: headers["parent_id"],
          group_id: headers["group"],
          chord: embed&.dig("chord"),
          chain: embed&.dig("chain"),
          callbacks: embed&.dig("callbacks"),
          errbacks: embed&.dig("errbacks"),
          timelimit: headers["timelimit"],
          reply_to: properties[:reply_to],
          correlation_id: properties[:correlation_id],
          headers: headers,
        }
      end

      def parse_v1(body, properties)
        {
          task_id: body["id"],
          task_name: body["task"],
          args: body["args"] || [],
          kwargs: symbolize_keys(body["kwargs"] || {}),
          retries: body["retries"] || 0,
          eta: body["eta"] ? Time.parse(body["eta"]) : nil,
          expires: body["expires"] ? Time.parse(body["expires"]) : nil,
          root_id: body["root_id"],
          parent_id: body["parent_id"],
          chord: body["chord"],
          callbacks: body["callbacks"],
          errbacks: body["errbacks"],
          timelimit: body["timelimit"],
          reply_to: properties[:reply_to],
          correlation_id: properties[:correlation_id],
          headers: {},
        }
      end

      def symbolize_keys(hash)
        return {} unless hash.is_a?(Hash)

        hash.transform_keys { |k| k.is_a?(String) ? k.to_sym : k }
      end
    end
  end
end
