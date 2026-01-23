# frozen_string_literal: true

module Rhubarb
  module Worker
    # Represents a task execution request.
    # Contains all information needed to execute a task.
    #
    # @example
    #   request = Request.new(
    #     task_id: "abc-123",
    #     task_name: "my_app.add",
    #     args: [1, 2],
    #     kwargs: {},
    #     delivery_info: delivery_info,
    #     app: app
    #   )
    #
    class Request
      attr_reader :task_id, :task_name, :args, :kwargs,
                  :retries, :eta, :expires, :root_id, :parent_id,
                  :group_id, :chord, :chain, :callbacks, :errbacks,
                  :timelimit, :delivery_info, :headers, :app,
                  :hostname, :acknowledged, :time_start

      def initialize(
        task_id:,
        task_name:,
        args: [],
        kwargs: {},
        retries: 0,
        eta: nil,
        expires: nil,
        root_id: nil,
        parent_id: nil,
        group_id: nil,
        chord: nil,
        chain: nil,
        callbacks: nil,
        errbacks: nil,
        timelimit: nil,
        delivery_info: nil,
        headers: {},
        app: nil,
        hostname: nil
      )
        @task_id = task_id
        @task_name = task_name
        @args = args || []
        @kwargs = kwargs || {}
        @retries = retries || 0
        @eta = parse_time(eta)
        @expires = parse_time(expires)
        @root_id = root_id || task_id
        @parent_id = parent_id
        @group_id = group_id
        @chord = chord
        @chain = chain
        @callbacks = callbacks
        @errbacks = errbacks
        @timelimit = timelimit
        @delivery_info = delivery_info
        @headers = headers || {}
        @app = app || Rhubarb.app
        @hostname = hostname || Socket.gethostname
        @acknowledged = false
        @time_start = nil
      end

      # Get the soft time limit.
      #
      # @return [Float, nil]
      def soft_time_limit
        @timelimit&.first
      end

      # Get the hard time limit.
      #
      # @return [Float, nil]
      def hard_time_limit
        @timelimit&.last
      end

      # Check if the task has expired.
      #
      # @return [Boolean]
      def expired?
        return false unless @expires

        Time.now > @expires
      end

      # Check if the task is scheduled for later (has ETA).
      #
      # @return [Boolean]
      def scheduled?
        return false unless @eta

        Time.now < @eta
      end

      # Get the time until ETA.
      #
      # @return [Float, nil] seconds until ETA, or nil if no ETA
      def eta_seconds
        return nil unless @eta

        [@eta - Time.now, 0].max
      end

      # Mark the request as acknowledged.
      def acknowledge
        @acknowledged = true
      end

      # Check if acknowledged.
      #
      # @return [Boolean]
      def acknowledged?
        @acknowledged
      end

      # Mark the start of execution.
      def mark_started
        @time_start = Time.now
      end

      # Get execution duration.
      #
      # @return [Float, nil] seconds since start, or nil if not started
      def duration
        return nil unless @time_start

        Time.now - @time_start
      end

      # Get the reply-to queue for results.
      #
      # @return [String, nil]
      def reply_to
        @headers["reply_to"] || @delivery_info&.dig(:reply_to)
      end

      # Get the correlation ID.
      #
      # @return [String]
      def correlation_id
        @headers["correlation_id"] || @task_id
      end

      # Get the task instance.
      #
      # @return [TaskWrapper, nil]
      def task
        @app.tasks[@task_name]
      end

      # Check if this task ignores results.
      #
      # @return [Boolean]
      def ignore_result?
        @headers["ignore_result"] == true || task&.options&.dig(:ignore_result)
      end

      # Convert to a context for task execution.
      #
      # @return [Task::Context]
      def to_context
        Task::Context.new(
          task_id: @task_id,
          task_name: @task_name,
          args: @args,
          kwargs: @kwargs,
          retries: @retries,
          eta: @eta,
          expires: @expires,
          root_id: @root_id,
          parent_id: @parent_id,
          group_id: @group_id,
          chord: @chord,
          chain: @chain,
          callbacks: @callbacks,
          errbacks: @errbacks,
          timelimit: @timelimit,
          hostname: @hostname,
          delivery_info: @delivery_info,
        )
      end

      # Create from a parsed message.
      #
      # @param message_data [Hash] parsed message data from MessageProtocol
      # @param delivery_info [Object] AMQP delivery info
      # @param app [Application] the application
      # @return [Request]
      def self.from_message(message_data, delivery_info: nil, app: nil)
        new(
          task_id: message_data[:task_id],
          task_name: message_data[:task_name],
          args: message_data[:args],
          kwargs: message_data[:kwargs],
          retries: message_data[:retries],
          eta: message_data[:eta],
          expires: message_data[:expires],
          root_id: message_data[:root_id],
          parent_id: message_data[:parent_id],
          group_id: message_data[:group_id],
          chord: message_data[:chord],
          chain: message_data[:chain],
          callbacks: message_data[:callbacks],
          errbacks: message_data[:errbacks],
          timelimit: message_data[:timelimit],
          delivery_info: delivery_info,
          headers: message_data[:headers],
          app: app,
        )
      end

      # Convert to hash representation.
      #
      # @return [Hash]
      def to_h
        {
          task_id: @task_id,
          task_name: @task_name,
          args: @args,
          kwargs: @kwargs,
          retries: @retries,
          eta: @eta&.iso8601,
          expires: @expires&.iso8601,
          root_id: @root_id,
          parent_id: @parent_id,
          group_id: @group_id,
          hostname: @hostname,
        }
      end

      def to_s
        "#<Request id=#{@task_id} task=#{@task_name}>"
      end

      alias inspect to_s

      # Equality based on task_id.
      def ==(other)
        other.is_a?(Request) && other.task_id == @task_id
      end

      alias eql? ==

      def hash
        @task_id.hash
      end

      private

      def parse_time(value)
        return nil if value.nil?
        return value if value.is_a?(Time)

        Time.parse(value.to_s)
      rescue ArgumentError
        nil
      end
    end
  end
end
