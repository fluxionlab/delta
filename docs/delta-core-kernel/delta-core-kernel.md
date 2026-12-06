```text
status: 已完成
design-round: 0/3
cycle: 10/11
current-milestone: M-03
milestones: 3/3
risks: 5/5
progress: M-03 清单项剩余数(down): 3, 2 || 2, 2, 2, 1, 1, 1, 0 || 5, 0
reentries: 0
next-step: 已完成：全部里程碑 M-01..M-03 已完成、风险 R-01..R-05 全部退休、契约 C-01/C-02 与三后端门禁全绿，交主 agent 补充运行记录总结、推送 main 并执行队列接力
```

# 设计文档：`delta-core-kernel`（Arena 与 OwnerScope 响应式内核）

## 1. 背景与基线

- **仓库与基线修订**：Git commit `d00de11`（分支 `main`，与 `origin/main` 同步，立项前工作树干净）。
- **现状核实**：
  - 仓库已具备 MoonBit 1.0 脚手架：`moon.mod`（模块 `fluxionlab/delta`，`source = "src"`）、根包 `src/delta.mbt`（仅 `pub fn version() -> String`）、`src/delta_test.mbt`（1 个冒烟测试）、`scripts/ci.sh`（六段门禁）。`src/core/` 尚未建立。
  - 工具链实测：`moon 0.1.20261126`、`node v26.11.1`。基线 `bash scripts/ci.sh` 六段门禁（`moon fmt --check`、`moon info` + `.mbti` diff、`moon check --deny-warn` 三后端、`moon test` 三后端 `1/1 passed`）全部通过，热身实测耗时 `0.43s`（证据：`docs/delta-core-kernel/evidence/d0/baseline_ci.txt`）。
- **立项期最小验证实验**：
  - 实验 1（`evidence/d0/moonbit_probe.txt`）：在独立临时 MoonBit 1.0 模块中验证 `#valtype` 结构体、`#derive(Eq, Hash, Debug)`、`suberror`、`pub trait Scheduler` 与 `&Scheduler` trait object、错误多态 `f : () -> T raise?`、以及 `defer` 异常安全清理和 `Ref(x)`，在 `--deny-warn` 下三后端（`native`、`js`、`wasm-gc`）编译零警告、测试全绿。同时确认 `derive(...)` 后置语法、`derive(Show)`、`Ref::new` 以及捕获所有错误做清理的 `try ... catch ... noraise` 在 MoonBit 1.0 `--deny-warn` 下会触发警告/错误，因此本包统一采用 `#derive(Eq, Hash, Debug)`、`Ref(x)` 与 `defer`。
  - 实验 2（`evidence/d0/panic_probe.txt`）：验证 `test "panic ..."` 断言 `abort(...)` 在 `native`、`js`、`wasm-gc` 三后端均可正常通过。
- **只读行为参考核对**：已查阅 `/Users/camus/Work/axii/data0/src/`（`atom.ts`、`computed.ts`、`reactiveEffect.ts`、`notify.ts`、`common.ts`、`manualCleanup.ts`、`retainedDiagnostics.ts`）与 `__tests__/`（`atom.spec.ts`、`computed.spec.ts`、`common.spec.ts`）。所有同步语义均可在 100% 纯 MoonBit Arena 架构下表达，不依赖 JS `Proxy`、`WeakMap` 或宿主事件循环。

## 2. 目标与完成定义

| Task 目标 / 编号要求 | 承重 | 确立方式 | 覆盖里程碑 |
|---|---|---|---|
| 核心目标 1：无环 Arena 运行时、OwnerScope 与零残留诊断 | 核心目标 1 | 契约 C-01（白盒 Arena 不变量测试 + ≥100 动态嵌套图 `OwnerScope::dispose` 后 `RetainedDiagnostics` 全项归零断言 + `bash scripts/ci.sh` 三后端） | M-01, M-03 |
| 核心目标 2：完整同步响应式原语与确定性调度 | 核心目标 2 | 契约 C-02（`src/core/` 公开契约与白盒测试覆盖全部原语与只读参考同步核心用例 + `bash scripts/ci.sh` 三后端） | M-01, M-02, M-03 |
| R-01：Arena / SlotMap `#valtype` 整型句柄与无环拓扑 | 核心目标 1 | `ScopeId`/`SignalId`/`EffectId` `#valtype` 定义、SlotMap 代际回收白盒测试、槽位结构仅存整型 ID 且 `dispose` 清空闭包 | M-01, M-03 |
| R-02：`OwnerScope` 作用域树与 `RetainedDiagnostics` | 核心目标 1 | `with_scope`、`pause_collect_child`/`resume_collect_child`、`on_cleanup` LIFO、幂等递归 `dispose`、O(1) 诊断计数与全表扫描一致白盒测试 | M-01, M-03 |
| R-03：`Atom[T]` 原语 | 核心目标 2 | `new`、`new_with_eq`、`get`（外部跳过追踪）、`peek`/`raw`、`set` 相等短路、`fixed`、`from_lazy`（原 `lazy` 经 c1 运行期复评取舍改名：MoonBit 1.0 `--deny-warn` 报 `[0035]` 保留字错误，惰性求值包装语义 100% 保留，见 `D-03`/`D-07` 与 `delta-core-kernel-review.md` `REV-01`）契约测试 | M-01 |
| R-04：`Computed[T]` 原语 | 核心目标 2 | 自动依赖追踪、动态分支依赖裁剪、自环检测（`try_get` 抛 `CoreError::CyclicDependency` / `get` abort）、多层菱形无闪烁与早期截断、`on_cleanup`、幂等销毁测试 | M-02 |
| R-05：副作用、事务与可注入调度 | 核心目标 2 | `autorun`（含嵌套重建销毁）、`once`（自动停止与手动停止）、`on_change`、`untrack`（含嵌套）、嵌套与错误安全 `batch`、`Scheduler`（`SyncScheduler`/`QueueScheduler`）测试 | M-02 |
| R-06：向下游包预留正交底层钩子 | 核心目标 1、2 | 暴露 `create_custom_signal`/`dispose_signal`/`track_signal`/`notify_signal`/`create_manual_effect`/`manual_track`/`clear_effect_deps` 并写白盒/黑盒契约测试 | M-01, M-02 |
| R-07：目录边界与三后端全绿门禁 | 核心目标 1、2 | `git diff --name-only` 仅含 `src/core/` 与 `docs/delta-core-kernel/`；每步通过 `bash scripts/ci.sh`；含 ≥100 动态嵌套节点零残留压测 | M-01, M-02, M-03 |

**完成定义**：核心目标 1 与核心目标 2 的验收契约（C-01、C-02）全部通过，风险清单 `R-01`–`R-05` 全部退休，里程碑 `M-01`–`M-03` 全部 `已完成`，且工作区在 `src/core/` 之外无产品源码改动。

## 3. 决定登记

- **D-01（Arena / SlotMap `#valtype` 句柄与 Perceus 无环闭包释放）**
  - 结论：`ScopeId`、`SignalId`、`EffectId` 均定义为 `#valtype #derive(Eq, Hash, Debug)` 结构体（含 `index : Int` 与 `gen : Int`，字段包内可见并对外提供只读访问器，防止外部伪造）。`Runtime` 使用三张 SlotMap 数组（`scopes`、`signals`、`effects`）与空闲下标栈（`free_scopes`、`free_signals`、`free_effects`）；图拓扑边全部以 `#valtype` ID（`SignalId` 与 `#valtype` 订阅者句柄 `SubscriberId`）存储。`dispose` 时立即将槽位内的闭包字段置 `None`、清空 `cleanups` 与邻接数组、递增 `gen` 并回收槽位，确定性断开任何 `Runtime -> slot -> closure -> handle -> Runtime` 临时强引用路径。
  - 理由：满足 Perceus 非原子 RC 零泄漏铁律，同时避免装箱开销，且代际校验彻底杜绝悬空句柄误操作已复用槽位。
  - 证据位置：`evidence/d0/moonbit_probe.txt`（验证 `#valtype` + `#derive(Eq, Hash, Debug)` 三后端零警告）。
  - 被否替代方案：对象间直接互持 `Array[Computed]` / `Ref[Parent]`（在 Native Perceus 下形成双向强引用环，违反项目技术目标 1）；仅用裸 `Int` 下标不做代际校验（槽位复用后旧句柄可能误杀新节点）。
  - 若错了的返工后果：跨里程碑重构全部句柄类型与 Arena 存储结构。

- **D-02（`OwnerScope` 归属模型与 `RetainedDiagnostics` 归零口径）**
  - 结论：`Runtime::new()` 初始无任何存活节点（全部 `active_* == 0`）。调用方通过 `rt.create_scope()` / `rt.create_detached_scope()` 创建 `OwnerScope`，在 `rt.with_scope(scope, fn() { ... })` 内创建的子作用域、`Atom`、`Computed`、`Effect` 默认挂靠当前栈顶作用域（除非通过 `pause_collect_child()` / `without_owner()` 显式暂停收集，此时为独立无主节点需手动 `.dispose()`）。`scope.dispose()` 幂等执行：先从父作用域摘除，再递归销毁全部子作用域（逆序），再以 LIFO 逆序执行并清空 `on_cleanup` 回调，最后销毁自身拥有的全部 `Effect` 与 `Signal` 并移除所有关联边。`RetainedDiagnostics` 在每次节点/边增删时 O(1) 更新 `active_scopes`、`active_atoms`、`active_computeds`、`active_effects`、`active_edges` 及累计创建计数。
  - 理由：与核心目标 1“根 `OwnerScope::dispose` 后所有存活节点数与边数均为 `0`”精确一致，且完全支持 `common.spec.ts` 中 `pauseCollectChild`/`resumeCollectChild` 的非托管子副作用场景。
  - 证据位置：`prompt/delta.md` Q-01、`data0/__tests__/common.spec.ts` L30-60、`data0/src/retainedDiagnostics.ts`。
  - 被否替代方案：全局隐式单例 `Runtime`（多测试间状态互相污染，且与项目画像非目标“每线程/上下文独立 `Runtime`”冲突）；在 `Runtime::new()` 中预置永不销毁的常驻根作用域（导致根作用域销毁后 `active_scopes` 无法归零）。
  - 若错了的返工后果：影响所有原语构造器签名与全部生命周期测试。

- **D-03（`Atom[T]` 无类型擦除表示与 MoonBit 具名方法）**
  - 结论：`Atom[T]` 内部采用变体枚举 `Mutable(Runtime, SignalId, Ref[T], (T, T) -> Bool)` | `Fixed(T)` | `Lazy(() -> T)`。`Runtime` Arena 槽位只存拓扑元数据与订阅者 ID，不装箱存储泛型值 `T`。公开构造器：`Atom::new[T : Eq]`、`Atom::new_with_eq[T]`、`Atom::fixed[T]`、`Atom::from_lazy[T]`（原定 `Atom::lazy` 在 MoonBit 1.0 `--deny-warn` 下触发 `Error: [0035] Warning (reserved_keyword)`，经 c1 运行期复评修订为 `Atom::from_lazy`，惰性求值语义不变）；方法：`get`（外部无活跃追踪帧时快路径跳过追踪）、`peek`、`raw`（`peek` 语义别名，满足 Q-01 接口要求）、`set`（相等性短路）、`update`、`id`、`dispose`。
  - 理由：遵循 Task 价值判断降级分支，用 MoonBit 静态类型安全且无保留字冲突的方法替代 JS Proxy 函数重载与 `[Symbol.toPrimitive]`，零堆装箱并原生支持非 `Eq` 类型的自定义判等；`from_lazy` 保留 `lazy` 术语映射且符合 MoonBit `from_*` 构造器惯例（其余 `D-01`–`D-07` 计划公开 API 名亦已实测无 `[0035]` 冲突）。
  - 证据位置：`data0/src/atom.ts`、`data0/__tests__/atom.spec.ts`、`prompt/delta.md` 通用约定、`delta-core-kernel-review.md` `REV-01`（c1 复评实测 `moon check --deny-warn` 复现 `[0035]` 与 40+ 计划公开名零警告验证）。
  - 被否替代方案：在 Arena 中以 `Any` / trait object 装箱存储值（丧失类型安全或引入额外堆分配与向下转型风险）；保留 `Atom::lazy`（无法通过 `--deny-warn` 硬门禁）；`Atom::lazy_value`（与 `getter : () -> T` 闭包入参略有歧义）或 `Atom::deferred`（脱离原 `lazy` 术语且易与延迟调度混淆）。
  - 若错了的返工后果：影响 `Atom` 与下游 `RxList`/`RxMap` 的接口签名。

- **D-04（`Computed[T]` 两阶段 Kahn 拓扑无闪烁传播 + 按需 Pull + 早期截断 + 自环检测）**
  - 结论：
    - `Computed[T]` 创建时同步执行首次求值并建立初始依赖（对齐 `data0` `AtomComputed` 行为，确保 `computed.spec.ts` 创建即有初值且 `computedRuns == 1`）。
    - 提供 `Computed::new[T : Eq](rt, getter : () -> T)`、`Computed::new_with_eq`、`Computed::new_with_options`（支持自定义 `eq`、可选 `scheduler : &Scheduler?`、`TrackContext` 参数）。
    - **传播算法**：当 `Atom::set`（或自定义信号通知）发生变更时，记录脏根；若 `batch_depth > 0` 则暂存脏根，退出最外层 `batch` 时由 `defer` 触发 `flush()`。`flush()` 分三阶段执行：
      1. **标记阶段（Mark）**：从脏根遍历下游订阅者发现可达子图 `wave`，直接订阅者标 `Dirty`，间接订阅者标 `Check`；遇到带自定义 `scheduler` 的 `Computed` 时停止向下游展开并将其去重入队到对应 `scheduler`；统计 `wave` 内每个节点来自其它 `wave` 内 `Computed` 节点的入度 `dirty_in_degree`。
      2. **拓扑求值阶段（Kahn Wave + On-Demand Pull + Early Cutoff）**：从 `dirty_in_degree == 0` 的 `Computed` 开始出队；若状态为 `Dirty` 则重算并比较新旧值，仅当值实际变化时才将直接下游由 `Check` 升级为 `Dirty`（否则早期截断跳过下游无谓重算）；若重算中动态读取了尚处于 `Dirty`/`Check` 的无延迟调度 `Computed`，通过按需 Pull 立即先求值该上游并标 `Clean`，消除动态重连菱形的闪烁。
      3. **副作用阶段（Effect Flush）**：收集 `wave` 内存活且为 `Dirty` 的 `Effect`，按 `(scope_depth ASC, creation_seq ASC)` 排序后执行（外层优先于内层，保证外层重跑销毁旧内层后旧内层因 `!alive` 被跳过，彻底杜绝僵尸执行）。若副作用写入 `Atom` 产生新脏根，继续下一轮 flush 波次并设最大迭代保护阈值（防止死循环）。
    - **动态依赖裁剪**：每次重算前清理 `eval_scope`（执行上一轮 `on_cleanup` 并销毁子作用域），追踪期间收集去重的 `new_deps`，结束时（在 `defer` 中保证错误安全）与 `old_deps` 差量对比，立即摘除过期边并递减 `active_edges`。
    - **自环检测**：维护 `eval_stack : Array[SignalId]`。`try_get(self) -> T raise CoreError` 检测到 `self.id` 已在 `eval_stack` 时立即 `raise CoreError::CyclicDependency(...)`；`get(self) -> T` 调用 `try_get` 并在出错时 `abort(...)`（同时在 `defer` 中恢复 `eval_stack` 与 `tracking_stack`，保持 `Runtime` 状态洁净）。
  - 理由：同时满足静态菱形、多层深菱形、动态分支重连菱形的 Glitch-free 最小重算，兼容 `data0` 的 `batch` 内延迟刷新与自定义 `Scheduler` 延迟语义。
  - 证据位置：`evidence/d0/moonbit_probe.txt`、`evidence/d0/panic_probe.txt`、`data0/__tests__/computed.spec.ts`。
  - 被否替代方案：朴素递归 DFS 急切推送（在菱形图上必然产生中间闪烁与重复计算）；纯惰性 Pull 不在 `batch` 退出时推进 `Computed`（违背 `computed.spec.ts` L220-270 中无 `autorun` 订阅时 `batch` 退出后 `computedRuns` 立即递增的语义）。
  - 若错了的返工后果：需重写核心脏传播调度器。

- **D-05（副作用、`untrack`、错误安全 `batch` 与纯内存可注入 `Scheduler`）**
  - 结论：
    - `autorun(rt, fn)` / `autorun_with_options(rt, scheduler~, fn(TrackContext))` 立即执行一次，并拥有独立子 `OwnerScope`；每次重跑前清理子作用域与 `on_cleanup` 回调，返回 `EffectHandle`（支持幂等 `.dispose()`）。
    - `once(rt, fn : () -> Bool)`（及带选项重载）在 `fn()` 返回 `true` 时标记 `pending_dispose = true`，并在当前追踪帧 `defer` 退出完成追踪后立即确定性销毁（同步释放全部依赖边，无需异步微任务即可零残留），同时支持外部提前 `.dispose()`。
    - `on_change[T](rt, atom, handler : (T, T) -> Unit)` 订阅 `atom` 变更，不触发初始调用；变更刷新后以 `(old_val, new_val)` 调用 `handler` 并更新快照，挂靠当前 `OwnerScope` 且返回 `EffectHandle`。
    - `untrack[T](rt, f : () -> T raise?) -> T raise?` 使用 `untrack_depth` + `defer` 支持任意嵌套与错误恢复。
    - `batch[T](rt, f : () -> T raise?) -> T raise?` 使用 `batch_depth` + `defer` 支持任意嵌套，并在最外层退出时（无论正常返回或 `raise`）均保证递减深度并调用 `flush()`。
    - `Scheduler` 定义为 `pub trait Scheduler { schedule(Self, () -> Unit) -> Unit }`，内置零平台依赖的 `SyncScheduler` 与 `QueueScheduler`（`flush()`、`pending_count()`、`clear()`）。
  - 理由：100% 纯 MoonBit 跨三后端确定性可测，无宿主事件循环依赖；`defer` 经实验证明在 MoonBit 1.0 `--deny-warn` 下零警告且异常安全。
  - 证据位置：`evidence/d0/moonbit_probe.txt`、`data0/src/common.ts`、`data0/__tests__/common.spec.ts`。
  - 被否替代方案：用 `try ... catch ... noraise` 实现 `batch`/`untrack`（MoonBit 1.0 `--deny-warn` 报 `[0092] fragile_catch_all` 错误）；用宿主 `queueMicrotask` 作为默认调度器（违反项目画像“零平台宿主 API 耦合”与 `native` 后端兼容性）。
  - 若错了的返工后果：影响所有副作用与事务 API 签名。

- **D-06（面向 Q-02 的正交底层扩展钩子）**
  - 结论：`Runtime` 公开最小正交底层原语：`create_custom_signal`、`dispose_signal`、`track_signal`、`notify_signal`、`create_manual_effect`、`manual_track`、`clear_effect_deps`、`in_batch`、`is_tracking`、`current_scope`。自定义信号计入 `RetainedDiagnostics` 的信号与边统计（具体归属见 `D-07`），从而保证 Q-02 `src/patch/` 与 `src/list/` 无需侵入修改 `src/core/` 即可实现 `PatchableComputed` 与按索引细粒度追踪。
  - 理由：遵守队列文档 Q-02 边界约定“原则上不修改 `src/core/`”。
  - 证据位置：`prompt/delta.md` Q-01 与 Q-02 正文。
  - 被否替代方案：将 `ListPatch` / `PatchableComputed` 提前耦合进 `src/core/`（违反 Q-01 边界与项目画像分层规则）。
  - 若错了的返工后果：Q-02 阶段被迫回头改动 `src/core/`。

- **D-07（`M-01-S1` 问答补充与 c1 复评修订：自定义信号诊断独立口径与 `Atom::from_lazy` 无 `Runtime` 语义）**
  - 结论：
    1. `RetainedDiagnostics` 对自定义信号设置独立字段 `active_custom_signals : Int`（与 `active_atoms`、`active_computeds` 分离，创建计入 `total_created_signals`），并提供辅助方法 `total_active_nodes(self) -> Int` 与 `is_clean(self) -> Bool`（覆盖 `active_scopes`、`active_atoms`、`active_computeds`、`active_custom_signals`、`active_effects`、`active_edges` 全部为 `0`），从而清晰区分用户 `Atom` 与下游集合内部信号并确保 `C-01` 零残留断言覆盖自定义信号。
    2. `Atom::from_lazy[T](getter : () -> T) -> Atom[T]`（原 `Atom::lazy`，经 c1 运行期复评因 MoonBit 1.0 保留字 `[0035]` 改名）保持 `D-03` 的 `Lazy(() -> T)` 变体，不持有 `Runtime` 也不分配 Arena 槽位；`get()`、`peek()`、`raw()` 直接调用 `getter()`（与 `Atom::fixed` 对称并对齐只读参考 `data0/src/atom.ts` 的 `atom.lazy`）；若调用方在追踪帧内希望对 `Lazy` 内部依赖免追踪，由调用方显式使用 `untrack` 包装。
  - 理由：细化 `D-03`/`D-06` 并在满足 `--deny-warn` 硬门禁的前提下关闭评审注意事项 `N-01`、`N-03`（经 c1 独立评审复核维持语义并批准改名）。
  - 证据位置：`delta-core-kernel-review.md` `N-01`、`N-03`、`REV-01`、`data0/src/atom.ts` L202-205。
  - 被否替代方案：将自定义信号混入 `active_atoms`（会导致 Q-02 集合索引槽位污染 `Atom` 计数诊断）；让 `Atom::from_lazy` 额外持有 `Runtime`（破坏与 `Atom::fixed` 的零运行时对称性且偏离 `D-03`）。
  - 若错了的返工后果：局部调整 `RetainedDiagnostics` 字段或 `Atom::from_lazy` 签名，成本低。

## 4. 风险清单

| 编号 | 不确定的量 | 依赖它的决定 | 消除方式与分支 | 状态 |
|---|---|---|---|---|
| R-01 | MoonBit 1.0 (`0.1.20261126`) 下 `#valtype`、`#derive(Eq, Hash, Debug)`、`defer`、错误多态 `raise?`、`&Scheduler` trait object 在 `--deny-warn` 三后端的真实兼容性 | D-01, D-04, D-05 | 立项期最小验证实验（`evidence/d0/moonbit_probe.txt`）；若某语法不支持则立即调整设计签名 | 已退休（d0 实验三后端全绿零警告） |
| R-02 | `test "panic ..."` 断言 `abort(...)` 是否在 `native`、`js`、`wasm-gc` 三后端行为一致 | D-04 | 立项期最小验证实验（`evidence/d0/panic_probe.txt`）；若某后端不支持则仅使用 `try_get() raise CoreError` 测自环 | 已退休（d0 实验三后端全绿） |
| R-03 | `RetainedDiagnostics` O(1) 增量计数与实际 Arena 槽位/邻接表状态在复杂创建、重复依赖、动态裁剪、槽位复用及递归销毁后是否存在计数漂移 | D-01, D-02 | 在 M-01 与 M-03 白盒测试中实现 `assert_diagnostics_consistent(rt)` 全表扫描对账函数；若出现漂移则在统一边增删入口（单一写者）收口修复 | 已退休（c10 验收干净克隆 86/86 + 6 项独立对抗测试三后端全绿，含 ≥100/200 动态嵌套图与 25 轮 SlotMap 高强度复用全表对账零漂移） |
| R-04 | 动态重连菱形图（某 `Computed` 重算期间新增对同波次尚未求值的另一 `Computed` 的依赖）与嵌套 `autorun`（外层销毁内层）在 Kahn 波次中是否可能出现闪烁、僵尸运行或 `dirty_in_degree` 残留 | D-04, D-05 | 在 M-02 中编写动态重连菱形、多层深菱形、外层+内层共享依赖 `autorun`、`once` 执行中自销毁专项对抗测试；若发现状态残留则修正波次重置与按需 Pull 路径 | 已退休（c9 验收干净克隆 72/72 + 6 项独立对抗测试三后端全绿，`DEF-01`–`DEF-08` 全部闭合，`M-02` 标已完成） |
| R-05 | MoonBit 1.0 多包布局下 `src/core/moon.pkg` 与 `scripts/ci.sh`（尤其是 `moon info` 生成 `src/core/pkg.generated.mbti` 后的 `git diff` 门禁）是否存在路径或包名配置陷阱 | D-01..D-06 | 在 M-01 竖切片中建立 `src/core/moon.pkg` 并首跑 `moon info && moon fmt && bash scripts/ci.sh` 实证；若路径规则有偏差按编译器报错即时调整 | 已退休（c2 验收干净克隆三后端 `bash scripts/ci.sh` 16/16 零警告通过、`.mbti` 零漂移） |

## 5. 验收契约

本任务准入分类为 **A 类**（核心目标均由确定性测试套件、精确诊断计数断言与仓库门禁 `bash scripts/ci.sh` 判定）。

### 契约 C-01（对应核心目标 1：无环 Arena、OwnerScope 与零残留诊断）

- **人口的权威来源**：`src/core/` 下全部公开与内部响应式节点/边类型（`OwnerScope`、`Atom`、`Computed`、`Effect`、自定义信号及依赖边）与 `src/core/*_wbtest.mbt` / `src/core/*_test.mbt` 全集。
- **信任基**：MoonBit 1.0 编译器（`moon check --deny-warn`）、`scripts/ci.sh` 六段门禁及 Perceus 引用计数在无强引用环时自动释放内存的语言语义。
- **未知即失败**：任何测试失败、编译警告、`.mbti` 漂移、白盒对账不一致或销毁后任一存活计数 `!= 0` 一律判失败。
- **残余容忍**（抄录自 Task 价值判断）：销毁后存活节点（Scope、Atom、Computed、Effect）与存活依赖边残留容忍为 `0`；三后端编译警告与测试失败容忍为 `0`。
- **资格化方式**：
  1. 执行 `bash scripts/ci.sh`（覆盖 `moon fmt --check`、`moon info` + `.mbti` diff、`moon check --deny-warn` 三后端、`moon test` 三后端）。
  2. 包内白盒测试断言 Arena 槽位结构无对象环、`dispose` 后闭包槽位为 `None`、SlotMap 代际递增拦截悬空句柄、`RetainedDiagnostics` O(1) 计数与全表扫描完全一致。
  3. 公开契约压测构造 ≥100 个动态嵌套 `Computed`/`autorun` 节点（含动态分支切换与多层子作用域），调用根 `OwnerScope::dispose()` 后在三后端断言 `active_scopes == 0 && active_atoms == 0 && active_computeds == 0 && active_effects == 0 && active_edges == 0`。
- **一次真实切片运行（立项基线）**：
  - 命令：`bash scripts/ci.sh`（证据：`evidence/d0/baseline_ci.txt`）。
  - 计数：通过 1（根包冒烟测试），失败 0，未知 0（`src/core/` 尚未创建，将在 M-01 首次纳入实测）。
  - 实测单位成本：门禁全跑热身 `0.43s`（冷启动约 `10–15s`）。

### 契约 C-02（对应核心目标 2：完整同步响应式原语与确定性调度）

- **人口的权威来源**：Q-01 指定的同步原语全集（`Atom`、`Computed`、`autorun`、`once`、`on_change`、`untrack`、`batch`、`Scheduler`、底层手动追踪钩子）以及只读参考 `/Users/camus/Work/axii/data0/__tests__/` 中 `atom.spec.ts`、`computed.spec.ts`、`common.spec.ts` 的全部同步核心场景。
- **信任基**：MoonBit 1.0 三后端运行时（`native`、`js`、`wasm-gc`）与 `scripts/ci.sh` 门禁。
- **未知即失败**：任一原语行为偏差、菱形闪烁/多余重算、过期依赖未裁剪、自环未拦截、嵌套 `batch` 提前刷新或异常后未刷新、或任一后端测试失败均判失败。
- **残余容忍**（抄录自 Task 价值判断）：三后端编译警告与测试失败容忍为 `0`；销毁后残留容忍为 `0`。
- **资格化方式**：
  1. `src/core/*_test.mbt` 黑盒契约测试逐项断言上述原语行为与重算次数计数不变量（菱形仅算 1 次、早期截断跳过下游、嵌套 `batch` 合并为 1 次、动态分支裁剪后旧依赖写入触发 0 次）。
  2. 确认改动范围严格限定在 `src/core/` 与 `docs/delta-core-kernel/`（`git diff --name-only origin/main -- src/` 不含 `src/core/` 以外文件）。
  3. 全量运行 `bash scripts/ci.sh` 三后端通过且零警告。
- **一次真实切片运行（立项基线）**：同 C-01（`evidence/d0/baseline_ci.txt`，通过 1 / 失败 0 / 未知 0，热身 `0.43s`）。

## 6. 圈计划

| 里程碑 | 状态 | 覆盖要求 | 前置 | 退休风险 | 进度量 | 估算圈数 |
|---|---|---|---|---|---|---|
| M-01：竖切片（Arena + OwnerScope + RetainedDiagnostics + Atom + 三后端闭环） | 已完成 | R-01, R-02, R-03, R-06(信号部分), R-07 | 无 | R-05 | 未完成里程碑数(down) / M-01 清单项剩余数(down) | 1 圈 |
| M-02：Computed 无闪烁引擎 + 副作用、嵌套 batch 与可注入 Scheduler | 已完成 | R-04, R-05, R-06(手动效应部分), R-07 | M-01 | R-04 | M-02 步剩余数(down) | 2 圈（历史估算；c8 复评按实测修正为 6 圈实现/验收 + 1 圈复评，实测于 c=9 完成） |
| M-03：语义对齐补齐 + ≥100 动态嵌套零残留压测 + 最终核验 | 已完成 | 核心目标 1, 核心目标 2, R-01..R-07 | M-02 | R-03 | M-03 清单项剩余数(down) | 1 圈（实测于 c=10 一次完成） |

### M-01：竖切片（Arena + OwnerScope + RetainedDiagnostics + Atom）
- **可观察结果**：`src/core/` 作为合法 MoonBit 子包（`fluxionlab/delta/core`）构建并生成 `src/core/pkg.generated.mbti`，提供 `Runtime`、`ScopeId`/`SignalId`/`EffectId`（`#valtype` + 代际校验）、`OwnerScope`（`create_scope`/`create_detached_scope`/`with_scope`/`pause_collect_child`/`resume_collect_child`/`without_owner`/`on_cleanup`/`dispose`）、`RetainedDiagnostics`（含白盒全表扫描对账函数）、`Atom[T]`（`new`/`new_with_eq`/`get`/`peek`/`raw`/`set`/`update`/`fixed`/`from_lazy`/`dispose`，`from_lazy` 由 c1 复评自 `lazy` 修订）及自定义信号底层钩子（`create_custom_signal`/`dispose_signal`/`track_signal`/`notify_signal`）。
- **验收命令**：`bash scripts/ci.sh`（三后端零警告全绿）+ `git diff --name-only` 边界检查。
- **量反映不了的完成条件**：`OwnerScope::dispose` 幂等性与 LIFO 清理顺序验证；SlotMap 槽位回收与旧代际句柄安全拒绝验证；`Atom::get` 在无活跃追踪帧时不产生依赖边、相等性短路不触发通知验证。
- **初始步划分**：
  - `M-01-S1`：创建 `src/core/` 包，实现 Arena/SlotMap 句柄、`OwnerScope`、`RetainedDiagnostics`、`Atom[T]` 与自定义信号底层钩子，编写白盒对账测试与黑盒契约测试，运行 `moon info && moon fmt && bash scripts/ci.sh`，提交检查点并标 `待审`。

### M-02：Computed 拓扑无闪烁引擎 + 副作用、嵌套 batch 与可注入 Scheduler
- **可观察结果**：`src/core/` 完整支持 `Computed[T]`（自动依赖追踪、动态分支裁剪、自环检测 `CoreError::CyclicDependency`、多层菱形无闪烁 Kahn 拓扑求值 + 按需 Pull + 早期截断、`on_cleanup`、幂等销毁、自定义延迟 `Scheduler`）、`autorun`（含嵌套子作用域自动销毁重建与非托管子作用域）、`once`（条件满足同步自动销毁 + 手动停止）、`on_change`、`untrack`（嵌套安全）、嵌套与错误安全 `batch`、`Scheduler` Trait（`SyncScheduler` + `QueueScheduler`）及 `create_manual_effect`/`manual_track`/`clear_effect_deps` 底层钩子。
- **验收命令**：`bash scripts/ci.sh`（三后端零警告全绿）。
- **量反映不了的完成条件**：静态/深菱形/动态重连菱形重算次数精确等于 1 且无中间闪烁；早期截断使下游重算次数为 0；外层 `autorun` 重跑先销毁旧内层且旧内层 0 次僵尸运行；`batch` 回调抛错后仍正确退出并刷新；自定义 `QueueScheduler` 延迟执行直到显式 `flush()`。
- **有界收敛口径（c8 运行期复评定界，不放宽核心目标 1/2 与 R-04..R-07）**：`M-02` 验收对抗边界收敛为五个确定维度：① `R-04` 全部 `Computed` 语义；② `R-05` 全部副作用/事务/调度语义与 `R-06` 手动效应钩子；③ 已识别的 8 类核心运行时状态机不变量（`DEF-01`–`DEF-08`，其中 `DEF-08` 结构性闭合同步 `Computed` 清理期自重入、`QueueScheduler::flush()` 重入守卫以及任意外部 `Scheduler` 同节点执行期重入，保证 `eval_scope` 永不覆写泄漏且不以过期外层帧覆写值/依赖）；④ 全部节点销毁后 `RetainedDiagnostics::is_clean() == true` 且运行期 `assert_diagnostics_consistent(rt)` 全绿；⑤ `bash scripts/ci.sh` 三后端零警告全绿与 `src/core/` 目录边界。上述五维度在干净克隆全部通过且未发现新的真实内存残留或违背 `R-04`/`R-05`/`R-06` 契约的缺陷时，即刻将 `M-02` 标为 `已完成` 并退休 `R-04`，转入 `M-03-S1`（不再为开放构造的极端合成用法无限期滞留 `M-02`；非阻塞开放建议按概念 8 登记跟踪）。
- **初始步划分**：
  - `M-02-S1`：实现 `Computed[T]` 完整引擎（两阶段标记 + Kahn 拓扑波次 + 按需 Pull + 早期截断 + 动态依赖裁剪 + 自环检测 + `on_cleanup` + `Scheduler` Trait 与 `SyncScheduler`/`QueueScheduler`）及对应白盒/黑盒测试，通过 `bash scripts/ci.sh` 并提交检查点。
  - `M-02-S2`：实现 `autorun`、`once`、`on_change`、`untrack`、嵌套错误安全 `batch` 及 Q-02 手动效应底层钩子，补全对应契约测试与白盒对账，通过 `bash scripts/ci.sh`，提交检查点并标 `待审`。

### M-03：语义对齐补齐 + ≥100 动态嵌套零残留压力验收
- **可观察结果**：逐项核对只读参考 `atom.spec.ts`、`computed.spec.ts`、`common.spec.ts` 的全部同步核心用例均在 `src/core/` 拥有等价 MoonBit 契约测试；构建包含 ≥100 个动态嵌套 `Computed`/`autorun`（含多层子作用域、动态条件切换、嵌套 `batch`、显式部分提前销毁）的压力图，验证根 `OwnerScope::dispose()` 后三后端下 `RetainedDiagnostics` 全部存活计数（Scope/Atom/Computed/Effect/Edges）均为 `0` 且白盒 Arena 槽位全表扫描无任何残留闭包或边；退休 `R-03`。
- **验收命令**：`bash scripts/ci.sh`（三后端零警告全绿）+ `git diff --name-only origin/main -- src/` 仅含 `src/core/`。
- **量反映不了的完成条件**：`pkg.generated.mbti` 接口整洁无内部实现泄漏；所有核心目标 1、2 与编号要求 R-01..R-07 逐条可核对成立。
- **初始步划分**：
  - `M-03-S1`：对照三份参考 spec 补齐遗漏边界用例，编写 ≥100 动态嵌套图销毁零残留压测与槽位高强度复用白盒测试，核验 `.mbti` 与目录边界，全量运行 `bash scripts/ci.sh`，提交检查点并标 `待审`。

## 7. 估算与硬预算

- **预计总圈数 `C = 11`（历史估算：`4` -> `5` [c1 复评] -> `11` [c8 复评按实测修正]）**：
  - 实测单位成本（基于 `c=1`–`c=7` 真实墙钟数据）：
    - 工作者实现/修复步：6 步实测墙钟分别为 `10m`（`M-01-S1`）、`14m`（`M-02-S1`）、`8m`（`c4` 修复）、`10m`（`c5` 修复）、`21m`（`M-02-S2`）、`7m`（`c7` 修复），均值约 `11.7 分钟/步`（定向缺陷修复步均值约 `8.3 分钟/步`）；
    - 独立验收者：6 圈实测墙钟分别为 `3m`（`c2`）、`9m`（`c3`）、`9m`（`c4`）、`8m`（`c5`）、`11m`（`c6`）、约 `9m`（`c7` 含 62/62 门禁与 9 项对抗），均值约 `8.2 分钟/圈`（`bash scripts/ci.sh` 热身 `<1s`、干净克隆冷启动约 `10–15s`）；
    - 运行期独立复评：`c1` 实测 `3m`，`c8` 约 `5m`，复评频次 `2/8`。
  - 修正依据：截至 `c=8` 复评结束已消耗 `8` 圈（`c=1` 保留字复评、`c=2` `M-01` 一次通过、`c=3`–`c=7` `M-02` 5 圈、`c=8` 本次复评）。立项原估算 `C = 4` 与 `c1` 修正 `C = 5` 未计入核心响应式状态机在深度对抗审查下的返工系数；当前 `M-02` 全部原语已实现并通过 62/62 三后端测试，仅剩 `DEF-08` 结构性重入保护收口（预计 `c=9` 1 圈放行 `M-02` 并退休 `R-04`），随后 `M-03-S1` 完成三份 spec 语义对齐补齐、≥100 动态嵌套零残留压测与最终核验（预计 `c=10` 1 圈，另留 `1` 圈安全缓冲防终验小修，总计 `8 + 1 + 1 + 1 = 11` 圈）。
  - 下一次核对点：`M-02` 验收（`c=9`）完成后，核对 `M-02` 是否如期关闭及 `M-03-S1` 是否可在 `c=10` 一次收敛。
- **硬预算**：
  - 付费验证上限：`0 美元`（来源：Task 价值判断；已用量：`0 美元`）。
  - 外部网络/付费服务调用：`0 次`（已用量：`0 次`）。
