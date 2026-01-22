# Rhubarb: Porting Python Celery to Ruby

## Overview
Port Python Celery to Ruby with full feature parity, TDD approach, and comprehensive testing (unit, integration, system, end-to-end).

---

## Technology Stack

| Component | Ruby Choice | Rationale |
|-----------|-------------|-----------|
| RabbitMQ client | `bunny` | Most mature Ruby AMQP client |
| Redis client | `redis-rb` | Standard, well-maintained |
| Connection pooling | `connection_pool` | Industry standard |
| JSON | `oj` | Fast JSON parsing |
| Serialization | `msgpack` | Binary format support |
| Concurrency | `concurrent-ruby` | Thread primitives |
| CLI | `thor` | Standard Ruby CLI framework |
| Testing | `rspec` + `simplecov` | TDD with coverage |

---

## Project Structure

```
lib/rhubarb/
├── app/                    # Application core
│   ├── base.rb             # Rhubarb::Application
│   ├── configuration.rb    # Config with namespaces
│   ├── defaults.rb         # Default settings
│   ├── registry.rb         # Task registry
│   ├── amqp.rb             # Messaging layer (Bunny wrapper)
│   └── trace.rb            # Task execution tracing
├── task/                   # Task system
│   ├── base.rb             # Task mixin + DSL
│   ├── context.rb          # Request context
│   └── options.rb          # Task options
├── canvas/                 # Workflow primitives
│   ├── signature.rb        # Signature class
│   ├── chain.rb            # chain()
│   ├── group.rb            # group()
│   ├── chord.rb            # chord()
│   └── stamping.rb         # Header propagation
├── result/                 # Async results
│   ├── async_result.rb     # AsyncResult
│   └── group_result.rb     # GroupResult
├── worker/                 # Worker process
│   ├── controller.rb       # WorkController
│   ├── consumer/           # Message consumption
│   ├── state.rb            # Global state
│   └── request.rb          # Task request
├── concurrency/            # Execution pools
│   ├── base.rb             # Pool interface
│   ├── prefork.rb          # Process.fork pool
│   ├── thread_pool.rb      # Thread pool
│   └── solo.rb             # No pool (debug)
├── backends/               # Result storage
│   ├── base.rb             # Backend interface
│   ├── redis.rb            # Redis backend
│   └── database.rb         # ActiveRecord backend
├── bootsteps/              # Bootstrap system
│   ├── blueprint.rb        # DAG executor
│   └── step.rb             # Step base class
├── beat/                   # Periodic scheduler
│   ├── scheduler.rb        # Base scheduler
│   └── service.rb          # Beat service
├── signals/                # Observer pattern
│   └── signal.rb           # Signal class
├── utils/                  # Utilities
│   ├── proxy.rb            # Lazy proxy
│   ├── threads.rb          # LocalStack
│   └── collections.rb      # LimitedSet, LRUCache
└── bin/                    # CLI commands
    ├── worker.rb           # rhubarb worker
    └── beat.rb             # rhubarb beat
```

---

## Implementation Phases

### Phase 1: Foundation (Core Infrastructure)
**Files to create:**
- `lib/rhubarb.rb` - Main entry point
- `lib/rhubarb/version.rb`
- `lib/rhubarb/exceptions.rb` - All exception classes
- `lib/rhubarb/utils/proxy.rb` - Lazy evaluation proxy
- `lib/rhubarb/utils/threads.rb` - LocalStack, thread utilities
- `lib/rhubarb/utils/collections.rb` - LimitedSet, LRUCache
- `lib/rhubarb/utils/serialization.rb` - JSON/MessagePack encoding
- `lib/rhubarb/signals/signal.rb` - Observer pattern
- `lib/rhubarb/app/defaults.rb` - Configuration defaults
- `lib/rhubarb/app/configuration.rb` - Settings with namespaces
- `lib/rhubarb/app/registry.rb` - Task registry
- `lib/rhubarb/app/base.rb` - Rhubarb::Application
- `lib/rhubarb/task/context.rb` - Request context
- `lib/rhubarb/task/options.rb` - Task options DSL
- `lib/rhubarb/task/base.rb` - Task mixin

**Tests:** Unit tests for all utilities, configuration, task registration

---

### Phase 2: Messaging & Results
**Files to create:**
- `lib/rhubarb/app/amqp.rb` - Bunny wrapper, producer pool, message creation
- `lib/rhubarb/backends/base.rb` - Backend interface
- `lib/rhubarb/backends/redis.rb` - Redis implementation
- `lib/rhubarb/backends/disabled.rb` - No-op backend
- `lib/rhubarb/result/async_result.rb` - AsyncResult with `.get()`, `.ready?`
- `lib/rhubarb/result/group_result.rb` - GroupResult

**Tests:** Integration tests with real RabbitMQ/Redis, protocol v2 compatibility

---

### Phase 3: Worker Foundation
**Files to create:**
- `lib/rhubarb/utils/graph.rb` - DependencyGraph for topsort
- `lib/rhubarb/bootsteps/step.rb` - Step base class
- `lib/rhubarb/bootsteps/blueprint.rb` - Blueprint (DAG executor)
- `lib/rhubarb/worker/state.rb` - Global state (active_requests, etc.)
- `lib/rhubarb/worker/request.rb` - Task request object
- `lib/rhubarb/worker/consumer/connection.rb` - Broker connection
- `lib/rhubarb/worker/consumer/consumer.rb` - Message consumer
- `lib/rhubarb/worker/controller.rb` - WorkController
- `lib/rhubarb/concurrency/base.rb` - Pool interface
- `lib/rhubarb/concurrency/solo.rb` - Direct execution (no pool)
- `lib/rhubarb/app/trace.rb` - Task tracing

**Tests:** Integration test: send task → worker executes → result stored

---

### Phase 4: Concurrency Pools
**Files to create:**
- `lib/rhubarb/concurrency/prefork.rb` - Process.fork pool with IO.pipe IPC
- `lib/rhubarb/concurrency/thread_pool.rb` - Thread pool

**Tests:** Stress tests, graceful shutdown, timeouts, pool restarts

---

### Phase 5: Canvas Workflows
**Files to create:**
- `lib/rhubarb/canvas/signature.rb` - Signature class
- `lib/rhubarb/canvas/chain.rb` - Sequential execution (`|` operator)
- `lib/rhubarb/canvas/group.rb` - Parallel execution
- `lib/rhubarb/canvas/chord.rb` - Group + callback
- `lib/rhubarb/canvas/stamping.rb` - Header propagation

**Tests:** All workflow combinations, error propagation, result collection

---

### Phase 6: Beat Scheduler
**Files to create:**
- `lib/rhubarb/beat/schedule_entry.rb` - ScheduleEntry
- `lib/rhubarb/beat/scheduler.rb` - Base Scheduler
- `lib/rhubarb/beat/service.rb` - Beat service process
- `lib/rhubarb/schedules/crontab.rb` - Crontab schedule
- `lib/rhubarb/schedules/interval.rb` - Interval schedule

**Tests:** Schedule calculations, persistence, beat → worker integration

---

### Phase 7: Advanced Features
**Features:**
- Rate limiting (token bucket)
- Task retries with exponential backoff
- Task revocation (by ID and stamp)
- Remote control commands (inspect, shutdown, pool_grow)
- Event dispatcher
- Autoscaling

**Tests:** Rate limiting under load, retry behavior, revocation

---

### Phase 8: CLI & Ecosystem
**Files to create:**
- `exe/rhubarb` - Main executable
- `lib/rhubarb/bin/worker.rb` - `rhubarb worker -A app -c 4`
- `lib/rhubarb/bin/beat.rb` - `rhubarb beat -A app`
- `lib/rhubarb/bin/call.rb` - `rhubarb call tasks.add --args=[1,2]`
- `lib/rhubarb/bin/inspect.rb` - `rhubarb inspect active`

---

## Testing Strategy

### Unit Tests (RSpec)
- Test each class in isolation
- Mock external dependencies
- Target: 90%+ coverage
- Property-based tests for serialization

### Integration Tests
- Docker Compose for RabbitMQ/Redis
- Real message flow testing
- All backend implementations
- Protocol v2 compatibility with Python Celery

### System Tests
- Full end-to-end with Docker
- Python/Ruby interoperability tests
- Failure scenarios (broker down, worker crash)

### Test Infrastructure
```
spec/
├── unit/           # Isolated unit tests
├── integration/    # Real broker tests
├── system/         # E2E Docker tests
│   └── docker-compose.yml
└── support/
    ├── factories.rb
    └── shared_examples.rb
```

---

## Key Architecture Mappings (Python → Ruby)

| Python | Ruby |
|--------|------|
| `@app.task` decorator | `include Rhubarb::Task; task :method_name` |
| Thread-local state | `Thread.current[:key]` |
| `multiprocessing.Pool` | `Process.fork` + `IO.pipe` |
| `greenlet` | `Fiber` |
| `Signal` (observer) | Custom `Signal` class |
| Lazy loading (`PromiseProxy`) | `Proxy` with `method_missing` |
| Context managers | `begin/ensure` or block pattern |

---

## Target API

```ruby
# Configuration
Rhubarb.configure do |config|
  config.broker_url = 'amqp://localhost'
  config.result_backend = 'redis://localhost'
end

# Task definition
class MathTasks
  include Rhubarb::Task

  task def add(x, y)
    x + y
  end
end

# Calling tasks
result = MathTasks.add.delay(4, 6)
result.get  # => 10

# Workflows
chain = MathTasks.add.s(2, 2) | MathTasks.multiply.s(10)
group = Rhubarb.group([MathTasks.add.s(1, 2), MathTasks.add.s(3, 4)])
chord = Rhubarb.chord(group, MathTasks.sum.s)
```

---

## Critical Reference Files (Celery Python)

1. `celery/celery/app/base.py` - Application class, config, task registration
2. `celery/celery/app/task.py` - Task base class, apply_async, retry
3. `celery/celery/bootsteps.py` - Blueprint/Step pattern
4. `celery/celery/backends/base.py` - Backend interface
5. `celery/celery/canvas.py` - Signature, chain, group, chord
6. `celery/celery/worker/worker.py` - WorkController
7. `celery/celery/worker/consumer/consumer.py` - Message consumer
8. `celery/celery/beat.py` - Scheduler

---

## Verification

After each phase:
1. Run `bundle exec rspec` - all tests pass
2. Run `bundle exec rubocop` - no linting errors
3. Integration: Start worker, send task, verify result
4. System: Run `docker-compose up` tests for E2E

Final verification:
- Python Celery sends task → Ruby Rhubarb worker processes
- Ruby Rhubarb sends task → Python Celery worker processes
- All canvas primitives work end-to-end
- Beat schedules and executes periodic tasks
