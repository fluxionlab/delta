// Issue #12 benchmarks: filter + selection search keystroke, standalone keyed
// selector over a 1,055-node tree, and sequential atom disposal outside batch.

///|
priv struct Issue12Row {
  id : Int32
  name : @delta.Atom[String]
}

///|
impl Eq for Issue12Row with fn equal(self, other) {
  self.id == other.id
}

///|
impl Hash for Issue12Row with fn hash_combine(self, hasher) {
  Hash::hash_combine(self.id, hasher)
}

///|
test "issue12_01_filter_selection_search_keystroke_1k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  let query = scope.with_scope(fn() { @delta.atom(rt, "") })
  let selected = scope.with_scope(fn() { @delta.atom(rt, (None : Issue12Row?)) })
  let rows : Array[Issue12Row] = scope.with_scope(fn() {
    Array::makei(1000, fn(i) {
      let prefix = if i % 5 < 2 { "al_" } else { "be_" }
      { id: i, name: @delta.atom(rt, prefix + i.to_string()), }
    })
  })
  let mut patch_total : Int32 = 0
  let (_src, _filtered, sel) = scope.with_scope(fn() {
    let l = @delta.rx_list(rt, rows)
    let f = @delta.filter(l, fn(row) {
      let q = query.get()
      q == "" || row.name.get().has_prefix(q)
    })
    let s = @delta.create_single_selection(f, selected)
    ignore(s.on_change(fn(patches) { patch_total += patches.length() }))
    (l, f, s)
  })
  b.bench(fn() {
    query.set("al_")
    let n1 = sel.peek_length()
    query.set("")
    let n2 = sel.peek_length()
    b.keep(n1 + n2 + patch_total)
  })
  scope.dispose()
}

///|
test "issue12_02_tree_selector_1055_nodes" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  let selected = scope.with_scope(fn() { @delta.atom(rt, (None : Int32?)) })
  let is_sel = scope.with_scope(fn() { @delta.create_selector(rt, selected) })
  let mut hits : Int32 = 0
  scope.with_scope(fn() {
    for i = 0; i < 1055; i = i + 1 {
      ignore(@delta.autorun(rt, fn() { if is_sel(i) { hits += 1 } }))
    }
  })
  let mut cur : Int32 = 0
  b.bench(fn() {
    cur = (cur + 37) % 1055
    selected.set(Some(cur))
    b.keep(hits)
  })
  scope.dispose()
}

///|
test "issue12_03_sequential_dispose_3k_atoms" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let shell = rt.create_scope()
  let rows : @delta.RxList[Array[@delta.Atom[Int32]]] = shell.with_scope(fn() {
    @delta.rx_list_empty(rt)
  })
  let selected = shell.with_scope(fn() { @delta.atom(rt, (None : Int32?)) })
  let mut acc : Int32 = 0
  b.bench(fn() {
    let items : Array[Array[@delta.Atom[Int32]]] = Array::makei(1000, fn(i) {
      [@delta.atom(rt, i), @delta.atom(rt, i + 1), @delta.atom(rt, i + 2)]
    })
    rows.push_all(items)
    let old = rows.to_array()
    @delta.batch(rt, fn() {
      rows.clear()
      selected.set(None)
    })
    for i = 0; i < old.length(); i = i + 1 {
      let r = old[i]
      acc += r[0].peek()
      r[0].dispose()
      r[1].dispose()
      r[2].dispose()
    }
    b.keep(acc)
  })
  shell.dispose()
}
