# frozen_string_literal: true

module Rhubarb
  module Concurrency
    # Prefork pool - executes tasks in forked child processes.
    # Provides process isolation and can utilize multiple CPU cores.
    #
    # @example
    #   pool = Prefork.new(controller, concurrency: 4)
    #   pool.start
    #   pool.apply(request, delivery_info)  # executed in child process
    #   pool.stop
    #
    # Communication between parent and children uses IO.pipe:
    # - Parent sends serialized task data to child
    # - Child executes task and sends result back
    # - Parent acknowledges the AMQP message
    #
    class Prefork < BasePool
      self.is_async = true
      self.uses_greenlets = false

      # Worker process representation
      Worker = Struct.new(:pid, :read_pipe, :write_pipe, :busy, :task_count, keyword_init: true) do
        def available?
          !busy
        end

        def mark_busy
          self.busy = true
        end

        def mark_idle
          self.busy = false
          self.task_count += 1
        end
      end

      # Message types for IPC
      module MessageType
        TASK = "task"
        RESULT = "result"
        ERROR = "error"
        SHUTDOWN = "shutdown"
        ACK = "ack"
      end

      attr_reader :workers, :max_tasks_per_child

      def initialize(controller, concurrency: nil, max_tasks_per_child: nil)
        super(controller, concurrency: concurrency)
        @workers = []
        @max_tasks_per_child = max_tasks_per_child || @app.config[:worker_max_tasks_per_child]
        @pending_tasks = Queue.new
        @results = {}
        @results_mutex = Mutex.new
        @worker_mutex = Mutex.new
        @supervisor_thread = nil
        @task_counter = Concurrent::AtomicFixnum.new(0)
      end

      # Apply a task for execution in a worker process.
      #
      # @param request [Request] the task request
      # @param delivery_info [Object] AMQP delivery info
      # @return [String] task_id for tracking
      def apply(request, delivery_info)
        raise WorkerShutdownError, "Pool is not running" unless @running

        # Store pending task info for acknowledgment
        task_data = {
          task_id: request.task_id,
          task_name: request.task_name,
          args: request.args,
          kwargs: request.kwargs,
          delivery_info: serialize_delivery_info(delivery_info),
          request_data: request.to_h,
        }

        @controller.state.reserved_requests.add(request)
        @pending_tasks.push([task_data, request, delivery_info])
        @task_counter.increment

        request.task_id
      end

      # Get the number of active (busy) workers.
      #
      # @return [Integer]
      def active_count
        @worker_mutex.synchronize do
          @workers.count(&:busy)
        end
      end

      # Get the number of available workers.
      #
      # @return [Integer]
      def available_count
        @worker_mutex.synchronize do
          @workers.count(&:available?)
        end
      end

      # Get pool info with additional prefork details.
      #
      # @return [Hash]
      def info
        super.merge(
          workers: @workers.size,
          available: available_count,
          pending: @pending_tasks.size,
          max_tasks_per_child: @max_tasks_per_child,
        )
      end

      # Grow the pool by adding workers.
      #
      # @param count [Integer] number of workers to add
      def grow(count = 1)
        @worker_mutex.synchronize do
          count.times { spawn_worker }
        end
        Rhubarb.logger&.info { "Pool grown by #{count}, now #{@workers.size} workers" }
      end

      # Shrink the pool by removing workers.
      #
      # @param count [Integer] number of workers to remove
      def shrink(count = 1)
        workers_to_remove = @worker_mutex.synchronize do
          @workers.select(&:available?).take(count)
        end

        workers_to_remove.each do |w|
          terminate_worker_sync(w)
          @worker_mutex.synchronize { @workers.delete(w) }
        end

        Rhubarb.logger&.info { "Pool shrunk by #{count}, now #{@workers.size} workers" }
      end

      # Restart all workers.
      def restart
        Rhubarb.logger&.info { "Restarting all workers" }
        old_workers = @worker_mutex.synchronize { @workers.dup }

        # Spawn new workers first
        @concurrency.times do
          @worker_mutex.synchronize { spawn_worker }
        end

        # Then terminate old ones
        old_workers.each { |w| terminate_worker(w, timeout: 30) }
      end

      protected

      def on_start
        # Spawn initial workers
        @concurrency.times { spawn_worker }

        # Start supervisor thread to dispatch tasks and monitor workers
        @supervisor_thread = Thread.new { supervisor_loop }
        @supervisor_thread.name = "prefork-supervisor"
        @supervisor_thread.abort_on_exception = true
      end

      def on_stop(timeout:)
        # Signal supervisor to stop
        @pending_tasks.close

        # Wait for supervisor thread
        @supervisor_thread&.join(timeout / 2)

        # Terminate all workers - copy list first to avoid mutation during iteration
        workers_to_stop = @worker_mutex.synchronize { @workers.dup }
        deadline = Time.now + (timeout / 2)

        workers_to_stop.each do |worker|
          remaining = [deadline - Time.now, 0.1].max
          terminate_worker_sync(worker, timeout: remaining)
        end

        # Clear workers list
        @worker_mutex.synchronize { @workers.clear }
        @supervisor_thread = nil
      end

      private

      # Main supervisor loop - dispatches tasks to workers and handles results.
      def supervisor_loop
        while @running
          begin
            # Get next task (with timeout to allow checking @running)
            task_entry = nil
            begin
              task_entry = @pending_tasks.pop(true) # non-blocking
            rescue ThreadError
              # Queue empty, check for results and sleep briefly
              process_all_results
              sleep 0.01
              next
            end

            break if task_entry.nil? # Queue closed

            task_data, request, delivery_info = task_entry

            # Find available worker
            worker = wait_for_available_worker

            if worker.nil?
              # Pool is shutting down, re-queue task
              begin
                @pending_tasks.push(task_entry)
              rescue StandardError
                nil
              end
              break
            end

            # Dispatch task to worker
            dispatch_task(worker, task_data, request, delivery_info)
          rescue StandardError => e
            Rhubarb.logger&.error { "Supervisor error: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}" }
          end
        end
      rescue ClosedQueueError
        # Queue closed, shutting down
      end

      # Wait for a worker to become available.
      #
      # @return [Worker, nil] available worker or nil if shutting down
      def wait_for_available_worker
        loop do
          return nil unless @running

          # Check for completed tasks and process results
          process_all_results

          # Find available worker
          worker = @worker_mutex.synchronize do
            @workers.find(&:available?)
          end

          return worker if worker

          # No available workers, wait briefly and retry
          sleep 0.01
        end
      end

      # Process results from all workers.
      def process_all_results
        @worker_mutex.synchronize do
          @workers.each do |worker|
            next unless worker.busy

            # Check if worker has sent a result (non-blocking read)
            process_worker_result(worker) if ready_to_read?(worker.read_pipe)
          end
        end
      end

      # Check if a pipe is ready to read.
      def ready_to_read?(pipe)
        return false if pipe.nil? || pipe.closed?

        pipe.wait_readable(0)
      end

      # Dispatch a task to a worker.
      def dispatch_task(worker, task_data, request, delivery_info)
        worker.mark_busy
        @controller.state.reserved_requests.remove(request)
        @controller.state.active_requests.add(request)

        # Send task to worker
        message = {
          type: MessageType::TASK,
          data: task_data,
        }

        begin
          send_message(worker.write_pipe, message)
        rescue StandardError => e
          Rhubarb.logger&.error { "Failed to dispatch task to worker: #{e.message}" }
          # Worker may have died, handle it
          handle_worker_death(worker, request, delivery_info)
        end

        # Store request info for result handling
        @results_mutex.synchronize do
          @results[request.task_id] = { request: request, delivery_info: delivery_info, worker: worker }
        end
      end

      # Process a result from a worker.
      def process_worker_result(worker)
        message = receive_message(worker.read_pipe)
        return unless message

        task_id = message[:task_id]
        task_info = @results_mutex.synchronize { @results.delete(task_id) }

        return unless task_info

        request = task_info[:request]
        delivery_info = task_info[:delivery_info]

        # Update state
        @controller.state.active_requests.remove(request)
        @controller.state.increment_total(request.task_name)

        # Acknowledge the message
        acknowledge_task(delivery_info)

        # Mark worker as idle
        worker.mark_idle

        # Check if worker needs recycling
        recycle_worker(worker) if @max_tasks_per_child && worker.task_count >= @max_tasks_per_child

        # Log result
        case message[:type]
        when MessageType::RESULT
          Rhubarb.logger&.debug { "Task #{task_id} completed: #{message[:result]}" }
        when MessageType::ERROR
          Rhubarb.logger&.warn { "Task #{task_id} failed: #{message[:error]}" }
        end
      rescue StandardError => e
        Rhubarb.logger&.error { "Error processing worker result: #{e.message}" }
      end

      # Handle a worker that has died unexpectedly.
      def handle_worker_death(worker, request, delivery_info)
        @controller.state.active_requests.remove(request)

        # Reject the message so it can be requeued
        begin
          @controller.consumer.channel.reject(delivery_info.delivery_tag, true) if delivery_info
        rescue StandardError
          # Ignore rejection errors
        end

        # Remove dead worker and spawn replacement
        @worker_mutex.synchronize do
          @workers.delete(worker)
          spawn_worker if @running
        end
      end

      # Spawn a new worker process.
      def spawn_worker
        # Create pipes for communication
        parent_read, child_write = IO.pipe
        child_read, parent_write = IO.pipe

        pid = fork do
          # Child process
          parent_read.close
          parent_write.close

          # Reset signal handlers in child
          trap("TERM") { exit(0) }
          trap("INT") { exit(0) }

          # Run the worker loop
          run_worker_loop(child_read, child_write)
        end

        # Parent process
        child_read.close
        child_write.close

        worker = Worker.new(
          pid: pid,
          read_pipe: parent_read,
          write_pipe: parent_write,
          busy: false,
          task_count: 0,
        )

        @workers << worker
        Rhubarb.logger&.debug { "Spawned worker #{pid}" }

        worker
      end

      # Worker process main loop.
      def run_worker_loop(read_pipe, write_pipe)
        # Reinitialize connections in the child process
        # (connections can't be shared after fork)
        reinitialize_in_child

        loop do
          message = receive_message(read_pipe)
          break if message.nil?

          case message[:type]
          when MessageType::SHUTDOWN
            break
          when MessageType::TASK
            result = execute_task_in_child(message[:data])
            send_message(write_pipe, result)
          end
        end
      rescue StandardError => e
        # Log error and exit
        warn "Worker #{Process.pid} error: #{e.message}"
        exit(1)
      ensure
        begin
          read_pipe.close
        rescue StandardError
          nil
        end
        begin
          write_pipe.close
        rescue StandardError
          nil
        end
        exit(0)
      end

      # Reinitialize app state in child process.
      def reinitialize_in_child
        # Close parent's broker connection (will reconnect lazily if needed)
        # In prefork mode, children shouldn't publish directly
        # Results are sent back through the pipe

        # Reinitialize thread-local state
        Thread.current[:rhubarb_current_task] = nil
      end

      # Execute a task in the child process.
      def execute_task_in_child(task_data)
        task_id = task_data[:task_id]
        task_name = task_data[:task_name]
        args = task_data[:args] || []
        kwargs = task_data[:kwargs] || {}

        # Find the task
        task = @app.tasks[task_name]

        unless task
          return {
            type: MessageType::ERROR,
            task_id: task_id,
            error: "Task not registered: #{task_name}",
          }
        end

        # Build a request context
        request_data = task_data[:request_data] || {}
        context = Task::Context.new(
          task_id: task_id,
          task_name: task_name,
          args: args,
          kwargs: kwargs,
          retries: request_data[:retries] || 0,
          hostname: request_data[:hostname] || Socket.gethostname,
        )

        # Execute the task
        task.push_request(context)

        begin
          result = if kwargs.empty?
                     task.run(*args)
                   else
                     task.run(*args, **transform_kwargs(kwargs))
                   end

          # Store result in backend if configured
          store_result(task_id, result, task)

          {
            type: MessageType::RESULT,
            task_id: task_id,
            result: result,
          }
        rescue Retry => e
          {
            type: MessageType::ERROR,
            task_id: task_id,
            error: "Retry: #{e.message}",
            retry: true,
          }
        rescue Reject => e
          {
            type: MessageType::ERROR,
            task_id: task_id,
            error: "Rejected: #{e.message}",
            rejected: true,
            requeue: e.requeue,
          }
        rescue Ignore
          {
            type: MessageType::RESULT,
            task_id: task_id,
            result: nil,
            ignored: true,
          }
        rescue StandardError => e
          store_error(task_id, e, task)

          {
            type: MessageType::ERROR,
            task_id: task_id,
            error: e.message,
            error_class: e.class.name,
            backtrace: e.backtrace&.first(10),
          }
        ensure
          task.pop_request
        end
      end

      # Store task result in backend.
      def store_result(task_id, result, task)
        return if task.options[:ignore_result]

        backend = @app.backend
        return unless backend

        backend.store_result(task_id, result, "SUCCESS")
      rescue StandardError => e
        Rhubarb.logger&.warn { "Failed to store result: #{e.message}" }
      end

      # Store task error in backend.
      def store_error(task_id, error, task)
        return if task.options[:ignore_result]

        backend = @app.backend
        return unless backend

        backend.store_result(task_id, {
                               exc_type: error.class.name,
                               exc_message: error.message,
                               exc_traceback: error.backtrace&.join("\n"),
                             }, "FAILURE",)
      rescue StandardError => e
        Rhubarb.logger&.warn { "Failed to store error: #{e.message}" }
      end

      # Transform kwargs keys to symbols.
      def transform_kwargs(kwargs)
        return {} if kwargs.nil?

        kwargs.transform_keys(&:to_sym)
      end

      # Terminate a worker process (used during normal operation).
      def terminate_worker(worker, timeout: 5)
        terminate_worker_sync(worker, timeout: timeout)
        @worker_mutex.synchronize { @workers.delete(worker) }
      rescue Errno::ECHILD, Errno::ESRCH
        # Process already gone
        @worker_mutex.synchronize { @workers.delete(worker) }
      end

      # Terminate a worker process without modifying @workers (used during shutdown).
      def terminate_worker_sync(worker, timeout: 5)
        return unless worker

        # Try graceful shutdown first
        begin
          send_message(worker.write_pipe, { type: MessageType::SHUTDOWN })
        rescue StandardError
          # Pipe may be broken
        end

        # Wait for process to exit
        deadline = Time.now + timeout
        loop do
          result = Process.waitpid(worker.pid, Process::WNOHANG)
          break if result

          if Time.now > deadline
            # Force kill
            begin
              Process.kill("KILL", worker.pid)
            rescue StandardError
              nil
            end
            begin
              Process.waitpid(worker.pid)
            rescue StandardError
              nil
            end
            break
          end

          sleep 0.1
        end

        # Close pipes
        begin
          worker.read_pipe&.close
        rescue StandardError
          nil
        end
        begin
          worker.write_pipe&.close
        rescue StandardError
          nil
        end
      rescue Errno::ECHILD, Errno::ESRCH
        # Process already gone - close pipes anyway
        begin
          worker.read_pipe&.close
        rescue StandardError
          nil
        end
        begin
          worker.write_pipe&.close
        rescue StandardError
          nil
        end
      end

      # Recycle a worker (terminate and spawn new one).
      def recycle_worker(worker)
        Rhubarb.logger&.debug { "Recycling worker #{worker.pid} after #{worker.task_count} tasks" }
        @worker_mutex.synchronize do
          terminate_worker_sync(worker)
          @workers.delete(worker)
          spawn_worker if @running
        end
      end

      # Serialize delivery_info for sending to child.
      def serialize_delivery_info(delivery_info)
        return nil unless delivery_info

        {
          delivery_tag: delivery_info.delivery_tag,
          redelivered: delivery_info.redelivered,
          exchange: delivery_info.exchange,
          routing_key: delivery_info.routing_key,
        }
      end

      # Send a message through a pipe.
      def send_message(pipe, message)
        data = Marshal.dump(message)
        # Write length prefix then data
        pipe.write([data.bytesize].pack("N"))
        pipe.write(data)
        pipe.flush
      end

      # Receive a message from a pipe.
      def receive_message(pipe)
        return nil if pipe.nil? || pipe.closed? || pipe.eof?

        # Read length prefix
        length_data = pipe.read(4)
        return nil if length_data.nil? || length_data.bytesize < 4

        length = length_data.unpack1("N")
        return nil if length.nil? || length > 10_000_000 # Sanity check

        # Read message data
        data = pipe.read(length)
        return nil if data.nil? || data.bytesize < length

        Marshal.load(data)
      rescue IOError, Errno::EPIPE
        nil
      end
    end
  end
end
