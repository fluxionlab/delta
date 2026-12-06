```text
status: 已完成
design-round: 1/3
cycle: 3/5
current-milestone: M-03
milestones: 3/3
risks: 5/5
progress: M-03 清单项剩余数(down): 3, 2, 1 || 4, 0
reentries: 0
next-step: 已完成：M-01..M-03 全部通过且 origin/main 干净克隆全量门禁全绿，交主 agent 补充运行记录终态总结、同步记录提交到 main 并执行队列接力
```

# 设计文档：`delta-map-and-set`

## 1. 背景与基线

- **任务目标**：在隔离 worktree `/Users/camus/Work/fluxionlab/delta-map-and-set`（分支 `delta-map-and-set`）上，交付独立子包 `src/map/`（`fluxionlab/delta/map`）的增量响应式映射 `RxMap[K, V]` 与 `src/set/`（`fluxionlab/delta/set`）的增量响应式集合 `RxSet[T]` 及全套增量集合代数，严格满足并行目录隔离边界，并经 PR 合入 `main` 且在 `origin/main` 干净克隆上通过 `bash scripts/ci.sh` 核验。
- **既有基础设施基线**：
  - Git revision：`9bad4b5db14ac61926de91850463fb48cc3ee0ce`（分支 `delta-map-and-set`，工作区除本任务新建 `docs/delta-map-and-set/` 外洁净）。
  - 基线门禁 `bash scripts/ci.sh` 六段全绿：`moon fmt --check` 通过、`.mbti` 零漂移、`moon check --deny-warn` 三后端零警告、`moon test` 在 `native` / `js` / `wasm-gc` 均 `189/189 passed`（实测墙钟约 `4.7s`；证据：`docs/delta-map-and-set/evidence/d0/baseline_ci.txt`）。
  - 既有上游子包契约：
    - `src/core/pkg.generated.mbti`：`Runtime`、`OwnerScope`（`with_scope`、`on_cleanup`、`dispose`、`without_owner`、`pause_collect_child`）、`Atom[T]`、`Computed[T]`（`new_with_options` 在 `dispose_signal` 时先置 `alive = false` 再销毁 `eval_scope`）、`autorun`、`batch`、`untrack`、`RetainedDiagnostics::is_clean()`。
    - `src/patch/pkg.generated.mbti`：已定义 `MapPatch[K, V]`（`Add`、`Update`、`Delete`、`Replace`、`Clear`）、`SetPatch[T]`（`Add`、`Delete`、`Replace`）、`PatchChannel[P]`、`PatchableComputed[T, P]`、`PatchTrackContext[P]`、`PatchOutcome[T]`、`PatchApplyResult`。
    - `src/list/pkg.generated.mbti`：已提供 `RxList[T]`、`RxList::derived[T, P]`、`RxListWriter[T]`、`RxList::length() -> @core.Atom[Int32]`。
  - 只读外部参考：`/Users/camus/Work/axii/data0/src/RxMap.ts`、`RxSet.ts` 及 `__tests__/rxMap.spec.ts`、`rxSet.spec.ts`（基线 `git status` 核对洁净，全程只读不改）。

## 2. 目标与完成定义

### 核心目标与编号要求对应表

| 项 | 对应 Task 要求 | 确立方式 |
|---|---|---|
| 核心目标 1 | `RxMap[K, V]`（`src/map/`） | 验收契约 `C-01`：`src/map/` 白盒/黑盒测试在三后端全绿（含单键精准唤醒 0 误触、临时 `autorun` 首读 `keys`/`values`/`entries`/`size` 存活回归、`rxMap.spec.ts` 对齐及销毁 `RetainedDiagnostics::is_clean() == true`） |
| 核心目标 2 | `RxSet[T]` 与集合代数（`src/set/`） | 验收契约 `C-02`：`src/set/` 白盒/黑盒测试在三后端全绿（含 `has(v)` 无关元素 0 误触、`to_list()`/`size()` 归属自身作用域、4 个集合代数算子与 3 个布尔断言增量更新且 `compute` 仅首跑 1 次、`rxSet.spec.ts` 对齐及销毁 `RetainedDiagnostics::is_clean() == true`） |
| 核心目标 3 | 三后端门禁、隔离边界与合入 `main` | 验收契约 `C-03`：`bash scripts/ci.sh` 六段全绿、`git diff --name-only origin/main -- src/` 严格仅含 `src/map/` 与 `src/set/`、`/Users/camus/Work/axii/data0` 零修改、PR 合入 `main` 后在 `origin/main` 干净克隆运行 `bash scripts/ci.sh` 全绿 |
| `R-01` | 承重：核心目标 1（`RxMap` 构造/派生/变更与 `MapPatch`） | `M-01` `src/map/` 契约测试与白盒测试三后端通过 |
| `R-02` | 承重：核心目标 1（单键追踪、全表追踪、自身作用域惰性视图） | `M-01` 单键零误触测试、`each`/`to_array` 不分配 `key_sigs` 白盒断言、`autorun` 存活正负回归测试与零残留断言 |
| `R-03` | 承重：核心目标 2（`RxSet` 构造/派生/变更、`has`/`size`/`to_list`） | `M-02` `src/set/` 契约测试与白盒测试三后端通过 |
| `R-04` | 承重：核心目标 2（4 个增量集合代数与 3 个布尔关系断言） | `M-02` 增量 `SetPatch`/阶段断言、`compute` 计数 = 1 断言、动态增删与独立/作用域销毁零残留断言 |
| `R-05` | 承重：核心目标 1、2（规格对齐、脱离路径与 ≥100 节点零残留压测） | `M-01`/`M-02` 规格测试 + `M-03` 跨包规格核查与 ≥100 节点动态嵌套图压测三后端全绿 |
| `R-06` | 承重：核心目标 3（并行 worktree 强隔离边界） | 每圈验收在干净克隆核对 `git diff --name-only origin/main -- src/` 仅含 `src/map/`、`src/set/` 且 `data0` 零改动 |
| `R-07` | 承重：核心目标 3（`.mbti` 清晰就绪与 PR 合入 `main` 核验） | `M-03` 外部下游契约编译探针 + `git merge origin/main` + `gh pr create --fill` + `gh pr merge --merge` + `origin/main` 干净克隆 `bash scripts/ci.sh` 全绿 |

**完成定义**：核心目标 1、2、3 的验收契约 `C-01`、`C-02`、`C-03` 全部通过，风险 `R-01`–`R-05` 全部 `已退休`，里程碑 `M-01`–`M-03` 全部 `已完成`，且 `origin/main` 干净克隆上 `bash scripts/ci.sh` 六段全绿。

## 3. 决定登记

- **D-01（`RxMap[K, V]` 存储、内置自定义判等与只读派生写入句柄）**
  - **结论**：`RxMap[K, V]` 底层使用 MoonBit 内建 `Map[K, V]`（`K : Hash + Eq`，保持插入顺序），结构体内置 `priv eq : (V, V) -> Bool`。提供具名构造器 `new` / `empty`（要求 `V : Eq`）、`new_with_eq` / `empty_with_eq`（任意 `V`）、`derived` / `derived_with_eq`（搭配只读写入句柄 `RxMapWriter[K, V]` 与 `force_recompute()`，对齐 `RxList::derived` / `RxListWriter[T]`）。所有读写与变更方法仅约束 `K : Hash + Eq`，不强加 `V : Eq`。外部对只读派生 `RxMap` 调用变更方法中止于 `"Cannot mutate read-only derived RxMap"`。`set` 在 `(self.eq)(old, next)` 为真时短路；`delete`/`clear`/`replace` 在无实际差异时短路；`replace` 对输入数组按 last-wins 去重后精确产出 `MapPatch::Replace(added~, updated~, deleted~)`；全部变更包裹于 `rt.batch`。
  - **理由**：下游 `Q-06` 的 `group_by` 需要构造 `RxMap[K, RxList[T]]`，而 `RxList[T]` 不实现 `Eq`；把 `eq` 存进容器结构体既保证常规 `V : Eq` 零样板，又彻底解除 `Q-06` 阻塞。
  - **证据位置**：`src/list/pkg.generated.mbti`（`RxList` 无 `Eq`）、`src/core/atom.mbt`（`Atom::new_with_eq` 同款模式）、`docs/delta-map-and-set/evidence/d0/d0_experiments.txt`（`exp1` 三后端验证 `Map` 插入顺序与 `Int`/`Int32` 兼容）。
  - **被否替代方案**：在 `RxMap::set`/`replace` 方法上硬加 `V : Eq` 约束（将导致 `Q-06` 无法存储 `RxList[T]` 值）。
  - **错则返工后果**：若签名遗漏 `*_with_eq` 或误加 `V : Eq`，将在 `Q-06` 引起跨包 `.mbti` 破坏性变更。

- **D-02（`RxMap[K, V]` 单键追踪与 `own_scope` 惰性派生视图）**
  - **结论**：
    1. `get(key) -> V?` 与 `has(key) -> Bool` 仅在 `rt.is_tracking() && self.is_alive()` 时于 `self.own_scope.with_scope` 内惰性分配并追踪 `key_sigs[key]`；支持追踪尚不存在的键并在后续写入该键时精准唤醒；修改键 B 不通知键 A 的信号。
    2. `to_array() -> Array[(K, V)]` 与 `each((K, V) -> Unit)` 仅追踪 `iterate_sig`，绝不批量分配 `key_sigs`；无追踪读取提供 `peek_get`、`peek_has`、`peek_size`、`peek_keys`、`peek_values`、`peek_entries`。
    3. `keys() -> @list.RxList[K]`、`values() -> @list.RxList[V]`、`entries() -> @list.RxList[(K, V)]`、`size() -> @core.Atom[Int32]` 均在首次访问时于 `rt.untrack(fn() { own_scope.with_scope(...) })` 中惰性创建并缓存于 `RxMap`；若缓存句柄已被外部显式 `dispose` 且 `RxMap` 仍存活则按需重建；若 `RxMap` 已销毁，`size()` 返回 `@core.Atom::fixed(self.data.length())`，`keys`/`values`/`entries` 返回已有已销毁视图或立即销毁的快照 `RxList`（0 活跃 Arena 槽位）。
    4. `keys`/`values`/`entries` 直接由 `@list.RxList::derived` 订阅 `self.patch_channel` 增量维护，内部维护私有键序 `keys_order : Array[K]` 并**严格只依据 `MapPatch` 载荷**应用增量更新（`Add` -> `push`；`Update` -> `keys` 空操作零通知、`values`/`entries` `set(idx, ...)`；`Delete` -> `splice(idx, 1)`；`Clear` -> `clear()`；`Replace` -> 依据 `deleted`/`updated`/`added` 更新镜像并按需 `replace_data`），全程不读 live `self.data`，保证同 `batch` 内 `replace` 与后续 `set`/`delete` 组合 100% 精确且停留于 `PatchPhase::Patch`。
  - **理由**：彻底根治原 `RxMap.ts` `FIXME`（临时 `autorun` 首读后重跑误杀视图），同时无需依赖 `src/list_ops/` 且避免了同 `batch` 下读 live `self.data` 造成的重放重复元素缺陷。
  - **证据位置**：`docs/delta-map-and-set/evidence/d0/d0_experiments.txt`（`exp2a` 含正负对照、`exp2c` 三后端全绿）。
  - **被否替代方案**：在构造器内急切创建全部 4 个视图（浪费未使用视图的 Arena 槽位与订阅开销），或在 `apply_patch` 处理 `Replace` 时读 live `self.data`（同 `batch` 后接 `Add` 会导致重复元素）。
  - **错则返工后果**：视图归属错误会导致临时 `autorun` 回归失败或 `RetainedDiagnostics` 残留，需要重构视图构造路径。

- **D-03（`RxSet[T]` 存储、细粒度 `has(v)`、`own_scope` 归属 `size()`/`to_list()` 与只读派生）**
  - **结论**：`RxSet[T]`（`T : Hash + Eq`）底层使用内建 `Map[T, Unit]` 保持插入顺序，提供 `new` / `empty` / `derived[T : Hash + Eq, P]`（搭配 `RxSetWriter[T]` 与 `force_recompute()`；外部对只读派生 `RxSet` 的变更中止于 `"Cannot mutate read-only derived RxSet"`）。`add`/`delete`/`replace`/`clear` 均包裹在 `rt.batch` 中且无变化时短路：`add` 发 `SetPatch::Add(v)`、`delete` 发 `SetPatch::Delete(v)`、`replace` 与 `clear` 发 `SetPatch::Replace(added~, deleted~)`（与 `SetPatch` 三变体及 `RxSet.ts` 对齐）。`has(v) -> @core.Atom[Bool]` 惰性在 `rt.untrack(fn() { own_scope.with_scope(...) })` 分配并缓存于 `item_atoms : Map[T, @core.Atom[Bool]]`（单元素 $O(1)$ 精准触发，修改无关元素 0 误触；已销毁集合返回 `@core.Atom::fixed(...)`）。`size() -> @core.Atom[Int32]` 与 `to_list() -> @list.RxList[T]` 同样绑定于 `self.own_scope` 惰性初始化（符合项目画像第 2 节要求），其中 `to_list()` 严格依据 `SetPatch` 载荷增量更新。`to_array`/`each` 仅追踪 `iterate_sig` 不分配 `item_atoms`；无追踪读取提供 `peek_has`、`peek_size`、`peek_array`。
  - **理由**：将原 `RxSet.ts` 中粗粒度追踪 `ITERATE_KEY` 的 `has(v)` 升级为单元素精准 `Atom[Bool]`，并为 `size()` 与 `to_list()` 提供与 `RxMap` 一致的 `own_scope` 存活保证与零残留销毁。
  - **证据位置**：`docs/agent-project-profile.md` 第 2 节、`docs/delta-map-and-set/evidence/d0/d0_experiments.txt`（`exp1`、`exp2a`、`exp2c`）。
  - **被否替代方案**：每次 `has(v)` 新建追踪 `iterate_sig` 的 `Computed`（导致任何无关元素增删都唤醒所有 `has(v)`，且每次调用重复占槽）。
  - **错则返工后果**：若 `has(v)` 仍追踪全表信号，下游 `Q-06` `create_selection` 性能与本任务单元素精准唤醒断言均会失败。

- **D-04（增量集合代数算子：触及元素对账协议）**
  - **结论**：`union`、`intersection`、`difference`、`symmetric_difference` 先校验 `physical_equal(self.rt, other.rt)`（跨 `Runtime` 中止于 `"RxSet belongs to a different Runtime"`），再通过 `RxSet::derived` 订阅双上游 `patch_channel`（经私有 `DualSetPatch[T]` 映射，不暴露到 `.mbti`）。`apply_patch` 收集本批 `patches` 中出现的所有去重候选元素 `touched : Array[T]`，仅对每个 `x in touched` 以 $O(1)$ 查询 `(self.peek_has(x), other.peek_has(x))` 计算目标布尔真值（`union`: `a || b`、`intersection`: `a && b`、`difference`: `a && !b`、`symmetric_difference`: `a != b`）并与 `writer.peek_has(x)` 对账。
  - **理由**：时间复杂度严格 $O(|\Delta|)$，全程停留于 `PatchPhase::Patch`（`compute` 仅首跑 1 次），零遍历全集；同时消除同 `batch` 内双源交错变更时的冗余虚假 Patch，天然兼容自运算（如 `s.difference(s)`）并精确保持 `rxSet.spec.ts` 插入顺序。
  - **证据位置**：`src/patch/computed.mbt`（`PatchTrackContext::track_channel` 支持双通道异构映射）、`/Users/camus/Work/axii/data0/__tests__/rxSet.spec.ts`（全部集合代数断言）。
  - **被否替代方案**：逐条重放 `RxSet.ts` 的 `if (source === base) ...` 分支（在同 `batch` 双源同增或先增后删时会发射冗余 `Add`+`Delete` 抖动）。
  - **错则返工后果**：若不采用触及元素对账，同 `batch` 多源交互测试会出现多余通知或顺序漂移。

- **D-05（响应式布尔关系断言：`Computed[Bool]` + 深度对齐 `wrapper_scope -> pad_scope` 托管增量 `PatchableComputed`）**
  - **结论**：`is_subset_of(other) -> @core.Computed[Bool]`、`is_superset_of(other) -> @core.Computed[Bool]`（委托 `other.is_subset_of(self)`）、`is_disjoint_from(other) -> @core.Computed[Bool]` 校验同 `Runtime` 后，统一采用「调用方作用域继承 `wrapper_scope -> pad_scope` + 托管增量 `PatchableComputed[Bool, DualSetPatch[T]]` + 外层 `@core.Computed[Bool]`」模式：
    1. 在构造断言时于调用方当前上下文创建 `wrapper_scope = rt.create_scope()`（位于 `OwnerScope` 时继承调用方深度 `D+1`，位于 `without_owner` 或 `pause_collect_child()` 时脱离为深度 `0`），再在 `rt.untrack(fn() { wrapper_scope.with_scope(...) })` 内创建一层 `pad_scope = rt.create_scope()` 并于 `pad_scope.with_scope` 内急切构造增量 `PatchableComputed[Bool, DualSetPatch[T]]`（维护交集缓存 `overlap : Map[T, Unit]`，每批仅对 `touched` 候选元素以 $O(|\Delta|)$ 更新；布尔未翻转时返回 `PatchOutcome::Unchanged` 零下游唤醒）。
    2. 该层次使托管 `inner_pc` 的 `driver_inner` 处于深度 `D+5`（调用方在深度 `D` 的 `OwnerScope` 内，严格大于同作用域派生 `RxSet` 的深度 `D+4`）或深度 `4`（调用方在 `without_owner` / `pause_collect_child` 时，等于根作用域派生 `RxSet` 的深度 `4` 且 `creation_seq` 严格靠后），彻底消除同作用域及脱离路径下的深度倒置闪烁（覆盖 `is_subset_of`、`is_superset_of`、`is_disjoint_from` 全同类）。
    3. 外层 `@core.Computed::new_with_options` 读取 `inner_pc.get()`，并在 `ctx.on_cleanup` 中检查 `!rt.is_signal_alive(cid)` 时调用 `wrapper_scope.dispose()`（并清空 `pc_ref`），确保四类生命周期路径——`OwnerScope` 内提前 `pred.dispose()`、`OwnerScope::dispose()`、`without_owner` 独立 `pred.dispose()`、以及 `pause_collect_child()` 脱离存活后 `pred.dispose()`——均 100% 归零且不暴露可写 `.set()` 或内部 `DualSetPatch[T]` 到 `.mbti`。
  - **理由**：彻底闭合 `B-01` 的深度倒置闪烁，同时保留只读 `@core.Computed[Bool]` 类型、增量 $O(|\Delta|)$ 复杂度与四类生命周期下独立 `pred.dispose()` 零残留保证。
  - **证据位置**：`src/core/runtime.mbt#L745-L816,L1638-L1656`（`dispose_signal` 清理顺序与 Phase 3 `(scope_depth, creation_seq)` 排序）、`docs/delta-map-and-set/evidence/d1/d1_experiments.txt`（`d1_exp1`–`d1_exp4` 三后端 `-v` 全绿，含 `B-01` 精确菱形复现负向对照与四类生命周期零残留验证）。
  - **被否替代方案**：1）在 `rt.without_owner` 中直接创建 `inner_pc`（`d1_exp2` 已证实在同作用域派生 `RxSet` 菱形批处理下因深度 `2 < 4` 触发 `[true, false, true]` 闪烁）；2）在调用方作用域内平级创建 `intersection` `RxSet` + `Computed`（独立调用 `pred.dispose()` 时无法回收 `intersection`，产生 Arena 泄漏）。
  - **错则返工后果**：若 `inner_pc` 深度低于上游派生 `RxSet` 或缺少 `wrapper_scope.dispose()` 级联释放，将触发同批菱形闪烁或独立销毁残留。

- **D-06（并行 worktree 强隔离与主干合入协议）**
  - **结论**：产品代码严格限定在 `src/map/` 与 `src/set/`（两者 `moon.pkg` 仅导入 `fluxionlab/delta/core`、`fluxionlab/delta/patch`、`fluxionlab/delta/list`），绝不触碰 `src/core/`、`src/patch/`、`src/list/`、`src/moon.pkg`、根包 `src/delta.mbt` 或 `/Users/camus/Work/axii/data0`。检查点提交推送至 `origin delta-map-and-set`；`M-03` 阶段先 `git merge origin/main`（禁止 rebase），本地全绿 `bash scripts/ci.sh` 后推送并经 `gh pr create --fill` 与 `gh pr merge --merge` 合入 `main`，再由验收者在 `origin/main` 干净克隆独立核验。
  - **理由**：与并发运行的 `Q-03`（`src/list_ops/`）及 `Q-05`（`src/time/`）保持文件零重叠、合并零冲突。
  - **证据位置**：任务文件 `R-06`、`R-07` 与「任务特定说明」。
  - **被否替代方案**：在根包 `src/delta.mbt` 提前重导出或直接在 `main` 推送（违反 `R-06` 并会导致与 `Q-03`/`Q-05` 冲突）。
  - **错则返工后果**：触碰范围外文件会被验收者直接判阻塞退回并在合并 `main` 时引发 `.mbti` 冲突。

## 4. 风险清单

| 编号 | 状态 | 不确定的量 | 依赖它的决定 | 消除方式与分支 |
|---|---|---|---|---|
| `R-01` | `已退休` | MoonBit 1.0 `Map[K, V]` / `Map[T, Unit]` 在三后端的插入顺序语义及 `Int`/`Int32` 签名兼容性 | `D-01`、`D-03` | 立项期义务：已在 d0 干净克隆探针 `exp1` 实测通过 `native`/`js`/`wasm-gc` 三后端 `--deny-warn` 与测试（证据：`evidence/d0/d0_experiments.txt`）。 |
| `R-02` | `已退休` | `own_scope` 惰性派生视图跨 `autorun` 重跑/销毁存活机制、`Computed[Bool]` + `wrapper_scope -> pad_scope` 托管 `PatchableComputed` 零闪烁与四类生命周期零残留机制、以及已销毁 `RxList` 快照零活跃槽位机制 | `D-02`、`D-03`、`D-05` | 立项期义务：已在 d0 干净克隆探针 `exp2a`/`exp2b`/`exp2c` 与 d1 干净克隆探针 `d1_exp1`–`d1_exp4`（含 `B-01` 精确菱形负向对照与四类生命周期验证）三后端完成正负对照实测全绿（证据：`evidence/d0/d0_experiments.txt`、`evidence/d1/d1_experiments.txt`）。 |
| `R-03` | `已退休` | `RxMap[K, V]` 在同 `batch` 混合 `replace` + `set`/`delete`/`clear`、`pause_collect_child`、重入修改/销毁与派生链下是否存在视图键序错位、无关键误触或 Arena 残留 | `D-01`、`D-02` | 已于 `c=1`（`M-01`，提交 `e1caf1b`）干净克隆三后端全量复验 + 5 项独立对抗探针（`26/26 passed`、`RetainedDiagnostics::is_clean() == true`）退休。 |
| `R-04` | `已退休` | `RxSet[T]` 集合代数（双源同 `batch` 交错变更、链式/菱形派生、自运算）与 3 个布尔断言（独立/作用域销毁、脱离路径、已销毁源集合）是否保持严格 $O(|\Delta|)$ 且零残留 | `D-03`、`D-04`、`D-05` | 已于 `c=2`（`M-02`，提交 `d922415`）干净克隆三后端全量复验（`32/32`）+ 6 项独立对抗探针（`38/38 passed`、`RetainedDiagnostics::is_clean() == true`）退休。 |
| `R-05` | `已退休` | 合并并行合入的 `origin/main`（如 `Q-03`、`Q-05`）后的集成兼容性，以及 `src/map`/`src/set` 的 `.mbti` 对下游 `Q-06`（`RxMap[K, RxList[T]]`、`RxSet` 选区联动）的完备性 | `D-01`、`D-06` | 已于 `c=3`（`M-03`）在 PR #2 合入后的 `origin/main`（`d92d0b18a9f779e562233083103dddf5f2a045a8`）独立干净克隆上运行 `bash scripts/ci.sh` 六段全绿（三后端 `325/325 passed`，含并发主干 `src/time/` 零冲突零退化）及自建独立外部 `Q-06`/`Q-07`+`RxTime` 全栈探针（三后端 `--deny-warn` `2/2 passed`、≥150 活跃节点零残留）退休。 |

## 5. 验收契约

### `C-01`（对应核心目标 1：`src/map/` `RxMap[K, V]`）

- **类别**：A 类确定性契约。
- **人口的权威来源**：`src/map/` 全部 `.mbt` 源码、生成的 `src/map/pkg.generated.mbti`、`src/map/*_test.mbt`、`src/map/*_wbtest.mbt`，以及只读规格参考 `/Users/camus/Work/axii/data0/__tests__/rxMap.spec.ts` 全部同步行为场景。
- **信任基**：MoonBit 1.0 编译器与三后端测试运行器（`native`/`js`/`wasm-gc`）、仓库既定门禁 `scripts/ci.sh`、已完成并通过门禁的 `src/core/` `RetainedDiagnostics` 与 `src/patch/` / `src/list/`。
- **未知即失败**：任一后端编译警告、测试失败、`.mbti` 漂移、或 `RetainedDiagnostics::is_clean() == false` 均直接判失败。
- **残余容忍**（抄录自 Task）：销毁后存活节点与依赖边残留容忍 `0`；非相关键误触发容忍 `0`；三后端编译警告与 `.mbti` 未提交漂移容忍 `0`。
- **资格化方式**：每步提交前做正向 + 负向对照（在真实实现中注入至少 3 项定向变异，如去掉 `own_scope.with_scope`、单键 `set` 误广播全部 `key_sigs`、省略相等值短路，确认对应契约测试如期变红，还原后全绿）。
- **命令清单与预期**：
  - `moon test -p fluxionlab/delta/map --target native`（全绿，含白盒/黑盒测试与零残留断言）
  - `moon test -p fluxionlab/delta/map --target js`（全绿）
  - `moon test -p fluxionlab/delta/map --target wasm-gc`（全绿）
  - `bash scripts/ci.sh`（六段全绿，零警告）
- **立项真实切片运行**：基线 `9bad4b5` `bash scripts/ci.sh` 三后端 `189/189 passed`（实测墙钟 `4.7s`）；d0 探针 `exp1` + `exp2a` + `exp2c` 在干净克隆三后端 `4/4 passed`（含 `autorun` 误杀负向对照，实测墙钟 `~2s`，证据：`evidence/d0/baseline_ci.txt`、`evidence/d0/d0_experiments.txt`）。

### `C-02`（对应核心目标 2：`src/set/` `RxSet[T]` 与集合代数）

- **类别**：A 类确定性契约。
- **人口的权威来源**：`src/set/` 全部 `.mbt` 源码、生成的 `src/set/pkg.generated.mbti`、`src/set/*_test.mbt`、`src/set/*_wbtest.mbt`，以及只读规格参考 `/Users/camus/Work/axii/data0/__tests__/rxSet.spec.ts` 全部同步行为场景。
- **信任基**：MoonBit 1.0 编译器与三后端测试运行器、仓库门禁 `scripts/ci.sh`、`src/core/` `RetainedDiagnostics`、`src/patch/` 与 `src/list/`。
- **未知即失败**：任一后端编译警告、测试失败、集合代数出现回退重算或冗余 Patch、或 `RetainedDiagnostics::is_clean() == false` 均直接判失败。
- **残余容忍**（抄录自 Task）：销毁后存活节点与依赖边残留容忍 `0`；非相关元素误触发与集合代数伪增量全量重算容忍 `0`；三后端编译警告与 `.mbti` 未提交漂移容忍 `0`。
- **资格化方式**：每步提交前做正向 + 负向对照（在真实实现中注入至少 3 项定向变异，如省略 `is_subset_of` 的 `ctx.on_cleanup` 释放、集合代数返回 `FallbackFullRecompute`、`has(v)` 广播无关元素，确认对应契约测试如期变红，还原后全绿）。
- **命令清单与预期**：
  - `moon test -p fluxionlab/delta/set --target native`（全绿）
  - `moon test -p fluxionlab/delta/set --target js`（全绿）
  - `moon test -p fluxionlab/delta/set --target wasm-gc`（全绿）
  - `bash scripts/ci.sh`（六段全绿，零警告）
- **立项真实切片运行**：基线 `9bad4b5` `bash scripts/ci.sh` 三后端 `189/189 passed`（`4.7s`）；d0 探针 `exp1` + `exp2b` + `exp2c` 在干净克隆三后端 `4/4 passed`（`~2s`）；d1 修订探针 `d1_exp1`–`d1_exp4`（含 `B-01` 精确菱形批处理正负对照、对称派生菱形、脱离/暂停路径与四类生命周期零残留）在干净克隆三后端 `-v` `4/4 passed`（`~3s`，证据：`evidence/d0/baseline_ci.txt`、`evidence/d0/d0_experiments.txt`、`evidence/d1/d1_experiments.txt`）。

### `C-03`（对应核心目标 3：门禁、并行隔离边界与主干合入）

- **类别**：A 类确定性契约。
- **人口的权威来源**：本分支相对 `origin/main` 的全部变更文件清单、只读参考仓库 `/Users/camus/Work/axii/data0` 的 `git diff`、以及 PR 合入后的 `origin/main` 干净克隆全量仓库树。
- **信任基**：Git、`gh` CLI、仓库门禁 `scripts/ci.sh`。
- **未知即失败**：`src/` 下出现 `src/map/` 与 `src/set/` 之外的任何修改、`/Users/camus/Work/axii/data0` 有任何改动、PR 未合入 `main`、或 `origin/main` 干净克隆 `bash scripts/ci.sh` 任一段失败均直接判失败。
- **残余容忍**（抄录自 Task）：范围外源码修改容忍 `0`；三后端编译警告与 `.mbti` 漂移容忍 `0`。
- **资格化方式**：每次提交及终态验收均执行确定性路径边界过滤与干净克隆全量门禁，任何越界文件或 `.mbti` 漂移立即导致命令非零退出。
- **命令清单与预期**：
  - `git diff --name-only origin/main -- src/`（输出仅包含 `src/map/*` 与 `src/set/*`）
  - `git -C /Users/camus/Work/axii/data0 diff --stat`（输出为空）
  - `bash scripts/ci.sh`（先在合并 `origin/main` 后的分支、再在 PR 合入后的 `origin/main` 干净克隆均六段全绿）
  - `git fetch origin && git merge-base --is-ancestor <pr_head_or_merge_commit> origin/main`（退出码 `0`）
- **立项真实切片运行**：基线 `9bad4b5` 边界与 `bash scripts/ci.sh` 实测通过（`4.7s`，证据：`evidence/d0/baseline_ci.txt`）。

## 6. 圈计划

### `M-01`：`src/map/` `RxMap[K, V]` 竖切片交付（状态：`已完成`）

- **可观察结果**：建成独立子包 `src/map/`（`fluxionlab/delta/map`，`moon.pkg` 仅依赖 `core`、`patch`、`list`），交付可变与只读派生 `RxMap[K, V]` / `RxMapWriter[K, V]`、精确 `MapPatch[K, V]`、细粒度单键追踪 `get`/`has`、全表追踪 `each`/`to_array`、归属自身 `OwnerScope` 的惰性增量视图 `keys()`/`values()`/`entries()`/`size()`，并通过三后端全部白盒/黑盒契约测试。
- **覆盖要求**：`R-01`、`R-02`、`R-05`（Map 部分）、`R-06`。
- **前置里程碑**：无（首个里程碑，竖切片）。
- **验收命令**：`moon test -p fluxionlab/delta/map --target native && moon test -p fluxionlab/delta/map --target js && moon test -p fluxionlab/delta/map --target wasm-gc && bash scripts/ci.sh`，加 `git diff --name-only origin/main -- src/` 边界检查。
- **退休风险**：`R-03`。
- **进度量**：`未完成里程碑数(down)`（初值 `3`）。
- **估算圈数与依据**：`1–2 圈`（参考 Q-02 `M-01`/`M-02-S1` 实测单步实现约 `10–11 分钟`、验收约 `5–7 分钟`，预留 0–1 圈缺陷收口）。
- **量反映不了的完成条件**：
  1. `set` 相等值短路、区分 `Add`/`Update`，`delete`/`clear`/`replace`（含重复键 last-wins 去重与无变化短路）精确发射 `MapPatch` 且包裹于 `batch`。
  2. 单键追踪 `get(k)` 修改键 B 时仅读取键 A 的 `Computed` 重算次数严格为 `0`；读取不存在的键后新增该键精准唤醒；`each`/`to_array` 不分配 `key_sigs`（白盒断言）。
  3. 专门回归测试证明在临时 `autorun` 内首次访问 `keys()`/`values()`/`entries()`/`size()` 后，`autorun` 多次重跑及销毁不误杀这些视图，且同 `batch` 下 `replace` + `set`/`delete` 组合无重放漂移。
  4. `RxMap::derived` / `derived_with_eq` / `RxMapWriter` / `force_recompute` 支持增量与回退，外部变更全部中止于 `"Cannot mutate read-only derived RxMap"`；`pause_collect_child`/`without_owner`/重入销毁与常规销毁后 `RetainedDiagnostics::is_clean() == true`。
  5. 检查点已推送至 `origin delta-map-and-set`，`src/` 改动仅含 `src/map/`。
- **初始步划分**：
  - `M-01-S1`：一次性交付 `src/map/` 完整源码（`moon.pkg`、`map.mbt`、`views.mbt`、`derived.mbt`、`pkg.generated.mbti`）、白盒/黑盒契约测试（含 `rxMap.spec.ts` 同步用例与 `autorun` 存活回归）、3 项真实变异自查、`bash scripts/ci.sh` 全绿并提交推送检查点、标 `M-01` 为 `待审`。

### `M-02`：`src/set/` `RxSet[T]` 与全套增量集合代数交付（状态：`已完成`）

- **可观察结果**：建成独立子包 `src/set/`（`fluxionlab/delta/set`，`moon.pkg` 仅依赖 `core`、`patch`、`list`），交付可变与只读派生 `RxSet[T]` / `RxSetWriter[T]`、细粒度 `has(v) -> Atom[Bool]`、归属自身 `OwnerScope` 的 `size()` 与增量 `to_list()`、全部 4 个增量集合代数算子（`union`/`intersection`/`difference`/`symmetric_difference`）与 3 个响应式布尔关系断言（`is_subset_of`/`is_superset_of`/`is_disjoint_from`），并通过三后端全部白盒/黑盒契约测试。
- **覆盖要求**：`R-03`、`R-04`、`R-05`（Set 部分）、`R-06`。
- **前置里程碑**：`M-01`。
- **验收命令**：`moon test -p fluxionlab/delta/set --target native && moon test -p fluxionlab/delta/set --target js && moon test -p fluxionlab/delta/set --target wasm-gc && bash scripts/ci.sh`，加 `git diff --name-only origin/main -- src/` 边界检查。
- **退休风险**：`R-04`。
- **进度量**：`未完成里程碑数(down)`（进入 `M-02` 时为 `2`）。
- **估算圈数与依据**：`1–2 圈`（结构对称于 `M-01`，预计单步实现约 `10–14 分钟`、验收约 `5–7 分钟`，预留 0–1 圈缺陷收口）。
- **量反映不了的完成条件**：
  1. `add`/`delete`/`clear`/`replace` 精确发射 `SetPatch` 且无变化短路；`has(v) -> Atom[Bool]` 修改无关元素重算次数为 `0`；`to_array`/`each` 不分配 `item_atoms`（白盒断言）；`size()`、`has(v)`、`to_list()` 在临时 `autorun` 重跑/销毁后仍存活有效。
  2. `union`/`intersection`/`difference`/`symmetric_difference` 全部严格按触及元素对账（在 100 元素集合上单元素增删仅增量触发对应 `SetPatch`、`compute` 调用次数保持 `1`、无冗余 Patch），覆盖 `rxSet.spec.ts` 全部用例、双源同 `batch` 交错变更、链式/菱形派生与自运算。
  3. `is_subset_of`/`is_superset_of`/`is_disjoint_from` 返回只读 `@core.Computed[Bool]`，动态增删翻转准确、未翻转零重算，独立 `pred.dispose()` 与外层 `OwnerScope::dispose()` 后 `RetainedDiagnostics::is_clean() == true`。
  4. `RxSet::derived` / `RxSetWriter` / `force_recompute` 外部变更中止于 `"Cannot mutate read-only derived RxSet"`；`pause_collect_child`/`without_owner`/跨 `Runtime` 校验全覆盖。
  5. 检查点已推送至 `origin delta-map-and-set`，`src/` 改动仅含 `src/map/` 与 `src/set/`。
- **初始步划分**：
  - `M-02-S1`：一次性交付 `src/set/` 完整源码（`moon.pkg`、`set.mbt`、`derived.mbt`、`algebra.mbt`、`pkg.generated.mbti`）、白盒/黑盒契约测试（含 `rxSet.spec.ts` 全量对齐、增量计数与零残留验证）、3 项真实变异自查、`bash scripts/ci.sh` 全绿并提交推送检查点、标 `M-02` 为 `待审`。

### `M-03`：规格全量收口、≥100 节点压测、`.mbti` 核查与 PR 合入 `main`（状态：`已完成`）

- **可观察结果**：完成 `rxMap.spec.ts` / `rxSet.spec.ts` 逐条规格对照报告与查漏补缺、≥100 节点跨 `RxMap`/`RxSet`/`RxList` 动态嵌套图三后端零残留压测、`.mbti` 下游 `Q-06`/`Q-07` 契约审查；合并最新 `origin/main`、通过本地 `bash scripts/ci.sh`、推送 `origin delta-map-and-set` 并经 `gh pr create --fill` 与 `gh pr merge --merge` 合入 `main`，验收者在 `origin/main` 干净克隆上运行 `bash scripts/ci.sh` 独立核验全绿。
- **覆盖要求**：`R-05`（综合与压测）、`R-06`、`R-07`。
- **前置里程碑**：`M-01`、`M-02`。
- **验收命令**：在 `origin/main` 的干净克隆上运行 `bash scripts/ci.sh`，核验 `git merge-base --is-ancestor`、`src/` 改动边界仅限 `src/map/` 与 `src/set/`、`/Users/camus/Work/axii/data0` 零修改以及下游 `Q-06` 契约外部探针通过。
- **退休风险**：`R-05`。
- **进度量**：`M-03 清单项剩余数(down)`（进入 `M-03` 时换量，初值 `4`：规格对照与压测、`.mbti` 审查、`origin/main` 合并与本地 CI、PR 合入 `main`）。
- **估算圈数与依据**：`1 圈`（参考 Q-02 `M-03-S1` 实测实现 `9 分钟` + 终态验收 `5 分钟`，叠加 `git merge origin/main` 与 `gh pr` 约 `2 分钟`）。
- **量反映不了的完成条件**：
  1. 产出 `rxMap.spec.ts` / `rxSet.spec.ts` 逐条对照证据并补齐所有同步边界缺口。
  2. 具备覆盖 ≥100 节点动态嵌套图（含 `RxMap[K, RxList[T]]`、`RxMap` 视图链、`RxSet` 集合代数与布尔断言）的三后端确定性压测，销毁后 `RetainedDiagnostics::is_clean() == true`。
  3. `src/map/pkg.generated.mbti` 与 `src/set/pkg.generated.mbti` 无内部类型泄漏、满足 `Q-06`（`group_by`/`index_by`/`create_selection`）与 `Q-07`（门面）直接依赖。
  4. 工作者已执行 `git merge origin/main`（非 rebase）、本地 `bash scripts/ci.sh` 全绿、推送 `origin delta-map-and-set`、执行 `gh pr create --fill` 并 `gh pr merge --merge` 合入 `main`；验收者在 `origin/main` 干净克隆上运行 `bash scripts/ci.sh` 六段全绿。
- **初始步划分**：
  - `M-03-S1`：完成规格对照、≥100 节点压测、`.mbti` 核查与变异自查 -> `git merge origin/main` -> `bash scripts/ci.sh` 全绿 -> 提交并推送 `origin delta-map-and-set` -> `gh pr create --fill` & `gh pr merge --merge` -> 标 `M-03` 为 `待审`。

## 7. 估算与硬预算

- **预计总圈数 `C = 5`**（历史值：无，首次估算）。
  - **依据（引用上游 Q-02 `docs/delta-patch-and-list/retro.md` 终态实测单位成本）**：
    - 功能步工作者均值 `9.5 分钟/步`，缺陷修复步均值 `2.5 分钟/步`；
    - 验收者均值 `5.5 分钟/圈`（含干净克隆 `bash scripts/ci.sh` ~`4.7s` 与独立对抗探针）；
    - 独立评审 `4 分钟/次`，运行期复评率 `0%`。
  - **各里程碑估算**：`M-01` `1–2 圈`、`M-02` `1–2 圈`、`M-03` `1 圈`，合计 `3–5 圈`，取保守估算 `C = 5`。
  - **关键假设**：`M-01` 与 `M-02` 各用 1 个功能步实现、各自最多 1 圈缺陷收口；`M-03` 合并 `origin/main` 无跨包冲突（受 `R-06` 强隔离保护）。
  - **下一次估算核对点**：`M-01` 完成时（约 `c = 1` 或 `c = 2`）核对实际圈数、单步墙钟与缺陷率。
- **硬预算（用户给定，不随估算上调）**：
  - **付费验证上限**：`0 美元`（来源：Task「价值判断」）。
  - **当前已用量**：`0 美元`（本地纯内存计算，未调用任何付费外部服务）。
