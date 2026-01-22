# frozen_string_literal: true

module Rhubarb
  module Worker
    # Revocation registry for tracking revoked tasks.
    # Tasks can be revoked by ID or by stamp (for batch revocation).
    #
    # @example Revoke by task ID
    #   Revocation.revoke("task-123")
    #
    # @example Revoke with termination
    #   Revocation.revoke("task-123", terminate: true)
    #
    # @example Revoke by stamp (all tasks with matching stamp)
    #   Revocation.revoke_by_stamp(:tenant_id, "tenant-123")
    #
    # @example Check if task is revoked
    #   Revocation.revoked?("task-123")
    #
    class Revocation
      # Default expiry for revocation entries (1 hour)
      DEFAULT_EXPIRY = 3600

      # Maximum entries to keep
      MAX_ENTRIES = 50_000

      attr_reader :revoked_ids, :revoked_stamps

      def initialize(max_entries: MAX_ENTRIES, default_expiry: DEFAULT_EXPIRY)
        @max_entries = max_entries
        @default_expiry = default_expiry
        @revoked_ids = {}      # task_id => { expires_at:, terminate:, signal: }
        @revoked_stamps = {}   # { key => value } => { expires_at: }
        @mutex = Mutex.new
      end

      # Revoke a task by ID.
      #
      # @param task_id [String] the task ID to revoke
      # @param terminate [Boolean] whether to terminate running task
      # @param signal [String, Symbol] signal to send if terminating (default: TERM)
      # @param expires [Numeric, nil] seconds until revocation expires
      # @return [self]
      def revoke(task_id, terminate: false, signal: :TERM, expires: nil)
        expires_at = Time.now + (expires || @default_expiry)

        @mutex.synchronize do
          cleanup_expired
          ensure_capacity

          @revoked_ids[task_id] = {
            expires_at: expires_at,
            terminate: terminate,
            signal: signal.to_s.upcase,
            revoked_at: Time.now
          }
        end

        Rhubarb.logger&.info("Task #{task_id} revoked#{terminate ? ' (terminate)' : ''}")
        self
      end

      # Revoke tasks by stamp value.
      #
      # @param stamp_key [Symbol, String] the stamp key
      # @param stamp_value [Object] the stamp value to match
      # @param terminate [Boolean] whether to terminate running tasks
      # @param expires [Numeric, nil] seconds until revocation expires
      # @return [self]
      def revoke_by_stamp(stamp_key, stamp_value, terminate: false, expires: nil)
        expires_at = Time.now + (expires || @default_expiry)

        @mutex.synchronize do
          cleanup_expired

          key = { stamp_key.to_sym => stamp_value }
          @revoked_stamps[key] = {
            expires_at: expires_at,
            terminate: terminate,
            revoked_at: Time.now
          }
        end

        Rhubarb.logger&.info("Tasks with #{stamp_key}=#{stamp_value} revoked")
        self
      end

      # Check if a task is revoked.
      #
      # @param task_id [String] the task ID
      # @param stamps [Hash] task stamps to check
      # @return [Boolean]
      def revoked?(task_id, stamps: {})
        @mutex.synchronize do
          # Check by ID
          if @revoked_ids.key?(task_id)
            entry = @revoked_ids[task_id]
            return true if entry[:expires_at] > Time.now
          end

          # Check by stamps
          stamps.each do |key, value|
            stamp_key = { key.to_sym => value }
            if @revoked_stamps.key?(stamp_key)
              entry = @revoked_stamps[stamp_key]
              return true if entry[:expires_at] > Time.now
            end
          end

          false
        end
      end

      # Get revocation info for a task.
      #
      # @param task_id [String] the task ID
      # @return [Hash, nil] revocation info or nil if not revoked
      def get(task_id)
        @mutex.synchronize do
          entry = @revoked_ids[task_id]
          return nil unless entry
          return nil if entry[:expires_at] <= Time.now

          entry.dup
        end
      end

      # Check if task should be terminated (not just skipped).
      #
      # @param task_id [String] the task ID
      # @param stamps [Hash] task stamps
      # @return [Hash, nil] termination info with :terminate and :signal
      def termination_info(task_id, stamps: {})
        @mutex.synchronize do
          # Check by ID
          if @revoked_ids.key?(task_id)
            entry = @revoked_ids[task_id]
            if entry[:expires_at] > Time.now && entry[:terminate]
              return { terminate: true, signal: entry[:signal] }
            end
          end

          # Check by stamps
          stamps.each do |key, value|
            stamp_key = { key.to_sym => value }
            if @revoked_stamps.key?(stamp_key)
              entry = @revoked_stamps[stamp_key]
              if entry[:expires_at] > Time.now && entry[:terminate]
                return { terminate: true, signal: "TERM" }
              end
            end
          end

          nil
        end
      end

      # Restore (un-revoke) a task.
      #
      # @param task_id [String] the task ID
      # @return [Boolean] true if task was revoked and is now restored
      def restore(task_id)
        @mutex.synchronize do
          !!@revoked_ids.delete(task_id)
        end
      end

      # Clear all revocations.
      #
      # @return [self]
      def clear
        @mutex.synchronize do
          @revoked_ids.clear
          @revoked_stamps.clear
        end
        self
      end

      # Get count of active revocations.
      #
      # @return [Integer]
      def size
        @mutex.synchronize do
          cleanup_expired
          @revoked_ids.size + @revoked_stamps.size
        end
      end

      # Get all revoked task IDs.
      #
      # @return [Array<String>]
      def revoked_task_ids
        @mutex.synchronize do
          cleanup_expired
          @revoked_ids.keys
        end
      end

      # Export revocations for persistence.
      #
      # @return [Hash]
      def to_h
        @mutex.synchronize do
          cleanup_expired
          {
            ids: @revoked_ids.transform_values do |v|
              v.merge(expires_at: v[:expires_at].iso8601, revoked_at: v[:revoked_at].iso8601)
            end,
            stamps: @revoked_stamps.transform_keys(&:to_s).transform_values do |v|
              v.merge(expires_at: v[:expires_at].iso8601, revoked_at: v[:revoked_at].iso8601)
            end
          }
        end
      end

      # Import revocations from persistence.
      #
      # @param data [Hash] exported data
      # @return [self]
      def load(data)
        @mutex.synchronize do
          data = data.transform_keys(&:to_sym)

          (data[:ids] || {}).each do |task_id, entry|
            entry = entry.transform_keys(&:to_sym)
            @revoked_ids[task_id.to_s] = {
              expires_at: Time.parse(entry[:expires_at]),
              terminate: entry[:terminate],
              signal: entry[:signal],
              revoked_at: Time.parse(entry[:revoked_at])
            }
          end

          (data[:stamps] || {}).each do |stamp_key, entry|
            entry = entry.transform_keys(&:to_sym)
            # Parse stamp key like "{:tenant_id=>\"123\"}"
            key = eval(stamp_key) rescue next # rubocop:disable Security/Eval
            @revoked_stamps[key] = {
              expires_at: Time.parse(entry[:expires_at]),
              terminate: entry[:terminate] || false,
              revoked_at: Time.parse(entry[:revoked_at])
            }
          end
        end
        self
      end

      private

      # Remove expired entries.
      def cleanup_expired
        now = Time.now

        @revoked_ids.delete_if { |_, v| v[:expires_at] <= now }
        @revoked_stamps.delete_if { |_, v| v[:expires_at] <= now }
      end

      # Ensure we don't exceed max entries.
      def ensure_capacity
        total = @revoked_ids.size + @revoked_stamps.size
        return if total < @max_entries

        # Remove oldest entries
        to_remove = total - @max_entries + 100 # Remove 100 extra for headroom

        # Sort by revoked_at and remove oldest
        sorted = @revoked_ids.sort_by { |_, v| v[:revoked_at] }
        sorted.first(to_remove).each { |id, _| @revoked_ids.delete(id) }
      end
    end

    # Global revocation registry
    class << self
      def revocation
        @revocation ||= Revocation.new
      end

      def revocation=(registry)
        @revocation = registry
      end
    end
  end
end
