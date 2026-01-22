# frozen_string_literal: true

require_relative "rhubarb/version"
require_relative "rhubarb/exceptions"

# Utils
require_relative "rhubarb/utils/proxy"
require_relative "rhubarb/utils/threads"
require_relative "rhubarb/utils/collections"
require_relative "rhubarb/utils/serialization"
require_relative "rhubarb/utils/graph"
require_relative "rhubarb/utils/rate_limiter"

# Signals
require_relative "rhubarb/signals/signal"

# App
require_relative "rhubarb/app/defaults"
require_relative "rhubarb/app/configuration"
require_relative "rhubarb/app/registry"
require_relative "rhubarb/app/base"
require_relative "rhubarb/app/amqp"
require_relative "rhubarb/app/trace"

# Backends
require_relative "rhubarb/backends/base"
require_relative "rhubarb/backends/redis"
require_relative "rhubarb/backends/disabled"

# Task
require_relative "rhubarb/task/context"
require_relative "rhubarb/task/options"
require_relative "rhubarb/task/retry"
require_relative "rhubarb/task/base"

# Canvas (workflow primitives)
require_relative "rhubarb/canvas/signature"
require_relative "rhubarb/canvas/chain"
require_relative "rhubarb/canvas/group"
require_relative "rhubarb/canvas/chord"
require_relative "rhubarb/canvas/stamping"

# Result
require_relative "rhubarb/result/async_result"
require_relative "rhubarb/result/eager_result"
require_relative "rhubarb/result/group_result"

# Bootsteps
require_relative "rhubarb/bootsteps/step"
require_relative "rhubarb/bootsteps/blueprint"

# Concurrency
require_relative "rhubarb/concurrency/base"
require_relative "rhubarb/concurrency/solo"
require_relative "rhubarb/concurrency/thread_pool"
require_relative "rhubarb/concurrency/prefork"

# Worker
require_relative "rhubarb/worker/state"
require_relative "rhubarb/worker/request"
require_relative "rhubarb/worker/consumer"
require_relative "rhubarb/worker/revocation"
require_relative "rhubarb/worker/control"
require_relative "rhubarb/worker/controller"

# Schedules
require_relative "rhubarb/schedules/crontab"
require_relative "rhubarb/schedules/interval"

# Beat (periodic task scheduler)
require_relative "rhubarb/beat/schedule_entry"
require_relative "rhubarb/beat/scheduler"
require_relative "rhubarb/beat/service"

# Events
require_relative "rhubarb/events/dispatcher"

module Rhubarb
  class << self
    # Get or set the logger
    # @return [Logger, nil]
    attr_accessor :logger

    # Returns the default application instance
    # @return [Rhubarb::Application]
    def app
      @app ||= Application.new
    end

    # Configure the default application
    # @yield [Configuration] configuration object
    def configure
      yield app.config if block_given?
      app
    end

    # Reset the default application (mainly for testing)
    def reset!
      @app = nil
    end

    # Shortcut to create a group
    # @param tasks [Array<Signature>] list of task signatures
    # @return [Canvas::Group]
    def group(tasks)
      Canvas::Group.new(tasks)
    end

    # Shortcut to create a chord
    # @param header [Canvas::Group, Array<Signature>] group of tasks
    # @param body [Signature] callback task
    # @return [Canvas::Chord]
    def chord(header, body)
      Canvas::Chord.new(header, body)
    end

    # Shortcut to create a chain
    # @param tasks [Array<Signature>] list of task signatures
    # @return [Canvas::Chain]
    def chain(*tasks)
      Canvas::Chain.new(tasks.flatten)
    end

    # Create a worker controller
    # @param options [Hash] worker options
    # @return [Worker::Controller]
    def worker(**options)
      Worker::Controller.new(app, **options)
    end

    # Create a beat service for periodic tasks
    # @param options [Hash] beat options
    # @return [Beat::BeatService]
    def beat(**options)
      Beat::BeatService.new(app: app, **options)
    end

    # Get the control interface for managing workers
    # @return [Worker::Control]
    def control
      Worker::Control.new(app: app)
    end

    # Get the event dispatcher
    # @return [Events::Dispatcher]
    def events
      Events.dispatcher
    end
  end
end
