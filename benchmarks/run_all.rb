#!/usr/bin/env ruby
# frozen_string_literal: true

require "bundler/setup"
require "benchmark"
require "json"
require "msgpack"

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "rhubarb"

# Benchmark results storage
RESULTS = {}.freeze

def record(category, name, iterations, time, ops_per_sec = nil)
  RESULTS[category] ||= []
  RESULTS[category] << {
    name: name,
    iterations: iterations,
    time: time,
    ops_per_sec: ops_per_sec || (iterations / time).round(2),
  }
end

def separator(title)
  puts "\n#{"=" * 60}"
  puts "  #{title}"
  puts "=" * 60
end

# ============================================================
# SERIALIZATION BENCHMARKS
# ============================================================
separator("SERIALIZATION BENCHMARKS")

serializer = Rhubarb::Utils::Serialization

# Test data
small_data = { id: 1, name: "test", value: 42 }
medium_data = {
  id: "task-12345",
  task: "myapp.process",
  args: (1..10).to_a,
  kwargs: { option1: true, option2: "value", option3: [1, 2, 3] },
  retries: 0,
  eta: nil,
  expires: nil,
}
large_data = {
  id: "task-12345",
  task: "myapp.process",
  args: (1..100).map { |i| { id: i, name: "item_#{i}", data: "x" * 100 } },
  kwargs: (1..50).to_h { |i| [:"key_#{i}", "value_#{i}"] },
  metadata: { created: Time.now.to_s, version: "1.0" },
}

iterations = 10_000

puts "\nJSON Serialization:"
[:json].each do |format|
  [
    ["small", small_data],
    ["medium", medium_data],
    ["large", large_data],
  ].each do |name, data|
    time = Benchmark.measure do
      iterations.times do
        encoded = serializer.encode(data, serializer: format)
        serializer.decode(encoded, serializer: format)
      end
    end
    ops = (iterations / time.real).round(2)
    puts "  #{name.ljust(10)} #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
    record("serialization", "json_#{name}", iterations, time.real, ops)
  end
end

puts "\nMessagePack Serialization:"
[:msgpack].each do |format|
  [
    ["small", small_data],
    ["medium", medium_data],
    ["large", large_data],
  ].each do |name, data|
    time = Benchmark.measure do
      iterations.times do
        encoded = serializer.encode(data, serializer: format)
        serializer.decode(encoded, serializer: format)
      end
    end
    ops = (iterations / time.real).round(2)
    puts "  #{name.ljust(10)} #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
    record("serialization", "msgpack_#{name}", iterations, time.real, ops)
  end
end

# Size comparison
puts "\nSerialized Size Comparison:"
[
  ["small", small_data],
  ["medium", medium_data],
  ["large", large_data],
].each do |name, data|
  json_size = serializer.encode(data, serializer: :json).bytesize
  msgpack_size = serializer.encode(data, serializer: :msgpack).bytesize
  ratio = ((msgpack_size.to_f / json_size) * 100).round(1)
  puts "  #{name.ljust(10)} JSON: #{json_size} bytes, MsgPack: #{msgpack_size} bytes (#{ratio}% of JSON)"
end

# ============================================================
# COLLECTIONS BENCHMARKS
# ============================================================
separator("COLLECTIONS BENCHMARKS")

puts "\nLRUCache Performance:"
cache = Rhubarb::Utils::LRUCache.new(maxsize: 1000)
iterations = 100_000

# Write performance
time = Benchmark.measure do
  iterations.times { |i| cache["key_#{i % 1000}"] = i }
end
ops = (iterations / time.real).round(2)
puts "  write      #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("collections", "lru_cache_write", iterations, time.real, ops)

# Read performance (hits)
cache.clear
1000.times { |i| cache["key_#{i}"] = i }
time = Benchmark.measure do
  iterations.times { |i| cache["key_#{i % 1000}"] }
end
ops = (iterations / time.real).round(2)
puts "  read_hit   #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("collections", "lru_cache_read_hit", iterations, time.real, ops)

# Read performance (misses)
time = Benchmark.measure do
  iterations.times { |i| cache["miss_#{i}"] }
end
ops = (iterations / time.real).round(2)
puts "  read_miss  #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("collections", "lru_cache_read_miss", iterations, time.real, ops)

puts "\nLimitedSet Performance:"
set = Rhubarb::Utils::LimitedSet.new(maxlen: 1000)
iterations = 100_000

# Add performance
time = Benchmark.measure do
  iterations.times { |i| set.add("item_#{i}") }
end
ops = (iterations / time.real).round(2)
puts "  add        #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("collections", "limited_set_add", iterations, time.real, ops)

# Include check (hits)
set.clear
1000.times { |i| set.add("item_#{i}") }
time = Benchmark.measure do
  iterations.times { |i| set.include?("item_#{i % 1000}") }
end
ops = (iterations / time.real).round(2)
puts "  include?   #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("collections", "limited_set_include", iterations, time.real, ops)

# ============================================================
# RATE LIMITER BENCHMARKS
# ============================================================
separator("RATE LIMITER BENCHMARKS")

puts "\nTokenBucket Rate Limiter:"
iterations = 100_000

# High rate limit (should allow most)
limiter = Rhubarb::Utils::RateLimiter.new(1_000_000) # 1M per second
allowed = 0
time = Benchmark.measure do
  iterations.times { allowed += 1 if limiter.acquire }
end
ops = (iterations / time.real).round(2)
puts "  acquire (high limit) #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec, #{allowed} allowed)"
record("rate_limiter", "token_bucket_high", iterations, time.real, ops)

# Parse rate limit strings (creating new limiters)
puts "\nRate Limit Creation:"
rate_strings = ["100/s", "1000/m", "10000/h", "5/s"]
iterations = 10_000

time = Benchmark.measure do
  iterations.times do
    rate_strings.each do |rate|
      Rhubarb::Utils::RateLimiter.new(rate)
    end
  end
end
ops = (iterations * rate_strings.size / time.real).round(2)
puts "  new        #{iterations * rate_strings.size} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("rate_limiter", "creation", iterations * rate_strings.size, time.real, ops)

# ============================================================
# SIGNATURE/CANVAS BENCHMARKS
# ============================================================
separator("CANVAS BENCHMARKS")

# Mock app for signatures
module MockApp
  MockConfig = Struct.new(:task_default_queue, :task_default_exchange,
                          :task_default_routing_key, :task_serializer, keyword_init: true,)

  def self.tasks
    @tasks ||= {}
  end

  def self.config
    @config ||= MockConfig.new(
      task_default_queue: "celery",
      task_default_exchange: "celery",
      task_default_routing_key: "celery",
      task_serializer: :json,
    )
  end
end

puts "\nSignature Creation:"
iterations = 50_000

time = Benchmark.measure do
  iterations.times do
    Rhubarb::Canvas::Signature.new("myapp.task", args: [1, 2, 3], kwargs: { option: true })
  end
end
ops = (iterations / time.real).round(2)
puts "  new        #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("canvas", "signature_new", iterations, time.real, ops)

puts "\nSignature Cloning:"
sig = Rhubarb::Canvas::Signature.new("myapp.task", args: [1, 2, 3])
time = Benchmark.measure do
  iterations.times { sig.clone }
end
ops = (iterations / time.real).round(2)
puts "  clone      #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("canvas", "signature_clone", iterations, time.real, ops)

puts "\nSignature to_h/from_h:"
sig = Rhubarb::Canvas::Signature.new("myapp.task", args: [1, 2, 3], kwargs: { opt: true })
time = Benchmark.measure do
  iterations.times do
    h = sig.to_h
    Rhubarb::Canvas::Signature.from_h(h)
  end
end
ops = (iterations / time.real).round(2)
puts "  round-trip #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("canvas", "signature_roundtrip", iterations, time.real, ops)

puts "\nChain Creation:"
iterations = 10_000
time = Benchmark.measure do
  iterations.times do
    s1 = Rhubarb::Canvas::Signature.new("task1", args: [1])
    s2 = Rhubarb::Canvas::Signature.new("task2", args: [2])
    s3 = Rhubarb::Canvas::Signature.new("task3", args: [3])
    Rhubarb::Canvas::Chain.new([s1, s2, s3])
  end
end
ops = (iterations / time.real).round(2)
puts "  new (3 tasks) #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("canvas", "chain_new", iterations, time.real, ops)

puts "\nGroup Creation:"
iterations = 10_000
time = Benchmark.measure do
  iterations.times do
    sigs = 5.times.map { |i| Rhubarb::Canvas::Signature.new("task#{i}", args: [i]) }
    Rhubarb::Canvas::Group.new(sigs)
  end
end
ops = (iterations / time.real).round(2)
puts "  new (5 tasks) #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("canvas", "group_new", iterations, time.real, ops)

# ============================================================
# WORKER STATE BENCHMARKS
# ============================================================
separator("WORKER STATE BENCHMARKS")

puts "\nRevokedSet Performance:"
revoked = Rhubarb::Worker::RevokedSet.new(max_size: 10_000)
iterations = 50_000

# Add performance
time = Benchmark.measure do
  iterations.times { |i| revoked.add("task-#{i}") }
end
ops = (iterations / time.real).round(2)
puts "  add        #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("worker_state", "revoked_set_add", iterations, time.real, ops)

# Include check
revoked.clear
10_000.times { |i| revoked.add("task-#{i}") }
time = Benchmark.measure do
  iterations.times { |i| revoked.include?("task-#{i % 10_000}") }
end
ops = (iterations / time.real).round(2)
puts "  include?   #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("worker_state", "revoked_set_include", iterations, time.real, ops)

puts "\nRequestSet Performance:"
request_set = Rhubarb::Worker::RequestSet.new

# Create mock requests
class MockRequest
  attr_reader :task_id

  def initialize(id)
    @task_id = id
  end
end

iterations = 50_000
requests = iterations.times.map { |i| MockRequest.new("task-#{i}") }

# Add performance
time = Benchmark.measure do
  requests.each { |r| request_set.add(r) }
end
ops = (iterations / time.real).round(2)
puts "  add        #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("worker_state", "request_set_add", iterations, time.real, ops)

# Lookup performance
time = Benchmark.measure do
  iterations.times { |i| request_set["task-#{i}"] }
end
ops = (iterations / time.real).round(2)
puts "  lookup     #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("worker_state", "request_set_lookup", iterations, time.real, ops)

# ============================================================
# GRAPH BENCHMARKS
# ============================================================
separator("DEPENDENCY GRAPH BENCHMARKS")

puts "\nDependencyGraph (Bootsteps simulation):"

# Simulate bootstep graph building
iterations = 1_000
time = Benchmark.measure do
  iterations.times do
    graph = Rhubarb::Utils::DependencyGraph.new

    # Add nodes (simulating bootsteps)
    10.times { |i| graph.add_node("step_#{i}") }

    # Add dependencies
    graph.add_edge("step_1", "step_0")
    graph.add_edge("step_2", "step_1")
    graph.add_edge("step_3", "step_1")
    graph.add_edge("step_4", "step_2")
    graph.add_edge("step_4", "step_3")
    graph.add_edge("step_5", "step_4")
    graph.add_edge("step_6", "step_0")
    graph.add_edge("step_7", "step_6")
    graph.add_edge("step_8", "step_5")
    graph.add_edge("step_8", "step_7")
    graph.add_edge("step_9", "step_8")

    # Topological sort
    graph.topsort
  end
end
ops = (iterations / time.real).round(2)
puts "  build+sort #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("graph", "build_and_sort", iterations, time.real, ops)

# ============================================================
# SCHEDULE BENCHMARKS
# ============================================================
separator("SCHEDULE BENCHMARKS")

puts "\nCrontab Schedule:"
iterations = 10_000

# Create various crontab schedules
crontab = Rhubarb::Schedules::Crontab.new(minute: "*/15", hour: "9-17", day_of_week: "1-5")
now = Time.now

time = Benchmark.measure do
  iterations.times { crontab.is_due?(now) }
end
ops = (iterations / time.real).round(2)
puts "  is_due?    #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("schedules", "crontab_is_due", iterations, time.real, ops)

time = Benchmark.measure do
  iterations.times { crontab.remaining_estimate(now) }
end
ops = (iterations / time.real).round(2)
puts "  remaining  #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("schedules", "crontab_remaining", iterations, time.real, ops)

puts "\nInterval Schedule:"
interval = Rhubarb::Schedules::Interval.new(30, :seconds)

time = Benchmark.measure do
  iterations.times { interval.is_due?(now) }
end
ops = (iterations / time.real).round(2)
puts "  is_due?    #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("schedules", "interval_is_due", iterations, time.real, ops)

# ============================================================
# SIGNAL BENCHMARKS
# ============================================================
separator("SIGNAL BENCHMARKS")

puts "\nSignal Dispatch:"
signal = Rhubarb::Signals::Signal.new(:benchmark_signal)

# Add receivers
5.times do
  signal.connect { |sender, **_kwargs| sender }
end

iterations = 50_000
time = Benchmark.measure do
  iterations.times { signal.send(self, data: "test") }
end
ops = (iterations / time.real).round(2)
puts "  send (5 receivers) #{iterations} iterations in #{time.real.round(3)}s (#{ops} ops/sec)"
record("signals", "dispatch_5_receivers", iterations, time.real, ops)

# ============================================================
# SUMMARY REPORT
# ============================================================
separator("BENCHMARK SUMMARY")

puts "\nResults by Category:\n"

RESULTS.each do |category, benchmarks|
  puts "#{category.upcase.tr("_", " ")}:"
  benchmarks.each do |b|
    puts "  #{b[:name].ljust(30)} #{b[:ops_per_sec].to_s.rjust(12)} ops/sec"
  end
  puts
end

# Save results to JSON
File.write("benchmarks/results.json", JSON.pretty_generate(RESULTS))
puts "Results saved to benchmarks/results.json"
