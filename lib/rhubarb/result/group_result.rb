# frozen_string_literal: true

module Rhubarb
  module Result
    # Represents the result of a group of tasks.
    # Similar to Python Celery's GroupResult.
    #
    # @example
    #   group = Rhubarb.group([add.s(2, 2), add.s(4, 4)])
    #   result = group.apply_async
    #   result.get  # => [4, 8]
    #
    class GroupResult
      include Enumerable

      attr_reader :group_id, :results, :app

      def initialize(group_id, results, app: nil)
        @group_id = group_id
        @results = results
        @app = app || Rhubarb.app
      end

      alias id group_id

      # Get the backend.
      #
      # @return [Backends::Base]
      def backend
        @app.backend
      end

      # Get all results, blocking until all are ready.
      #
      # @param timeout [Float, nil] max time to wait for each result
      # @param propagate [Boolean] raise on task failure
      # @param interval [Float] polling interval
      # @return [Array] all results
      def get(timeout: nil, propagate: true, interval: 0.5)
        @results.map do |result|
          result.get(timeout: timeout, propagate: propagate, interval: interval)
        end
      end

      # Check if all tasks have completed.
      #
      # @return [Boolean]
      def ready?
        @results.all?(&:ready?)
      end

      # Check if all tasks succeeded.
      #
      # @return [Boolean]
      def successful?
        @results.all?(&:successful?)
      end

      # Check if any task failed.
      #
      # @return [Boolean]
      def failed?
        @results.any?(&:failed?)
      end

      # Check if all tasks are waiting (pending/started).
      #
      # @return [Boolean]
      def waiting?
        !ready?
      end

      # Get the number of completed tasks.
      #
      # @return [Integer]
      def completed_count
        @results.count(&:ready?)
      end

      # Wait for all tasks to complete.
      #
      # @param timeout [Float, nil] max time to wait
      # @param interval [Float] polling interval
      # @return [self]
      def wait(timeout: nil, interval: 0.5)
        deadline = timeout ? Time.now + timeout : nil

        until ready?
          if deadline && Time.now > deadline
            raise ResultTimeoutError.new(@group_id, timeout)
          end

          sleep(interval)
        end

        self
      end

      # Iterate over individual results.
      def each(&block)
        @results.each(&block)
      end

      # Get the number of tasks in the group.
      #
      # @return [Integer]
      def size
        @results.size
      end

      alias length size

      # Get a result by index.
      #
      # @param index [Integer] the index
      # @return [AsyncResult]
      def [](index)
        @results[index]
      end

      # Forget all results.
      def forget
        @results.each(&:forget)
        backend.delete_group(@group_id) if @group_id
      end

      # Revoke all tasks in the group.
      #
      # @param terminate [Boolean] whether to terminate running tasks
      def revoke(terminate: false)
        @results.each { |r| r.revoke(terminate: terminate) }
      end

      # Join results as they complete.
      #
      # @param timeout [Float, nil] max time per result
      # @param propagate [Boolean] raise on failure
      # @param interval [Float] polling interval
      # @param callback [Proc, nil] called for each result
      # @return [Array] results in completion order
      def join(timeout: nil, propagate: true, interval: 0.5, &callback)
        remaining = @results.dup
        results = []
        deadline = timeout ? Time.now + timeout : nil

        until remaining.empty?
          remaining.each do |result|
            next unless result.ready?

            value = result.get(propagate: propagate)
            results << value
            callback&.call(result.task_id, value)
            remaining.delete(result)
          end

          if deadline && Time.now > deadline
            raise ResultTimeoutError.new(@group_id, timeout)
          end

          sleep(interval) unless remaining.empty?
        end

        results
      end

      # Native join using backend's mget (if supported).
      #
      # @param timeout [Float, nil] max time to wait
      # @param propagate [Boolean] raise on failure
      # @param interval [Float] polling interval
      # @return [Array] results
      def join_native(timeout: nil, propagate: true, interval: 0.5)
        unless backend.class.supports_native_join
          return join(timeout: timeout, propagate: propagate, interval: interval)
        end

        deadline = timeout ? Time.now + timeout : nil
        task_ids = @results.map(&:task_id)

        loop do
          results_hash = backend.get_many(task_ids)

          if results_hash.size == task_ids.size
            all_ready = results_hash.values.all? do |meta|
              AsyncResult::READY_STATES.include?(meta["status"]&.downcase&.to_sym)
            end

            if all_ready
              return task_ids.map do |id|
                meta = results_hash[id]
                result = meta["result"]

                if propagate && meta["status"]&.upcase == "FAILURE"
                  raise backend.send(:exception_to_ruby, result)
                end

                result
              end
            end
          end

          if deadline && Time.now > deadline
            raise ResultTimeoutError.new(@group_id, timeout)
          end

          sleep(interval)
        end
      end

      # Save this group result to the backend.
      def save
        backend.save_group(@group_id, to_h) if @group_id
      end

      # Restore a group result from the backend.
      #
      # @param group_id [String] the group ID
      # @param app [Application] the application
      # @return [GroupResult, nil]
      def self.restore(group_id, app: nil)
        app ||= Rhubarb.app
        meta = app.backend.restore_group(group_id)
        return nil unless meta

        results = meta["result"].map do |task_id|
          AsyncResult.new(task_id, app: app)
        end

        new(group_id, results, app: app)
      end

      # Convert to hash representation.
      #
      # @return [Hash]
      def to_h
        {
          "id" => @group_id,
          "result" => @results.map(&:task_id)
        }
      end

      def to_s
        "#<Rhubarb::Result::GroupResult id=#{@group_id} size=#{size}>"
      end

      alias inspect to_s
    end
  end
end
