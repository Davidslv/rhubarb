# Beat Scheduler

The Rhubarb Beat scheduler enables periodic task execution using crontab or interval-based schedules.

## Overview

Beat is a separate process that sends tasks to workers at scheduled intervals. It doesn't execute tasks itself - it only schedules them.

## Starting Beat

```bash
rhubarb beat -A myapp.rb
```

With options:

```bash
rhubarb beat -A myapp.rb \
  --schedule config/schedule.yml \
  -l INFO \
  --pidfile tmp/beat.pid
```

## Configuration

### In Application Code

```ruby
Rhubarb.configure do |config|
  config.beat_schedule = {
    'send-daily-report' => {
      task: 'report_tasks.send_daily',
      schedule: Rhubarb::Schedules::Crontab.new(hour: 8, minute: 0),
      args: ['sales'],
      kwargs: { format: 'pdf' }
    },
    'cleanup-temp-files' => {
      task: 'maintenance_tasks.cleanup',
      schedule: Rhubarb::Schedules::Interval.new(hours: 1),
      kwargs: { older_than: 3600 }
    }
  }
end
```

### Via YAML File

Create `config/schedule.yml`:

```yaml
send-daily-report:
  task: report_tasks.send_daily
  schedule:
    type: crontab
    hour: 8
    minute: 0
  args:
    - sales
  kwargs:
    format: pdf

cleanup-temp-files:
  task: maintenance_tasks.cleanup
  schedule:
    type: interval
    hours: 1
  kwargs:
    older_than: 3600
```

## Schedule Types

### Crontab

Crontab schedules use cron-like syntax:

```ruby
# Every minute
Rhubarb::Schedules::Crontab.new(minute: '*')

# Every hour at minute 0
Rhubarb::Schedules::Crontab.new(minute: 0)

# Every day at midnight
Rhubarb::Schedules::Crontab.new(hour: 0, minute: 0)

# Every Monday at 9:00 AM
Rhubarb::Schedules::Crontab.new(day_of_week: 1, hour: 9, minute: 0)

# First day of every month at 6:00 AM
Rhubarb::Schedules::Crontab.new(day_of_month: 1, hour: 6, minute: 0)

# Every 15 minutes
Rhubarb::Schedules::Crontab.new(minute: '*/15')

# Every weekday (Mon-Fri) at 9:00 AM
Rhubarb::Schedules::Crontab.new(day_of_week: '1-5', hour: 9, minute: 0)
```

### Crontab Parameters

| Parameter | Values | Default |
|-----------|--------|---------|
| `minute` | 0-59, */N, ranges | `*` |
| `hour` | 0-23, */N, ranges | `*` |
| `day_of_week` | 0-6 (0=Sunday), ranges | `*` |
| `day_of_month` | 1-31, */N, ranges | `*` |
| `month_of_year` | 1-12, */N, ranges | `*` |

### Crontab Syntax

```ruby
# Wildcards
minute: '*'        # Every minute

# Specific values
minute: 30         # At minute 30

# Ranges
hour: '9-17'       # 9 AM to 5 PM

# Steps
minute: '*/15'     # Every 15 minutes

# Lists
day_of_week: '1,3,5'  # Mon, Wed, Fri
```

### Interval

Interval schedules run at fixed intervals:

```ruby
# Every 30 seconds
Rhubarb::Schedules::Interval.new(seconds: 30)

# Every 5 minutes
Rhubarb::Schedules::Interval.new(minutes: 5)

# Every 2 hours
Rhubarb::Schedules::Interval.new(hours: 2)

# Every day
Rhubarb::Schedules::Interval.new(days: 1)

# Combined
Rhubarb::Schedules::Interval.new(hours: 1, minutes: 30)
```

## Schedule Entry Options

Each schedule entry can have these options:

```ruby
'my-task' => {
  task: 'module.task_name',    # Required: task to execute
  schedule: schedule_object,    # Required: when to run
  args: [1, 2, 3],             # Positional arguments
  kwargs: { key: 'value' },    # Keyword arguments
  options: {                    # Task options
    queue: 'high',
    expires: 3600
  },
  enabled: true,               # Enable/disable entry
  relative: false              # Use relative scheduling
}
```

## Programmatic Schedule Management

### Adding Entries at Runtime

```ruby
scheduler = Rhubarb.beat.scheduler

scheduler.add('new-task', {
  task: 'tasks.my_task',
  schedule: Rhubarb::Schedules::Interval.new(minutes: 10),
  args: ['arg1']
})
```

### Removing Entries

```ruby
scheduler.remove('task-name')
```

### Listing Entries

```ruby
scheduler.entries.each do |name, entry|
  puts "#{name}: #{entry.schedule}"
end
```

## State Persistence

Beat can persist schedule state to avoid re-running tasks after restart:

```bash
rhubarb beat -A myapp.rb -s /var/lib/rhubarb/beat-schedule.json
```

The state file tracks:
- Last run time for each entry
- Total run count
- Next scheduled run

## Running Beat with Workers

### Separate Processes (Recommended)

```bash
# Terminal 1: Worker
rhubarb worker -A myapp.rb

# Terminal 2: Beat
rhubarb beat -A myapp.rb
```

### Process Manager (Production)

Using systemd:

```ini
# /etc/systemd/system/rhubarb-beat.service
[Unit]
Description=Rhubarb Beat Scheduler
After=network.target

[Service]
Type=simple
User=app
WorkingDirectory=/app
ExecStart=/usr/local/bin/rhubarb beat -A myapp.rb
Restart=always

[Install]
WantedBy=multi-user.target
```

## Best Practices

1. **Run only one Beat instance**: Multiple beats will duplicate task scheduling
2. **Use persistence**: Enable state file to avoid task duplication on restart
3. **Monitor Beat**: Watch for missed schedules or errors
4. **Keep schedules simple**: Complex schedules are harder to debug
5. **Test schedules locally**: Verify timing before deployment
6. **Use appropriate intervals**: Don't schedule too frequently

## Troubleshooting

### Tasks Not Running

1. Check Beat is running: `ps aux | grep beat`
2. Verify schedule configuration
3. Check worker is consuming from the correct queue
4. Review Beat logs for errors

### Duplicate Tasks

1. Ensure only one Beat process is running
2. Enable state persistence
3. Check for overlapping schedules

### Missed Schedules

1. Verify system time is correct
2. Check Beat wasn't stopped during scheduled time
3. Review max_interval setting
