# frozen_string_literal: true

module Rhubarb
  # Base class for all Rhubarb exceptions
  class Error < StandardError; end

  # Raised when a task is not found in the registry
  class TaskNotFoundError < Error
    attr_reader :task_name

    def initialize(task_name)
      @task_name = task_name
      super("Task not found: #{task_name}")
    end
  end

  # Raised when a task has been revoked
  class TaskRevokedError < Error
    attr_reader :task_id, :reason

    def initialize(task_id, reason = nil)
      @task_id = task_id
      @reason = reason
      message = "Task #{task_id} has been revoked"
      message += ": #{reason}" if reason
      super(message)
    end
  end

  # Raised when a task times out
  class TaskTimeoutError < Error
    attr_reader :task_id, :timeout

    def initialize(task_id, timeout)
      @task_id = task_id
      @timeout = timeout
      super("Task #{task_id} timed out after #{timeout} seconds")
    end
  end

  # Raised when a soft time limit is exceeded
  class SoftTimeLimitExceeded < Error
    attr_reader :task_id, :timeout

    def initialize(task_id = nil, timeout = nil)
      @task_id = task_id
      @timeout = timeout
      message = "Soft time limit exceeded"
      message += " for task #{task_id}" if task_id
      message += " (#{timeout}s)" if timeout
      super(message)
    end
  end

  # Raised when a task should be retried
  class Retry < Error
    attr_reader :exc, :when, :countdown, :max_retries

    def initialize(message = nil, exc: nil, countdown: nil, max_retries: nil)
      @exc = exc
      @countdown = countdown
      @max_retries = max_retries
      super(message || "Task will be retried")
    end

    # Alias for compatibility with tracer
    alias original_exception exc
  end

  # Raised to reject a task (will not be retried)
  class Reject < Error
    attr_reader :reason, :requeue

    def initialize(reason: nil, requeue: false)
      @reason = reason
      @requeue = requeue
      super(reason || "Task rejected")
    end
  end

  # Raised to ignore a task result (task completed but no result stored)
  class Ignore < Error
    def initialize(message = "Task result ignored")
      super
    end
  end

  # Raised when a task is unknown/not registered
  class UnknownTaskError < Error
    attr_reader :task_name

    def initialize(task_name)
      @task_name = task_name
      super("Unknown task: #{task_name}")
    end
  end

  # Raised when max retries have been exceeded
  class MaxRetriesExceededError < Error
    attr_reader :task_id, :max_retries, :original_exception

    def initialize(task_id, max_retries, original_exception = nil)
      @task_id = task_id
      @max_retries = max_retries
      @original_exception = original_exception
      message = "Task #{task_id} exceeded max retries (#{max_retries})"
      message += ": #{original_exception.message}" if original_exception
      super(message)
    end
  end

  # Raised when task result is not ready
  class ResultNotReadyError < Error
    attr_reader :task_id

    def initialize(task_id)
      @task_id = task_id
      super("Result for task #{task_id} is not ready")
    end
  end

  # Raised when waiting for a result times out
  class ResultTimeoutError < Error
    attr_reader :task_id, :timeout

    def initialize(task_id, timeout)
      @task_id = task_id
      @timeout = timeout
      super("Timed out waiting for result of task #{task_id} after #{timeout} seconds")
    end
  end

  # Raised when there's a problem with the broker connection
  class BrokerConnectionError < Error
    attr_reader :broker_url

    def initialize(message, broker_url = nil)
      @broker_url = broker_url
      super(message)
    end
  end

  # Raised when there's a problem with the result backend
  class BackendError < Error; end

  # Raised when serialization/deserialization fails
  class SerializationError < Error
    attr_reader :original_exception

    def initialize(message, original_exception = nil)
      @original_exception = original_exception
      super(message)
    end
  end

  # Raised when an invalid configuration is provided
  class ConfigurationError < Error; end

  # Raised when a chord callback fails because of missing dependencies
  class ChordError < Error
    attr_reader :reason

    def initialize(reason = nil)
      @reason = reason
      message = "Chord error"
      message += ": #{reason}" if reason
      super(message)
    end
  end

  # Raised when a task is rejected (e.g., invalid arguments)
  class TaskRejectError < Error
    attr_reader :task_id, :reason

    def initialize(task_id, reason = nil)
      @task_id = task_id
      @reason = reason
      message = "Task #{task_id} was rejected"
      message += ": #{reason}" if reason
      super(message)
    end
  end

  # Raised when worker receives shutdown signal
  class WorkerShutdownError < Error; end

  # Raised when worker pool is full
  class WorkerPoolFullError < Error; end

  # Raised for invalid task states
  class InvalidTaskStateError < Error
    attr_reader :task_id, :state, :expected_state

    def initialize(task_id, state, expected_state = nil)
      @task_id = task_id
      @state = state
      @expected_state = expected_state
      message = "Task #{task_id} is in invalid state: #{state}"
      message += " (expected: #{expected_state})" if expected_state
      super(message)
    end
  end
end
