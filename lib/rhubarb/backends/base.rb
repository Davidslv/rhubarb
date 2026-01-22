# frozen_string_literal: true

module Rhubarb
  module Backends
    # Base class for result backends.
    # Defines the interface that all backends must implement.
    class Base
      # Task states
      PENDING = "PENDING"
      RECEIVED = "RECEIVED"
      STARTED = "STARTED"
      SUCCESS = "SUCCESS"
      FAILURE = "FAILURE"
      REVOKED = "REVOKED"
      REJECTED = "REJECTED"
      RETRY = "RETRY"

      READY_STATES = [SUCCESS, FAILURE, REVOKED, REJECTED].freeze
      UNREADY_STATES = [PENDING, RECEIVED, STARTED, RETRY].freeze
      EXCEPTION_STATES = [FAILURE, RETRY, REVOKED, REJECTED].freeze
      PROPAGATE_STATES = [FAILURE, REVOKED].freeze

      # Key prefixes
      TASK_KEYPREFIX = "celery-task-meta-"
      GROUP_KEYPREFIX = "celery-taskset-meta-"
      CHORD_KEYPREFIX = "chord-unlock-"

      attr_reader :app, :url

      class << self
        # Whether this backend supports native join operations
        attr_accessor :supports_native_join

        # Whether results auto-expire
        attr_accessor :supports_autoexpire

        # Whether the backend persists data
        attr_accessor :persistent
      end

      # Set defaults
      self.supports_native_join = false
      self.supports_autoexpire = false
      self.persistent = true

      def initialize(app, url: nil)
        @app = app
        @url = url || app.config[:result_backend]
        @serializer = app.config[:result_serializer] || :json
      end

      # Store the result of a task.
      #
      # @param task_id [String] the task ID
      # @param result [Object] the task result
      # @param state [String] the task state
      # @param traceback [String, nil] exception traceback
      # @param request [Hash, nil] request metadata
      # @return [Object] the encoded result
      def store_result(task_id, result, state, traceback: nil, request: nil)
        meta = {
          "status" => state,
          "result" => result,
          "traceback" => traceback,
          "children" => [],
          "date_done" => Time.now.utc.iso8601
        }

        if request && app.config[:result_extended]
          meta["name"] = request[:task_name]
          meta["args"] = request[:args]
          meta["kwargs"] = request[:kwargs]
          meta["worker"] = request[:hostname]
          meta["retries"] = request[:retries]
          meta["queue"] = request[:queue]
        end

        _store(task_id, meta)
      end

      # Mark a task as started.
      #
      # @param task_id [String] the task ID
      # @param meta [Hash] metadata (pid, hostname)
      def mark_as_started(task_id, meta: {})
        store_result(task_id, meta, STARTED)
      end

      # Mark a task as successful.
      #
      # @param task_id [String] the task ID
      # @param result [Object] the task result
      def mark_as_done(task_id, result, request: nil)
        store_result(task_id, result, SUCCESS, request: request)
      end

      # Mark a task as failed.
      #
      # @param task_id [String] the task ID
      # @param exc [Exception] the exception
      # @param traceback [String, nil] the traceback
      def mark_as_failure(task_id, exc, traceback: nil, request: nil)
        store_result(
          task_id,
          prepare_exception(exc),
          FAILURE,
          traceback: traceback,
          request: request
        )
      end

      # Mark a task for retry.
      #
      # @param task_id [String] the task ID
      # @param exc [Exception] the exception
      def mark_as_retry(task_id, exc, traceback: nil, request: nil)
        store_result(
          task_id,
          prepare_exception(exc),
          RETRY,
          traceback: traceback,
          request: request
        )
      end

      # Mark a task as revoked.
      #
      # @param task_id [String] the task ID
      # @param reason [String] the revocation reason
      def mark_as_revoked(task_id, reason: nil, request: nil)
        store_result(task_id, { "terminated" => true, "reason" => reason }, REVOKED, request: request)
      end

      # Get the state of a task.
      #
      # @param task_id [String] the task ID
      # @return [String] the state
      def get_state(task_id)
        get_task_meta(task_id)["status"]
      end

      alias get_status get_state

      # Get the result of a task.
      #
      # @param task_id [String] the task ID
      # @return [Object] the result
      def get_result(task_id)
        meta = get_task_meta(task_id)
        meta["result"]
      end

      # Get full metadata for a task.
      #
      # @param task_id [String] the task ID
      # @return [Hash] the metadata
      def get_task_meta(task_id)
        key = get_key_for_task(task_id)
        meta = _get(key)
        return { "status" => PENDING, "result" => nil } unless meta

        decode_result(meta)
      end

      # Forget a task result.
      #
      # @param task_id [String] the task ID
      def forget(task_id)
        key = get_key_for_task(task_id)
        _delete(key)
      end

      # Wait for a task result.
      #
      # @param task_id [String] the task ID
      # @param timeout [Float, nil] max time to wait
      # @param interval [Float] polling interval
      # @return [Object] the result
      def wait_for_result(task_id, timeout: nil, interval: 0.5, propagate: true)
        deadline = timeout ? Time.now + timeout : nil

        loop do
          meta = get_task_meta(task_id)
          state = meta["status"]

          if READY_STATES.include?(state)
            result = meta["result"]

            if propagate && PROPAGATE_STATES.include?(state)
              raise exception_to_ruby(result) if result.is_a?(Hash) && result["exc_type"]
              raise result if result.is_a?(Exception)
            end

            return result
          end

          if deadline && Time.now > deadline
            raise ResultTimeoutError.new(task_id, timeout)
          end

          sleep(interval)
        end
      end

      # Store group metadata.
      #
      # @param group_id [String] the group ID
      # @param result [Hash] the group metadata
      def save_group(group_id, result)
        key = get_key_for_group(group_id)
        _set(key, encode_result(result))
      end

      # Get group metadata.
      #
      # @param group_id [String] the group ID
      # @return [Hash, nil]
      def restore_group(group_id)
        key = get_key_for_group(group_id)
        meta = _get(key)
        decode_result(meta) if meta
      end

      # Delete group metadata.
      #
      # @param group_id [String] the group ID
      def delete_group(group_id)
        key = get_key_for_group(group_id)
        _delete(key)
      end

      # Increment chord counter.
      #
      # @param group_id [String] the group ID
      # @return [Integer] the new count
      def incr(group_id)
        raise NotImplementedError, "#{self.class} does not implement incr"
      end

      # Cleanup expired results.
      def cleanup
        # Override in subclasses that need cleanup
      end

      # Close backend connections.
      def close
        # Override in subclasses
      end

      protected

      # Get key for task result storage.
      def get_key_for_task(task_id)
        "#{TASK_KEYPREFIX}#{task_id}"
      end

      # Get key for group storage.
      def get_key_for_group(group_id)
        "#{GROUP_KEYPREFIX}#{group_id}"
      end

      # Get key for chord counter.
      def get_key_for_chord(group_id)
        "#{CHORD_KEYPREFIX}#{group_id}"
      end

      # Encode result for storage.
      def encode_result(result)
        Utils::Serialization.encode(result, serializer: @serializer)
      end

      # Decode result from storage.
      def decode_result(data)
        return nil if data.nil?

        Utils::Serialization.decode(data, serializer: @serializer)
      end

      # Prepare exception for serialization.
      def prepare_exception(exc)
        {
          "exc_type" => exc.class.name,
          "exc_message" => exc.message,
          "exc_module" => exc.class.name.split("::")[0..-2].join("::")
        }
      end

      # Reconstruct exception from stored format.
      def exception_to_ruby(data)
        return data unless data.is_a?(Hash) && data["exc_type"]

        klass = begin
          Object.const_get(data["exc_type"])
        rescue NameError
          StandardError
        end

        klass.new(data["exc_message"])
      end

      # Get result expiration time.
      def result_expires
        @app.config[:result_expires] || 86_400
      end

      # Override these in subclasses:

      def _store(task_id, meta)
        key = get_key_for_task(task_id)
        _set(key, encode_result(meta))
      end

      def _get(key)
        raise NotImplementedError, "#{self.class} must implement _get"
      end

      def _set(key, value)
        raise NotImplementedError, "#{self.class} must implement _set"
      end

      def _delete(key)
        raise NotImplementedError, "#{self.class} must implement _delete"
      end
    end
  end
end
