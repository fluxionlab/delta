# fluxionlab/delta

<img src="https://raw.githubusercontent.com/fluxionlab/delta/refs/heads/main/docs/brand/delta.png" alt="delta logo" width="112" height="112">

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

## Early cleanup with a child scope

Use `rt.try_create_child_scope(owner=parent)` to register cleanup that can run
early. Disposing the child runs its cleanup and detaches it from the parent.
Otherwise, the parent disposes the child automatically.

Omit `owner` to use the current active scope, materializing a lazy scope on demand.
With no current owner (including inside `without_owner`), this form returns
`None`. An explicit owner must belong to this runtime and still be active.
If it is foreign, disposed, stale, or disposing, the call returns `None`
without falling back to the current scope or allocating a child.

Like `rt.on_cleanup`, both forms still attach during `pause_collect_child`,
when `rt.create_scope()` would create a detached scope.

```mbt check
///|
test "readme: try_create_child_scope supports early cleanup" {
  let rt = @delta.Runtime::new()
  let parent = rt.create_scope()
  let log : Array[String] = []
  let child = rt.try_create_child_scope(owner=parent).unwrap()
  child.on_cleanup(() => log.push("early"))
  parent.with_scope(() => {
    let remaining = rt.try_create_child_scope().unwrap()
    remaining.on_cleanup(() => log.push("with parent"))
  })
  child.dispose()
  assert_eq(log, ["early"])
  parent.dispose()
  assert_eq(log, ["early", "with parent"])
  assert_true(rt.try_create_child_scope(owner=parent) is None)
  assert_true(rt.diagnostics().is_clean())
}
```

## Scope-Bound Reference Containers (`ScopedCell`, `ScopedCallback`, `ScopedAction`)

On MoonBit's Native backend (Perceus reference counting), holding a callback closure inside a component struct while the closure captures the component back creates a strong reference cycle. Wrap cycle-forming values and callbacks in `@delta.ScopedCell`, `@delta.ScopedCallback`, or `@delta.ScopedAction` so disposing their `OwnerScope` deterministically clears every internal reference to `None` without introducing `Runtime <-> Container` cycles (on long-lived scopes, reuse containers in place via `set`/`clear` for an $O(1)$ cleanup footprint; for dynamically mounted items, bind each item to its own child `OwnerScope`):

```mbt check
///|
priv struct CounterButton {
  mut count : Int32
  on_add : @delta.ScopedCallback[Int32, Int32]
  on_click : @delta.ScopedAction
}

///|
test "readme: scoped reference containers break component-callback cycles" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  let (button, self_cell) = scope.with_scope(() => {
    let btn : CounterButton = {
      count: 0,
      on_add: @delta.ScopedCallback::empty(rt),
      on_click: @delta.ScopedAction::empty(rt),
    }
    let self_cell = @delta.ScopedCell::new(rt, btn)
    assert_true(
      btn.on_add.set(delta => {
        match self_cell.get() {
          Some(b) => {
            b.count += delta
            b.count
          }
          None => -1
        }
      }),
    )
    assert_true(
      btn.on_click.set(() => {
        match self_cell.get() {
          Some(b) => b.count += 1
          None => ()
        }
      }),
    )
    (btn, self_cell)
  })
  assert_eq(button.on_add.call(5), Some(5))
  assert_true(button.on_click.run())
  assert_eq(button.count, 6)
  scope.dispose()
  assert_false(self_cell.is_alive())
  assert_true(self_cell.get() is None)
  assert_eq(button.on_add.call(1), None)
  assert_false(button.on_click.run())
  assert_false(self_cell.set(button))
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
