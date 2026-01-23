# Rhubarb

**A Ruby port of Python Celery for distributed task processing.**

> **Educational Project Notice**: This project was created as an educational exercise to understand distributed task queue systems by porting Python Celery to Ruby. It demonstrates TDD practices, Ruby idioms, and distributed systems concepts. While functional, it is not intended for production use without thorough testing and review.

## Table of Contents

- [Features](#features)
- [Installation](#installation)
- [Quick Start](#quick-start)
- [Configuration](#configuration)
- [Defining Tasks](#defining-tasks)
- [Calling Tasks](#calling-tasks)
- [Canvas Workflows](#canvas-workflows)
- [Beat Scheduler](#beat-scheduler)
- [CLI Commands](#cli-commands)
- [Architecture](#architecture)
- [Testing](#testing)
- [Contributing](#contributing)
- [License](#license)

## Features

- **Task Queue**: Asynchronous task execution with RabbitMQ/AMQP
- **Result Backend**: Store and retrieve task results via Redis
- **Concurrency Pools**: Prefork (processes), Threads, or Solo execution
- **Canvas Workflows**: Chain, Group, and Chord task compositions
- **Beat Scheduler**: Periodic task scheduling with crontab support
- **Rate Limiting**: Token bucket algorithm for task throttling
- **Task Retries**: Exponential backoff with configurable retry policies
- **Remote Control**: Inspect and control workers at runtime
- **Events**: Real-time task and worker event dispatching

## Installation

Add to your Gemfile:

```ruby
gem 'rhubarb'
```

Then run:

```bash
bundle install
```

Or install directly:

```bash
gem install rhubarb
```

## Quick Start

### 1. Define Tasks

Create a file `tasks.rb`:

```ruby
require 'rhubarb'

# Configure broker and backend
Rhubarb.configure do |config|
  config.broker_url = 'amqp://localhost:5672'
  config.result_backend = 'redis://localhost:6379/0'
end

# Define a task class
class MathTasks
  include Rhubarb::Task

  task def add(x, y)
    x + y
  end

  task def multiply(x, y)
    x * y
  end
end
```

### 2. Start a Worker

```bash
rhubarb worker -A tasks.rb -c 4
```

### 3. Call Tasks

```ruby
require_relative 'tasks'

# Async call
result = MathTasks.add.delay(4, 6)
puts result.get  # => 10

# With options
result = MathTasks.add.apply_async(args: [4, 6], countdown: 10)
```

## Configuration

Configure Rhubarb globally or per-application:

```ruby
Rhubarb.configure do |config|
  # Broker settings
  config.broker_url = 'amqp://user:pass@localhost:5672/vhost'

  # Result backend
  config.result_backend = 'redis://localhost:6379/0'

  # Worker settings
  config.task_default_queue = 'celery'
  config.task_default_exchange = 'celery'
  config.task_default_routing_key = 'celery'

  # Serialization
  config.task_serializer = :json
  config.result_serializer = :json
  config.accept_content = [:json, :msgpack]

  # Task execution
  config.task_acks_late = false
  config.task_reject_on_worker_lost = false
  config.task_time_limit = 300
  config.task_soft_time_limit = 240

  # Result settings
  config.result_expires = 86400  # 24 hours
end
```

### Environment Variables

```bash
RHUBARB_BROKER_URL=amqp://localhost:5672
RHUBARB_RESULT_BACKEND=redis://localhost:6379
```

## Defining Tasks

### Basic Tasks

```ruby
class EmailTasks
  include Rhubarb::Task

  task def send_welcome(user_id)
    user = User.find(user_id)
    Mailer.welcome(user).deliver
  end
end
```

### Task Options

```ruby
class ReportTasks
  include Rhubarb::Task

  task bind: true, max_retries: 3, default_retry_delay: 60 do
    def generate_report(report_id)
      # 'request' available when bind: true
      puts "Task ID: #{request.id}"
      Report.generate(report_id)
    end
  end

  # Rate-limited task
  task rate_limit: '10/m' do
    def api_call(endpoint)
      API.get(endpoint)
    end
  end

  # Task with specific queue
  task queue: 'high-priority' do
    def urgent_task(data)
      process(data)
    end
  end
end
```

### Task Retries

```ruby
class ProcessingTasks
  include Rhubarb::Task

  task max_retries: 5 do
    def process_file(path)
      File.read(path)
    rescue Errno::ENOENT => e
      # Retry with exponential backoff
      raise Rhubarb::Retry.new(exc: e, countdown: retry_backoff)
    end
  end

  private

  def retry_backoff
    2 ** request.retries
  end
end
```

## Calling Tasks

### Delay (Simple Async)

```ruby
result = MathTasks.add.delay(2, 3)
```

### Apply Async (With Options)

```ruby
result = MathTasks.add.apply_async(
  args: [2, 3],
  kwargs: {},
  countdown: 10,           # Execute in 10 seconds
  eta: Time.now + 3600,    # Execute at specific time
  expires: 600,            # Expire after 10 minutes
  queue: 'high',           # Send to specific queue
  priority: 0              # Higher priority (0-9)
)
```

### Getting Results

```ruby
result = MathTasks.add.delay(2, 3)

# Wait for result
value = result.get(timeout: 30)

# Check status
result.ready?     # => true/false
result.successful? # => true/false
result.failed?    # => true/false
result.state      # => :pending, :started, :success, :failure

# Get without waiting
result.result  # Returns nil if not ready
```

## Canvas Workflows

### Signatures

```ruby
sig = MathTasks.add.s(2, 3)
sig = Rhubarb::Canvas::Signature.new('math_tasks.add', args: [2, 3])
```

### Chains

Execute tasks sequentially, passing results:

```ruby
chain = MathTasks.add.s(2, 2) | MathTasks.multiply.s(10)
result = chain.apply_async
result.get  # => 40  (2+2=4, 4*10=40)
```

### Groups

Execute tasks in parallel:

```ruby
group = Rhubarb.group([
  MathTasks.add.s(1, 2),
  MathTasks.add.s(3, 4),
  MathTasks.add.s(5, 6)
])
result = group.apply_async
result.get  # => [3, 7, 11]
```

### Chords

Group + callback when all complete:

```ruby
chord = Rhubarb.chord(
  [
    MathTasks.add.s(1, 2),
    MathTasks.add.s(3, 4),
    MathTasks.add.s(5, 6)
  ],
  SumTasks.sum.s
)
result = chord.apply_async
result.get  # => 21  (sum of [3, 7, 11])
```

## Beat Scheduler

### Configuration

```ruby
Rhubarb.configure do |config|
  config.beat_schedule = {
    'daily-report' => {
      task: 'report_tasks.generate_daily',
      schedule: Rhubarb::Schedules::Crontab.new(hour: 8, minute: 0),
      args: ['sales']
    },
    'every-30-seconds' => {
      task: 'health_tasks.check',
      schedule: Rhubarb::Schedules::Interval.new(seconds: 30)
    }
  }
end
```

### Crontab Schedules

```ruby
# Every day at midnight
Rhubarb::Schedules::Crontab.new(hour: 0, minute: 0)

# Every Monday at 9am
Rhubarb::Schedules::Crontab.new(day_of_week: 1, hour: 9, minute: 0)

# First of every month
Rhubarb::Schedules::Crontab.new(day_of_month: 1, hour: 0, minute: 0)

# Every 15 minutes
Rhubarb::Schedules::Crontab.new(minute: '*/15')
```

### Interval Schedules

```ruby
Rhubarb::Schedules::Interval.new(seconds: 30)
Rhubarb::Schedules::Interval.new(minutes: 5)
Rhubarb::Schedules::Interval.new(hours: 1)
Rhubarb::Schedules::Interval.new(days: 1)
```

### Running Beat

```bash
rhubarb beat -A tasks.rb
```

## CLI Commands

### Worker

```bash
# Start with 4 processes
rhubarb worker -A app.rb -c 4

# Use thread pool
rhubarb worker -A app.rb -P threads -c 10

# Consume from specific queues
rhubarb worker -A app.rb -Q high,low,default

# With autoscaling
rhubarb worker -A app.rb --autoscale=10,3
```

### Beat

```bash
rhubarb beat -A app.rb
rhubarb beat -A app.rb -s schedule.yml
```

### Call

```bash
rhubarb call math_tasks.add --args='[1, 2]'
rhubarb call report_tasks.generate --kwargs='{"type": "daily"}'
rhubarb call tasks.process --countdown=60
rhubarb call tasks.run -w  # Wait for result
```

### Inspect

```bash
rhubarb inspect active      # Show running tasks
rhubarb inspect reserved    # Show prefetched tasks
rhubarb inspect scheduled   # Show ETA tasks
rhubarb inspect revoked     # Show revoked task IDs
rhubarb inspect registered  # Show registered tasks
rhubarb inspect stats       # Show statistics
rhubarb inspect ping        # Ping workers
```

### Control

```bash
rhubarb control shutdown           # Shutdown workers
rhubarb control pool_grow 2        # Add 2 workers
rhubarb control pool_shrink 1      # Remove 1 worker
rhubarb control revoke <task-id>   # Revoke task
rhubarb control revoke <task-id> --terminate  # Kill running task
```

### Other

```bash
rhubarb status    # Cluster overview
rhubarb version   # Show version
rhubarb console   # Interactive shell
```

## Architecture

### Component Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                         Rhubarb                                  │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│   ┌─────────┐     ┌─────────┐     ┌─────────────────────────┐   │
│   │  Tasks  │────▶│  AMQP   │────▶│        Worker           │   │
│   │         │     │ Broker  │     │  ┌─────────────────┐    │   │
│   └─────────┘     │(RabbitMQ│     │  │ Concurrency Pool│    │   │
│                   └─────────┘     │  │ (Prefork/Thread)│    │   │
│                        │          │  └─────────────────┘    │   │
│                        │          │           │              │   │
│   ┌─────────┐          │          │           ▼              │   │
│   │  Beat   │──────────┘          │  ┌─────────────────┐    │   │
│   │Scheduler│                     │  │   Task Trace    │    │   │
│   └─────────┘                     │  └─────────────────┘    │   │
│                                   └───────────┬─────────────┘   │
│                                               │                  │
│   ┌─────────────────────────────────────────────────────────┐   │
│   │                     Result Backend                       │   │
│   │                        (Redis)                           │   │
│   └─────────────────────────────────────────────────────────┘   │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

### Key Components

- **Application**: Central registry for tasks and configuration
- **Task**: Mixin providing `task` DSL for defining async tasks
- **Canvas**: Workflow primitives (Signature, Chain, Group, Chord)
- **Worker**: Consumes messages and executes tasks
- **Consumer**: AMQP message consumer with prefetch
- **Concurrency Pool**: Process or thread pool for task execution
- **Backend**: Result storage (Redis)
- **Beat**: Periodic task scheduler
- **Events**: Task lifecycle event dispatcher

## Testing

Run the test suite:

```bash
bundle exec rspec
```

Run specific tests:

```bash
bundle exec rspec spec/unit/
bundle exec rspec spec/integration/
```

With coverage:

```bash
COVERAGE=true bundle exec rspec
```

## Requirements

- Ruby 3.0+
- RabbitMQ (for AMQP broker)
- Redis (for result backend)

### Dependencies

- `bunny` - AMQP client
- `redis` - Redis client
- `connection_pool` - Connection pooling
- `concurrent-ruby` - Thread utilities
- `thor` - CLI framework
- `oj` - Fast JSON (optional)
- `msgpack` - MessagePack serialization (optional)

## Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/my-feature`)
3. Write tests for your changes
4. Implement your changes
5. Run the test suite (`bundle exec rspec`)
6. Commit your changes (`git commit -am 'Add my feature'`)
7. Push to the branch (`git push origin feature/my-feature`)
8. Create a Pull Request

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Acknowledgments

- [Celery](https://github.com/celery/celery) - The original Python distributed task queue
- This project is an educational port to learn distributed systems concepts
