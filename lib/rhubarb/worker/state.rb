# frozen_string_literal: true

module Rhubarb
  module Worker
    # Global worker state.
    # Tracks active requests, reserved tasks, revoked task IDs, etc.
    #
    # @example
    #   state = State.new
    #   state.active_requests << request
    #   state.revoked.add(task_id)
    #
    class State
      attr_reader :active_requests, :reserved_requests, :total_count, :revoked

      def initialize
        @active_requests = RequestSet.new
        @reserved_requests = RequestSet.new
        @total_count = Counter.new
        @revoked = RevokedSet.new
        @mutex = Mutex.new
      end

      # Check if a task ID is revoked.
      #
      # @param task_id [String] the task ID
      # @return [Boolean]
      def revoked?(task_id)
        @revoked.include?(task_id)
      end

      # Get the number of currently active requests.
      #
      # @return [Integer]
      def active_count
        @active_requests.size
      end

      # Get the number of reserved requests.
      #
      # @return [Integer]
      def reserved_count
        @reserved_requests.size
      end

      # Increment the total processed count.
      #
      # @param task_name [String] optional task name for per-task counting
      # @return [Integer] the new count
      def increment_total(task_name = nil)
        @total_count.increment(task_name)
      end

      # Get total processed count.
      #
      # @param task_name [String, nil] optional task name
      # @return [Integer]
      def total(task_name = nil)
        @total_count.get(task_name)
      end

      # Clear all state.
      def clear
        @mutex.synchronize do
          @active_requests.clear
          @reserved_requests.clear
          @total_count.clear
          @revoked.clear
        end
      end

      # Get a snapshot of current state.
      #
      # @return [Hash]
      def snapshot
        @mutex.synchronize do
          {
            active: @active_requests.to_a,
            reserved: @reserved_requests.to_a,
            revoked: @revoked.to_a,
            total: @total_count.total
          }
        end
      end
    end

    # Thread-safe set of task requests.
    class RequestSet
      include Enumerable

      def initialize
        @requests = {}
        @mutex = Mutex.new
      end

      # Add a request.
      #
      # @param request [Request] the request to add
      # @return [self]
      def add(request)
        @mutex.synchronize do
          @requests[request.task_id] = request
        end
        self
      end

      alias << add

      # Remove a request.
      #
      # @param request [Request] the request to remove
      # @return [Request, nil]
      def remove(request)
        @mutex.synchronize do
          @requests.delete(request.task_id)
        end
      end

      alias delete remove

      # Get a request by task ID.
      #
      # @param task_id [String] the task ID
      # @return [Request, nil]
      def [](task_id)
        @mutex.synchronize do
          @requests[task_id]
        end
      end

      # Check if a request is in the set.
      #
      # @param request [Request] the request
      # @return [Boolean]
      def include?(request)
        @mutex.synchronize do
          @requests.key?(request.task_id)
        end
      end

      # Get the number of requests.
      #
      # @return [Integer]
      def size
        @mutex.synchronize do
          @requests.size
        end
      end

      alias length size

      # Check if empty.
      #
      # @return [Boolean]
      def empty?
        @mutex.synchronize do
          @requests.empty?
        end
      end

      # Clear all requests.
      def clear
        @mutex.synchronize do
          @requests.clear
        end
      end

      # Iterate over requests.
      def each(&block)
        @mutex.synchronize do
          @requests.values.each(&block)
        end
      end

      # Get all requests as an array.
      #
      # @return [Array<Request>]
      def to_a
        @mutex.synchronize do
          @requests.values.dup
        end
      end
    end

    # Thread-safe set of revoked task IDs with optional expiration.
    class RevokedSet
      def initialize(max_size: 10_000, expires: 3600)
        @ids = {}
        @max_size = max_size
        @expires = expires
        @mutex = Mutex.new
      end

      # Add a task ID to the revoked set.
      #
      # @param task_id [String] the task ID
      # @return [self]
      def add(task_id)
        @mutex.synchronize do
          cleanup_expired
          @ids[task_id] = Time.now
          trim_oldest if @ids.size > @max_size
        end
        self
      end

      # Check if a task ID is revoked.
      #
      # @param task_id [String] the task ID
      # @return [Boolean]
      def include?(task_id)
        @mutex.synchronize do
          entry = @ids[task_id]
          return false unless entry

          if expired?(entry)
            @ids.delete(task_id)
            false
          else
            true
          end
        end
      end

      # Remove a task ID.
      #
      # @param task_id [String] the task ID
      def remove(task_id)
        @mutex.synchronize do
          @ids.delete(task_id)
        end
      end

      # Clear all revoked IDs.
      def clear
        @mutex.synchronize do
          @ids.clear
        end
      end

      # Get the number of revoked IDs.
      #
      # @return [Integer]
      def size
        @mutex.synchronize do
          @ids.size
        end
      end

      # Get all revoked IDs.
      #
      # @return [Array<String>]
      def to_a
        @mutex.synchronize do
          @ids.keys.dup
        end
      end

      private

      def expired?(timestamp)
        @expires && (Time.now - timestamp) > @expires
      end

      def cleanup_expired
        return unless @expires

        cutoff = Time.now - @expires
        @ids.delete_if { |_, time| time < cutoff }
      end

      def trim_oldest
        # Remove oldest entries to stay under max_size
        sorted = @ids.sort_by { |_, time| time }
        to_remove = sorted.first(@ids.size - @max_size)
        to_remove.each { |id, _| @ids.delete(id) }
      end
    end

    # Thread-safe counter for tracking task execution counts.
    class Counter
      def initialize
        @total = 0
        @per_task = Hash.new(0)
        @mutex = Mutex.new
      end

      # Increment the counter.
      #
      # @param task_name [String, nil] optional task name
      # @return [Integer] the new total
      def increment(task_name = nil)
        @mutex.synchronize do
          @total += 1
          @per_task[task_name] += 1 if task_name
          @total
        end
      end

      # Get the count.
      #
      # @param task_name [String, nil] optional task name
      # @return [Integer]
      def get(task_name = nil)
        @mutex.synchronize do
          task_name ? @per_task[task_name] : @total
        end
      end

      # Get total count.
      #
      # @return [Integer]
      def total
        @mutex.synchronize { @total }
      end

      # Get per-task counts.
      #
      # @return [Hash{String => Integer}]
      def per_task
        @mutex.synchronize { @per_task.dup }
      end

      # Clear all counts.
      def clear
        @mutex.synchronize do
          @total = 0
          @per_task.clear
        end
      end
    end

    class << self
      # Get or create the global worker state.
      #
      # @return [State]
      def state
        @state ||= State.new
      end

      # Set the global worker state.
      #
      # @param state [State]
      def state=(state)
        @state = state
      end

      # Reset the global state (mainly for testing).
      def reset_state!
        @state = nil
      end
    end
  end
end
