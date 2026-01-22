# frozen_string_literal: true

require "thor"

module Rhubarb
  module CLI
    # Main CLI entry point for Rhubarb.
    # Provides subcommands for worker, beat, call, and inspect.
    #
    # @example Start a worker
    #   rhubarb worker -A myapp -c 4
    #
    # @example Start beat scheduler
    #   rhubarb beat -A myapp
    #
    # @example Call a task
    #   rhubarb call myapp.add --args='[1, 2]'
    #
    # @example Inspect workers
    #   rhubarb inspect active
    #
    class Main < Thor
      class_option :app, aliases: "-A", type: :string,
                         desc: "Application module to load"
      class_option :config, aliases: "-C", type: :string,
                            desc: "Path to configuration file"
      class_option :broker, aliases: "-b", type: :string,
                            desc: "Broker URL"
      class_option :result_backend, type: :string,
                                    desc: "Result backend URL"
      class_option :verbose, aliases: "-v", type: :boolean, default: false,
                             desc: "Enable verbose output"
      class_option :quiet, aliases: "-q", type: :boolean, default: false,
                           desc: "Suppress output"

      desc "worker", "Start a Rhubarb worker"
      long_desc <<~LONGDESC
        Start a Rhubarb worker that consumes tasks from the message broker.

        Examples:

          $ rhubarb worker -A myapp

          $ rhubarb worker -A myapp -c 4 -Q high,low

          $ rhubarb worker -A myapp --pool prefork -c 8
      LONGDESC
      option :concurrency, aliases: "-c", type: :numeric, default: nil,
                           desc: "Number of worker processes/threads"
      option :pool, aliases: "-P", type: :string, default: "prefork",
                    desc: "Pool type: prefork, threads, solo"
      option :queues, aliases: "-Q", type: :string, default: "celery",
                      desc: "Comma-separated list of queues to consume"
      option :hostname, aliases: "-n", type: :string,
                        desc: "Worker hostname"
      option :loglevel, aliases: "-l", type: :string, default: "INFO",
                        desc: "Log level: DEBUG, INFO, WARNING, ERROR"
      option :logfile, aliases: "-f", type: :string,
                       desc: "Log file path"
      option :pidfile, type: :string,
                       desc: "PID file path"
      option :autoscale, type: :string,
                         desc: "Autoscale workers (max,min)"
      option :max_tasks_per_child, type: :numeric,
                                   desc: "Maximum tasks per worker before restart"
      option :prefetch_multiplier, type: :numeric, default: 4,
                                   desc: "Prefetch multiplier"
      def worker
        require_app
        setup_logging

        say "Starting Rhubarb worker...", :green unless options[:quiet]

        worker_options = build_worker_options
        controller = Rhubarb.worker(**worker_options)

        setup_worker_signals(controller)

        say worker_banner(worker_options), :cyan unless options[:quiet]

        controller.start
      rescue Interrupt
        say "\nWorker shutting down...", :yellow unless options[:quiet]
      rescue StandardError => e
        say "Error: #{e.message}", :red
        say e.backtrace.first(5).join("\n"), :red if options[:verbose]
        exit 1
      end

      desc "beat", "Start the Rhubarb beat scheduler"
      long_desc <<~LONGDESC
        Start the Rhubarb beat scheduler for periodic tasks.

        Examples:

          $ rhubarb beat -A myapp

          $ rhubarb beat -A myapp --schedule config/schedule.yml

          $ rhubarb beat -A myapp -s var/beat-schedule.json
      LONGDESC
      option :schedule, aliases: "-s", type: :string,
                        desc: "Schedule file path"
      option :schedule_filename, aliases: "-S", type: :string,
                                 desc: "State file for schedule persistence"
      option :max_interval, type: :numeric, default: 300,
                            desc: "Maximum interval between scheduler ticks"
      option :loglevel, aliases: "-l", type: :string, default: "INFO",
                        desc: "Log level"
      option :logfile, aliases: "-f", type: :string,
                       desc: "Log file path"
      option :pidfile, type: :string,
                       desc: "PID file path"
      def beat
        require_app
        setup_logging

        say "Starting Rhubarb beat...", :green unless options[:quiet]

        beat_options = build_beat_options
        service = Rhubarb.beat(**beat_options)

        # Load schedule from configuration
        load_beat_schedule(service)

        setup_beat_signals(service)

        say beat_banner(service), :cyan unless options[:quiet]

        service.start
      rescue Interrupt
        say "\nBeat shutting down...", :yellow unless options[:quiet]
      rescue StandardError => e
        say "Error: #{e.message}", :red
        say e.backtrace.first(5).join("\n"), :red if options[:verbose]
        exit 1
      end

      desc "call TASK", "Call a task by name"
      long_desc <<~LONGDESC
        Send a task to the message broker for execution.

        Examples:

          $ rhubarb call myapp.add --args='[1, 2]'

          $ rhubarb call myapp.process --kwargs='{"file": "data.csv"}'

          $ rhubarb call myapp.task --countdown=60

          $ rhubarb call myapp.task --eta='2024-01-15T10:00:00'
      LONGDESC
      option :args, type: :string, default: "[]",
                    desc: "Task positional arguments as JSON array"
      option :kwargs, type: :string, default: "{}",
                      desc: "Task keyword arguments as JSON object"
      option :countdown, type: :numeric,
                         desc: "Seconds to wait before executing"
      option :eta, type: :string,
                   desc: "Absolute time to execute (ISO8601)"
      option :expires, type: :numeric,
                       desc: "Seconds until task expires"
      option :queue, aliases: "-Q", type: :string,
                     desc: "Queue to send task to"
      option :priority, type: :numeric,
                        desc: "Task priority (0-9, lower is higher)"
      option :wait, aliases: "-w", type: :boolean, default: false,
                    desc: "Wait for result"
      option :timeout, type: :numeric, default: 60,
                       desc: "Timeout when waiting for result"
      def call(task_name)
        require_app
        setup_logging

        args = parse_json(options[:args], "args")
        kwargs = parse_json(options[:kwargs], "kwargs")

        task_options = build_call_options

        say "Calling #{task_name}...", :green unless options[:quiet]

        sig = Canvas::Signature.new(task_name, args: args, kwargs: kwargs)
        result = sig.apply_async(**task_options)

        say "Task ID: #{result.id}", :cyan

        if options[:wait]
          say "Waiting for result...", :yellow
          begin
            value = result.get(timeout: options[:timeout])
            say "Result: #{value.inspect}", :green
          rescue TimeoutError
            say "Timeout waiting for result", :red
            exit 1
          rescue StandardError => e
            say "Task failed: #{e.message}", :red
            exit 1
          end
        end
      rescue StandardError => e
        say "Error: #{e.message}", :red
        say e.backtrace.first(5).join("\n"), :red if options[:verbose]
        exit 1
      end

      desc "inspect COMMAND", "Inspect worker state"
      long_desc <<~LONGDESC
        Inspect the state of running workers.

        Commands:

          active      - List currently executing tasks
          reserved    - List prefetched tasks
          scheduled   - List scheduled (ETA) tasks
          revoked     - List revoked task IDs
          registered  - List registered task names
          stats       - Show worker statistics
          ping        - Ping workers
          conf        - Show worker configuration

        Examples:

          $ rhubarb inspect active

          $ rhubarb inspect stats

          $ rhubarb inspect ping
      LONGDESC
      option :destination, aliases: "-d", type: :string,
                           desc: "Comma-separated list of workers"
      option :timeout, aliases: "-t", type: :numeric, default: 1.0,
                       desc: "Response timeout in seconds"
      option :json, type: :boolean, default: false,
                    desc: "Output as JSON"
      def inspect_cmd(command = "active")
        require_app
        setup_logging

        destination = options[:destination]&.split(",")
        timeout = options[:timeout]

        control = Rhubarb.control
        inspector = control.inspect(destination: destination, timeout: timeout)

        result = case command.downcase
                 when "active"
                   inspector.active
                 when "reserved"
                   inspector.reserved
                 when "scheduled"
                   inspector.scheduled
                 when "revoked"
                   inspector.revoked
                 when "registered"
                   inspector.registered
                 when "stats"
                   inspector.stats
                 when "ping"
                   inspector.ping
                 when "conf", "config"
                   inspector.conf
                 else
                   say "Unknown inspect command: #{command}", :red
                   say "Available: active, reserved, scheduled, revoked, registered, stats, ping, conf"
                   exit 1
                 end

        output_result(result, command)
      rescue StandardError => e
        say "Error: #{e.message}", :red
        say e.backtrace.first(5).join("\n"), :red if options[:verbose]
        exit 1
      end

      # Map 'inspect' to 'inspect_cmd' since 'inspect' is a Ruby method
      map "inspect" => :inspect_cmd

      desc "control COMMAND", "Send control commands to workers"
      long_desc <<~LONGDESC
        Send control commands to running workers.

        Commands:

          shutdown        - Gracefully shutdown workers
          pool_grow N     - Grow pool by N workers
          pool_shrink N   - Shrink pool by N workers
          pool_restart    - Restart the pool
          revoke TASK_ID  - Revoke a task by ID
          enable_events   - Enable event sending
          disable_events  - Disable event sending

        Examples:

          $ rhubarb control shutdown

          $ rhubarb control pool_grow 2

          $ rhubarb control revoke abc-123 --terminate
      LONGDESC
      option :destination, aliases: "-d", type: :string,
                           desc: "Comma-separated list of workers"
      option :terminate, type: :boolean, default: false,
                         desc: "Terminate running task (for revoke)"
      option :signal, type: :string, default: "TERM",
                      desc: "Signal to send (for revoke with terminate)"
      def control(command, *args)
        require_app
        setup_logging

        destination = options[:destination]&.split(",")
        control = Rhubarb.control
        broadcast = control.broadcast(destination: destination)

        case command.downcase
        when "shutdown"
          say "Sending shutdown...", :yellow
          broadcast.shutdown
        when "pool_grow"
          n = (args.first || 1).to_i
          say "Growing pool by #{n}...", :green
          broadcast.pool_grow(n: n)
        when "pool_shrink"
          n = (args.first || 1).to_i
          say "Shrinking pool by #{n}...", :yellow
          broadcast.pool_shrink(n: n)
        when "pool_restart"
          say "Restarting pool...", :yellow
          broadcast.pool_restart
        when "revoke"
          task_id = args.first
          unless task_id
            say "Error: task_id required", :red
            exit 1
          end
          say "Revoking #{task_id}...", :yellow
          broadcast.revoke(
            task_id: task_id,
            terminate: options[:terminate],
            signal: options[:signal]
          )
        when "enable_events"
          broadcast.enable_events
          say "Events enabled", :green
        when "disable_events"
          broadcast.disable_events
          say "Events disabled", :yellow
        else
          say "Unknown control command: #{command}", :red
          exit 1
        end

        say "OK", :green
      rescue StandardError => e
        say "Error: #{e.message}", :red
        exit 1
      end

      desc "status", "Show cluster status"
      option :timeout, aliases: "-t", type: :numeric, default: 1.0,
                       desc: "Response timeout"
      def status
        require_app
        setup_logging

        control = Rhubarb.control
        inspector = control.inspect(timeout: options[:timeout])

        say "Rhubarb Cluster Status", :cyan
        say "=" * 40

        ping_result = inspector.ping
        if ping_result.empty?
          say "No workers online", :red
        else
          ping_result.each do |hostname, response|
            status = response["ok"] == "pong" ? "online" : "unknown"
            color = status == "online" ? :green : :yellow
            say "  #{hostname}: #{status}", color
          end
        end

        say ""
        stats = inspector.stats
        stats.each do |hostname, worker_stats|
          say "#{hostname}:", :cyan
          if worker_stats.is_a?(Hash)
            say "  Active: #{worker_stats[:active_count] || 0}"
            say "  Processed: #{worker_stats[:total_count] || 0}"
          end
        end
      rescue StandardError => e
        say "Error: #{e.message}", :red
        exit 1
      end

      desc "version", "Show Rhubarb version"
      def version
        say "Rhubarb #{Rhubarb::VERSION}"
      end

      map ["-v", "--version"] => :version

      desc "console", "Start interactive Rhubarb console"
      def console
        require_app
        setup_logging

        say "Rhubarb #{Rhubarb::VERSION} interactive console", :cyan
        say "Type 'exit' to quit", :yellow
        say ""

        begin
          require "irb"
          IRB.start
        rescue LoadError
          say "IRB not available", :red
          exit 1
        end
      end

      private

      def require_app
        if options[:app]
          app_path = options[:app]

          # Handle various app path formats
          if File.exist?(app_path)
            require File.expand_path(app_path)
          elsif File.exist?("#{app_path}.rb")
            require File.expand_path("#{app_path}.rb")
          else
            # Try as a module path
            require app_path.tr(".", "/")
          end
        end

        # Load config file if specified
        if options[:config]
          load_config(options[:config])
        end

        # Apply CLI options to config
        apply_cli_config
      rescue LoadError => e
        say "Error loading application: #{e.message}", :red
        exit 1
      end

      def setup_logging
        return if options[:quiet]

        require "logger"

        level = case options[:loglevel]&.upcase
                when "DEBUG" then Logger::DEBUG
                when "INFO" then Logger::INFO
                when "WARN", "WARNING" then Logger::WARN
                when "ERROR" then Logger::ERROR
                else Logger::INFO
                end

        if options[:logfile]
          Rhubarb.logger = Logger.new(options[:logfile], level: level)
        elsif options[:verbose]
          Rhubarb.logger = Logger.new($stdout, level: level)
        end
      end

      def load_config(path)
        unless File.exist?(path)
          say "Config file not found: #{path}", :red
          exit 1
        end

        ext = File.extname(path)
        config = case ext
                 when ".yml", ".yaml"
                   require "yaml"
                   YAML.safe_load(File.read(path), symbolize_names: true)
                 when ".json"
                   require "json"
                   JSON.parse(File.read(path), symbolize_names: true)
                 when ".rb"
                   load path
                   nil
                 else
                   say "Unknown config format: #{ext}", :red
                   exit 1
                 end

        apply_hash_config(config) if config
      end

      def apply_hash_config(config)
        Rhubarb.configure do |c|
          c.broker_url = config[:broker_url] if config[:broker_url]
          c.result_backend = config[:result_backend] if config[:result_backend]
        end
      end

      def apply_cli_config
        Rhubarb.configure do |c|
          c.broker_url = options[:broker] if options[:broker]
          c.result_backend = options[:result_backend] if options[:result_backend]
        end
      end

      def build_worker_options
        opts = {}

        if options[:concurrency]
          opts[:concurrency] = options[:concurrency]
        end

        opts[:pool] = case options[:pool]&.downcase
                      when "prefork", "processes" then :prefork
                      when "threads", "thread" then :threads
                      when "solo", "sync" then :solo
                      else :prefork
                      end

        opts[:queues] = options[:queues].split(",").map(&:strip) if options[:queues]
        opts[:hostname] = options[:hostname] if options[:hostname]
        opts[:prefetch_multiplier] = options[:prefetch_multiplier]
        opts[:max_tasks_per_child] = options[:max_tasks_per_child] if options[:max_tasks_per_child]

        if options[:autoscale]
          max, min = options[:autoscale].split(",").map(&:to_i)
          opts[:autoscale] = { max: max, min: min || 1 }
        end

        opts
      end

      def build_beat_options
        opts = {}
        opts[:schedule_file] = options[:schedule_filename] || options[:schedule]
        opts[:max_interval] = options[:max_interval]
        opts
      end

      def build_call_options
        opts = {}
        opts[:countdown] = options[:countdown] if options[:countdown]
        opts[:eta] = Time.parse(options[:eta]) if options[:eta]
        opts[:expires] = options[:expires] if options[:expires]
        opts[:queue] = options[:queue] if options[:queue]
        opts[:priority] = options[:priority] if options[:priority]
        opts
      end

      def load_beat_schedule(service)
        # Try to load schedule from app config
        if Rhubarb.app.config.respond_to?(:beat_schedule) && Rhubarb.app.config.beat_schedule
          service.load_schedule(Rhubarb.app.config.beat_schedule)
        end

        # Load from schedule file if specified
        if options[:schedule] && File.exist?(options[:schedule])
          ext = File.extname(options[:schedule])
          schedule = case ext
                     when ".yml", ".yaml"
                       require "yaml"
                       YAML.safe_load(File.read(options[:schedule]), symbolize_names: true)
                     when ".json"
                       require "json"
                       JSON.parse(File.read(options[:schedule]), symbolize_names: true)
                     end
          service.load_schedule(schedule) if schedule
        end
      end

      def setup_worker_signals(controller)
        %w[INT TERM].each do |signal|
          trap(signal) do
            Thread.new { controller.stop }
          end
        end
      rescue ArgumentError
        # Signal not supported
      end

      def setup_beat_signals(service)
        %w[INT TERM].each do |signal|
          trap(signal) do
            Thread.new { service.stop }
          end
        end
      rescue ArgumentError
        # Signal not supported
      end

      def parse_json(str, name)
        JSON.parse(str, symbolize_names: true)
      rescue JSON::ParserError => e
        say "Invalid JSON for #{name}: #{e.message}", :red
        exit 1
      end

      def output_result(result, command)
        if options[:json]
          require "json"
          say JSON.pretty_generate(result)
        else
          say "#{command.capitalize}:", :cyan
          result.each do |hostname, data|
            say "  #{hostname}:", :green
            format_data(data, "    ")
          end
        end
      end

      def format_data(data, indent = "")
        case data
        when Array
          if data.empty?
            say "#{indent}(empty)"
          else
            data.each_with_index do |item, i|
              say "#{indent}[#{i}]"
              format_data(item, indent + "  ")
            end
          end
        when Hash
          data.each do |key, value|
            if value.is_a?(Hash) || value.is_a?(Array)
              say "#{indent}#{key}:"
              format_data(value, indent + "  ")
            else
              say "#{indent}#{key}: #{value}"
            end
          end
        else
          say "#{indent}#{data}"
        end
      end

      def worker_banner(opts)
        pool_type = opts[:pool] || :prefork
        concurrency = opts[:concurrency] || Etc.nprocessors
        queues = opts[:queues] || ["celery"]

        <<~BANNER

          ╔═══════════════════════════════════════════════════════╗
          ║                    Rhubarb Worker                      ║
          ╠═══════════════════════════════════════════════════════╣
          ║  Pool:        #{pool_type.to_s.ljust(40)}║
          ║  Concurrency: #{concurrency.to_s.ljust(40)}║
          ║  Queues:      #{queues.join(', ').ljust(40)}║
          ╚═══════════════════════════════════════════════════════╝

          [*] Ready. Press Ctrl+C to stop.

        BANNER
      end

      def beat_banner(service)
        entries = service.scheduler.size

        <<~BANNER

          ╔═══════════════════════════════════════════════════════╗
          ║                    Rhubarb Beat                        ║
          ╠═══════════════════════════════════════════════════════╣
          ║  Schedule entries: #{entries.to_s.ljust(35)}║
          ╚═══════════════════════════════════════════════════════╝

          [*] Ready. Press Ctrl+C to stop.

        BANNER
      end
    end
  end
end
