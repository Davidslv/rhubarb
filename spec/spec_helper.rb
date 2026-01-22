# frozen_string_literal: true

require "simplecov"
SimpleCov.start do
  add_filter "/spec/"
  add_group "App", "lib/rhubarb/app"
  add_group "Task", "lib/rhubarb/task"
  add_group "Worker", "lib/rhubarb/worker"
  add_group "Canvas", "lib/rhubarb/canvas"
  add_group "Backends", "lib/rhubarb/backends"
  add_group "Utils", "lib/rhubarb/utils"
  minimum_coverage 90
end

require "rhubarb"
require "timecop"

RSpec.configure do |config|
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
  config.filter_run_when_matching :focus
  config.example_status_persistence_file_path = "spec/examples.txt"
  config.disable_monkey_patching!
  config.warnings = true

  config.default_formatter = "doc" if config.files_to_run.one?

  config.order = :random
  Kernel.srand config.seed

  config.before(:each) do
    Rhubarb.reset! if Rhubarb.respond_to?(:reset!)
  end

  config.after(:each) do
    Timecop.return
  end
end
