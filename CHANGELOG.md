# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2024-01-01

### Added

- **Core Infrastructure**
  - Application configuration with namespaces
  - Task registry and registration DSL
  - Signal observer pattern
  - Utility classes (LimitedSet, LRUCache, LocalStack)
  - Serialization support (JSON, MessagePack)

- **Task System**
  - Task mixin with `task` DSL
  - Task options (queue, bind, max_retries, rate_limit)
  - Request context for task execution
  - Signature class for deferred task calls

- **Messaging**
  - AMQP producer with connection pooling (Bunny)
  - Message creation and routing
  - Celery v2 protocol support

- **Result Backend**
  - Redis backend implementation
  - AsyncResult with `.get()`, `.ready?`, `.successful?`
  - GroupResult for parallel task results
  - Result expiration support

- **Worker**
  - WorkController with bootstep-based startup
  - Message consumer with prefetch
  - Request processing and task execution
  - Graceful shutdown handling

- **Concurrency Pools**
  - Prefork pool (process-based)
  - Thread pool
  - Solo pool (direct execution)

- **Canvas Workflows**
  - Signature for task call wrapping
  - Chain for sequential execution
  - Group for parallel execution
  - Chord for group + callback
  - Stamp propagation through workflows

- **Beat Scheduler**
  - Periodic task scheduling
  - Crontab schedules (cron-like syntax)
  - Interval schedules (seconds, minutes, hours, days)
  - Schedule state persistence

- **Advanced Features**
  - Rate limiting (token bucket algorithm)
  - Task retries with exponential backoff
  - Task revocation by ID and stamp
  - Remote control commands (inspect, broadcast)
  - Event dispatcher for task lifecycle

- **CLI**
  - `rhubarb worker` - Start worker processes
  - `rhubarb beat` - Start beat scheduler
  - `rhubarb call` - Send tasks from command line
  - `rhubarb inspect` - Query worker state
  - `rhubarb control` - Send control commands
  - `rhubarb status` - Cluster overview
  - `rhubarb console` - Interactive Ruby shell

- **Documentation**
  - README with usage examples
  - Getting started guide
  - Configuration reference
  - Canvas workflows guide
  - Beat scheduler guide
  - Operational runbooks

### Notes

This is an educational project created to understand distributed task queue systems by porting Python Celery to Ruby. While functional, it is not intended for production use without thorough testing and review.

[unreleased]: https://github.com/Davidslv/rhubarb/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/Davidslv/rhubarb/releases/tag/v0.1.0
