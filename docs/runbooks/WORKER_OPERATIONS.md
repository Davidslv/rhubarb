# Worker Operations Runbook

This runbook covers common operational tasks for Rhubarb workers.

## Starting Workers

### Basic Start

```bash
rhubarb worker -A myapp.rb
```

### Production Start

```bash
rhubarb worker -A myapp.rb \
  -c 8 \
  -P prefork \
  -Q high,default,low \
  -l INFO \
  --logfile /var/log/rhubarb/worker.log \
  --pidfile /var/run/rhubarb/worker.pid
```

### With Autoscaling

```bash
rhubarb worker -A myapp.rb \
  --autoscale=10,3 \
  -Q default
```

## Stopping Workers

### Graceful Shutdown

Send SIGTERM or press Ctrl+C:

```bash
kill -TERM $(cat /var/run/rhubarb/worker.pid)
```

Workers will:
1. Stop accepting new tasks
2. Wait for current tasks to complete
3. Shut down cleanly

### Warm Shutdown

Send SIGINT to stop after current tasks:

```bash
kill -INT $(cat /var/run/rhubarb/worker.pid)
```

### Cold Shutdown (Emergency)

Send SIGQUIT for immediate termination:

```bash
kill -QUIT $(cat /var/run/rhubarb/worker.pid)
```

**Warning**: This may leave tasks in an inconsistent state.

## Remote Control

### Ping Workers

```bash
rhubarb inspect ping
```

### Check Active Tasks

```bash
rhubarb inspect active
```

### Check Reserved (Prefetched) Tasks

```bash
rhubarb inspect reserved
```

### View Statistics

```bash
rhubarb inspect stats
```

### Shutdown All Workers

```bash
rhubarb control shutdown
```

### Shutdown Specific Worker

```bash
rhubarb control shutdown -d worker1@hostname
```

## Pool Management

### Grow Pool

Add 2 worker processes:

```bash
rhubarb control pool_grow 2
```

### Shrink Pool

Remove 1 worker process:

```bash
rhubarb control pool_shrink 1
```

### Restart Pool

```bash
rhubarb control pool_restart
```

## Task Revocation

### Revoke Pending Task

```bash
rhubarb control revoke abc123-task-id
```

### Revoke and Terminate Running Task

```bash
rhubarb control revoke abc123-task-id --terminate
```

### Revoke with Signal

```bash
rhubarb control revoke abc123-task-id --terminate --signal KILL
```

## Monitoring

### Worker Status

```bash
rhubarb status
```

### Registered Tasks

```bash
rhubarb inspect registered
```

### Revoked Tasks

```bash
rhubarb inspect revoked
```

### Worker Configuration

```bash
rhubarb inspect conf
```

## Troubleshooting

### Worker Won't Start

1. **Check dependencies**:
   ```bash
   bundle check
   ```

2. **Verify broker connection**:
   ```bash
   ruby -e "require 'bunny'; Bunny.new.start; puts 'OK'"
   ```

3. **Check application loads**:
   ```bash
   ruby -r ./myapp.rb -e "puts 'OK'"
   ```

### Worker Crashes

1. **Check logs**:
   ```bash
   tail -f /var/log/rhubarb/worker.log
   ```

2. **Increase verbosity**:
   ```bash
   rhubarb worker -A myapp.rb -l DEBUG
   ```

3. **Check memory usage**:
   ```bash
   ps aux | grep rhubarb
   ```

### Tasks Not Processing

1. **Verify worker is consuming correct queues**:
   ```bash
   rhubarb inspect active
   ```

2. **Check queue has messages** (RabbitMQ):
   ```bash
   rabbitmqctl list_queues
   ```

3. **Verify task is registered**:
   ```bash
   rhubarb inspect registered
   ```

### High Memory Usage

1. **Set max tasks per child**:
   ```bash
   rhubarb worker -A myapp.rb --max-tasks-per-child=100
   ```

2. **Reduce prefetch**:
   ```bash
   rhubarb worker -A myapp.rb --prefetch-multiplier=1
   ```

### Task Timeouts

1. **Check soft/hard time limits** in configuration
2. **Monitor task execution time**:
   ```bash
   rhubarb inspect stats
   ```

## Process Management

### Systemd Service

```ini
# /etc/systemd/system/rhubarb-worker.service
[Unit]
Description=Rhubarb Worker
After=network.target rabbitmq-server.service redis.service

[Service]
Type=simple
User=app
Group=app
WorkingDirectory=/app
Environment=RAILS_ENV=production
ExecStart=/usr/local/bin/rhubarb worker -A myapp.rb -c 4
ExecStop=/bin/kill -TERM $MAINPID
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

Manage:

```bash
sudo systemctl start rhubarb-worker
sudo systemctl stop rhubarb-worker
sudo systemctl restart rhubarb-worker
sudo systemctl status rhubarb-worker
```

### Multiple Workers

```ini
# /etc/systemd/system/rhubarb-worker@.service
[Unit]
Description=Rhubarb Worker %i

[Service]
Type=simple
User=app
ExecStart=/usr/local/bin/rhubarb worker -A myapp.rb -n worker%i@%%h
Restart=always

[Install]
WantedBy=multi-user.target
```

Start multiple:

```bash
sudo systemctl start rhubarb-worker@1
sudo systemctl start rhubarb-worker@2
sudo systemctl start rhubarb-worker@3
```

## Health Checks

### Script

```bash
#!/bin/bash
# health_check.sh

if rhubarb inspect ping -t 5 > /dev/null 2>&1; then
  echo "OK"
  exit 0
else
  echo "FAILED"
  exit 1
fi
```

### HTTP Health Endpoint

Implement in your application:

```ruby
# health_controller.rb
class HealthController
  def check
    result = Rhubarb.control.inspect.ping
    if result.any?
      { status: 'healthy', workers: result.keys }
    else
      { status: 'unhealthy', error: 'No workers responding' }
    end
  end
end
```
