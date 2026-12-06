```text
status: 已完成
design-round: 0/3
cycle: 6/6
current-milestone: M-03
milestones: 3/3
risks: 5/5
progress: M-03 清单项剩余数(down): 3, 3, 2 || 2, 2, 1, 0 || 4, 0
reentries: 0
next-step: 已完成（全部里程碑已完成、全部风险已退休、终态全量核验通过）
```

# 设计文档：`delta-patch-and-list`（统一 Patch 协议、PatchableComputed 底座与 RxList 容器实现）

## 1. 背景与基线

- **任务来源**：队列 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md` 的 Q-02，依赖已合并完成的 Q-01（`src/core/` 无环 Arena 响应式内核）。
- **只读行为参考**：`/Users/camus/Work/axii/data0/src/computed.ts`、`RxList.ts`（前半部及 `createComputedMetas`/`destroy`）、`RxMap.ts`、`RxSet.ts` 及 `__tests__/rxList.spec.ts`（严格只读，零修改）。
- **任务开始基线**（证据：`docs/delta-patch-and-list/evidence/d0/baseline_ci.txt`）：
  - Git revision：`cf5ad27bbfc71e787f7a6e48b417513d74b686ea`（分支 `main`，与 `origin/main` 同步，工作区除新建任务目录外干净）。
  - 基线门禁 `bash scripts/ci.sh` 六段全绿：`moon fmt --check`、`.mbti` 零漂移、`moon check --deny-warn` 三后端零警告、`moon test` 三后端（`native`、`js`、`wasm-gc`）均 `86/86 passed`，增量实测墙钟 `0.25s`（冷启动约 `5s`）。
- **立项期验证实验**（证据：`docs/delta-patch-and-list/evidence/d0/d0_experiments.txt`）：
  - 在 `cf5ad27` 干净克隆 `/tmp/delta_q02_probe` 上验证了 `src/patch/` 与 `src/list/` 全部 70+ 规划公开符号在 MoonBit 1.0 `moon check --deny-warn`（`native`/`js`/`wasm-gc`）下零警告通过（验证了 `pub(all) enum` 与 `Map([])` 规范，零保留字冲突）；
  - 在真实 `src/core` Runtime 上实测验证了 `own_scope -> eval_scope (depth d+2)` 与 `driver_scope -> driver_inner (depth d+3)` 的深度分层排序机制：同一 `batch` 内并发触发 `PatchChannel` 信号与回退 `Atom` 时，回退效果严格先于主效果运行并跳过过时 `apply_patch`，`own_scope.dispose()` 后 `RetainedDiagnostics::is_clean() == true`（三后端 `1/1 passed`）；
  - 负向对照（注入 `assert_eq(1, 2)`）被 `moon test` 正确拒绝（`NEG_CONTROL_REJECTED_OK`）。

## 2. 目标与完成定义

| Task 目标 / 编号要求 | 承重 | 确立方式 |
|---|---|---|
| **核心目标 1**（`src/patch/` 强类型 Patch 协议与双阶段 `PatchableComputed`） | 核心 | 验收契约 `C-01`（`bash scripts/ci.sh` 三后端全绿 + `src/patch/` 白盒/黑盒契约与 `RetainedDiagnostics::is_clean()` 零残留断言） |
| **核心目标 2**（`src/list/` `RxList[T]` 容器、就地变更原语与细粒度读取） | 核心 | 验收契约 `C-02`（`bash scripts/ci.sh` 三后端全绿 + `src/list/` 边界索引、按索引精准触发 0 误触、快路径与零残留断言） |
| **R-01**（`ListPatch`/`ReorderInfo`/`MapPatch`/`SetPatch` ADT） | 核心目标 1 | `M-01`：`src/patch/` 类型定义、`.mbti` 导出与全变体构造/模式匹配测试 |
| **R-02**（`PatchChannel` 与双阶段 `PatchableComputed` 引擎） | 核心目标 1 | `M-01`：双阶段切换、批量合并、三种 `PatchOutcome`、回退重建依赖、`force_recompute`、自定义调度器与零残留测试 |
| **R-03**（`RxList[T]` 可变与只读派生构造器 + `RxListWriter[T]`） | 核心目标 2 | `M-02`：可变源列表、`RxList::derived`、只读写入拒绝（`test "panic ..."`）与派生 `OwnerScope` 级联销毁测试 |
| **R-04**（12 类就地变更原语、精确 `ListPatch` 与 `batch` 合并） | 核心目标 2 | `M-02`：`push`/`push_all`/`pop`/`shift`/`unshift`/`unshift_all`/`splice`/`set`/`replace_data`/`clear`/`reorder`/`reposition`/`swap`/`sort_self` 全边界与 Patch 断言 |
| **R-05**（细粒度 `at`、惰性 `length`、快路径、`each`/`to_array`/`on_change`） | 核心目标 2 | `M-02`：索引 3 修改不触发仅读索引 0 的 `Computed`、`autorun` 内首次读 `length()` 重跑存活、白盒验证追加/清空快路径 `index_sigs` 为空 |
| **R-06**（全边界/压测、三后端零警告与 `.mbti` 零漂移） | 核心目标 1、2 | `M-01`–`M-03`：每步与终态运行 `bash scripts/ci.sh`（`native`/`js`/`wasm-gc`）零警告通过，`M-03` 完成 ≥100 节点动态图零残留压测与只读 spec 对照 |
| **R-07**（目录与包边界约束） | 边界 | 每圈检查 `git diff --name-only origin/main -- src/` 仅含 `src/patch/` 与 `src/list/`，`src/core/` 与 `src/delta.mbt` 零改动，`/Users/camus/Work/axii/data0` 只读未修改 |

**完成定义**：核心目标 1、2 的验收契约 `C-01`、`C-02` 全部通过，全部编号要求 `R-01`–`R-07` 成立，风险清单 `R-01`–`R-05` 全部退休，里程碑 `M-01`–`M-03` 全部为 `已完成`。

## 3. 决定登记

### D-01：跨包 Patch ADT 采用 `pub(all) enum` 与统一 `Reorder(ReorderInfo)` 变体
- **结论**：在 `src/patch/`（`moon.pkg` 仅依赖 `fluxionlab/delta/core`）中以 `pub(all) enum` 定义 `ReorderKind`（`Reorder | Reposition | Swap | Sort`，`#derive(Eq, Debug)`）、`ListPatch[T]`（`Splice`、`SetAt`、`ReplaceAll`、`Clear`、`Reorder(ReorderInfo)`）、`MapPatch[K, V]`（`Add`、`Update`、`Delete`、`Replace`、`Clear`）与 `SetPatch[T]`（`Add`、`Delete`、`Replace`）；`ReorderInfo`（`pub struct`，公开只读字段 + `ReorderInfo::from_moves` + `new_index_of`）携带 `kind`、`moves`、`affected_range : (Int, Int)?`、`moved_count`、`old_to_new : Map[Int, Int]`、`start`、`new_start`、`limit`。
- **理由**：d0 实验证实 MoonBit 1.0 中 `pub enum` 为包外只读（导致 `[0006]` 与跨包不可构造），必须用 `pub(all) enum` 使 Q-02/Q-03/Q-04/Q-06 均可构造与穷尽匹配；`ListPatch::Reorder(ReorderInfo)` 统一承载 `reorder`/`reposition`/`swap`/`sort_self`（对齐 `data0` 单一重排通道），下游算子只需一个 `Reorder` 分支同时获取精确受影响区间与操作元数据。
- **证据位置**：`docs/delta-patch-and-list/evidence/d0/d0_experiments.txt`。
- **被否替代方案**：将 `Reposition` 和 `Swap` 拆为独立变体（会令 `sort_self` 特殊化并迫使所有下游算子重复编写三个结构相同的匹配臂）。
- **错误返工后果**：影响 `src/list/` 及下游 Q-03/Q-04/Q-06 全部模式匹配接口，须在立项期冻结（已通过 d0 实验闭合）。

### D-02：无环 `PatchChannel[P]` 与深度分层 `PatchableComputed[T, P]`（零修改 `src/core/`）
- **结论**：
  - `PatchChannel[P]` 持有 `(rt, signal_id, subs : Array[PatchSub[P]])`。订阅回调仅捕获下游叶子结构 `PendingBuffer[P]`（不持有 `Runtime` 或 `PatchableComputed` 引用）；退订清理闭包仅捕获 `(subs, token_id)`（不持有 `PatchChannel` 或 `Runtime` 引用），在 Perceus Native 下全程无强引用环。
  - `PatchableComputed[T, P]` 在调用方当前 `OwnerScope` 下创建 `own_scope`（深度 `d+1`），其下分设：
    - `eval_scope`（深度 `d+2`）：挂载全部 `PatchChannel` 退订清理、用户 `on_cleanup` 与 `track_signal_fallback`/`track_signal_with` 辅助 `manual_effect`；每次全量重算前销毁并重建；
    - `driver_scope -> driver_inner`（深度 `d+3`）：挂载唯一主 `manual_effect`（透传可选 `scheduler? : &@core.Scheduler`）；
    - `trigger_sig` 与 `output_sig`（挂靠 `own_scope`）。
- **理由**：`src/core` 按 `(scope_depth ASC, creation_seq ASC)` 冲刷 Effect；`depth(eval_scope) < depth(driver_inner)` 保证同一 `batch` 内同时触发上游 `PatchChannel` 与非 Patch 回退信号时，辅助回退 Effect 严格先于主 Effect 置 `needs_full = true`，主 Effect 跳过过时 `apply_patch` 直接执行一次全量重算；同时无需修改 `src/core/` 任何代码。
- **证据位置**：`docs/delta-patch-and-list/evidence/d0/d0_experiments.txt`、`src/core/runtime.mbt`（第 1442–1463、1638–1682、1810–1854 行）。
- **被否替代方案**：1）修改 `src/core/` 增加专用 Patchable Signal 类型（违反 Q-02 默认不改 `src/core/` 边界）；2）将主 Effect 与回退 Effect 置于同深度（会导致同批并发写入时先执行过时 `apply_patch` 再回退重算）。
- **错误返工后果**：影响 `src/patch/` 核心引擎与 `RxList::derived`；已在 d0 用真实 `src/core` 三后端实验验证成立。

### D-03：双阶段状态机、`PatchTrackContext[P]` 与 `PatchOutcome[T]` 协议
- **结论**：
  - 定义 `PatchPhase { FullRecompute; Patch }`、`PatchOutcome[T] { Applied(T); Unchanged; FallbackFullRecompute }` 与 `PatchApplyResult { Applied; FallbackFullRecompute }`（均为 `pub(all) enum`）。
  - `PatchTrackContext[P]` 提供：`track_channel(ch, map_patch)`（支持多源异构 Patch 映射）、`track_channel_same(ch)`、`track_signal_fallback(sig)`、`track_atom_fallback(atom)`、`track_computed_fallback(comp)`、`track_signal_with(sig, make_patch)`、`on_cleanup(cb)`、`scope()`、`runtime()`。
  - 构造 `PatchableComputed::new(rt, compute~, apply_patch~, on_replace?, scheduler?)` 时，在 `rt.untrack` + `eval_scope` 下执行首次 `compute(ctx)` 建图并切入 `Patch` 阶段；`apply_patch(ctx, current, patches)` 亦在 `rt.untrack` + 当前 `eval_scope` 下执行（允许增量追加新依赖与子作用域）；返回 `Applied(next)` 更新值并通知 `output_sig`，返回 `Unchanged` 短路，返回 `FallbackFullRecompute`（或 `needs_full == true`、或 `force_recompute()`）则清空待处理队列、销毁旧 `eval_scope`、`clear_effect_deps` 并重追踪 `trigger_sig`、重建 `eval_scope` 执行 `compute`、更新值并调用 `on_replace`、通知 `output_sig` 后返回 `Patch` 阶段。
  - `PatchChannel::on_patch(handler)` 创建挂靠调用方当前 `OwnerScope` 的批合并监听（底层以 `manual_effect` + 退订清理实现，销毁后 `subscriber_count()` 归零且零残留）。
- **理由**：覆盖单源派生（`map`/`filter`/`to_sorted`）、多源同构派生（`concat`/`union`）、多源异构派生（`create_selection` 同时监听 `RxList` 与 `Atom`/`RxSet`）及标量回退聚合（`reduce_to_atom`）。
- **证据位置**：`/Users/camus/Work/axii/data0/src/computed.ts`（第 86–164、368–517 行）及 `prompt/delta.md` Q-02/Q-03/Q-04/Q-06 需求。
- **被否替代方案**：仅支持单源 `ListPatch` 专用接口（无法服务 Q-04 `MapPatch`/`SetPatch` 与 Q-06 多源 `create_selection`）。
- **错误返工后果**：Q-03/Q-04/Q-06 并行 worktree 无法直接基于 `src/patch/` 实现派生算子，须一次性设计到位。

### D-04：`RxList[T]` 作用域归属、惰性 `length()` 与只读派生 `RxListWriter[T]` 分离
- **结论**：
  - `RxList[T]` 持有 `own_scope : @core.OwnerScope`（挂靠创建时的活跃作用域）、`data : Array[T]`、`iterate_sig : @core.SignalId`、`patch_channel : @patch.PatchChannel[ListPatch[T]]`、`index_sigs : Map[Int, @core.SignalId]`、`length_atom : @core.Atom[Int]?`、`readonly : Bool` 及可选的驱动 `PatchableComputed`。
  - `length() -> @core.Atom[Int]` 首次调用时在 `self.own_scope.with_scope(fn() { @core.Atom::new(self.rt, self.data.length()) })` 内惰性创建并缓存（避免在临时 `autorun` 内首次读取被随 `autorun` 重跑误销毁）；若列表已销毁，返回 `@core.Atom::fixed(self.data.length())` 不分配 Arena 槽位。
  - 可变源构造器：`RxList::new(rt, initial)`（拷贝 `initial`）、`RxList::empty(rt)`；只读派生构造器：`RxList::derived(rt, compute~, apply_patch~, scheduler?)`，其 `compute` 与 `apply_patch` 接收 `RxListWriter[T]` 内部写入句柄；外部对 `readonly == true` 的 `RxList` 直接调用任何就地变更方法一律 `abort("Cannot mutate read-only derived RxList")`。派生列表首次 `compute` 直接填充 `data` 不发射多余初始 Patch，回退全量重算调用内部 `replace_data` 发射 `ReplaceAll`。
- **理由**：兼顾只读派生列表的封装安全与 Q-03/Q-04/Q-06 增量写入及嵌套项效果（如 `map` 内元素内部 `Atom` 变化回调 `writer.set(idx, v)`）的需求，同时根除 `data0` 派生元数据被外层临时 `autorun` 误销毁的缺陷。
- **证据位置**：`/Users/camus/Work/axii/data0/src/RxList.ts`（第 1125–1140 行注释）及 `prompt/delta.md` Q-02/Q-04。
- **被否替代方案**：允许外部任意修改派生 `RxList`（违背 Q-02“只读派生列表”要求且容易造成上下游状态脱节）。
- **错误返工后果**：改变 `src/list/` 公开构造与只读契约，影响所有下游派生算子。

### D-05：12 类就地变更边界索引、按索引精准通知与追加/清空快路径
- **结论**：
  - 全部就地变更方法（`push`/`push_all`、`pop`、`shift`、`unshift`/`unshift_all`、`splice`、`set`、`replace_data`、`clear`、`reorder`/`reorder_with_info`、`reposition`、`swap`、`sort_self`）均在 `rt.batch(...)` 内执行，并在非空有效变更时精确发射对应 `ListPatch[T]`（`Splice`/`SetAt`/`ReplaceAll`/`Clear`/`Reorder`）。
  - 边界规则：
    - `splice(start, delete_count, inserted?)` 规范化负/越界索引；`norm_delete == 0 && inserted.is_empty()` 无操作；空列表 `pop`/`shift`/`clear`/`replace_data([])` 无操作。
    - `set(index, value)` 越界时 `abort("index out of range")`，仅通知 `index_sigs.get(index)`、`iterate_sig` 与 `SetAt` Patch，不触发 `length_atom` 与其它索引。
    - `reposition`/`swap` 越界时 `abort("start index out of range")` / `abort("newStart index out of range")`；`start == new_start` 时无操作；`swap` 两区间重叠（`limit > 1 && abs(start - new_start) < limit`）时 `abort("swap ranges overlap")`；`reorder(moves)` 校验索引在 `[0, len)` 且无重复源/目标索引后按快照置换；`sort_self(compare)` 使用稳定排序保证三后端相等元素顺序一致。
  - 细粒度追踪与快路径：
    - `at(index)` 在 `!rt.is_tracking()` 时不分配 `index_sigs` 直接返回 `data.get(index)`；追踪时在 `own_scope` 内按需创建 `index_sigs[index]`（支持越界索引追踪）。
    - 当 `index_sigs.is_empty()` 时，纯追加（`push`/`push_all`/尾部 `splice`）与 `clear` 走快路径，零索引信号遍历与分配。
    - 当 `!index_sigs.is_empty()` 时：`splice` 若长度不变通知 `[norm_start, norm_start + inserted.length())`，若长度变化通知 `[norm_start, max(origin_len, new_len))`（修复 `data0` 缩容漏通知尾索引 `Some -> None` 的边界）；`reorder`/`reposition`/`swap`/`sort_self` 仅通知 `old_i != new_i` 的 `new_i`；`replace_data` 通知 `[0, max(old_len, new_len))`；`clear` 通知 `[0, origin_len)`；当 `index_sigs.length()` 小于受影响区间宽度时直接遍历 `index_sigs` 键集合以保持稀疏监听 $O(|\text{watched}|)$。
- **理由**：满足 Q-02 全部边界索引、按索引精准触发（修改索引 3 不触发索引 0）与快路径优化要求，同时杜绝缩容漏通知和稀疏监听性能放大。
- **证据位置**：`/Users/camus/Work/axii/data0/src/RxList.ts`（第 127–297、370–377 行）与 `__tests__/rxList.spec.ts`（第 100–145、1101–1286 行）。
- **被否替代方案**：1）沿用 `data0` 的 `start ..< newLength`（会在 `pop`/缩容时漏通知被删尾索引）；2）每次全表通知所有 `index_sigs`（违反按索引精准触发要求）。
- **错误返工后果**：局部影响 `src/list/` 索引通知逻辑，易通过契约测试捕获。

### D-06：列表读取原语与下游并行 worktree 兼容接口
- **结论**：`to_array()`（返回防御性拷贝）与 `each(f)`（基于快照迭代）仅追踪 `iterate_sig`（不向 `index_sigs` 写入每项索引槽，避免破坏追加/清空快路径）；提供无追踪只读 `peek_at`/`peek_length`/`peek_array`、`on_change`、`patch_channel`、`runtime`、`is_readonly`、`is_alive`、`force_recompute`、`dispose`。空 `Map` 一律写 `Map([])`（避免 MoonBit 1.0 `[0082]`/`[0020]` 告警）。
- **理由**：确保 `each`/`to_array` 在大列表下不分配 $O(N)$ 个 `index_sigs` 槽位，同时为 Q-03/Q-04/Q-06 暴露完整的非追踪读取与类型化 Patch 流接口，防止后续并行 worktree 越界修改 `src/list/`。
- **证据位置**：`docs/delta-patch-and-list/evidence/d0/d0_experiments.txt` 及 `prompt/delta.md` Q-03/Q-04/Q-06 边界条款。
- **被否替代方案**：让 `each` 转发调用 `at(i)`（每读一次全表就污染全部 `index_sigs`，永久禁用追加/清空快路径并放大 Arena 槽位开销）。
- **错误返工后果**：性能退化且增加 `index_sigs` 内存占用，容易在白盒快路径测试中发现。

## 4. 风险清单

| 编号 | 不确定的量 | 依赖它的决定 | 消除方式与分支 | 状态 |
|---|---|---|---|---|
| **R-01** | MoonBit 1.0 对 `src/patch` / `src/list` 全部规划公开类型与方法名是否存在保留字（`[0035]`）、跨包 ADT 可见性（`[0006]`）或 `--deny-warn` 告警 | D-01, D-06 | **立项期义务**：在干净克隆上用 `moon check --deny-warn` 三后端编译验证全部 70+ 规划符号（已证实须用 `pub(all) enum` 与 `Map([])`，零保留字冲突；证据：`evidence/d0/d0_experiments.txt`） | `已退休` |
| **R-02** | 不修改 `src/core/` 的前提下，能否仅凭 `OwnerScope` 深度分层 + `create_manual_effect` 在同一 `batch` 内保证回退信号严格先于主 Patch 效果运行且销毁零残留 | D-02, D-03 | **立项期义务**：在真实 `src/core` 三后端运行单批并发 `ch_sig + fb_atom` 最小实验（已证实 `log == ["fb:fired", "main:full"]` 且 `is_clean() == true`；若失败的分支为申请最小补充 `src/core/` 钩子；证据：`evidence/d0/d0_experiments.txt`） | `已退休` |
| **R-03** | `PatchableComputed` 在 `apply_patch` 返回 `FallbackFullRecompute`、同节点重入、自定义 `QueueScheduler` 延迟执行及清理回调中销毁上游/自身时，是否可能出现 `eval_scope` 泄漏或悬挂订阅 | D-02, D-03 | **M-01 消除**：在 `src/patch/` 建立覆盖双阶段转换、回退重算、重入/清理中销毁、多源/链式 `PatchableComputed` 与 `QueueScheduler` 的白盒与黑盒对抗测试，验证 `subscriber_count() == 0` 且 `RetainedDiagnostics::is_clean() == true`（`c=2` 干净克隆三后端 `22/22` + 6 项额外对抗探针全绿，证据：`evidence/cycle-2/accept_c2.txt`） | `已退休` |
| **R-04** | `RxList` 在 `splice` 负索引/缩容、`reposition`/`swap`/`sort_self` 边界、`at(i)` 稀疏监听与快路径切换、临时 `autorun` 首读 `length()` 及派生列表回退重算等组合下，是否存在索引漏触/误触或 Arena 残留 | D-04, D-05, D-06 | **M-02 消除**：在 `src/list/` 建立全边界黑盒测试 + 快路径/索引槽白盒断言 + 只读派生与链式 `ReorderInfo` 透传测试，验证无关索引重算次数为 `0` 且销毁全项归零（`c=5` 干净克隆三后端 `72/72` + 7 项额外行为对抗探针 + 16 项精确只读中止消息探针全绿，证据：`evidence/cycle-5/accept_c5.txt`） | `已退休` |
| **R-05** | `src/patch/` 与 `src/list/` 的 `.mbti` 公开接口是否完整覆盖 Q-03/Q-04/Q-06 所需入口且在 ≥100 节点动态图高强度随机变更与销毁压测下三后端零残留 | D-01..D-06 | **M-03 消除**：对照只读参考 `rxList.spec.ts` / `computed.ts` 补齐遗漏场景，运行 ≥100 节点动态嵌套列表与派生压测并核查两个 `.mbti` 与目录边界（`c=6` 干净克隆三后端 `189/189` + 5 项独立外部 Q-03/Q-04/Q-06 与对抗探针全绿，销毁全项归零，证据：`evidence/cycle-6/accept_c6.txt`） | `已退休` |

## 5. 验收契约

### C-01（对应核心目标 1：`src/patch/` Patch 协议与 `PatchableComputed`）
- **类别**：A 类（确定性测试套件 + 仓库门禁）。
- **人口的权威来源**：`src/patch/` 包全部源文件、白盒测试（`*_wbtest.mbt`）、黑盒契约测试（`*_test.mbt`）与 `src/patch/pkg.generated.mbti`（以及 `scripts/ci.sh` 覆盖的全仓包集合）。
- **信任基**：MoonBit 1.0 编译器与三后端测试运行器（`native`/`js`/`wasm-gc`）、已验收的 `src/core/` `RetainedDiagnostics` 实现、仓库既有门禁 `scripts/ci.sh`。
- **未知即失败**：任一后端编译警告（`--deny-warn`）、测试失败、`.mbti` 漂移、越界修改非归属目录，或 `RetainedDiagnostics::is_clean() == false` 均直接失败。
- **残余容忍**（抄录自 Task 价值判断）：销毁后 `RetainedDiagnostics` 存活节点与依赖边残留容忍 `0`；三后端编译警告与测试失败容忍 `0`。
- **资格化方式**：正向运行 `bash scripts/ci.sh` 与 `moon test -p fluxionlab/delta/patch --target native/js/wasm-gc`；负向对照已在 d0 验证断言失败时 `moon test` 返回非零退出码（`evidence/d0/d0_experiments.txt`）。
- **立项真实切片运行**：
  - 基线全仓切片（`evidence/d0/baseline_ci.txt`）：86/86 passed，0 failed，0 unknown；增量墙钟 `0.25s`；
  - `src/patch` 深度分层探针切片（`evidence/d0/d0_experiments.txt`）：三后端均 1/1 passed，0 warnings；负向对照 1/2 failed（`NEG_CONTROL_REJECTED_OK`）。

### C-02（对应核心目标 2：`src/list/` `RxList[T]` 容器、就地变更与细粒度读取）
- **类别**：A 类（确定性测试套件 + 仓库门禁）。
- **人口的权威来源**：`src/list/` 包全部源文件、白盒测试（`*_wbtest.mbt`）、黑盒契约测试（`*_test.mbt`）与 `src/list/pkg.generated.mbti`（以及 `scripts/ci.sh` 全仓门禁与 `git diff --name-only origin/main -- src/` 目录边界检查）。
- **信任基**：MoonBit 1.0 编译器与三后端测试运行器、已验收的 `src/core/` 与 `src/patch/`、`scripts/ci.sh`。
- **未知即失败**：同 `C-01`；额外要求无关索引（如改索引 3 时仅读索引 0 的 `Computed`）触发次数严格等于 `0`，快路径白盒检查 `index_sigs` 长度严格等于 `0`。
- **残余容忍**（抄录自 Task 价值判断）：销毁后存活节点与边残留容忍 `0`；无关索引误触发容忍 `0`；编译警告与测试失败容忍 `0`。
- **资格化方式**：正向运行 `bash scripts/ci.sh` 与 `moon test -p fluxionlab/delta/list --target native/js/wasm-gc`；负向对照同 d0 探针并在各步交付前做变异自查。
- **立项真实切片运行**：同 `C-01` 基线与 d0 `src/list` 70+ 符号三后端 `--deny-warn` 编译切片（0 warnings，0 errors，`evidence/d0/d0_experiments.txt`）。

## 6. 圈计划

| 里程碑 | 状态 | 前置 | 覆盖要求 | 退休风险 | 进度量 | 估算圈数 |
|---|---|---|---|---|---|---|
| **M-01**（竖切：`src/patch/` 完整协议与 `PatchableComputed`） | `已完成` | 无 | R-01, R-02, R-06, R-07 | R-03 | `未完成里程碑数(down)`（初值 3） | 1–2 圈 |
| **M-02**（`src/list/` `RxList[T]` 容器、变更原语、细粒度追踪与只读派生） | `已完成` | M-01 | R-03, R-04, R-05, R-06, R-07 | R-04 | `M-02 步剩余数(down)`（初值 2） | 2–3 圈 |
| **M-03**（规格对照补齐、≥100 节点零残留压测与 `.mbti` 下游就绪收口） | `已完成` | M-02 | R-06, R-07（全量终态核验） | R-05 | `M-03 清单项剩余数(down)`（初值 4） | 1 圈 |

### 里程碑细则与初始步划分

- **M-01（竖切：`src/patch/` 完整实现与双阶段增量契约验证）**
  - **可观察结果**：新建 `src/patch/` 子包（`moon.pkg` 仅依赖 `src/core`），完整交付 `ReorderKind`/`ReorderInfo`/`ListPatch`/`MapPatch`/`SetPatch` 与 `PatchPhase`/`PatchOutcome`/`PatchApplyResult`/`PatchChannel`/`PatchTrackContext`/`PatchableComputed`，生成 `src/patch/pkg.generated.mbti`，三后端 `bash scripts/ci.sh` 全绿且零警告。
  - **验收命令**：`bash scripts/ci.sh`；`git diff --name-only origin/main -- src/` 仅含 `src/patch/`。
  - **量反映不了的完成条件**：1）覆盖 `ListPatch`/`MapPatch`/`SetPatch`/`ReorderInfo` 全变体与 `affected_range` 边界；2）验证 `FullRecompute -> Patch`、`Applied`/`Unchanged`/`FallbackFullRecompute`、同批并发 Patch+回退信号跳过过时 `apply_patch`、`track_signal_with`、`force_recompute`、自定义 `QueueScheduler`、清理中销毁自身/上游及链式 `PatchableComputed`；3）所有场景销毁后 `subscriber_count() == 0` 且 `RetainedDiagnostics::is_clean() == true`。
  - **初始步划分**：
    - `M-01-S1`：实现 `src/patch/` 全部类型、引擎、白盒与黑盒测试，运行 `moon info && moon fmt && bash scripts/ci.sh` 并自查后标 `待审`。

- **M-02（`src/list/` `RxList[T]` 容器本体、就地变更原语、细粒度追踪与只读派生）**
  - **可观察结果**：新建 `src/list/` 子包（`moon.pkg` 仅依赖 `src/core` 与 `src/patch`），交付可变与只读派生 `RxList[T]`、`RxListWriter[T]` 及全部 12 类就地变更与细粒度读取原语，生成 `src/list/pkg.generated.mbti`，三后端 `bash scripts/ci.sh` 全绿。
  - **验收命令**：`bash scripts/ci.sh`；`git diff --name-only origin/main -- src/` 仅含 `src/patch/` 与 `src/list/`。
  - **量反映不了的完成条件**：1）覆盖 `push`/`push_all`/`pop`/`shift`/`unshift`/`unshift_all`/`splice`（含负索引/越界/无操作/缩容）/`set`/`replace_data`/`clear`/`reorder`/`reposition`/`swap`/`sort_self` 全部边界与 `ListPatch` 断言；2）按索引精准触发（改索引 3 不触发仅读索引 0 的 `Computed`；缩容正确唤醒被删尾索引）；3）临时 `autorun` 内首读 `length()` 重跑后仍存活；4）白盒断言无索引监听时追加/清空快路径 `index_sigs` 为空；5）只读派生列表拒绝外部就地变更、`RxListWriter` 增量转发 `ListPatch`/`ReorderInfo`、回退发出 `ReplaceAll`；6）全部场景销毁后 `RetainedDiagnostics::is_clean() == true`。
  - **初始步划分**：
    - `M-02-S1`：实现 `RxList[T]` 核心结构、可变构造器、全部 12 类就地变更与 `ListPatch` 发射、细粒度 `at(index)`、惰性 `length()`、追加/清空快路径、`each`/`to_array`/`peek_*`/`on_change`/`dispose` 及对应白盒与黑盒契约测试。
    - `M-02-S2`：实现 `RxList::derived` 与 `RxListWriter[T]` 只读派生列表（含初始建图、增量修补、回退全量重算、只读保护 panic 测试、`ReorderInfo` 级联透传、`force_recompute`、链式与多源派生及销毁零残留测试），标 `M-02` `待审`。

- **M-03（规格对照补齐、≥100 节点零残留压测与 `.mbti` 下游就绪收口）**
  - **可观察结果**：完成 4 项收口清单：1）逐项核对 `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts`（核心变更、重排边界、元数据、`length` + `once`、`forEach`、销毁诊断）与 `computed.ts`（Patch 双阶段）同步用例并补齐缺口；2）建立 ≥100 个动态嵌套 `RxList` / `PatchableComputed` / `at(i)` / `length()` / `on_change` 的黑盒+白盒随机操作与 `OwnerScope::dispose` 零残留压测（三后端全绿）；3）核查 `src/patch/pkg.generated.mbti` 与 `src/list/pkg.generated.mbti` 对 Q-03/Q-04/Q-06 契约就绪且无内部类型泄漏；4）核查目录边界（`src/core/` 与 `src/delta.mbt` 零修改）及全量 `bash scripts/ci.sh` 三后端全绿。
  - **验收命令**：`bash scripts/ci.sh`；`git diff --name-only origin/main -- src/` 仅含 `src/patch/` 与 `src/list/`。
  - **初始步划分**：
    - `M-03-S1`：执行全部 4 项收口清单、补齐测试与对照证据，运行 `bash scripts/ci.sh` 并自查后标 `M-03` `待审`。

## 7. 估算与硬预算

- **预计总圈数 `C = 6`**（4 个计划实现步 + 2 圈对抗缺陷修复/收敛缓冲）。
- **单位成本与依据**（直接引用本项目前序任务 `docs/delta-core-kernel/retro.md` 终态总结实测值）：
  - 工作者功能实现步均值 `14.0 分钟/步`，缺陷修复步均值 `8.8 分钟/步`；
  - 验收者均值 `7.1 分钟/圈`；独立评审均值 `4.7 分钟/次`；运行期复评率实测 `20%`；
  - 本任务已在 `d0` 通过全符号编译探针消除保留字类复评风险，且核心并发拓扑引擎已由 `src/core/` 承载，预计总活动墙钟约 `90–120 分钟`。
- **下一次核对点**：`M-01` 验收完成时（预计 `c = 1` 或 `c = 2`），对照实测每步耗时与缺陷数复核 `C = 6`。
- **用户硬预算**（独立于估算，不得上调）：
  - 付费验证上限：`0 美元`（来源：Task 价值判断与 `prompt/delta.md` 共同约定）；当前已用量：`0 美元` / `0 次` 外部付费调用。
