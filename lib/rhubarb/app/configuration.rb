# frozen_string_literal: true

module Rhubarb
  # Configuration management for Rhubarb applications.
  # Provides a dict-like interface with defaults and validation.
  class Configuration
    include Enumerable

    def initialize(defaults: Defaults::DEFAULTS)
      @settings = {}
      @defaults = defaults.dup.freeze
      @mutex = Mutex.new
      @changes_callbacks = []
    end

    # Get a configuration value.
    #
    # @param key [Symbol, String] the configuration key
    # @return [Object] the value
    def [](key)
      key = normalize_key(key)
      @mutex.synchronize do
        @settings.key?(key) ? @settings[key] : @defaults[key]
      end
    end

    # Set a configuration value.
    #
    # @param key [Symbol, String] the configuration key
    # @param value [Object] the value
    def []=(key, value)
      key = normalize_key(key)
      @mutex.synchronize do
        old_value = @settings.key?(key) ? @settings[key] : @defaults[key]
        @settings[key] = value
        notify_changes(key, old_value, value) if old_value != value
      end
    end

    # Get a configuration value with a default.
    #
    # @param key [Symbol, String] the configuration key
    # @param default [Object] default value if key is not set
    # @return [Object] the value
    def fetch(key, default = nil)
      key = normalize_key(key)
      @mutex.synchronize do
        if @settings.key?(key)
          @settings[key]
        elsif @defaults.key?(key)
          @defaults[key]
        elsif block_given?
          yield
        else
          default
        end
      end
    end

    # Check if a key is explicitly set (not from defaults).
    #
    # @param key [Symbol, String] the configuration key
    # @return [Boolean]
    def key?(key)
      key = normalize_key(key)
      @mutex.synchronize { @settings.key?(key) }
    end

    alias has_key? key?

    # Update multiple configuration values at once.
    #
    # @param hash [Hash] key-value pairs to set
    # @return [self]
    def update(hash)
      hash.each { |k, v| self[k] = v }
      self
    end

    alias merge! update

    # Get all configuration as a hash (settings merged with defaults).
    #
    # @return [Hash]
    def to_h
      @mutex.synchronize do
        @defaults.merge(@settings)
      end
    end

    alias to_hash to_h

    # Get only the explicitly set values (not defaults).
    #
    # @return [Hash]
    def settings
      @mutex.synchronize { @settings.dup }
    end

    # Reset all settings to defaults.
    def reset!
      @mutex.synchronize { @settings.clear }
    end

    # Delete a setting (reverts to default).
    #
    # @param key [Symbol, String] the configuration key
    # @return [Object] the deleted value
    def delete(key)
      key = normalize_key(key)
      @mutex.synchronize { @settings.delete(key) }
    end

    # Iterate over all configuration key-value pairs.
    def each(&block)
      to_h.each(&block)
    end

    # Register a callback for configuration changes.
    #
    # @yield [key, old_value, new_value] called when a value changes
    def on_change(&block)
      @mutex.synchronize { @changes_callbacks << block }
    end

    # DSL-style method_missing for getting/setting config values.
    # Allows: config.broker_url = "..." and config.broker_url
    def method_missing(method, *args)
      method_name = method.to_s

      if method_name.end_with?("=")
        key = method_name.chomp("=").to_sym
        self[key] = args.first
      elsif args.empty? && @defaults.key?(method)
        self[method]
      else
        super
      end
    end

    def respond_to_missing?(method, include_private = false)
      method_name = method.to_s
      key = method_name.chomp("=").to_sym
      @defaults.key?(key) || super
    end

    # Load configuration from a Ruby file.
    #
    # @param path [String] path to the configuration file
    # @return [self]
    def load_from_file(path)
      raise ConfigurationError, "Config file not found: #{path}" unless File.exist?(path)

      config_content = File.read(path)
      instance_eval(config_content, path)
      self
    end

    # Load configuration from a hash or object.
    #
    # @param obj [Hash, Object] object to load configuration from
    # @param namespace [String, nil] optional namespace prefix
    # @return [self]
    def load_from_object(obj, namespace: nil)
      case obj
      when Hash
        load_from_hash(obj, namespace: namespace)
      else
        load_from_module(obj, namespace: namespace)
      end
      self
    end

    # Validate the configuration.
    #
    # @raise [ConfigurationError] if configuration is invalid
    # @return [self]
    def validate!
      # Validate broker URL if broker operations will be used
      # This is a soft validation - we don't require broker_url to be set
      # as some operations (like eager task execution) don't need it

      # Validate serializer
      serializer = self[:task_serializer]
      unless [:json, :msgpack, :marshal].include?(serializer.to_sym)
        raise ConfigurationError, "Invalid task_serializer: #{serializer}"
      end

      self
    end

    private

    def normalize_key(key)
      key.to_s.downcase.to_sym
    end

    def notify_changes(key, old_value, new_value)
      @changes_callbacks.each do |callback|
        callback.call(key, old_value, new_value)
      rescue StandardError
        # Ignore callback errors
      end
    end

    def load_from_hash(hash, namespace: nil)
      hash.each do |key, value|
        config_key = namespace ? "#{namespace}_#{key}" : key
        self[config_key] = value
      end
    end

    def load_from_module(obj, namespace: nil)
      # Load from object attributes that match configuration keys
      @defaults.each_key do |key|
        method = namespace ? "#{namespace}_#{key}" : key
        next unless obj.respond_to?(method)

        value = obj.public_send(method)
        self[key] = value unless value.nil?
      end
    end
  end
end
