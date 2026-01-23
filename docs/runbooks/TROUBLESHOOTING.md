# Troubleshooting Guide

Common issues and solutions for Rhubarb.

## Connection Issues

### Cannot Connect to RabbitMQ

**Symptoms**:
- Worker fails to start
- "Connection refused" errors
- "Authentication failed" errors

**Solutions**:

1. **Verify RabbitMQ is running**:
   ```bash
   sudo systemctl status rabbitmq-server
   # or
   rabbitmqctl status
   ```

2. **Check connection URL**:
   ```ruby
   # Correct format
   amqp://user:password@hostname:5672/vhost

   # Default (no auth)
   amqp://localhost:5672
   ```

3. **Test connection manually**:
   ```ruby
   require 'bunny'
   conn = Bunny.new('amqp://localhost:5672')
   conn.start
   puts "Connected!"
   conn.close
   ```

4. **Check RabbitMQ logs**:
   ```bash
   tail -f /var/log/rabbitmq/rabbit@hostname.log
   ```

### Cannot Connect to Redis

**Symptoms**:
- Results not being stored
- "Connection refused" to Redis
- Timeouts when getting results

**Solutions**:

1. **Verify Redis is running**:
   ```bash
   redis-cli ping
   # Should return: PONG
   ```

2. **Check connection URL**:
   ```ruby
   # With password
   redis://:password@hostname:6379/0

   # Without password
   redis://localhost:6379/0
   ```

3. **Test connection manually**:
   ```ruby
   require 'redis'
   redis = Redis.new(url: 'redis://localhost:6379/0')
   redis.ping
   # => "PONG"
   ```

## Task Issues

### Tasks Not Being Received

**Symptoms**:
- Tasks sent but workers don't process them
- Queue has messages but workers idle

**Diagnosis**:

1. **Check worker queues**:
   ```bash
   # Worker must be consuming from the task's queue
   rhubarb inspect active
   ```

2. **Check queue in RabbitMQ**:
   ```bash
   rabbitmqctl list_queues name messages
   ```

3. **Verify task routing**:
   ```ruby
   # Task's queue must match worker's queues
   task queue: 'high' do
     def my_task
       # ...
     end
   end
   ```

**Solutions**:

- Start worker with correct queue:
  ```bash
  rhubarb worker -A myapp.rb -Q high,default
  ```

### Tasks Failing Silently

**Symptoms**:
- Task sent, but no result or error
- `result.get` times out

**Diagnosis**:

1. **Check task is registered**:
   ```bash
   rhubarb inspect registered
   ```

2. **Check for exceptions** in worker logs:
   ```bash
   rhubarb worker -A myapp.rb -l DEBUG
   ```

3. **Verify result backend** is configured:
   ```ruby
   config.result_backend = 'redis://localhost:6379/0'
   ```

### Task Retries Exhausted

**Symptoms**:
- Task keeps failing
- "Max retries exceeded" error

**Solutions**:

1. **Check underlying error**:
   ```ruby
   result = MyTask.delay(arg)
   begin
     result.get
   rescue => e
     puts e.message
     puts e.cause  # Original exception
   end
   ```

2. **Increase retry limit** if appropriate:
   ```ruby
   task max_retries: 10, default_retry_delay: 60 do
     def my_task
       # ...
     end
   end
   ```

3. **Add error handling** in task:
   ```ruby
   task def my_task
     # work
   rescue RecoverableError => e
     raise Rhubarb::Retry.new(exc: e)
   rescue FatalError => e
     # Log and don't retry
     logger.error("Fatal error: #{e}")
     nil
   end
   ```

## Performance Issues

### High Memory Usage

**Symptoms**:
- Worker processes consuming excessive memory
- OOM kills

**Solutions**:

1. **Limit tasks per worker child**:
   ```bash
   rhubarb worker -A myapp.rb --max-tasks-per-child=100
   ```

2. **Reduce prefetch**:
   ```bash
   rhubarb worker -A myapp.rb --prefetch-multiplier=1
   ```

3. **Use threads instead of processes** for I/O-bound tasks:
   ```bash
   rhubarb worker -A myapp.rb -P threads
   ```

### Slow Task Execution

**Symptoms**:
- Tasks take longer than expected
- Queue backing up

**Diagnosis**:

1. **Check task runtime**:
   ```bash
   rhubarb inspect stats
   ```

2. **Profile task code**

**Solutions**:

1. **Increase concurrency**:
   ```bash
   rhubarb worker -A myapp.rb -c 16
   ```

2. **Use autoscaling**:
   ```bash
   rhubarb worker -A myapp.rb --autoscale=20,4
   ```

3. **Split into multiple queues** with dedicated workers

### Queue Backlog Growing

**Symptoms**:
- More tasks coming in than being processed
- Queue depth increasing

**Solutions**:

1. **Add more workers**:
   ```bash
   rhubarb control pool_grow 4
   ```

2. **Start additional worker processes**

3. **Optimize slow tasks**

4. **Implement rate limiting** on task producers

## Beat Scheduler Issues

### Scheduled Tasks Not Running

**Symptoms**:
- Beat is running but tasks not scheduled

**Diagnosis**:

1. **Check Beat logs**:
   ```bash
   rhubarb beat -A myapp.rb -l DEBUG
   ```

2. **Verify schedule configuration**:
   ```ruby
   puts Rhubarb.app.config.beat_schedule
   ```

**Solutions**:

1. **Ensure Beat is running**:
   ```bash
   ps aux | grep 'rhubarb beat'
   ```

2. **Check only ONE Beat instance** is running

3. **Verify task names** match registered tasks

### Duplicate Scheduled Tasks

**Symptoms**:
- Same scheduled task runs multiple times

**Solutions**:

1. **Ensure only one Beat** process:
   ```bash
   pkill -f 'rhubarb beat'
   rhubarb beat -A myapp.rb
   ```

2. **Enable state persistence**:
   ```bash
   rhubarb beat -A myapp.rb -s /var/lib/rhubarb/schedule.json
   ```

## Result Backend Issues

### Results Not Available

**Symptoms**:
- `result.get` returns nil or times out
- `result.ready?` always false

**Diagnosis**:

1. **Check backend configuration**:
   ```ruby
   puts Rhubarb.app.config.result_backend
   ```

2. **Verify backend connection**:
   ```ruby
   Rhubarb.app.backend.ping
   ```

**Solutions**:

1. **Ensure result_backend** is set
2. **Check Redis/backend is accessible**
3. **Verify task completed** via worker logs

### Results Disappearing

**Symptoms**:
- Results available initially, then gone

**Diagnosis**:

Check result expiration setting:
```ruby
puts Rhubarb.app.config.result_expires
```

**Solutions**:

1. **Increase expiration**:
   ```ruby
   config.result_expires = 86400  # 24 hours
   ```

2. **Disable expiration** for critical results:
   ```ruby
   config.result_expires = nil
   ```

## Debugging Tips

### Enable Debug Logging

```bash
rhubarb worker -A myapp.rb -l DEBUG
```

### Interactive Console

```bash
rhubarb console
```

Then:
```ruby
# Check configuration
Rhubarb.app.config.to_h

# Check registered tasks
Rhubarb.app.tasks.keys

# Send test task
MyTask.delay(arg).get
```

### Test Task Locally

```ruby
# Execute task synchronously (no broker)
MyTask.new.call(arg1, arg2)
```

### Inspect Message Format

```ruby
sig = MyTask.s(arg1, arg2)
puts sig.to_message.inspect
```
