# frozen_string_literal: true

module Rhubarb
  module Backends
    # Disabled backend - stores nothing.
    # Used when result_backend is not configured or set to nil.
    class Disabled < Base
      self.supports_native_join = false
      self.supports_autoexpire = false
      self.persistent = false

      def store_result(task_id, result, state, traceback: nil, request: nil)
        # No-op
      end

      def get_task_meta(_task_id)
        { "status" => PENDING, "result" => nil }
      end

      def get_state(_task_id)
        PENDING
      end

      def get_result(_task_id)
        nil
      end

      def forget(task_id)
        # No-op
      end

      def wait_for_result(_task_id, timeout: nil, interval: 0.5, propagate: true)
        raise BackendError, "No result backend configured. Set result_backend in configuration."
      end

      def save_group(group_id, result)
        # No-op
      end

      def restore_group(_group_id)
        nil
      end

      def delete_group(group_id)
        # No-op
      end

      def incr(_group_id)
        raise BackendError, "No result backend configured. Chords require a result backend."
      end

      protected

      def _get(_key)
        nil
      end

      def _set(key, value)
        # No-op
      end

      def _delete(key)
        # No-op
      end
    end
  end
end
