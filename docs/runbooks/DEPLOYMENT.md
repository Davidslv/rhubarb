# Deployment Guide

This guide covers deploying Rhubarb workers and beat schedulers in production.

## Prerequisites

- Ruby 3.0+ installed
- RabbitMQ cluster available
- Redis instance for result backend
- Application code deployed

## Environment Setup

### Environment Variables

Set these environment variables:

```bash
export RHUBARB_BROKER_URL="amqp://user:pass@rabbitmq.example.com:5672/prod"
export RHUBARB_RESULT_BACKEND="redis://redis.example.com:6379/0"
export RAILS_ENV="production"
export RUBY_YJIT_ENABLE="1"  # Enable YJIT for better performance
```

### Configuration File

Create `/etc/rhubarb/config.yml`:

```yaml
broker_url: <%= ENV['RHUBARB_BROKER_URL'] %>
result_backend: <%= ENV['RHUBARB_RESULT_BACKEND'] %>

task_serializer: json
result_serializer: json
accept_content:
  - json

task_acks_late: true
task_reject_on_worker_lost: true
task_time_limit: 300
task_soft_time_limit: 240

result_expires: 86400

worker_prefetch_multiplier: 4
```

## Systemd Services

### Worker Service

Create `/etc/systemd/system/rhubarb-worker@.service`:

```ini
[Unit]
Description=Rhubarb Worker %i
After=network.target rabbitmq-server.service redis.service
Wants=rabbitmq-server.service redis.service

[Service]
Type=simple
User=app
Group=app
WorkingDirectory=/app/current
EnvironmentFile=/etc/rhubarb/env
ExecStart=/usr/local/bin/bundle exec rhubarb worker \
    -A config/rhubarb.rb \
    -c 4 \
    -P prefork \
    -Q celery \
    -n worker%i@%%h \
    -l INFO \
    --logfile /var/log/rhubarb/worker%i.log \
    --pidfile /var/run/rhubarb/worker%i.pid
ExecStop=/bin/kill -TERM $MAINPID
ExecReload=/bin/kill -HUP $MAINPID

Restart=always
RestartSec=5

# Resource limits
LimitNOFILE=65536
MemoryMax=2G
CPUQuota=200%

# Security
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/var/log/rhubarb /var/run/rhubarb /app/current/tmp

[Install]
WantedBy=multi-user.target
```

### Beat Service

Create `/etc/systemd/system/rhubarb-beat.service`:

```ini
[Unit]
Description=Rhubarb Beat Scheduler
After=network.target rabbitmq-server.service

[Service]
Type=simple
User=app
Group=app
WorkingDirectory=/app/current
EnvironmentFile=/etc/rhubarb/env
ExecStart=/usr/local/bin/bundle exec rhubarb beat \
    -A config/rhubarb.rb \
    -s /var/lib/rhubarb/beat-schedule \
    -l INFO \
    --logfile /var/log/rhubarb/beat.log \
    --pidfile /var/run/rhubarb/beat.pid
ExecStop=/bin/kill -TERM $MAINPID

Restart=always
RestartSec=5

# Security
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=/var/log/rhubarb /var/run/rhubarb /var/lib/rhubarb

[Install]
WantedBy=multi-user.target
```

### Enable Services

```bash
# Create directories
sudo mkdir -p /var/log/rhubarb /var/run/rhubarb /var/lib/rhubarb
sudo chown app:app /var/log/rhubarb /var/run/rhubarb /var/lib/rhubarb

# Reload systemd
sudo systemctl daemon-reload

# Enable services
sudo systemctl enable rhubarb-worker@1
sudo systemctl enable rhubarb-worker@2
sudo systemctl enable rhubarb-beat

# Start services
sudo systemctl start rhubarb-worker@1
sudo systemctl start rhubarb-worker@2
sudo systemctl start rhubarb-beat
```

## Docker Deployment

### Dockerfile

```dockerfile
FROM ruby:3.2-slim

# Install dependencies
RUN apt-get update && apt-get install -y \
    build-essential \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install gems
COPY Gemfile Gemfile.lock ./
RUN bundle install --deployment --without development test

# Copy application
COPY . .

# Default command
CMD ["bundle", "exec", "rhubarb", "worker", "-A", "config/rhubarb.rb"]
```

### Docker Compose

```yaml
version: '3.8'

services:
  rabbitmq:
    image: rabbitmq:3-management
    ports:
      - "5672:5672"
      - "15672:15672"
    environment:
      RABBITMQ_DEFAULT_USER: rhubarb
      RABBITMQ_DEFAULT_PASS: secret
    volumes:
      - rabbitmq_data:/var/lib/rabbitmq

  redis:
    image: redis:7
    ports:
      - "6379:6379"
    volumes:
      - redis_data:/data

  worker:
    build: .
    command: bundle exec rhubarb worker -A config/rhubarb.rb -c 4
    environment:
      RHUBARB_BROKER_URL: amqp://rhubarb:secret@rabbitmq:5672
      RHUBARB_RESULT_BACKEND: redis://redis:6379/0
    depends_on:
      - rabbitmq
      - redis
    deploy:
      replicas: 2

  beat:
    build: .
    command: bundle exec rhubarb beat -A config/rhubarb.rb
    environment:
      RHUBARB_BROKER_URL: amqp://rhubarb:secret@rabbitmq:5672
    depends_on:
      - rabbitmq
    deploy:
      replicas: 1  # Only one beat!

volumes:
  rabbitmq_data:
  redis_data:
```

## Kubernetes Deployment

### Worker Deployment

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: rhubarb-worker
spec:
  replicas: 3
  selector:
    matchLabels:
      app: rhubarb-worker
  template:
    metadata:
      labels:
        app: rhubarb-worker
    spec:
      containers:
      - name: worker
        image: myapp:latest
        command: ["bundle", "exec", "rhubarb", "worker"]
        args: ["-A", "config/rhubarb.rb", "-c", "4"]
        env:
        - name: RHUBARB_BROKER_URL
          valueFrom:
            secretKeyRef:
              name: rhubarb-secrets
              key: broker-url
        - name: RHUBARB_RESULT_BACKEND
          valueFrom:
            secretKeyRef:
              name: rhubarb-secrets
              key: result-backend
        resources:
          requests:
            memory: "512Mi"
            cpu: "500m"
          limits:
            memory: "2Gi"
            cpu: "2000m"
        livenessProbe:
          exec:
            command:
            - bundle
            - exec
            - rhubarb
            - inspect
            - ping
          initialDelaySeconds: 30
          periodSeconds: 60
```

### Beat Deployment

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: rhubarb-beat
spec:
  replicas: 1  # Only one beat instance!
  selector:
    matchLabels:
      app: rhubarb-beat
  template:
    metadata:
      labels:
        app: rhubarb-beat
    spec:
      containers:
      - name: beat
        image: myapp:latest
        command: ["bundle", "exec", "rhubarb", "beat"]
        args: ["-A", "config/rhubarb.rb"]
        env:
        - name: RHUBARB_BROKER_URL
          valueFrom:
            secretKeyRef:
              name: rhubarb-secrets
              key: broker-url
        resources:
          requests:
            memory: "256Mi"
            cpu: "100m"
          limits:
            memory: "512Mi"
            cpu: "500m"
```

## Rolling Deployments

### Graceful Shutdown

Workers handle SIGTERM gracefully:

1. Stop accepting new tasks
2. Finish current tasks (up to timeout)
3. Exit cleanly

### Deployment Steps

1. **Deploy new code** to instances
2. **Restart workers** with rolling strategy:
   ```bash
   # Systemd rolling restart
   for i in 1 2 3 4; do
     sudo systemctl restart rhubarb-worker@$i
     sleep 30  # Wait for health
   done
   ```

3. **Verify health**:
   ```bash
   rhubarb inspect ping
   ```

### Zero-Downtime Checklist

- [ ] Workers configured with `task_acks_late: true`
- [ ] Tasks are idempotent
- [ ] Rolling restart strategy in place
- [ ] Health checks passing before traffic shift
- [ ] Monitoring alerts configured

## Monitoring

### Metrics to Monitor

- Queue depth (messages waiting)
- Worker count (active workers)
- Task throughput (tasks/second)
- Task latency (queue time + execution time)
- Error rate (failed tasks / total)
- Memory usage per worker

### Health Check Endpoint

```ruby
# config/routes.rb
get '/health/workers', to: 'health#workers'

# app/controllers/health_controller.rb
class HealthController < ApplicationController
  def workers
    result = Rhubarb.control.inspect.ping
    if result.any?
      render json: { status: 'ok', workers: result.count }
    else
      render json: { status: 'error', message: 'No workers' }, status: 503
    end
  end
end
```

## Backup and Recovery

### Beat Schedule State

Back up the beat schedule file:

```bash
cp /var/lib/rhubarb/beat-schedule /backup/beat-schedule-$(date +%Y%m%d)
```

### RabbitMQ Messages

For critical message recovery, enable RabbitMQ persistence and configure backups.

### Redis Results

Configure Redis persistence (RDB/AOF) and regular backups.
