#!/usr/bin/env python3
"""
Celery Performance Benchmarks
Mirrors Rhubarb benchmarks for fair comparison on same hardware.
"""

import sys
import os
import time
import json
from collections import OrderedDict

# Use installed celery, not local copy
# sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'celery'))

# Results storage
RESULTS = {}

def record(category, name, iterations, elapsed, ops_per_sec=None):
    if category not in RESULTS:
        RESULTS[category] = []
    RESULTS[category].append({
        'name': name,
        'iterations': iterations,
        'time': elapsed,
        'ops_per_sec': ops_per_sec or round(iterations / elapsed, 2)
    })

def separator(title):
    print(f"\n{'=' * 60}")
    print(f"  {title}")
    print('=' * 60)

# ============================================================
# SERIALIZATION BENCHMARKS
# ============================================================
separator("SERIALIZATION BENCHMARKS")

from kombu.serialization import dumps, loads, register
import msgpack

# Test data
small_data = {'id': 1, 'name': 'test', 'value': 42}
medium_data = {
    'id': 'task-12345',
    'task': 'myapp.process',
    'args': list(range(1, 11)),
    'kwargs': {'option1': True, 'option2': 'value', 'option3': [1, 2, 3]},
    'retries': 0,
    'eta': None,
    'expires': None,
}
large_data = {
    'id': 'task-12345',
    'task': 'myapp.process',
    'args': [{'id': i, 'name': f'item_{i}', 'data': 'x' * 100} for i in range(1, 101)],
    'kwargs': {f'key_{i}': f'value_{i}' for i in range(1, 51)},
    'metadata': {'created': str(time.time()), 'version': '1.0'},
}

iterations = 10_000

print("\nJSON Serialization:")
for name, data in [('small', small_data), ('medium', medium_data), ('large', large_data)]:
    start = time.perf_counter()
    for _ in range(iterations):
        content_type, encoding, encoded = dumps(data, serializer='json')
        loads(encoded, content_type, encoding)
    elapsed = time.perf_counter() - start
    ops = round(iterations / elapsed, 2)
    print(f"  {name:<10} {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
    record('serialization', f'json_{name}', iterations, elapsed, ops)

print("\nMessagePack Serialization:")
for name, data in [('small', small_data), ('medium', medium_data), ('large', large_data)]:
    start = time.perf_counter()
    for _ in range(iterations):
        encoded = msgpack.packb(data)
        msgpack.unpackb(encoded)
    elapsed = time.perf_counter() - start
    ops = round(iterations / elapsed, 2)
    print(f"  {name:<10} {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
    record('serialization', f'msgpack_{name}', iterations, elapsed, ops)

# Size comparison
print("\nSerialized Size Comparison:")
for name, data in [('small', small_data), ('medium', medium_data), ('large', large_data)]:
    _, _, json_encoded = dumps(data, serializer='json')
    msgpack_encoded = msgpack.packb(data)
    json_size = len(json_encoded)
    msgpack_size = len(msgpack_encoded)
    ratio = round((msgpack_size / json_size) * 100, 1)
    print(f"  {name:<10} JSON: {json_size} bytes, MsgPack: {msgpack_size} bytes ({ratio}% of JSON)")

# ============================================================
# COLLECTIONS BENCHMARKS
# ============================================================
separator("COLLECTIONS BENCHMARKS")

from celery.utils.collections import LimitedSet
from collections import OrderedDict

# Python OrderedDict-based LRU cache (similar to what Celery uses internally)
class SimpleLRUCache:
    def __init__(self, limit=1000):
        self.limit = limit
        self._data = OrderedDict()

    def __setitem__(self, key, value):
        if key in self._data:
            self._data.move_to_end(key)
        self._data[key] = value
        if len(self._data) > self.limit:
            self._data.popitem(last=False)

    def get(self, key, default=None):
        if key in self._data:
            self._data.move_to_end(key)
            return self._data[key]
        return default

    def clear(self):
        self._data.clear()

print("\nLRUCache Performance (OrderedDict-based):")
cache = SimpleLRUCache(limit=1000)
iterations = 100_000

# Write
start = time.perf_counter()
for i in range(iterations):
    cache[f'key_{i % 1000}'] = i
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  write      {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('collections', 'lru_cache_write', iterations, elapsed, ops)

# Read hit
cache.clear()
for i in range(1000):
    cache[f'key_{i}'] = i
start = time.perf_counter()
for i in range(iterations):
    _ = cache.get(f'key_{i % 1000}')
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  read_hit   {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('collections', 'lru_cache_read_hit', iterations, elapsed, ops)

# Read miss
start = time.perf_counter()
for i in range(iterations):
    _ = cache.get(f'miss_{i}')
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  read_miss  {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('collections', 'lru_cache_read_miss', iterations, elapsed, ops)

print("\nLimitedSet Performance:")
limited_set = LimitedSet(maxlen=1000)
iterations = 100_000

# Add
start = time.perf_counter()
for i in range(iterations):
    limited_set.add(f'item_{i}')
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  add        {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('collections', 'limited_set_add', iterations, elapsed, ops)

# Include check
limited_set.clear()
for i in range(1000):
    limited_set.add(f'item_{i}')
start = time.perf_counter()
for i in range(iterations):
    _ = f'item_{i % 1000}' in limited_set
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  __contains__ {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('collections', 'limited_set_contains', iterations, elapsed, ops)

# ============================================================
# CANVAS BENCHMARKS
# ============================================================
separator("CANVAS BENCHMARKS")

from celery import signature, chain, group, Celery

# Create a minimal app for signatures
app = Celery('benchmark')
app.config_from_object({
    'task_always_eager': True,
    'task_serializer': 'json',
    'result_serializer': 'json',
})

print("\nSignature Creation:")
iterations = 50_000

start = time.perf_counter()
for _ in range(iterations):
    sig = signature('myapp.task', args=(1, 2, 3), kwargs={'option': True})
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  new        {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('canvas', 'signature_new', iterations, elapsed, ops)

print("\nSignature Cloning:")
sig = signature('myapp.task', args=(1, 2, 3))
start = time.perf_counter()
for _ in range(iterations):
    _ = sig.clone()
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  clone      {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('canvas', 'signature_clone', iterations, elapsed, ops)

print("\nChain Creation:")
iterations = 10_000
start = time.perf_counter()
for _ in range(iterations):
    s1 = signature('task1', args=(1,))
    s2 = signature('task2', args=(2,))
    s3 = signature('task3', args=(3,))
    c = chain(s1, s2, s3)
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  new (3 tasks) {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('canvas', 'chain_new', iterations, elapsed, ops)

print("\nGroup Creation:")
iterations = 10_000
start = time.perf_counter()
for _ in range(iterations):
    sigs = [signature(f'task{i}', args=(i,)) for i in range(5)]
    g = group(sigs)
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  new (5 tasks) {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('canvas', 'group_new', iterations, elapsed, ops)

# ============================================================
# WORKER STATE BENCHMARKS
# ============================================================
separator("WORKER STATE BENCHMARKS")

from celery.worker.state import revoked

print("\nRevoked Set Performance:")
# Clear and test
revoked.clear()
iterations = 50_000

# Add
start = time.perf_counter()
for i in range(iterations):
    revoked.add(f'task-{i}')
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  add        {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('worker_state', 'revoked_set_add', iterations, elapsed, ops)

# Include check
revoked.clear()
for i in range(10000):
    revoked.add(f'task-{i}')
start = time.perf_counter()
for i in range(iterations):
    _ = f'task-{i % 10000}' in revoked
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  __contains__ {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('worker_state', 'revoked_set_contains', iterations, elapsed, ops)

# ============================================================
# GRAPH BENCHMARKS
# ============================================================
separator("DEPENDENCY GRAPH BENCHMARKS")

from celery.utils.graph import DependencyGraph

print("\nDependencyGraph (Bootsteps simulation):")
iterations = 1_000

start = time.perf_counter()
for _ in range(iterations):
    graph = DependencyGraph()
    # Add nodes
    for i in range(10):
        graph.add_arc(f'step_{i}')
    # Add dependencies
    graph.add_edge(f'step_1', f'step_0')
    graph.add_edge(f'step_2', f'step_1')
    graph.add_edge(f'step_3', f'step_1')
    graph.add_edge(f'step_4', f'step_2')
    graph.add_edge(f'step_4', f'step_3')
    graph.add_edge(f'step_5', f'step_4')
    graph.add_edge(f'step_6', f'step_0')
    graph.add_edge(f'step_7', f'step_6')
    graph.add_edge(f'step_8', f'step_5')
    graph.add_edge(f'step_8', f'step_7')
    graph.add_edge(f'step_9', f'step_8')
    # Topological sort
    _ = graph.topsort()
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  build+sort {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('graph', 'build_and_sort', iterations, elapsed, ops)

# ============================================================
# SCHEDULE BENCHMARKS
# ============================================================
separator("SCHEDULE BENCHMARKS")

from celery.schedules import crontab, schedule
from datetime import datetime

print("\nCrontab Schedule:")
iterations = 10_000

cron = crontab(minute='*/15', hour='9-17', day_of_week='1-5')
now = datetime.now()

start = time.perf_counter()
for _ in range(iterations):
    _ = cron.is_due(now)
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  is_due     {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('schedules', 'crontab_is_due', iterations, elapsed, ops)

print("\nInterval Schedule:")
interval = schedule(run_every=30)  # 30 seconds

start = time.perf_counter()
for _ in range(iterations):
    _ = interval.is_due(now)
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  is_due     {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('schedules', 'interval_is_due', iterations, elapsed, ops)

# ============================================================
# SIGNAL BENCHMARKS
# ============================================================
separator("SIGNAL BENCHMARKS")

from celery.utils.dispatch import Signal

print("\nSignal Dispatch:")
signal = Signal(name='benchmark_signal')

# Add receivers
def receiver(sender, **kwargs):
    return sender

for _ in range(5):
    signal.connect(receiver)

iterations = 50_000
start = time.perf_counter()
for _ in range(iterations):
    signal.send(sender=None, data='test')
elapsed = time.perf_counter() - start
ops = round(iterations / elapsed, 2)
print(f"  send (5 receivers) {iterations} iterations in {elapsed:.3f}s ({ops} ops/sec)")
record('signals', 'dispatch_5_receivers', iterations, elapsed, ops)

# ============================================================
# SUMMARY
# ============================================================
separator("BENCHMARK SUMMARY")

print("\nResults by Category:\n")
for category, benchmarks in RESULTS.items():
    print(f"{category.upper().replace('_', ' ')}:")
    for b in benchmarks:
        print(f"  {b['name']:<30} {b['ops_per_sec']:>12} ops/sec")
    print()

# Save results
with open('benchmarks/celery_results.json', 'w') as f:
    json.dump(RESULTS, f, indent=2)
print("Results saved to benchmarks/celery_results.json")
