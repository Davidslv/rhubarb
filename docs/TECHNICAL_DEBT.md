# Rhubarb Technical Debt & Known Issues

**Last Updated:** January 2026
**Reviewed By:** Senior Engineer Analysis
**Status:** Pre-production - Requires hardening before production deployment

---

## Overview

This document catalogs known issues, missing features, and performance optimization opportunities in the Rhubarb codebase. Issues are prioritized by severity and include implementation guidance for future contributors.

---

## Critical Issues (P0)

These must be fixed before any production deployment.

### 1. Chord Callbacks Never Execute

**Location:** `lib/rhubarb/app/trace.rb:258-268`

**Problem:** The `handle_chord_part` method increments a counter when chord tasks complete, but never checks if all tasks are done or triggers the callback.

```ruby
def handle_chord_part(request, result)
  return unless request.group_id

  count = @app.backend.incr(request.group_id)
  @logger.debug { "Chord part #{request.task_id} completed (#{count} parts done)" }
  # BUG: Missing callback execution logic
end
```

**Impact:** Any workflow using `chord()` silently fails. The callback is never invoked.

**Fix Required:**
1. Store chord size in backend when chord is created
2. After incrementing, compare count to chord size
3. If count == size, collect all results and execute callback
4. Handle race conditions with atomic compare-and-set

**Estimated Effort:** 2-4 hours

**Reference:** See Celery's `celery/backends/base.py:on_chord_part_return`

---

### 2. Marshal Deserialization Vulnerability in Prefork

**Location:** `lib/rhubarb/concurrency/prefork.rb:650-675`

**Problem:** Worker-to-supervisor IPC uses `Marshal.load` on data from pipes. A compromised worker can execute arbitrary code in the supervisor process.

```ruby
def receive_message(pipe)
  length = pipe.read(4).unpack1("N")
  data = pipe.read(length)
  Marshal.load(data)  # SECURITY: Arbitrary code execution possible
end
```

**Impact:** Remote code execution if any worker process is compromised.

**Fix Required:**
1. Replace Marshal with JSON or MessagePack for IPC
2. Define explicit message schema for TASK, RESULT, ERROR, SHUTDOWN, ACK
3. Validate all fields before processing
4. Consider signed payloads if security is paramount

**Estimated Effort:** 4-6 hours

**Reference:** OWASP Deserialization Cheat Sheet

---

### 3. No Task Timeout Enforcement

**Location:** `lib/rhubarb/concurrency/base.rb:95-115`

**Problem:** `soft_time_limit` and `hard_time_limit` options are stored but never enforced. Tasks can run indefinitely.

```ruby
def execute_task(request, delivery_info)
  # No timeout wrapper!
  task.run(*request.args, **request.kwargs)
end
```

**Impact:** Hung tasks block workers forever, causing worker starvation.

**Fix Required:**
```ruby
def execute_task(request, delivery_info)
  hard_limit = request.hard_time_limit || task.hard_time_limit
  soft_limit = request.soft_time_limit || task.soft_time_limit

  if hard_limit
    Timeout.timeout(hard_limit, HardTimeLimitExceeded) do
      if soft_limit
        begin
          Timeout.timeout(soft_limit, SoftTimeLimitExceeded) do
            task.run(*request.args, **request.kwargs)
          end
        rescue SoftTimeLimitExceeded
          # Allow task to handle soft timeout
          raise
        end
      else
        task.run(*request.args, **request.kwargs)
      end
    end
  else
    task.run(*request.args, **request.kwargs)
  end
end
```

**Note:** Ruby's `Timeout` uses thread interruption which can leave resources in inconsistent state. Consider cooperative timeouts for critical sections.

**Estimated Effort:** 4-6 hours

---

### 4. ThreadPool Blocks Consumer on Backpressure

**Location:** `lib/rhubarb/concurrency/thread_pool.rb:34`

**Problem:** The `:caller_runs` fallback policy executes tasks in the consumer thread when the queue is full.

```ruby
Concurrent::ThreadPoolExecutor.new(
  fallback_policy: :caller_runs  # Blocks AMQP consumer!
)
```

**Impact:**
- AMQP heartbeat timeouts
- Connection drops
- Message redelivery storms
- Cascading failures

**Fix Required:**
1. Change to `:abort` policy
2. Implement capacity checking before accepting messages
3. Use AMQP QoS (prefetch) to limit in-flight messages
4. Signal consumer to pause when pool is full

```ruby
# In thread_pool.rb
def has_capacity?
  @executor.queue_length < @max_queue * 0.8
end

# In consumer.rb
channel.prefetch(@pool.concurrency)  # Limit prefetch to pool size
```

**Estimated Effort:** 8 hours

---

## High Priority Issues (P1)

Should be fixed before scaling beyond development use.

### 5. No Backpressure Mechanism

**Location:** `lib/rhubarb/worker/consumer.rb`

**Problem:** Consumer accepts messages without checking pool capacity.

**Fix Required:**
- Implement prefetch count tied to pool size
- Add dynamic adjustment based on processing latency
- Implement pause/resume on pool saturation

**Estimated Effort:** 8 hours

---

### 6. Task Rate Limiting Not Implemented

**Location:** `lib/rhubarb/task/options.rb` (defined), nowhere (enforced)

**Problem:** The `rate_limit` option (e.g., "100/m") exists but is never enforced.

**Fix Required:**
1. Parse rate limit string in task options
2. Implement token bucket rate limiter per task type
3. Check rate limit before task execution in tracer
4. If rate exceeded, requeue with delay or use dedicated rate-limit queue

**Estimated Effort:** 8 hours

**Reference:** `lib/rhubarb/utils/rate_limiter.rb` already has TokenBucket implementation

---

### 7. Task Revocation Doesn't Interrupt Running Tasks

**Location:** `lib/rhubarb/worker/state.rb`

**Problem:** Revocation only checked before task starts, not during execution.

```ruby
def revoked?(task_id)
  @revoked_set.include?(task_id)  # Only pre-execution check
end
```

**Fix Required:**
1. Implement cooperative cancellation token pattern
2. Pass cancellation token to tasks
3. Provide `task.is_revoked?` method for tasks to check
4. For hard revocation, use `Thread.raise` (with caveats)

**Estimated Effort:** 16 hours

---

### 8. Callback Execution Blocks Consumer Thread

**Location:** `lib/rhubarb/app/trace.rb:226-239`

**Problem:** Callbacks execute synchronously in the task completion path.

```ruby
def execute_callbacks(request, result, callbacks)
  callbacks.each do |callback_data|
    sig = Canvas::Signature.from_h(callback_data)
    sig.apply_async(args: [result])  # Blocks until AMQP publish completes
  end
end
```

**Fix Required:**
- Queue callback execution to thread pool
- Or use async AMQP publish with confirmation

**Estimated Effort:** 4 hours

---

### 9. No Dead Letter Queue Handling

**Location:** `lib/rhubarb/worker/consumer.rb:182`

**Problem:** Failed messages are rejected without DLQ routing.

```ruby
channel.reject(delivery_info.delivery_tag, false)  # No requeue, no DLQ
```

**Fix Required:**
1. Configure DLQ exchange and queue in AMQP setup
2. Add `x-dead-letter-exchange` argument to queues
3. Track failure count in message headers
4. Implement retry-after-delay pattern

**Estimated Effort:** 8 hours

---

## Medium Priority Issues (P2)

Performance and maintainability improvements.

### 10. LimitedSet is O(n) on Every Add

**Location:** `lib/rhubarb/utils/collections.rb`

**Problem:** `purge_oldest` sorts entire set on every add when at capacity.

```ruby
def purge_oldest
  sorted = @data.sort_by { |_, timestamp| timestamp }  # O(n log n)
  to_remove = sorted.first(@data.size - @maxlen)
  to_remove.each { |id, _| @data.delete(id) }
end
```

**Fix Required:**
- Replace with heap-based priority queue, or
- Use ring buffer with fixed slots, or
- Use Redis sorted set for distributed revocation

**Estimated Effort:** 4 hours

---

### 11. Polling-Based Shutdown

**Location:** `lib/rhubarb/worker/controller.rb`

**Problem:** Worker run loop uses `sleep 1` polling.

```ruby
def run
  until should_stop?
    sleep 1  # Wastes CPU, adds latency
  end
end
```

**Fix Required:**
```ruby
def run
  @shutdown_mutex.synchronize do
    @shutdown_cv.wait(@shutdown_mutex) until should_stop?
  end
end

def request_shutdown
  @shutdown_mutex.synchronize do
    @should_stop = true
    @shutdown_cv.signal
  end
end
```

**Estimated Effort:** 2 hours

---

### 12. No Metrics/Observability

**Problem:** No integration with monitoring systems.

**Fix Required:**
1. Add StatsD/Prometheus client
2. Emit metrics for:
   - Task execution time (histogram)
   - Task success/failure counts
   - Queue depth
   - Pool utilization
   - Connection pool stats
3. Add OpenTelemetry tracing
4. Structured logging with correlation IDs

**Estimated Effort:** 16 hours

---

### 13. No Graceful Shutdown for Prefork Workers

**Location:** `lib/rhubarb/concurrency/prefork.rb`

**Problem:** Workers receive SIGTERM immediately, no drain period.

**Fix Required:**
1. Send SIGTERM to workers
2. Wait for in-flight tasks to complete (with timeout)
3. Send SIGKILL if timeout exceeded
4. Properly clean up pipe file descriptors

**Estimated Effort:** 4 hours

---

## Performance Optimization Opportunities

### Quick Wins (< 4 hours each)

1. **Use MessagePack by default**
   - Location: `lib/rhubarb/app/configuration.rb`
   - Change `task_serializer` default from `:json` to `:msgpack`
   - 2-3x faster for typical payloads

2. **Implement proper prefetch tuning**
   - Location: `lib/rhubarb/worker/consumer.rb`
   - Add `channel.prefetch(concurrency * 2)`

3. **Result compression**
   - Location: `lib/rhubarb/backends/redis.rb`
   - Gzip results > 1KB before storing

4. **Lazy signature deserialization**
   - Location: `lib/rhubarb/app/trace.rb`
   - Don't deserialize callbacks until execution time

### Medium Effort (8-16 hours each)

5. **Batch result storage**
   - Collect results for 10ms windows
   - Pipeline to Redis in batch

6. **Redis pipelining for chords**
   ```ruby
   redis.pipelined do
     redis.incr(chord_key)
     redis.expire(chord_key, ttl)
   end
   ```

7. **Connection multiplexing**
   - Single AMQP connection with multiple channels
   - Reduces TCP overhead

### Major Effort (40+ hours)

8. **Ractor support for CPU-bound tasks**
   - Ruby 3.0+ true parallelism
   - Requires careful data isolation

9. **Worker process affinity**
   - Pin prefork workers to CPU cores
   - Reduce context switching

---

## Code Quality Issues

### Thread Safety Concerns

1. **ThreadLocal stack context leaks**
   - Location: `lib/rhubarb/task/base.rb:358-368`
   - Push/pop not exception-safe in all paths

2. **Request context not cleaned on exception**
   - Location: `lib/rhubarb/concurrency/base.rb:132`
   - `ensure` block should always pop context

### Error Handling Gaps

1. **Silent failures in message parsing**
   - Location: `lib/rhubarb/worker/consumer.rb:178-182`
   - Exceptions caught and rejected without logging

2. **Connection pool exhaustion not handled**
   - Location: `lib/rhubarb/app/amqp.rb`
   - No backoff or circuit breaker

### Missing Validation

1. **No message schema validation**
   - Incoming AMQP messages not validated
   - Could cause cryptic errors downstream

2. **Task existence not validated early**
   - Location: `lib/rhubarb/canvas/signature.rb:68`
   - Raises late in execution path

---

## Testing Gaps

### Missing Integration Tests

1. **Chord end-to-end flow**
   - Create chord → Execute all tasks → Verify callback executes

2. **Worker failure recovery**
   - Kill worker mid-task → Verify message redelivery

3. **Connection failure handling**
   - Disconnect broker → Verify reconnection

4. **Backpressure behavior**
   - Flood with messages → Verify no consumer blocking

### Missing Load Tests

1. **High throughput sustained**
   - 10K tasks/sec for 1 hour

2. **Memory leak detection**
   - Long-running worker memory profiling

3. **Connection pool under contention**
   - Many concurrent publishers

---

## File Reference

| Issue | Primary File(s) |
|-------|-----------------|
| Chord callbacks | `lib/rhubarb/app/trace.rb`, `lib/rhubarb/canvas/chord.rb` |
| Marshal vulnerability | `lib/rhubarb/concurrency/prefork.rb` |
| Task timeouts | `lib/rhubarb/concurrency/base.rb` |
| ThreadPool backpressure | `lib/rhubarb/concurrency/thread_pool.rb` |
| Rate limiting | `lib/rhubarb/task/options.rb`, `lib/rhubarb/app/trace.rb` |
| Revocation | `lib/rhubarb/worker/state.rb`, `lib/rhubarb/worker/revocation.rb` |
| LimitedSet | `lib/rhubarb/utils/collections.rb` |
| Consumer | `lib/rhubarb/worker/consumer.rb` |
| Result backend | `lib/rhubarb/backends/redis.rb` |

---

## Contributing

When addressing these issues:

1. Write tests first (TDD)
2. Update this document when issues are resolved
3. Add integration tests for critical paths
4. Run load tests for performance changes
5. Update CHANGELOG.md

---

## Version History

| Date | Changes |
|------|---------|
| January 2026 | Initial technical debt documentation |
