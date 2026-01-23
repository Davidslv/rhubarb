# frozen_string_literal: true

module Rhubarb
  # Default configuration values for Rhubarb.
  # These mirror Python Celery's defaults where applicable.
  module Defaults
    # Broker settings
    BROKER_URL = nil
    BROKER_READ_URL = nil
    BROKER_WRITE_URL = nil
    BROKER_TRANSPORT = nil
    BROKER_TRANSPORT_OPTIONS = {}.freeze
    BROKER_POOL_LIMIT = 10
    BROKER_CONNECTION_TIMEOUT = 4.0
    BROKER_CONNECTION_RETRY = true
    BROKER_CONNECTION_MAX_RETRIES = 100
    BROKER_HEARTBEAT = 120
    BROKER_HEARTBEAT_CHECKRATE = 3.0

    # Result backend settings
    RESULT_BACKEND = nil
    RESULT_BACKEND_TRANSPORT_OPTIONS = {}.freeze
    RESULT_SERIALIZER = :json
    RESULT_EXPIRES = 86_400 # 1 day in seconds
    RESULT_EXTENDED = false
    RESULT_CACHE_MAX = -1 # Unlimited

    # Task settings
    TASK_SERIALIZER = :json
    TASK_COMPRESSION = nil
    TASK_PROTOCOL = 2
    TASK_PUBLISH_RETRY = true
    TASK_PUBLISH_RETRY_POLICY = {
      max_retries: 3,
      interval_start: 0,
      interval_step: 0.2,
      interval_max: 0.2,
    }.freeze
    TASK_DEFAULT_QUEUE = "celery"
    TASK_DEFAULT_EXCHANGE = "celery"
    TASK_DEFAULT_EXCHANGE_TYPE = :direct
    TASK_DEFAULT_ROUTING_KEY = "celery"
    TASK_DEFAULT_DELIVERY_MODE = 2 # Persistent
    TASK_QUEUES = nil
    TASK_ROUTES = nil
    TASK_TIME_LIMIT = nil
    TASK_SOFT_TIME_LIMIT = nil
    TASK_ACKS_LATE = false
    TASK_ACKS_ON_FAILURE_OR_TIMEOUT = true
    TASK_REJECT_ON_WORKER_LOST = false
    TASK_IGNORE_RESULT = false
    TASK_STORE_ERRORS_EVEN_IF_IGNORED = false
    TASK_TRACK_STARTED = false
    TASK_EAGER_PROPAGATES = true
    TASK_ALWAYS_EAGER = false

    # Worker settings
    WORKER_CONCURRENCY = nil # Auto-detect
    WORKER_PREFETCH_MULTIPLIER = 4
    WORKER_LOST_WAIT = 10.0
    WORKER_MAX_TASKS_PER_CHILD = nil
    WORKER_MAX_MEMORY_PER_CHILD = nil
    WORKER_DISABLE_RATE_LIMITS = false
    WORKER_STATE_DB = nil
    WORKER_TIMER_PRECISION = 1.0
    WORKER_ENABLE_REMOTE_CONTROL = true
    WORKER_POOL = :prefork
    WORKER_POOL_RESTARTS = false
    WORKER_CANCEL_LONG_RUNNING_TASKS_ON_CONNECTION_LOSS = false

    # Beat settings
    BEAT_SCHEDULE = {}.freeze
    BEAT_SCHEDULER = "Rhubarb::Beat::PersistentScheduler"
    BEAT_SCHEDULE_FILENAME = "rhubarb-beat-schedule"
    BEAT_SYNC_EVERY = 0
    BEAT_MAX_LOOP_INTERVAL = 300

    # Event settings
    WORKER_SEND_TASK_EVENTS = false
    TASK_SEND_SENT_EVENT = false
    EVENT_QUEUE_TTL = 5.0
    EVENT_QUEUE_EXPIRES = 60.0
    EVENT_QUEUE_PREFIX = "rhubarb-events"
    EVENT_SERIALIZER = :json

    # Accept settings
    ACCEPT_CONTENT = ["json", "msgpack"].freeze

    # Security settings (for signed messages)
    SECURITY_KEY = nil
    SECURITY_CERTIFICATE = nil
    SECURITY_CERT_STORE = nil
    SECURITY_DIGEST = "sha256"

    # Control settings
    CONTROL_QUEUE_TTL = 300.0
    CONTROL_QUEUE_EXPIRES = 10.0

    # Timezone settings
    TIMEZONE = "UTC"
    ENABLE_UTC = true

    # Deprecated settings (kept for compatibility)
    CELERY_ALWAYS_EAGER = nil # Alias for task_always_eager

    # All default values as a frozen hash
    DEFAULTS = {
      # Broker
      broker_url: BROKER_URL,
      broker_read_url: BROKER_READ_URL,
      broker_write_url: BROKER_WRITE_URL,
      broker_transport: BROKER_TRANSPORT,
      broker_transport_options: BROKER_TRANSPORT_OPTIONS,
      broker_pool_limit: BROKER_POOL_LIMIT,
      broker_connection_timeout: BROKER_CONNECTION_TIMEOUT,
      broker_connection_retry: BROKER_CONNECTION_RETRY,
      broker_connection_max_retries: BROKER_CONNECTION_MAX_RETRIES,
      broker_heartbeat: BROKER_HEARTBEAT,
      broker_heartbeat_checkrate: BROKER_HEARTBEAT_CHECKRATE,

      # Result backend
      result_backend: RESULT_BACKEND,
      result_backend_transport_options: RESULT_BACKEND_TRANSPORT_OPTIONS,
      result_serializer: RESULT_SERIALIZER,
      result_expires: RESULT_EXPIRES,
      result_extended: RESULT_EXTENDED,
      result_cache_max: RESULT_CACHE_MAX,

      # Task
      task_serializer: TASK_SERIALIZER,
      task_compression: TASK_COMPRESSION,
      task_protocol: TASK_PROTOCOL,
      task_publish_retry: TASK_PUBLISH_RETRY,
      task_publish_retry_policy: TASK_PUBLISH_RETRY_POLICY,
      task_default_queue: TASK_DEFAULT_QUEUE,
      task_default_exchange: TASK_DEFAULT_EXCHANGE,
      task_default_exchange_type: TASK_DEFAULT_EXCHANGE_TYPE,
      task_default_routing_key: TASK_DEFAULT_ROUTING_KEY,
      task_default_delivery_mode: TASK_DEFAULT_DELIVERY_MODE,
      task_queues: TASK_QUEUES,
      task_routes: TASK_ROUTES,
      task_time_limit: TASK_TIME_LIMIT,
      task_soft_time_limit: TASK_SOFT_TIME_LIMIT,
      task_acks_late: TASK_ACKS_LATE,
      task_acks_on_failure_or_timeout: TASK_ACKS_ON_FAILURE_OR_TIMEOUT,
      task_reject_on_worker_lost: TASK_REJECT_ON_WORKER_LOST,
      task_ignore_result: TASK_IGNORE_RESULT,
      task_store_errors_even_if_ignored: TASK_STORE_ERRORS_EVEN_IF_IGNORED,
      task_track_started: TASK_TRACK_STARTED,
      task_eager_propagates: TASK_EAGER_PROPAGATES,
      task_always_eager: TASK_ALWAYS_EAGER,

      # Worker
      worker_concurrency: WORKER_CONCURRENCY,
      worker_prefetch_multiplier: WORKER_PREFETCH_MULTIPLIER,
      worker_lost_wait: WORKER_LOST_WAIT,
      worker_max_tasks_per_child: WORKER_MAX_TASKS_PER_CHILD,
      worker_max_memory_per_child: WORKER_MAX_MEMORY_PER_CHILD,
      worker_disable_rate_limits: WORKER_DISABLE_RATE_LIMITS,
      worker_state_db: WORKER_STATE_DB,
      worker_timer_precision: WORKER_TIMER_PRECISION,
      worker_enable_remote_control: WORKER_ENABLE_REMOTE_CONTROL,
      worker_pool: WORKER_POOL,
      worker_pool_restarts: WORKER_POOL_RESTARTS,
      worker_cancel_long_running_tasks_on_connection_loss: WORKER_CANCEL_LONG_RUNNING_TASKS_ON_CONNECTION_LOSS,

      # Beat
      beat_schedule: BEAT_SCHEDULE,
      beat_scheduler: BEAT_SCHEDULER,
      beat_schedule_filename: BEAT_SCHEDULE_FILENAME,
      beat_sync_every: BEAT_SYNC_EVERY,
      beat_max_loop_interval: BEAT_MAX_LOOP_INTERVAL,

      # Events
      worker_send_task_events: WORKER_SEND_TASK_EVENTS,
      task_send_sent_event: TASK_SEND_SENT_EVENT,
      event_queue_ttl: EVENT_QUEUE_TTL,
      event_queue_expires: EVENT_QUEUE_EXPIRES,
      event_queue_prefix: EVENT_QUEUE_PREFIX,
      event_serializer: EVENT_SERIALIZER,

      # Accept
      accept_content: ACCEPT_CONTENT,

      # Security
      security_key: SECURITY_KEY,
      security_certificate: SECURITY_CERTIFICATE,
      security_cert_store: SECURITY_CERT_STORE,
      security_digest: SECURITY_DIGEST,

      # Control
      control_queue_ttl: CONTROL_QUEUE_TTL,
      control_queue_expires: CONTROL_QUEUE_EXPIRES,

      # Timezone
      timezone: TIMEZONE,
      enable_utc: ENABLE_UTC,
    }.freeze
  end
end
