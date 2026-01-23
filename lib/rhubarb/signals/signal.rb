# frozen_string_literal: true

module Rhubarb
  module Signals
    # Observer pattern signal implementation.
    # Similar to Python Celery's Signal class.
    #
    # @example
    #   # Define a signal
    #   task_started = Signal.new(:task_started)
    #
    #   # Connect a receiver
    #   task_started.connect do |sender, **kwargs|
    #     puts "Task #{kwargs[:task_id]} started"
    #   end
    #
    #   # Send the signal
    #   task_started.send(self, task_id: "123")
    #
    class Signal
      attr_reader :name, :providing_args

      def initialize(name, providing_args: [])
        @name = name
        @providing_args = providing_args
        @receivers = []
        @mutex = Mutex.new
      end

      # Connect a receiver to this signal.
      #
      # @param receiver [Proc, nil] the receiver callable
      # @param sender [Object, nil] only receive signals from this sender
      # @param weak [Boolean] use weak reference (not implemented, for API compatibility)
      # @yield [sender, **kwargs] the receiver block
      # @return [Proc] the receiver
      def connect(receiver = nil, sender: nil, weak: false, &block)
        receiver ||= block
        raise ArgumentError, "Receiver must be callable" unless receiver.respond_to?(:call)

        @mutex.synchronize do
          @receivers << { receiver: receiver, sender: sender }
        end
        receiver
      end

      # Disconnect a receiver from this signal.
      #
      # @param receiver [Proc] the receiver to disconnect
      # @param sender [Object, nil] only disconnect for this sender
      # @return [Boolean] true if receiver was found and removed
      def disconnect(receiver, sender: nil)
        @mutex.synchronize do
          original_size = @receivers.size
          @receivers.reject! do |r|
            r[:receiver] == receiver && (sender.nil? || r[:sender] == sender)
          end
          @receivers.size < original_size
        end
      end

      # Check if a receiver is connected.
      #
      # @param receiver [Proc] the receiver to check
      # @return [Boolean] true if connected
      def connected?(receiver)
        @mutex.synchronize do
          @receivers.any? { |r| r[:receiver] == receiver }
        end
      end

      # Send this signal to all connected receivers.
      #
      # @param sender [Object] the sender of the signal
      # @param kwargs [Hash] keyword arguments to pass to receivers
      # @return [Array<Array>] list of [receiver, response] tuples
      def send(sender, **kwargs)
        responses = []
        receivers_to_call = @mutex.synchronize { @receivers.dup }

        receivers_to_call.each do |entry|
          next if entry[:sender] && entry[:sender] != sender

          begin
            response = entry[:receiver].call(sender, **kwargs)
            responses << [entry[:receiver], response]
          rescue StandardError => e
            responses << [entry[:receiver], e]
          end
        end

        responses
      end

      # Send this signal, raising on any receiver errors.
      #
      # @param sender [Object] the sender of the signal
      # @param kwargs [Hash] keyword arguments to pass to receivers
      # @return [Array<Array>] list of [receiver, response] tuples
      # @raise [StandardError] if any receiver raises
      def send!(sender, **kwargs)
        responses = send(sender, **kwargs)
        responses.each do |_, response|
          raise response if response.is_a?(Exception)
        end
        responses
      end

      # Check if any receivers are connected.
      #
      # @return [Boolean] true if receivers are connected
      def receivers?
        @mutex.synchronize { @receivers.any? }
      end

      # Get the number of connected receivers.
      #
      # @return [Integer] number of receivers
      def receiver_count
        @mutex.synchronize { @receivers.size }
      end

      # Clear all connected receivers.
      def clear
        @mutex.synchronize { @receivers.clear }
      end

      # Create a decorator-like method for connecting receivers.
      # This is similar to Python's @signal.connect decorator.
      #
      # @param sender [Object, nil] only receive signals from this sender
      # @yield [sender, **kwargs] the receiver block
      # @return [Proc] a proc that can be used to wrap methods
      def connect_via(sender = nil, &block)
        connect(sender: sender, &block)
      end
    end

    # Pre-defined signals for task lifecycle events
    module TaskSignals
      # Sent before a task message is published
      BEFORE_TASK_PUBLISH = Signal.new(:before_task_publish,
                                       providing_args: [:body, :exchange, :routing_key, :headers, :properties,
                                                        :declare, :retry_policy,],)

      # Sent after a task message is published
      AFTER_TASK_PUBLISH = Signal.new(:after_task_publish,
                                      providing_args: [:body, :exchange, :routing_key],)

      # Sent when a task is received by a worker
      TASK_RECEIVED = Signal.new(:task_received,
                                 providing_args: [:request],)

      # Sent before a task is executed
      TASK_PRERUN = Signal.new(:task_prerun,
                               providing_args: [:task_id, :task, :args, :kwargs],)

      # Sent after a task is executed
      TASK_POSTRUN = Signal.new(:task_postrun,
                                providing_args: [:task_id, :task, :args, :kwargs, :retval, :state],)

      # Sent when a task succeeds
      TASK_SUCCESS = Signal.new(:task_success,
                                providing_args: [:result],)

      # Sent when a task fails
      TASK_FAILURE = Signal.new(:task_failure,
                                providing_args: [:task_id, :exception, :args, :kwargs, :traceback, :einfo],)

      # Sent when a task is retried
      TASK_RETRY = Signal.new(:task_retry,
                              providing_args: [:request, :reason, :einfo],)

      # Sent when a task is revoked
      TASK_REVOKED = Signal.new(:task_revoked,
                                providing_args: [:request, :terminated, :signum, :expired],)

      # Sent when a task is rejected
      TASK_REJECTED = Signal.new(:task_rejected,
                                 providing_args: [:message, :exc],)

      # Sent when an unknown task is received
      TASK_UNKNOWN = Signal.new(:task_unknown,
                                providing_args: [:message, :exc, :name, :id],)
    end

    # Pre-defined signals for worker lifecycle events
    module WorkerSignals
      # Sent when the worker is initialized
      WORKER_INIT = Signal.new(:worker_init)

      # Sent when a worker process is initialized (in prefork pool)
      WORKER_PROCESS_INIT = Signal.new(:worker_process_init)

      # Sent when a worker process is about to shut down
      WORKER_PROCESS_SHUTDOWN = Signal.new(:worker_process_shutdown)

      # Sent when the worker is ready to receive tasks
      WORKER_READY = Signal.new(:worker_ready,
                                providing_args: [],)

      # Sent when the worker is shutting down
      WORKER_SHUTDOWN = Signal.new(:worker_shutdown)

      # Sent when the worker is shutting down (deprecated alias)
      WORKER_SHUTTING_DOWN = Signal.new(:worker_shutting_down)

      # Sent before a worker process is created
      WORKER_BEFORE_CREATE_PROCESS = Signal.new(:worker_before_create_process)
    end

    # Pre-defined signals for beat scheduler events
    module BeatSignals
      # Sent when the beat scheduler is initialized
      BEAT_INIT = Signal.new(:beat_init,
                             providing_args: [],)

      # Sent when the beat scheduler is embedded in a worker
      BEAT_EMBEDDED_INIT = Signal.new(:beat_embedded_init,
                                      providing_args: [],)
    end

    # Pre-defined signals for application events
    module AppSignals
      # Sent after the app is configured
      SETUP_LOGGING = Signal.new(:setup_logging,
                                 providing_args: [:loglevel, :logfile, :format, :colorize],)
    end
  end
end
