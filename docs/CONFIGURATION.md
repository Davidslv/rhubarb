# Configuration Guide

This guide covers all configuration options available in Rhubarb.

## Basic Configuration

Configure Rhubarb using the configure block:

```ruby
Rhubarb.configure do |config|
  config.broker_url = 'amqp://localhost:5672'
  config.result_backend = 'redis://localhost:6379/0'
end
```

## Connection Settings

### Broker URL

The broker URL specifies the message queue connection:

```ruby
# RabbitMQ (AMQP)
config.broker_url = 'amqp://user:password@hostname:5672/vhost'

# Default (no auth, default vhost)
config.broker_url = 'amqp://localhost:5672'
```

### Result Backend

The result backend stores task results:

```ruby
# Redis
config.result_backend = 'redis://localhost:6379/0'

# Redis with auth
config.result_backend = 'redis://:password@hostname:6379/0'

# Disable result storage
config.result_backend = nil
```

## Queue Settings

### Default Queue

```ruby
config.task_default_queue = 'celery'
config.task_default_exchange = 'celery'
config.task_default_routing_key = 'celery'
```

### Queue Definitions

```ruby
config.task_queues = {
  'high' => { routing_key: 'high' },
  'low' => { routing_key: 'low' },
  'default' => { routing_key: 'default' }
}
```

## Serialization

### Task Serializer

```ruby
config.task_serializer = :json       # Default
config.task_serializer = :msgpack    # Binary format
```

### Result Serializer

```ruby
config.result_serializer = :json
```

### Accept Content Types

```ruby
config.accept_content = [:json, :msgpack]
```

## Task Execution

### Acknowledgment

```ruby
# Acknowledge after task completion (recommended for reliability)
config.task_acks_late = true

# Acknowledge before execution (default, faster)
config.task_acks_late = false
```

### Time Limits

```ruby
# Hard time limit (SIGKILL)
config.task_time_limit = 300  # 5 minutes

# Soft time limit (raises SoftTimeLimitExceeded)
config.task_soft_time_limit = 240  # 4 minutes
```

### Retry Behavior

```ruby
config.task_reject_on_worker_lost = false
```

## Result Settings

### Expiration

```ruby
# Results expire after 24 hours
config.result_expires = 86400

# Never expire
config.result_expires = nil
```

### Extended Result Meta

```ruby
config.result_extended = true  # Include additional metadata
```

## Worker Settings

### Prefetch Multiplier

Controls how many messages are prefetched per worker:

```ruby
# Prefetch 4 messages per worker
config.worker_prefetch_multiplier = 4

# Disable prefetch (fetch one at a time)
config.worker_prefetch_multiplier = 1
```

### Concurrency

```ruby
config.worker_concurrency = 4  # Number of worker processes/threads
```

## Environment Variables

All settings can be overridden via environment variables:

```bash
RHUBARB_BROKER_URL=amqp://localhost:5672
RHUBARB_RESULT_BACKEND=redis://localhost:6379/0
RHUBARB_TASK_DEFAULT_QUEUE=myqueue
RHUBARB_TASK_SERIALIZER=json
RHUBARB_RESULT_EXPIRES=86400
RHUBARB_WORKER_CONCURRENCY=8
```

## Configuration Files

### YAML Configuration

Create a `config/rhubarb.yml`:

```yaml
broker_url: amqp://localhost:5672
result_backend: redis://localhost:6379/0

task_default_queue: celery
task_serializer: json

worker:
  concurrency: 4
  prefetch_multiplier: 4

beat_schedule:
  cleanup:
    task: maintenance.cleanup
    schedule: crontab(hour=2, minute=0)
```

Load it:

```bash
rhubarb worker -C config/rhubarb.yml
```

### JSON Configuration

```json
{
  "broker_url": "amqp://localhost:5672",
  "result_backend": "redis://localhost:6379/0",
  "task_default_queue": "celery"
}
```

## Per-Task Configuration

Tasks can override global settings:

```ruby
class MyTasks
  include Rhubarb::Task

  task queue: 'high', time_limit: 60 do
    def important_task(data)
      # Runs on 'high' queue with 60s limit
    end
  end

  task acks_late: true, max_retries: 5 do
    def reliable_task(data)
      # Late ack, up to 5 retries
    end
  end
end
```

## Complete Example

```ruby
Rhubarb.configure do |config|
  # Connections
  config.broker_url = ENV['RABBITMQ_URL'] || 'amqp://localhost:5672'
  config.result_backend = ENV['REDIS_URL'] || 'redis://localhost:6379/0'

  # Queues
  config.task_default_queue = 'default'
  config.task_queues = {
    'high' => { routing_key: 'high.#' },
    'low' => { routing_key: 'low.#' },
    'default' => { routing_key: 'default' }
  }

  # Serialization
  config.task_serializer = :json
  config.result_serializer = :json
  config.accept_content = [:json]

  # Execution
  config.task_acks_late = true
  config.task_time_limit = 600
  config.task_soft_time_limit = 540

  # Results
  config.result_expires = 3600  # 1 hour

  # Worker
  config.worker_prefetch_multiplier = 4
end
```
