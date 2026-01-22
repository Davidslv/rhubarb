# frozen_string_literal: true

require_relative "rhubarb/version"
require_relative "rhubarb/exceptions"

# Utils
require_relative "rhubarb/utils/proxy"
require_relative "rhubarb/utils/threads"
require_relative "rhubarb/utils/collections"
require_relative "rhubarb/utils/serialization"

# Signals
require_relative "rhubarb/signals/signal"

# App
require_relative "rhubarb/app/defaults"
require_relative "rhubarb/app/configuration"
require_relative "rhubarb/app/registry"
require_relative "rhubarb/app/base"
require_relative "rhubarb/app/amqp"

# Backends
require_relative "rhubarb/backends/base"
require_relative "rhubarb/backends/redis"
require_relative "rhubarb/backends/disabled"

# Task
require_relative "rhubarb/task/context"
require_relative "rhubarb/task/options"
require_relative "rhubarb/task/base"

# Canvas (workflow primitives)
require_relative "rhubarb/canvas/signature"
require_relative "rhubarb/canvas/chain"
require_relative "rhubarb/canvas/group"
require_relative "rhubarb/canvas/chord"

# Result
require_relative "rhubarb/result/async_result"
require_relative "rhubarb/result/eager_result"
require_relative "rhubarb/result/group_result"

module Rhubarb
  class << self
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
  end
end
