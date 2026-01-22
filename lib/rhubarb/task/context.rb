# frozen_string_literal: true

module Rhubarb
  module Task
    # Context object for task execution.
    # Contains information about the current task request.
    # Similar to Python Celery's Context/Request object.
    #
    # @example
    #   class MyTask
    #     include Rhubarb::Task
    #
    #     task def process(data)
    #       puts "Task ID: #{request.id}"
    #       puts "Retries: #{request.retries}"
    #     end
    #   end
    #
    class Context
      attr_accessor :task_id, :task_name, :args, :kwargs, :retries,
                    :eta, :expires, :hostname, :delivery_info,
                    :reply_to, :correlation_id, :root_id, :parent_id,
                    :group, :chord, :chain, :callbacks, :errbacks,
                    :origin, :headers, :properties, :timelimit,
                    :called_directly

      alias id task_id
      alias name task_name

      def initialize(**attrs)
        @task_id = attrs[:task_id]
        @task_name = attrs[:task_name]
        @args = attrs[:args] || []
        @kwargs = attrs[:kwargs] || {}
        @retries = attrs[:retries] || 0
        @eta = attrs[:eta]
        @expires = attrs[:expires]
        @hostname = attrs[:hostname]
        @delivery_info = attrs[:delivery_info] || {}
        @reply_to = attrs[:reply_to]
        @correlation_id = attrs[:correlation_id]
        @root_id = attrs[:root_id] || @task_id
        @parent_id = attrs[:parent_id]
        @group = attrs[:group]
        @chord = attrs[:chord]
        @chain = attrs[:chain]
        @callbacks = attrs[:callbacks] || []
        @errbacks = attrs[:errbacks] || []
        @origin = attrs[:origin]
        @headers = attrs[:headers] || {}
        @properties = attrs[:properties] || {}
        @timelimit = attrs[:timelimit] || [nil, nil]
        @called_directly = attrs.fetch(:called_directly, true)
      end

      # Get the soft time limit.
      #
      # @return [Float, nil]
      def soft_time_limit
        @timelimit[0]
      end

      # Get the hard time limit.
      #
      # @return [Float, nil]
      def time_limit
        @timelimit[1]
      end

      # Check if this is a retry.
      #
      # @return [Boolean]
      def is_retry?
        @retries.positive?
      end

      # Check if this task is part of a chain.
      #
      # @return [Boolean]
      def is_chain?
        !@chain.nil? && !@chain.empty?
      end

      # Check if this task is part of a group.
      #
      # @return [Boolean]
      def is_group?
        !@group.nil?
      end

      # Check if this task is part of a chord.
      #
      # @return [Boolean]
      def is_chord?
        !@chord.nil?
      end

      # Check if this task is the root task (not called from another task).
      #
      # @return [Boolean]
      def is_root?
        @root_id == @task_id
      end

      # Get all context data as a hash.
      #
      # @return [Hash]
      def to_h
        {
          task_id: @task_id,
          task_name: @task_name,
          args: @args,
          kwargs: @kwargs,
          retries: @retries,
          eta: @eta,
          expires: @expires,
          hostname: @hostname,
          delivery_info: @delivery_info,
          reply_to: @reply_to,
          correlation_id: @correlation_id,
          root_id: @root_id,
          parent_id: @parent_id,
          group: @group,
          chord: @chord,
          chain: @chain,
          callbacks: @callbacks,
          errbacks: @errbacks,
          origin: @origin,
          headers: @headers,
          properties: @properties,
          timelimit: @timelimit,
          called_directly: @called_directly
        }
      end

      # Create a new context with updated attributes.
      #
      # @param attrs [Hash] attributes to update
      # @return [Context] new context
      def with(**attrs)
        Context.new(**to_h.merge(attrs))
      end

      # Create a child context (for chained tasks).
      #
      # @param task_id [String] the child task ID
      # @param task_name [String] the child task name
      # @return [Context]
      def child(task_id:, task_name:)
        Context.new(
          task_id: task_id,
          task_name: task_name,
          root_id: @root_id,
          parent_id: @task_id,
          headers: @headers.dup,
          called_directly: false
        )
      end

      def to_s
        "#<Rhubarb::Task::Context id=#{@task_id} name=#{@task_name}>"
      end

      alias inspect to_s
    end
  end
end
