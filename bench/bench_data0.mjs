import {
  atom,
  computed,
  autorun,
  batch,
  RxList,
  RxMap,
  RxSet,
  createSelection,
  destroyComputed,
} from '/Users/camus/Work/axii/data0/dist/data0.js'

// Prevent dead code elimination
globalThis.__benchSink = 0
function keep(v) {
  globalThis.__benchSink = v
}

function verifyChecksums() {
  // 01_atom_rw
  let c01 = 0
  {
    const a = atom(0)
    for (let i = 1; i <= 10; i++) {
      a(i)
      c01 += a()
    }
  }

  // 02_computed_chain_20
  let c02 = 0
  let c02_runs = 0
  {
    const root = atom(0)
    const nodes = []
    let prev = computed(() => root() + 1)
    nodes.push(prev)
    for (let i = 1; i < 20; i++) {
      const p = prev
      prev = computed(() => p() + 1)
      nodes.push(prev)
    }
    const tail = prev
    const stop = autorun(() => {
      c02 += tail()
      c02_runs++
    }, true)
    for (let i = 1; i <= 5; i++) {
      root(i)
    }
    stop()
    for (const n of nodes) destroyComputed(n)
  }

  // 03_diamond_50
  let c03 = 0
  let c03_runs = 0
  {
    const root = atom(0)
    const mids = []
    for (let i = 0; i < 50; i++) {
      const offset = i
      mids.push(computed(() => root() + offset))
    }
    const agg = computed(() => {
      let sum = 0
      for (let i = 0; i < mids.length; i++) {
        sum += mids[i]()
      }
      return sum
    })
    const stop = autorun(() => {
      c03 += agg()
      c03_runs++
    }, true)
    for (let i = 1; i <= 5; i++) {
      root(i)
    }
    stop()
    destroyComputed(agg)
    for (const m of mids) destroyComputed(m)
  }

  // 04_batch_100_atoms
  let c04 = 0
  let c04_runs = 0
  {
    const atoms = []
    for (let i = 0; i < 100; i++) atoms.push(atom(i))
    const total = computed(() => {
      let sum = 0
      for (let i = 0; i < atoms.length; i++) sum += atoms[i]()
      return sum
    })
    const stop = autorun(() => {
      c04 += total()
      c04_runs++
    }, true)
    for (let step = 1; step <= 3; step++) {
      batch(() => {
        for (let i = 0; i < 100; i++) atoms[i](i + step)
      })
    }
    stop()
    destroyComputed(total)
  }

  // 05_dynamic_branch_20
  let c05 = 0
  let c05_runs = 0
  {
    const flag = atom(true)
    const a = []
    const b = []
    for (let i = 0; i < 20; i++) {
      a.push(atom(i))
      b.push(atom(i + 100))
    }
    const out = computed(() => {
      const arr = flag() ? a : b
      let sum = 0
      for (let i = 0; i < arr.length; i++) sum += arr[i]()
      return sum
    })
    const stop = autorun(() => {
      c05 += out()
      c05_runs++
    }, true)
    for (let step = 1; step <= 4; step++) {
      flag(step % 2 === 0)
    }
    stop()
    destroyComputed(out)
  }

  // 06-08_list_map
  let c06 = 0
  {
    const init = []
    for (let i = 0; i < 100; i++) init.push(i)
    const list = new RxList(init)
    const mapped = list.map((x) => x + 1)
    list.push(999)
    c06 += mapped.data[100]
    list.pop()
    c06 += mapped.data.length
    list.unshift(500)
    c06 += mapped.data[0]
    list.shift()
    c06 += mapped.data[0]
    mapped.destroy()
    list.destroy()
  }

  // 09_list_map_reactive_item
  let c09 = 0
  {
    const factor = atom(1)
    const init = []
    for (let i = 0; i < 100; i++) init.push(i)
    const list = new RxList(init)
    const mapped = list.map((x) => x + factor())
    factor(10)
    c09 = mapped.data[0] + mapped.data[99]
    mapped.destroy()
    list.destroy()
  }

  // 10_list_pipeline
  let c10 = 0
  {
    const init = []
    for (let i = 0; i < 200; i++) init.push(i)
    const list = new RxList(init)
    const filtered = list.filter((x) => x % 2 === 0)
    const mapped = filtered.map((x) => x * 3, { skipItemEffect: true })
    const sum = mapped.reduceToAtom((acc, v) => acc + v, 0)
    list.push(200)
    list.set(100, 300)
    list.pop()
    c10 = sum.raw
    destroyComputed(sum)
    mapped.destroy()
    filtered.destroy()
    list.destroy()
  }

  // 11_list_to_sorted
  let c11 = 0
  {
    const init = []
    for (let i = 0; i < 200; i++) init.push((i * 37) % 200)
    const list = new RxList(init)
    const sorted = list.toSorted((a, b) => a - b)
    list.push(55)
    c11 += sorted.data[0] + sorted.data[100] + sorted.data[200]
    list.pop()
    c11 += sorted.data.length
    sorted.destroy()
    list.destroy()
  }

  // 12_list_map_swap
  let c12 = 0
  {
    const init = []
    for (let i = 0; i < 200; i++) init.push(i * 10)
    const list = new RxList(init)
    const mapped = list.map((x, idx) => x + idx())
    list.swap(10, 190)
    c12 = mapped.data[10] + mapped.data[190]
    mapped.destroy()
    list.destroy()
  }

  // 13_map_fine_grained
  let c13 = 0
  {
    const entries = []
    for (let i = 0; i < 200; i++) entries.push([i, i * 2])
    const m = new RxMap(entries)
    const watchers = []
    for (let i = 0; i < 50; i++) {
      const k = i
      watchers.push(computed(() => m.get(k) ?? 0))
    }
    m.set(10, 999)
    m.set(150, 888)
    c13 = watchers[10].raw + m.data.get(150)
    for (const w of watchers) destroyComputed(w)
    m.destroy()
  }

  // 14_set_algebra
  let c14 = 0
  {
    const aInit = []
    const bInit = []
    for (let i = 0; i < 100; i++) {
      aInit.push(i)
      bInit.push(i + 50)
    }
    const sa = new RxSet(aInit)
    const sb = new RxSet(bInit)
    const u = sa.union(sb)
    const inter = sa.intersection(sb)
    const diff = sa.difference(sb)
    sa.add(200)
    sb.add(10)
    c14 = u.data.size * 10000 + inter.data.size * 100 + diff.data.size
    u.destroy()
    inter.destroy()
    diff.destroy()
    sa.destroy()
    sb.destroy()
  }

  // 15_group_by
  let c15 = 0
  {
    const init = []
    for (let i = 0; i < 100; i++) init.push(i)
    const list = new RxList(init)
    const grouped = list.groupBy((x) => x % 10)
    list.push(103)
    list.set(10, 5)
    list.pop()
    c15 = grouped.data.get(0).data.length * 100 + grouped.data.get(5).data.length
    grouped.destroy()
    list.destroy()
  }

  // 16_selection_switch
  let c16 = 0
  {
    const init = []
    for (let i = 0; i < 100; i++) init.push(i)
    const list = new RxList(init)
    const sel = atom(0)
    const view = createSelection(list, sel, true)
    const stops = []
    for (let i = 0; i < 100; i++) {
      const [, flag] = view.data[i]
      stops.push(
        autorun(() => {
          if (flag()) c16++
        }, true),
      )
    }
    sel(50)
    sel(99)
    for (const s of stops) s()
    view.destroy()
    list.destroy()
  }

  console.log(
    `CHECKSUMS: c01=${c01} c02=${c02}(${c02_runs}) c03=${c03}(${c03_runs}) c04=${c04}(${c04_runs}) c05=${c05}(${c05_runs}) c06=${c06} c09=${c09} c10=${c10} c11=${c11} c12=${c12} c13=${c13} c14=${c14} c15=${c15} c16=${c16}`,
  )
}

function formatNs(ns) {
  if (ns < 1000) return `${ns.toFixed(2)} ns`
  if (ns < 1e6) return `${(ns / 1e3).toFixed(2)} µs`
  return `${(ns / 1e6).toFixed(2)} ms`
}

function runBench(name, setupFn) {
  const { step, teardown } = setupFn()

  // Warmup (~150ms or at least 50 iters)
  let warmIters = 1
  const warmStart = process.hrtime.bigint()
  while (Number(process.hrtime.bigint() - warmStart) < 150_000_000) {
    for (let k = 0; k < warmIters; k++) step()
    if (warmIters < 4096) warmIters *= 2
  }

  // Calibrate batch size to take ~20ms per sample (min 10 iters, max 200_000)
  let batchIters = 1
  while (batchIters < 200_000) {
    const t0 = process.hrtime.bigint()
    for (let k = 0; k < batchIters; k++) step()
    const dt = Number(process.hrtime.bigint() - t0)
    if (dt >= 20_000_000) break
    batchIters *= 2
  }

  const SAMPLES = 10
  const samples = []
  for (let s = 0; s < SAMPLES; s++) {
    const t0 = process.hrtime.bigint()
    for (let k = 0; k < batchIters; k++) step()
    const dt = Number(process.hrtime.bigint() - t0)
    samples.push(dt / batchIters)
  }

  if (teardown) teardown()

  const mean = samples.reduce((a, b) => a + b, 0) / samples.length
  const variance =
    samples.reduce((a, b) => a + (b - mean) ** 2, 0) / samples.length
  const std = Math.sqrt(variance)
  const min = Math.min(...samples)
  const max = Math.max(...samples)

  console.log(
    `BENCH|${name}|${mean.toFixed(4)}|${std.toFixed(4)}|${min.toFixed(4)}|${max.toFixed(4)}|${SAMPLES}x${batchIters}`,
  )
  console.error(
    `  ${name.padEnd(32)} ${formatNs(mean).padStart(11)} ± ${formatNs(std).padStart(9)}  (${SAMPLES} × ${batchIters})`,
  )
}

verifyChecksums()
if (process.argv.includes('--verify-only')) process.exit(0)

runBench('01_atom_rw', () => {
  const a = atom(0)
  let i = 0
  return {
    step() {
      i++
      a(i)
      keep(a())
    },
  }
})

runBench('02_computed_chain_20', () => {
  const root = atom(0)
  const nodes = []
  let prev = computed(() => root() + 1)
  nodes.push(prev)
  for (let k = 1; k < 20; k++) {
    const p = prev
    prev = computed(() => p() + 1)
    nodes.push(prev)
  }
  const tail = prev
  let sink = 0
  const stop = autorun(() => {
    sink = tail()
  }, true)
  let i = 0
  return {
    step() {
      i++
      root(i)
      keep(sink)
    },
    teardown() {
      stop()
      for (const n of nodes) destroyComputed(n)
    },
  }
})

runBench('03_diamond_50', () => {
  const root = atom(0)
  const mids = []
  for (let k = 0; k < 50; k++) {
    const offset = k
    mids.push(computed(() => root() + offset))
  }
  const agg = computed(() => {
    let sum = 0
    for (let k = 0; k < mids.length; k++) sum += mids[k]()
    return sum
  })
  let sink = 0
  const stop = autorun(() => {
    sink = agg()
  }, true)
  let i = 0
  return {
    step() {
      i++
      root(i)
      keep(sink)
    },
    teardown() {
      stop()
      destroyComputed(agg)
      for (const m of mids) destroyComputed(m)
    },
  }
})

runBench('04_batch_100_atoms', () => {
  const atoms = []
  for (let k = 0; k < 100; k++) atoms.push(atom(k))
  const total = computed(() => {
    let sum = 0
    for (let k = 0; k < atoms.length; k++) sum += atoms[k]()
    return sum
  })
  let sink = 0
  const stop = autorun(() => {
    sink = total()
  }, true)
  let stepCount = 0
  return {
    step() {
      stepCount++
      batch(() => {
        for (let k = 0; k < 100; k++) atoms[k](k + stepCount)
      })
      keep(sink)
    },
    teardown() {
      stop()
      destroyComputed(total)
    },
  }
})

runBench('05_dynamic_branch_20', () => {
  const flag = atom(true)
  const a = []
  const b = []
  for (let k = 0; k < 20; k++) {
    a.push(atom(k))
    b.push(atom(k + 100))
  }
  const out = computed(() => {
    const arr = flag() ? a : b
    let sum = 0
    for (let k = 0; k < arr.length; k++) sum += arr[k]()
    return sum
  })
  let sink = 0
  const stop = autorun(() => {
    sink = out()
  }, true)
  let stepCount = 0
  return {
    step() {
      stepCount++
      flag(stepCount % 2 === 0)
      keep(sink)
    },
    teardown() {
      stop()
      destroyComputed(out)
    },
  }
})

runBench('06_list_map_push_pop_10k', () => {
  const init = []
  for (let k = 0; k < 10000; k++) init.push(k)
  const list = new RxList(init)
  const mapped = list.map((x) => x + 1)
  let i = 0
  return {
    step() {
      i++
      list.push(i)
      const v = mapped.data[10000] ?? 0
      list.pop()
      keep(v)
    },
    teardown() {
      mapped.destroy()
      list.destroy()
    },
  }
})

runBench('07_list_map_skip_push_pop_10k', () => {
  const init = []
  for (let k = 0; k < 10000; k++) init.push(k)
  const list = new RxList(init)
  const mapped = list.map((x) => x + 1, { skipItemEffect: true })
  let i = 0
  return {
    step() {
      i++
      list.push(i)
      const v = mapped.data[10000] ?? 0
      list.pop()
      keep(v)
    },
    teardown() {
      mapped.destroy()
      list.destroy()
    },
  }
})

runBench('08_list_map_unshift_shift_1k', () => {
  const init = []
  for (let k = 0; k < 1000; k++) init.push(k)
  const list = new RxList(init)
  const mapped = list.map((x) => x + 1)
  let i = 0
  return {
    step() {
      i++
      list.unshift(i)
      const v = mapped.data[0] ?? 0
      list.shift()
      keep(v)
    },
    teardown() {
      mapped.destroy()
      list.destroy()
    },
  }
})

runBench('09_list_map_reactive_item_1k', () => {
  const factor = atom(0)
  const init = []
  for (let k = 0; k < 1000; k++) init.push(k)
  const list = new RxList(init)
  const mapped = list.map((x) => x + factor())
  let i = 0
  return {
    step() {
      i++
      factor(i)
      keep(mapped.data[999] ?? 0)
    },
    teardown() {
      mapped.destroy()
      list.destroy()
    },
  }
})

runBench('10_list_pipeline_2k', () => {
  const init = []
  for (let k = 0; k < 2000; k++) init.push(k)
  const list = new RxList(init)
  const filtered = list.filter((x) => x % 2 === 0)
  const mapped = filtered.map((x) => x * 3, { skipItemEffect: true })
  const sum = mapped.reduceToAtom((acc, v) => acc + v, 0)
  let i = 0
  return {
    step() {
      i++
      list.push(i * 2)
      list.set(1000, i * 2 + 2)
      list.pop()
      keep(sum.raw)
    },
    teardown() {
      destroyComputed(sum)
      mapped.destroy()
      filtered.destroy()
      list.destroy()
    },
  }
})

runBench('11_list_to_sorted_2k', () => {
  const init = []
  for (let k = 0; k < 2000; k++) init.push((k * 37) % 2000)
  const list = new RxList(init)
  const sorted = list.toSorted((a, b) => a - b)
  let i = 0
  return {
    step() {
      i++
      list.push((i * 53) % 2000)
      const v = sorted.data[1000] ?? 0
      list.pop()
      keep(v)
    },
    teardown() {
      sorted.destroy()
      list.destroy()
    },
  }
})

runBench('12_list_map_swap_2k', () => {
  const init = []
  for (let k = 0; k < 2000; k++) init.push(k * 10)
  const list = new RxList(init)
  const mapped = list.map((x, idx) => x + idx())
  return {
    step() {
      list.swap(100, 1900)
      keep((mapped.data[100] ?? 0) + (mapped.data[1900] ?? 0))
    },
    teardown() {
      mapped.destroy()
      list.destroy()
    },
  }
})

runBench('13_map_fine_grained_1k', () => {
  const entries = []
  for (let k = 0; k < 1000; k++) entries.push([k, k * 2])
  const m = new RxMap(entries)
  const watchers = []
  for (let k = 0; k < 100; k++) {
    const key = k
    watchers.push(computed(() => m.get(key) ?? 0))
  }
  let i = 0
  return {
    step() {
      i++
      const key = i % 100
      m.set(key, i)
      m.set(500, i)
      keep(watchers[key].raw)
    },
    teardown() {
      for (const w of watchers) destroyComputed(w)
      m.destroy()
    },
  }
})

runBench('14_set_algebra_1k', () => {
  const aInit = []
  const bInit = []
  for (let k = 0; k < 1000; k++) {
    aInit.push(k)
    bInit.push(k + 500)
  }
  const sa = new RxSet(aInit)
  const sb = new RxSet(bInit)
  const u = sa.union(sb)
  const inter = sa.intersection(sb)
  const diff = sa.difference(sb)
  let i = 0
  return {
    step() {
      i++
      const v1 = 2000 + (i % 500)
      const v2 = i % 500
      sa.add(v1)
      sb.add(v2)
      const s = u.data.size + inter.data.size + diff.data.size
      sa.delete(v1)
      sb.delete(v2)
      keep(s)
    },
    teardown() {
      u.destroy()
      inter.destroy()
      diff.destroy()
      sa.destroy()
      sb.destroy()
    },
  }
})

runBench('15_group_by_1k', () => {
  const init = []
  for (let k = 0; k < 1000; k++) init.push(k)
  const list = new RxList(init)
  const grouped = list.groupBy((x) => x % 10)
  let i = 0
  return {
    step() {
      i++
      list.push(1000 + i)
      const target = i % 10
      list.set(10, target)
      const bucket = grouped.data.get(target)
      const n = bucket ? bucket.data.length : 0
      list.pop()
      keep(n)
    },
    teardown() {
      grouped.destroy()
      list.destroy()
    },
  }
})

runBench('16_selection_switch_5k', () => {
  const init = []
  for (let k = 0; k < 5000; k++) init.push(k)
  const list = new RxList(init)
  const sel = atom(0)
  const view = createSelection(list, sel, true)
  let count = 0
  const stops = []
  for (let k = 0; k < 5000; k++) {
    const [, flag] = view.data[k]
    stops.push(
      autorun(() => {
        if (flag()) count++
      }, true),
    )
  }
  let i = 0
  return {
    step() {
      i = (i + 1) % 5000
      sel(i)
      keep(count)
    },
    teardown() {
      for (const s of stops) s()
      view.destroy()
      list.destroy()
    },
  }
})

runBench('17_lifecycle_create_dispose', () => {
  return {
    step() {
      const init = []
      for (let k = 0; k < 100; k++) init.push(k)
      const list = new RxList(init)
      const filtered = list.filter((x) => x % 2 === 0)
      const mapped = filtered.map((x) => x * 2)
      const grouped = list.groupBy((x) => x % 5)
      const sel = atom(0)
      const selection = createSelection(list, sel, true)
      const lenC = computed(() => mapped.length())
      let lastLen = 0
      const stop = autorun(() => {
        lastLen = lenC()
      }, true)
      for (let s = 0; s < 5; s++) {
        list.push(200 + s * 2)
        sel(s)
        list.pop()
      }
      const acc = lastLen + grouped.data.size + selection.data.length
      stop()
      destroyComputed(lenC)
      selection.destroy()
      grouped.destroy()
      mapped.destroy()
      filtered.destroy()
      list.destroy()
      keep(acc)
    },
  }
})
