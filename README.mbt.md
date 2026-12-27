<p align="center">
  <img src="https://raw.githubusercontent.com/fluxionlab/delta/refs/heads/main/docs/brand/delta.png" alt="delta logo" width="112" height="112">
</p>

<h1 align="center">delta</h1>

<p align="center"><strong>Change one thing. Update only what depends on it.</strong></p>

<p align="center">
  Reactive state for MoonBit, for single values and for whole collections.<br>
  The same code runs in native binaries, in JavaScript and in WebAssembly.
</p>

<p align="center">
  <a href="#see-it-work">See it work</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="src/guide.mbt.md">Guide</a>
</p>

---

Every app has values that depend on other values: a total, a filtered list, a badge count, a disabled button. Keeping them in sync by hand is where the bugs come from. Recomputing everything on each change is where the slowness comes from.

With delta you say once how a value is derived. From then on it stays correct, and only the affected part is recomputed.

## See it work

A cart total that follows its inputs:

```mbt check
///|
test "readme: a total that keeps itself up to date" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let price = @delta.atom(rt, 10)
    let quantity = @delta.atom(rt, 2)
    let total = @delta.computed(rt, () => price.get() * quantity.get())
    assert_eq(total.get(), 20)
    quantity.set(5)
    assert_eq(total.get(), 50)
  })
  scope.dispose()
}
```

Lists work the same way. Here 10,000 orders are filtered and mapped. Adding one more runs your code for that one order, not for all of them again:

```mbt check
///|
test "readme: one new item costs one item of work" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let orders = @delta.rx_list(rt, Array::makei(10000, i => i))
    let mut calls = 0
    let labels = @delta.chain(orders)
      .filter(id => id % 2 == 0)
      .map(id => {
        calls += 1
        "Order #\{id}"
      })
    assert_eq(labels.peek_array().length(), 5000)
    calls = 0
    orders.push(10000)
    assert_eq(labels.peek_array().length(), 5001)
    assert_eq(calls, 1)
  })
  scope.dispose()
}
```

## Why you'll like it

- **Collections are first class.** Filter, map, sort, group, index and select over lists, maps and sets. Each result is live and updates in step with its source.
- **Cleanup is one call.** Everything you create belongs to a scope. Dispose the scope and every subscription, timer and callback in it is gone. You can ask the runtime to prove that nothing was left behind.
- **Time is just another value.** Write "expired is true once now passes this deadline" and delta sets a single timer for the moment it flips. There is no polling.
- **No surprises between platforms.** The whole test suite runs on native, JavaScript and WebAssembly.
- **No magic.** Plain MoonBit functions, no compiler plugin and no code generation.

## Good fits

UI frameworks and interactive apps, live dashboards, editors, games, and anything else where a small change should not cost a full recompute. delta is the engine inside [facet](https://github.com/fluxionlab/facet), [basis](https://github.com/fluxionlab/basis) and [prism](https://github.com/fluxionlab/prism).

## Get started

You need the [MoonBit toolchain](https://www.moonbitlang.com/download/). delta is not on mooncakes.io yet, so add it to your project as a local checkout:

```bash
git clone https://github.com/fluxionlab/delta deps/delta
```

Create `moon.work` next to your `moon.mod`:

```text
members = [
  ".",
  "deps/delta",
]
```

Add the dependency to `moon.mod`, and `"fluxionlab/delta"` to the imports in your `moon.pkg`:

```text
import {
  "fluxionlab/delta@0.1.0",
}
```

That's it: `@delta` is ready to use. Continue with the [guide](src/guide.mbt.md) for scopes, collection pipelines, grouping, selection and time.

## Status

Version 0.1.0. The core is complete and tested on all three targets, but the API can still change before 1.0. One runtime belongs to one thread. Found something off? [Open an issue](https://github.com/fluxionlab/delta/issues).

## Part of FluxionLab

One language, [MoonBit](https://www.moonbitlang.com), from the database to the screen. Each project works on its own.

| Project | What it gives you |
| --- | --- |
| **delta** (you are here) | State that updates itself, for values and collections |
| [facet](https://github.com/fluxionlab/facet) | Web apps, without a virtual DOM |
| [basis](https://github.com/fluxionlab/basis) | iOS and Android apps with real native views |
| [prism](https://github.com/fluxionlab/prism) | macOS and Windows desktop apps |
| [axiom](https://github.com/fluxionlab/axiom) | Backends: declare the business rules, keep the data right |
| [layout](https://github.com/fluxionlab/layout) | Flexbox and Grid anywhere, no browser needed |
| [locus](https://github.com/fluxionlab/locus) | 2D scenes that redraw only what changed |
| [headless](https://github.com/fluxionlab/headless) | The hard logic behind lists, trees, text and popovers |
| [facet-benchmark](https://github.com/fluxionlab/facet-benchmark) | facet measured against Solid, Vue and Svelte |

## License

Apache-2.0
