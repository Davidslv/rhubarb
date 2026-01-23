# Canvas Workflows

Canvas provides primitives for composing complex workflows from tasks.

## Overview

Canvas workflows allow you to:
- Chain tasks sequentially (output of one is input to next)
- Run tasks in parallel (groups)
- Execute a callback when a group completes (chords)
- Combine primitives for complex orchestrations

## Signatures

A signature wraps a task call with its arguments. Think of it as a "frozen" task invocation that can be executed later.

### Creating Signatures

```ruby
# Using the .s shortcut
sig = MathTasks.add.s(2, 3)

# With keyword arguments
sig = ReportTasks.generate.s(type: 'daily')

# Directly creating a signature
sig = Rhubarb::Canvas::Signature.new('math_tasks.add', args: [2, 3])
```

### Partial Signatures

Partial signatures allow adding arguments later:

```ruby
# Partial signature (no args yet)
partial = MathTasks.add.s

# Add arguments when calling
partial.apply_async(args: [2, 3])
```

### Immutable Signatures

Make signatures immutable to prevent argument modification:

```ruby
sig = MathTasks.add.si(2, 3)  # Immutable
```

## Chains

Chains execute tasks sequentially. Each task's result is passed to the next.

### Basic Chain

```ruby
# Using the pipe operator
chain = MathTasks.add.s(2, 2) | MathTasks.multiply.s(10)
result = chain.apply_async
result.get  # => 40  (2+2=4, 4*10=40)
```

### Multi-Step Chain

```ruby
chain = MathTasks.add.s(1, 1) |
        MathTasks.multiply.s(2) |
        MathTasks.add.s(10)

result = chain.apply_async
result.get  # => 14  (1+1=2, 2*2=4, 4+10=14)
```

### Chain with Different Task Types

```ruby
chain = DataTasks.fetch.s(url) |
        ProcessTasks.parse.s |
        StorageTasks.save.s(bucket: 'processed')
```

## Groups

Groups execute tasks in parallel and collect all results.

### Basic Group

```ruby
group = Rhubarb.group([
  MathTasks.add.s(1, 2),
  MathTasks.add.s(3, 4),
  MathTasks.add.s(5, 6)
])

result = group.apply_async
result.get  # => [3, 7, 11]
```

### Group with Array Shorthand

```ruby
# Process multiple items in parallel
items = [1, 2, 3, 4, 5]
group = Rhubarb.group(items.map { |i| ProcessTasks.process.s(i) })
result = group.apply_async
```

### Checking Group Progress

```ruby
result = group.apply_async

result.ready?      # All tasks complete?
result.successful? # All tasks succeeded?
result.completed_count  # How many finished
result.failed?     # Any failures?
```

## Chords

A chord is a group + callback. The callback executes when all group tasks complete, receiving their results.

### Basic Chord

```ruby
chord = Rhubarb.chord(
  [
    MathTasks.add.s(1, 2),
    MathTasks.add.s(3, 4),
    MathTasks.add.s(5, 6)
  ],
  MathTasks.sum.s
)

result = chord.apply_async
result.get  # => 21  (sum of [3, 7, 11])
```

### Chord with Header and Callback

```ruby
# The callback receives the group results as its first argument
chord = Rhubarb.chord(
  header: [
    FetchTasks.fetch.s(url1),
    FetchTasks.fetch.s(url2),
    FetchTasks.fetch.s(url3)
  ],
  callback: AggregateTasks.combine.s
)
```

## Combining Primitives

### Chain of Groups

```ruby
workflow = Rhubarb.group([
  FetchTasks.fetch.s(url1),
  FetchTasks.fetch.s(url2)
]) | AggregateTask.combine.s
```

### Group of Chains

```ruby
workflow = Rhubarb.group([
  MathTasks.add.s(1, 1) | MathTasks.multiply.s(2),
  MathTasks.add.s(2, 2) | MathTasks.multiply.s(2),
  MathTasks.add.s(3, 3) | MathTasks.multiply.s(2)
])

result = workflow.apply_async
result.get  # => [4, 8, 12]
```

### Complex Workflow

```ruby
# Fan-out, process, fan-in pattern
workflow = FetchTasks.get_urls.s |
           Rhubarb.group([
             ProcessTasks.type_a.s,
             ProcessTasks.type_b.s,
             ProcessTasks.type_c.s
           ]) |
           AggregateTasks.merge.s |
           StoreTasks.save.s
```

## Error Handling

### Chain Error Propagation

If a task in a chain fails, subsequent tasks are not executed:

```ruby
chain = TaskA.s | TaskB.s | TaskC.s

# If TaskB fails, TaskC never runs
result = chain.apply_async
result.get  # Raises the exception from TaskB
```

### Group Error Handling

Groups continue even if some tasks fail:

```ruby
group = Rhubarb.group([
  GoodTask.s,
  BadTask.s,   # This fails
  GoodTask.s
])

result = group.apply_async
result.get  # Returns results, with exception for failed task
```

### Chord Callback on Error

Chord callbacks only run if ALL group tasks succeed:

```ruby
chord = Rhubarb.chord(tasks, callback)
# If any task fails, callback doesn't run
```

## Options

### Apply Options to Workflows

```ruby
chain = TaskA.s | TaskB.s
result = chain.apply_async(
  queue: 'high',
  countdown: 60,
  expires: 3600
)
```

### Task-Specific Options

```ruby
chain = TaskA.s.set(queue: 'fast') |
        TaskB.s.set(queue: 'slow', time_limit: 300)
```

## Stamps (Header Propagation)

Stamps are custom headers that propagate through workflows:

```ruby
sig = MathTasks.add.s(2, 2)
sig.stamp(trace_id: 'abc123', request_id: 'req-456')

# The stamps propagate through chains
chain = sig | MathTasks.multiply.s(10)
# Both tasks will have the stamps
```

## Best Practices

1. **Keep tasks idempotent**: Tasks in workflows may be retried
2. **Use immutable signatures** when results shouldn't affect arguments
3. **Handle errors explicitly**: Don't rely on workflow-level error handling alone
4. **Monitor chord callbacks**: They can become bottlenecks
5. **Limit group size**: Very large groups can overwhelm the broker
