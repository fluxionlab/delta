# fluxionlab/delta

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/fluxionlab/delta/main/docs/brand/delta-white.png">
  <img src="https://raw.githubusercontent.com/fluxionlab/delta/main/docs/brand/delta.png" alt="delta logo" width="112" height="112">
</picture>

Arena-backed incremental reactivity & collection patch algebra for MoonBit 1.0. Cycle-free signals, hierarchical `OwnerScope` lifecycles, and $O(|\Delta|)$ incremental `RxList` / `RxMap` / `RxSet` / `RxTime` pipelines across `native`, `js`, and `wasm-gc`.

Import the root facade package `fluxionlab/delta` (`@delta`) to access all nine subpackages (`core`, `patch`, `list`, `list_ops`, `map`, `set`, `time`, `relational`, `selection`) from a single entry point.

## Signals, `OwnerScope`, and Zero-Leak Disposal

```mbt check
///|
test "readme: signals, batch, and scope cleanup" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  let log : Array[Int32] = []
  scope.with_scope(() => {
    let price = @delta.atom(rt, 10)
    let qty = @delta.atom(rt, 2)
    let total = @delta.computed(rt, () => price.get() * qty.get())
    let _eff = @delta.autorun(rt, () => log.push(total.get()))
    assert_eq(log, [20])
    @delta.batch(rt, () => {
      price.set(15)
      qty.set(4)
    })
    assert_eq(log, [20, 60])
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}
```

## Incremental Collection Pipelines (`|>` and `ListChain`)

`fluxionlab/delta` supports both MoonBit's native pipe operator (`|>`) and zero-overhead `#valtype` fluent chaining via `@delta.chain(...)`. Both delegate 1:1 to the same $O(|\Delta|)$ incremental operators:

```mbt check
///|
test "readme: incremental list pipelines via pipe and chain" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let nums = @delta.rx_list(rt, [1, 2, 3, 4])
    // 1) Native |> pipeline
    let piped = nums
      |> @delta.filter(x => x % 2 == 0)
      |> @delta.map(x => x * 10)
    assert_eq(piped.peek_array(), [20, 40])
    // 2) Fluent #valtype ListChain pipeline with incremental map count check
    let mut map_calls = 0
    let sum = @delta.chain(nums)
      .filter(x => x % 2 == 0)
      .map(x => {
        map_calls += 1
        x * 10
      })
      .reduce_to_atom(0, (acc, v, _idx) => acc + v)
    assert_eq(sum.peek(), 60)
    assert_eq(map_calls, 2)
    // Pushing one even item runs the mapper once (O(1)), not for all items.
    nums.push(6)
    assert_eq(piped.peek_array(), [20, 40, 60])
    assert_eq(sum.peek(), 120)
    assert_eq(map_calls, 3)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}
```

## Relational Grouping & $O(1)$ Selection

```mbt check
///|
test "readme: group_by and O(1) single selection" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let items = @delta.rx_list(rt, ["apple", "apricot", "banana"])
    let grouped = @delta.chain(items).group_by(s => s[0])
    assert_eq(grouped.peek_size(), 2)
    assert_eq(grouped.peek_get('a').unwrap().peek_array(), ["apple", "apricot"])
    let selected : @delta.Atom[String?] = @delta.atom(rt, Some("apple"))
    let view = @delta.chain(items).create_single_selection(
      selected,
      auto_reset=true,
    )
    let (_, is_apple) = view.peek_at(0).unwrap()
    let (_, is_banana) = view.peek_at(2).unwrap()
    assert_true(is_apple.peek())
    assert_false(is_banana.peek())
    selected.set(Some("banana"))
    assert_false(is_apple.peek())
    assert_true(is_banana.peek())
    // Removing the selected item resets `selected` to `None` when auto_reset=true.
    let _ = items.pop()
    assert_eq(selected.peek(), None)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}
```

## Linear Time Inequalities (`RxTime` & `VirtualClock`)

`RxTime` simplifies linear time expressions ($c \cdot t + k$) and schedules a single exact flip timer on an injected `Clock` without polling:

```mbt check
///|
test "readme: RxTime linear inequality and cleanup" {
  let rt = @delta.Runtime::new()
  let clock = @delta.VirtualClock::new(initial_ms=1000.0)
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let now = @delta.rx_time(rt, clock)
    let expired = now.gt(1500.0)
    assert_false(expired.peek())
    assert_eq(clock.pending_count(), 1)
    clock.advance_to(1500.0)
    assert_false(expired.peek())
    clock.advance_to(1502.0)
    assert_true(expired.peek())
    assert_eq(clock.pending_count(), 0)
  })
  scope.dispose()
  assert_eq(clock.pending_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}
```

## Development Gates

```bash
bash scripts/ci.sh
moon test --target all --release
```
