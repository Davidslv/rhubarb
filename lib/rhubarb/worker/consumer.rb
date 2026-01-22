# frozen_string_literal: true

module Rhubarb
  module Worker
    # The consumer handles message consumption from the broker.
    # It subscribes to queues and dispatches messages to the pool for execution.
    #
    # @example
    #   consumer = Consumer.new(controller)
    #   consumer.start
    #   # ... later ...
    #   consumer.stop
    #
    class Consumer
      attr_reader :controller, :app, :connection, :channel, :queues

      def initialize(controller)
        @controller = controller
        @app = controller.app
        @connection = nil
        @channel = nil
        @queues = {}
        @consumers = {}
        @mutex = Mutex.new
        @running = false
      end

      # Start consuming messages.
      #
      # @return [self]
      def start
        @mutex.synchronize do
          return self if @running

          connect
          setup_queues
          start_consuming

          @running = true
        end

        Rhubarb.logger&.info { "Consumer started" }
        self
      end

      # Stop consuming messages.
      #
      # @return [self]
      def stop
        @mutex.synchronize do
          return self unless @running

          stop_consuming
          close_connection

          @running = false
        end

        Rhubarb.logger&.info { "Consumer stopped" }
        self
      end

      # Check if the consumer is running.
      #
      # @return [Boolean]
      def running?
        @running
      end

      # Get the prefetch count.
      #
      # @return [Integer]
      def prefetch_count
        @app.config[:worker_prefetch_multiplier] || 4
      end

      private

      def connect
        url = @app.config[:broker_url]
        raise BrokerConnectionError, "broker_url not configured" unless url

        @connection = Bunny.new(url, **connection_options)
        @connection.start

        @channel = @connection.create_channel
        @channel.prefetch(prefetch_count)

        Rhubarb.logger&.debug { "Connected to broker" }
      end

      def connection_options
        {
          automatically_recover: true,
          recovery_attempts: @app.config[:broker_connection_max_retries] || 100,
          recovery_interval: 1.0,
          heartbeat: @app.config[:broker_heartbeat] || 120,
          connection_timeout: @app.config[:broker_connection_timeout] || 4.0
        }
      end

      def setup_queues
        queue_names = @controller.queues
        exchange_name = @app.config[:task_default_exchange] || "celery"

        exchange = @channel.direct(exchange_name, durable: true)

        queue_names.each do |queue_name|
          routing_key = @app.config[:task_routes]&.dig(queue_name, :routing_key) || queue_name

          queue = @channel.queue(queue_name, durable: true)
          queue.bind(exchange, routing_key: routing_key)

          @queues[queue_name] = queue
          Rhubarb.logger&.debug { "Declared queue: #{queue_name}" }
        end
      end

      def start_consuming
        @queues.each do |queue_name, queue|
          consumer = queue.subscribe(manual_ack: true) do |delivery_info, properties, body|
            handle_message(delivery_info, properties, body)
          end

          @consumers[queue_name] = consumer
        end
      end

      def stop_consuming
        @consumers.each do |_queue_name, consumer|
          consumer.cancel
        rescue StandardError => e
          Rhubarb.logger&.warn { "Error canceling consumer: #{e.message}" }
        end
        @consumers.clear
      end

      def close_connection
        @channel&.close if @channel&.open?
        @connection&.close if @connection&.open?
        @channel = nil
        @connection = nil
        @queues.clear
      end

      def handle_message(delivery_info, properties, body)
        request = nil

        begin
          # Parse the message
          headers = properties[:headers] || {}
          decoded_body = decode_body(body, properties[:content_type])
          message_data = MessageProtocol.parse_message(headers, decoded_body, properties)

          # Create request
          request = Request.from_message(
            message_data,
            delivery_info: delivery_info,
            app: @app
          )

          # Check if revoked
          if @controller.state.revoked?(request.task_id)
            Rhubarb.logger&.info { "Task #{request.task_id} is revoked, acknowledging" }
            acknowledge(delivery_info)
            return
          end

          # Check if expired
          if request.expired?
            Rhubarb.logger&.info { "Task #{request.task_id} has expired, acknowledging" }
            acknowledge(delivery_info)
            return
          end

          # Dispatch to pool
          @controller.pool.apply(request, delivery_info)

        rescue StandardError => e
          Rhubarb.logger&.error { "Error handling message: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}" }

          # Reject the message
          reject(delivery_info, requeue: false)
        end
      end

      def decode_body(body, content_type)
        case content_type
        when "application/json", nil
          Utils::Serialization.decode(body, serializer: :json)
        when "application/x-msgpack"
          Utils::Serialization.decode(body, serializer: :msgpack)
        else
          Utils::Serialization.decode(body, serializer: :json)
        end
      end

      def acknowledge(delivery_info)
        @channel.ack(delivery_info.delivery_tag)
      end

      def reject(delivery_info, requeue: false)
        @channel.reject(delivery_info.delivery_tag, requeue)
      end
    end

    # Bootstep for the consumer.
    class ConsumerStep < Bootsteps::StartStopStep
      name "consumer"
      requires "pool"

      def start(controller)
        controller.consumer.start
        super
      end

      def stop(controller)
        controller.consumer.stop
        super
      end
    end
  end
end
