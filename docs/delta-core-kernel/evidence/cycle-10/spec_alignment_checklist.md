# M-03-S1 三份只读参考 Spec 对照核对与 `R-01`–`R-07` / `.mbti` 自查清单

- **只读参考目录**：`/Users/camus/Work/axii/data0/__tests__/`（严格只读，零修改）
- **核对时间**：`cycle-10`（`M-03-S1`）

---

## 1. `atom.spec.ts`（共 11 个用例）

| # | 原版用例 (`atom.spec.ts`) | 同步核心归属 | MoonBit 对应契约 / 白盒测试 |
|---|---|---|---|
| 1 | `isAtom` (L19) | 静态类型等价（D-03） | `core_test.mbt` ("atom basic operations...": `Atom[T]` 静态类型 + `id() is Some(_)` / `None` 区分 Arena 槽位与 `fixed`/`from_lazy`) |
| 2 | `atom reads skip tracking outside reactive scopes` (L24) | 核心同步 | `core_wbtest.mbt` ("wb: atom tracking, external skip...") + `spec_alignment_test.mbt` ("spec-align(atom): external reads skip tracking...") |
| 3 | `primitive atom updates value and raw without proxy` (L43) | 核心同步 | `core_test.mbt` ("atom basic operations...") + `spec_alignment_test.mbt` ("spec-align(atom): external reads skip tracking..." 覆盖 `Int32`/`String`/`Bool`/`Int32?` 的 `get`/`peek`/`raw`) |
| 4 | `primitive atom tracks and triggers reactive readers` (L58) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(atom): external reads skip tracking..." 验证 `set(2); set(2); update(id); set(3)` 相等性短路) |
| 5 | `primitive atom stores value dep without target map entry` (L73) | 核心同步 | `core_wbtest.mbt` ("wb: atom tracking...") + `spec_alignment_test.mbt` ("spec-align(atom): external reads skip tracking..." 验证 Arena 边增减 `1 -> 0` 及停止后 `0` 次触发) |
| 6 | `primitive atom dep stays compact for single subscriber and supports overflow` (L93) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(atom): multi-subscriber fan-out, selective stop, and diagnostics accounting") |
| 7 | `retained diagnostics count primitive atom deps and effects` (L125) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(atom): multi-subscriber fan-out...") + `core_wbtest.mbt` 全表对账 |
| 8 | `primitive atom fast dep supports manual track and batched triggers` (L149) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(atom): manual track on Atom with batched triggers, custom eq, fixed, from_lazy, and disposed reads") |
| 9 | `primitive atom keeps call and primitive conversion behavior` (L172) | 范围外（JS `.call` / `Symbol.toPrimitive`，D-03） | MoonBit 采用具名 `get`/`set`/`peek`/`raw`（已在 `core_test.mbt` 与 `spec_alignment_test.mbt` 覆盖 `Int32`/`String`/`Bool`/`Int32?`） |
| 10 | `object atom keeps proxy property access behavior` (L185) | 范围外（JS `Proxy`，项目画像 §5.4 / 任务价值判断） | MoonBit 结构体使用 `Atom::new_with_eq` + `set`/`update`（`core_test.mbt`、`spec_alignment_test.mbt`） |
| 11 | `atom with interceptor keeps proxy path` (L194) | 范围外（JS `Proxy` 拦截器，项目画像 §5.4） | 不纳入首期纯 MoonBit 内核 |

**额外 `R-03` 边界覆盖**：`peek`/`raw` 在活跃 `autorun`/`Computed` 内不建边；同原子多次读取去重为 1 条边；`Atom::fixed` / `Atom::from_lazy` 零槽位与内部追踪；已销毁 `Atom` 读不建边、写/更新/重复销毁幂等安全。

---

## 2. `computed.spec.ts`（共 12 个用例）

| # | 原版用例 (`computed.spec.ts`) | 同步核心归属 | MoonBit 对应契约 / 白盒测试 |
|---|---|---|---|
| 1 | `atom & computed` (L11) | 核心同步 | `computed_test.mbt` ("computed basic sync evaluation, chaining, peek/raw, and custom signal trigger") |
| 2 | `reactive effect creates low-frequency collections lazily` (L32) | 架构映射（D-01 Arena） | `core_wbtest.mbt` (SlotMap 按需增长 + 死槽全空断言) |
| 3 | `reactive effect destroy event fires once from instance destroy` (L60) | 核心同步 | `effect_test.mbt` ("autorun tracks...") + `spec_alignment_test.mbt` ("spec-align(computed): idempotent destroy across handle & runtime APIs...") |
| 4 | `reactive effect destroy event fires once from static destroy` (L73) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(computed): idempotent destroy across handle & runtime APIs..." 双向覆盖 `handle.dispose()` 与 `rt.dispose_effect(id)`) |
| 5 | `computed onDestroy callback fires once from instance destroy` (L86) | 核心同步 | `computed_test.mbt` ("computed on_cleanup LIFO...") + `spec_alignment_test.mbt` ("spec-align(computed): idempotent destroy...") |
| 6 | `computed onDestroy callback fires once from destroyComputed` (L100) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(computed): idempotent destroy..." 双向覆盖 `c.dispose()` 与 `rt.dispose_signal(c.id())`) |
| 7 | `should destroy inner computed` (L114) | 核心同步 | `effect_test.mbt` ("nested autorun...") + `spec_alignment_test.mbt` ("spec-align(computed): idempotent destroy..., nested inner autorun/computed...") |
| 8 | `should call cleanup method` (L146) | 核心同步 | `effect_test.mbt` ("autorun tracks...") + `spec_alignment_test.mbt` ("spec-align(computed): ... side-effect cleanup" 同时覆盖 `autorun_with_options` 与 `Computed::new_with_options`) |
| 9 | `computed with scheduler: next micro task` (L182) | 核心同步（纯内存 `QueueScheduler`，D-05） | `computed_test.mbt` ("computed with QueueScheduler defers, coalesces, propagates, skips disposed, and clears") |
| 10 | `batch: coalesces multiple atom updates into one recompute` (L207) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(computed): unsubscribed batch, nested batch, and throwing batch flush immediately") + `effect_test.mbt` |
| 11 | `batch: nested batches flush only at the outer boundary` (L229) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(computed): unsubscribed batch, nested batch...") |
| 12 | `batch: flushes pending effects when callback throws` (L252) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(computed): unsubscribed batch, nested batch...") |

**额外 `R-04` 边界覆盖**：静态/深菱形/动态重连菱形无闪烁、动态分支裁剪、默认与自定义 `eq` 早期截断、自环 / 2 节点 / 3 节点互环检测（`try_get` 与 `get` abort）、`Computed::peek`/`raw` 不建边、上游提前销毁边摘除、`DEF-01`–`DEF-08` 全部重入与生命周期回归。

---

## 3. `common.spec.ts`（共 10 个用例）

| # | 原版用例 (`common.spec.ts`) | 同步核心归属 | MoonBit 对应契约 / 白盒测试 |
|---|---|---|---|
| 1 | `autorun with atomComputed` (L13) | 核心同步 | `spec_alignment_test.mbt` ("spec-align(common): autorun with Option atomComputed...") |
| 2 | `autorun with uncontrolled child` (L30) | 核心同步 | `effect_test.mbt` ("autorun uncontrolled child via pause_collect_child and without_owner") |
| 3 | `autorun should not destroy length` (L62) | 集合 `RxList` 范围外；核心作用域机制在范围内 | `spec_alignment_test.mbt` ("spec-align(common): ... container-owned lazy derived Computed" 验证容器 `OwnerScope::with_scope` 派生 `Computed` 在调用方 `autorun` 重跑/销毁时存活) |
| 4 | `once with atom` (L75) | 核心同步 | `effect_test.mbt` ("once synchronously self-disposes on true and supports early manual dispose") |
| 5 | `once has default scheduler` (L99) | `RxList`/异步 `wait` 范围外；核心 `once_with_options(QueueScheduler)` Run-1 自变更状态机在范围内 | `spec_alignment_test.mbt` ("spec-align(common): once_with_options(QueueScheduler) drives multi-step state transition from Run 1") + `core_wbtest.mbt` ("wb: Run-1 effect self-mutation convergence...") |
| 6 | `oncePromise` (L137) | 范围外（JS `Promise` 异步，任务价值判断） | 不纳入首期纯同步内核 |
| 7 | `onChange call on atom change` (L155) | 核心同步 | `effect_test.mbt` ("on_change notifies (old, new)...") + `spec_alignment_test.mbt` ("panic on_change rejects atom from another runtime") |
| 8 | `onChange call on list change` (L170) | 范围外（`RxList`，Q-02） | 预留底层钩子 `create_custom_signal` / `create_manual_effect` / `manual_track` 已在 `effect_test.mbt` 验证 |
| 9 | `onChange call on map change` (L186) | 范围外（`RxMap`，Q-03） | 同上 |
| 10 | `onChange call on set change` (L202) | 范围外（`RxSet`，Q-03） | 同上 |

---

## 4. `M-03-S1` 对齐期间发现并先红后绿修复的真实缺陷

- **现象**：在对照 `common.spec.ts` L99–135（`once` 首轮读取信号并在同一次执行中变更上游）编写回归测试时，发现 `once_with_options(rt, scheduler=q, ...)` 首轮读取 `pending.get()` 后立即执行 `status.set("processing")` 时，`q.pending_count()` 为 `0`（应为 `1`），导致 `once` 遗漏状态转移；同理同步 `autorun` 首轮读取 `a.get()` 后调用 `a.set(1)` 输出 `[0]`（而次轮行为为 `[0, 1]`）。
- **根因**：`Runtime::track_signal` 对 `Active(subscriber, Some(deps))` 延迟到 `defer { commit_effect_deps }` 才调用 `add_edge`，导致 `Effect` 首轮或新分支首次读取某信号并在同一 `body` 内修改它时，尚未订阅该信号；同时 `Runtime::run_effect_guarded` 在 `slot.running == true` 时直接丢弃重入而非记录 `pending_rerun` 并顺序收敛。
- **修复**：
  1. `Runtime::track_signal` 对 `Effect` 订阅者在首次读取信号时立即调用 `add_edge(id, subscriber)`（仍保留 `deps` 收集与 `defer { commit_effect_deps }` 裁剪过期边，不改动 `Computed` 的 Kahn 波次行为）；
  2. `Runtime::run_effect_guarded` 对 `slot.running == true` 记录 `slot.pending_rerun = true` 并在外层帧退出前以 `MAX_FLUSH_WAVES` 上界顺序收敛；
  3. `Runtime::run_tracked_effect` 在 `old_eval_scope` 清理后、`body()` 执行前统一复位 `slot.dirty = false; slot.pending_rerun = false`，避免 `on_cleanup` 变更上游触发多余重跑。
- **先红后绿验证**：修复前 `spec_alignment_test.mbt` 中 2 项新测试精确红灯（`0 != 1`、`[0] != [0, 1]`）；修复后全部 86/86 项测试三后端全绿且 `assert_diagnostics_consistent(rt)` 全通过。

---

## 5. `pkg.generated.mbti` 整洁性与 `R-01`–`R-07` 核查

- **`.mbti` 公开符号核查**：`src/core/pkg.generated.mbti` 仅公开设计登记的 `Runtime`、`OwnerScope`、`ScopeId`/`SignalId`/`EffectId`（`#valtype` 私有字段 + 只读 `index`/`gen`）、`RetainedDiagnostics`、`Atom[T]`、`Computed[T]`、`EffectHandle`、`TrackContext`、`CoreError`、`Scheduler` Trait、`SyncScheduler`、`QueueScheduler` 及顶层函数 `autorun`/`autorun_with_options`/`once`/`once_with_options`/`on_change`/`untrack`/`batch`；零内部槽位结构（`ScopeSlot`/`SignalSlot`/`EffectSlot`/`SubscriberId`/`SignalKind`/`ComputeState`/`ScopeFrame`/`TrackingEntry`）泄漏。
- **`R-01`–`R-07` 逐条核对**：
  - `R-01`：三类 `#valtype` 代际句柄 + Arena SlotMap 无环拓扑 + 25 轮高强度复用与旧代际句柄拦截白盒压测全绿；
  - `R-02`：`OwnerScope` 层级树、`pause_collect_child`/`resume_collect_child`、`without_owner`、LIFO `on_cleanup`、幂等递归 `dispose`、`RetainedDiagnostics` O(1) 计数与全表扫描零漂移；
  - `R-03`：`Atom[T]` 全部构造与读写语义（含 `from_lazy` 经 c1 复评确立）；
  - `R-04`：`Computed[T]` 全部同步追踪、裁剪、菱形无闪烁、早期截断、自环/互环检测与清理；
  - `R-05`：`autorun`/`once`/`on_change`/`untrack`/嵌套错误安全 `batch`/`Scheduler`（含 `SyncScheduler`/`QueueScheduler`）；
  - `R-06`：Q-02 底层扩展钩子全覆盖；
  - `R-07`：`git diff --name-only origin/main -- src/` 仅含 `src/core/`；≥100 动态嵌套图（实测峰值 72 `Computed` + 72 `Effect` = 144 节点）销毁后三后端全计数严格归零；`bash scripts/ci.sh` 86/86 三后端零警告全绿。
