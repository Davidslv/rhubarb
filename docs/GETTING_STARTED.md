# Getting Started with Rhubarb

This guide will walk you through setting up Rhubarb for the first time.

## Prerequisites

Before you begin, ensure you have:

- Ruby 3.0 or later
- RabbitMQ server running (for message broker)
- Redis server running (for result backend)

### Installing RabbitMQ

**macOS (Homebrew):**
```bash
brew install rabbitmq
brew services start rabbitmq
```

**Ubuntu/Debian:**
```bash
sudo apt-get install rabbitmq-server
sudo systemctl start rabbitmq-server
```

**Docker:**
```bash
docker run -d --name rabbitmq -p 5672:5672 -p 15672:15672 rabbitmq:management
```

### Installing Redis

**macOS (Homebrew):**
```bash
brew install redis
brew services start redis
```

**Ubuntu/Debian:**
```bash
sudo apt-get install redis-server
sudo systemctl start redis
```

**Docker:**
```bash
docker run -d --name redis -p 6379:6379 redis
```

## Installation

Add Rhubarb to your Gemfile:

```ruby
gem 'rhubarb'
```

Then run:

```bash
bundle install
```

## Your First Task

Create a file called `myapp.rb`:

```ruby
require 'rhubarb'

# Configure Rhubarb
Rhubarb.configure do |config|
  config.broker_url = 'amqp://localhost:5672'
  config.result_backend = 'redis://localhost:6379/0'
end

# Define your tasks
class MyTasks
  include Rhubarb::Task

  task def hello(name)
    puts "Hello, #{name}!"
    "Greeted #{name}"
  end

  task def add(x, y)
    x + y
  end
end
```

## Starting a Worker

Open a terminal and start a worker:

```bash
rhubarb worker -A myapp.rb
```

You should see output like:

```
╔═══════════════════════════════════════════════════════╗
║                    Rhubarb Worker                      ║
╠═══════════════════════════════════════════════════════╣
║  Pool:        prefork                                  ║
║  Concurrency: 4                                        ║
║  Queues:      celery                                   ║
╚═══════════════════════════════════════════════════════╝

[*] Ready. Press Ctrl+C to stop.
```

## Calling Tasks

Open another terminal and create a Ruby script or use IRB:

```ruby
require_relative 'myapp'

# Call task asynchronously
result = MyTasks.hello.delay("World")
puts "Task ID: #{result.id}"
puts "Result: #{result.get}"

# Call with positional arguments
result = MyTasks.add.delay(10, 20)
puts "10 + 20 = #{result.get}"
```

Or use the CLI:

```bash
rhubarb call my_tasks.add --args='[10, 20]' -w
```

## Next Steps

- Read the [Configuration Guide](CONFIGURATION.md) for advanced settings
- Learn about [Canvas Workflows](CANVAS.md) for complex task orchestration
- Set up [Periodic Tasks](BEAT.md) with the Beat scheduler
- Review [Runbooks](runbooks/) for operational guidance
