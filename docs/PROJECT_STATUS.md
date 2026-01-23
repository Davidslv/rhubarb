# Rhubarb Project Status

**Last Updated:** January 2026
**Repository:** https://github.com/Davidslv/rhubarb

---

## Project Overview

Rhubarb is a Ruby port of Python Celery - a distributed task queue. The goal is full feature parity with Celery while being idiomatic Ruby.

---

## Current State: Feature Complete, Pre-Production

### What's Done (Phases 1-8 Complete)

| Phase | Component | Status |
|-------|-----------|--------|
| 1 | Foundation (utils, config, signals) | ✅ Complete |
| 2 | Messaging & Results (AMQP, Redis backend) | ✅ Complete |
| 3 | Worker Foundation (consumer, controller, bootsteps) | ✅ Complete |
| 4 | Concurrency Pools (thread, prefork, solo) | ✅ Complete |
| 5 | Canvas Workflows (signature, chain, group, chord) | ✅ Complete |
| 6 | Beat Scheduler (crontab, interval) | ✅ Complete |
| 7 | Advanced Features (rate limiter, retries, revocation) | ✅ Complete |
| 8 | CLI & Documentation | ✅ Complete |

### Test Coverage

- **919 tests passing**
- **78.61% line coverage**
- Unit tests comprehensive
- Integration tests limited
- No load/stress tests

### Documentation

- README.md - Getting started
- docs/GETTING_STARTED.md - Detailed setup
- docs/CONFIGURATION.md - All config options
- docs/CANVAS.md - Workflow primitives
- docs/BEAT.md - Scheduler usage
- docs/BENCHMARK_REPORT.md - Performance data
- docs/PERFORMANCE_COMPARISON.md - vs Python Celery
- docs/TECHNICAL_DEBT.md - **Known issues and fixes needed**
- docs/runbooks/ - Operational guides

---

## What Needs To Be Done Next

### Priority 1: Critical Fixes (Block Production)

These issues are documented in detail in `docs/TECHNICAL_DEBT.md`:

1. **Chord callbacks never execute** (~2-4 hours)
   - File: `lib/rhubarb/app/trace.rb:258-268`
   - Counter increments but callback never triggers

2. **Marshal deserialization vulnerability** (~4-6 hours)
   - File: `lib/rhubarb/concurrency/prefork.rb:650-675`
   - Replace with JSON/MessagePack for IPC

3. **No task timeout enforcement** (~4-6 hours)
   - File: `lib/rhubarb/concurrency/base.rb:95-115`
   - Tasks can run forever

4. **ThreadPool blocks consumer** (~8 hours)
   - File: `lib/rhubarb/concurrency/thread_pool.rb:34`
   - `:caller_runs` policy causes AMQP timeouts

### Priority 2: High Value Improvements

5. Rate limiting enforcement
6. Task revocation for running tasks
7. Dead letter queue handling
8. Backpressure mechanism

### Priority 3: Performance & Polish

9. Metrics/observability (Prometheus, OpenTelemetry)
10. LimitedSet optimization (currently O(n))
11. Integration test suite
12. Load testing

---

## Key Files to Understand

```
lib/rhubarb/
├── app/
│   ├── base.rb              # Main application, task registry
│   ├── amqp.rb              # RabbitMQ connection, message publishing
│   ├── configuration.rb     # All settings
│   └── trace.rb             # Task execution lifecycle ⚠️ CHORD BUG HERE
├── worker/
│   ├── controller.rb        # Worker orchestration
│   ├── consumer.rb          # AMQP message consumption
│   └── state.rb             # Active/revoked task tracking
├── concurrency/
│   ├── base.rb              # Pool interface ⚠️ NO TIMEOUT HERE
│   ├── thread_pool.rb       # Thread-based execution ⚠️ BACKPRESSURE BUG
│   └── prefork.rb           # Process-based execution ⚠️ MARSHAL VULN
├── canvas/
│   ├── signature.rb         # Task call representation
│   ├── chain.rb             # Sequential execution
│   ├── group.rb             # Parallel execution
│   └── chord.rb             # Group + callback
├── backends/
│   └── redis.rb             # Result storage
└── utils/
    ├── collections.rb       # LRUCache, LimitedSet ⚠️ O(n) PERF
    └── serialization.rb     # JSON/MessagePack
```

---

## Running the Project

```bash
# Install dependencies
bundle install

# Run tests
bundle exec rspec

# Run linting
bundle exec rubocop

# Run benchmarks
bundle exec ruby benchmarks/run_all.rb

# Build gem
gem build rhubarb.gemspec
```

---

## CI Status

All checks passing:
- RSpec: 919 tests, 0 failures
- RuboCop: 95 files, no offenses
- bundler-audit: No vulnerabilities
- gem build: Success

---

## Architecture Quick Reference

```
Producer                          Broker                         Worker
   │                                │                               │
   │  Signature.apply_async()       │                               │
   ├───────────────────────────────►│                               │
   │                                │   Consumer subscribes         │
   │                                │◄──────────────────────────────┤
   │                                │                               │
   │                                │   Deliver message             │
   │                                ├──────────────────────────────►│
   │                                │                               │
   │                                │              Pool.execute()   │
   │                                │                    │          │
   │                                │                    ▼          │
   │                                │              Tracer.trace()   │
   │                                │                    │          │
   │                                │                    ▼          │
   │                                │              Task.run()       │
   │                                │                    │          │
   │                                │                    ▼          │
   │                                │         Backend.store_result()│
   │                                │                               │
   │      AsyncResult.get()         │                               │
   ├────────────────────────────────┼──────────────────────────────►│
   │                                │              (Redis)          │
   │◄───────────────────────────────┼───────────────────────────────┤
   │         Result                 │                               │
```

---

## For AI Agents

When continuing work on this project:

1. **Read `docs/TECHNICAL_DEBT.md` first** - Contains all known issues with exact file locations and fix guidance

2. **Priority order:**
   - P0 issues block production use
   - P1 issues block scaling
   - P2 issues are optimizations

3. **Testing requirements:**
   - Write tests before fixing bugs
   - Run full test suite after changes: `bundle exec rspec`
   - Run linting: `bundle exec rubocop`

4. **Key patterns used:**
   - Bootsteps for worker lifecycle
   - Connection pooling for AMQP/Redis
   - Thread-local context for task requests
   - Signals for event emission

5. **Reference implementation:**
   - Python Celery source is the authoritative reference
   - Key files: `celery/app/trace.py`, `celery/worker/consumer.py`

---

## Contact

Repository: https://github.com/Davidslv/rhubarb
