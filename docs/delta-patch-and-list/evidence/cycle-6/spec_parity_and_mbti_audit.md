# M-03-S1 规格对照与 `.mbti` 下游就绪核查报告

## 1. 只读参考规格对照矩阵（清单项 1）

只读参考源（零修改）：
- `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts`
- `/Users/camus/Work/axii/data0/src/computed.ts` 与 `__tests__/computed.spec.ts`
- `/Users/camus/Work/axii/data0/__tests__/coverage.spec.ts`

### 1.1 `rxList.spec.ts` & `coverage.spec.ts`（`RxList` 本体、变更、元数据、快路径、重排、销毁）

| 参考条目 | 来源位置 | 适用性 | `fluxionlab/delta` 覆盖位置与状态 |
|---|---|---|---|
| `destroy releases length computed retained diagnostics` | `rxList.spec.ts:44-58` | Q-02 适用 | **M-03 补齐**：`src/list/stress_test.mbt`（`parity: destroy releases lazy length() atom diagnostics`），验证惰性 `length()` 访问前 `active_atoms == 0`、访问后 `== 1`、`dispose()` 后全项归 `0` |
| `append and clear without index dependencies keep map patch path` | `rxList.spec.ts:100-123` | Q-02 适用（不含 `map` 糖，以 `RxList::derived` 核验） | **M-02 + M-03 补齐**：`src/list/list_wbtest.mbt`（快路径 `index_sigs == 0`）+ `src/list/stress_test.mbt`（`push_all` + `splice(0, Int32::max)` 驱动派生列表走 Patch 路径零回退） |
| `clear removes all items without a single full-length splice` | `rxList.spec.ts:125-145` | Q-02 适用 | **M-02 + M-03 补齐**：`src/list/list_test.mbt` + `src/list/list_wbtest.mbt` + `src/list/stress_test.mbt`（直接发射 `ListPatch::Clear` 且无索引分配） |
| `forEach`（追踪迭代键） | `rxList.spec.ts:613-628` | Q-02 适用 | **M-03 补齐**：`src/list/stress_test.mbt`（`autorun` 内追踪 `list.each` 响应 `push`/`splice`/`set`/`reposition`/`clear`）+ `src/list/list_wbtest.mbt`（断言零 `index_sigs` 分配） |
| `reposition`（单/多元素前后移） | `rxList.spec.ts:1101-1123` | Q-02 适用 | **M-02 已覆盖**：`src/list/list_test.mbt:282-412` |
| `swap`（正向与反向 `(1,3)`/`(3,1)`、块交换） | `rxList.spec.ts:1125-1134` | Q-02 适用 | **M-02 + M-03 补齐**：`src/list/list_test.mbt:329-405` + `src/list/stress_test.mbt`（反向 `swap(3, 1)` 与反向块交换 `swap(3, 1, limit=2)` 元数据验证） |
| `sortSelf`（已排、降序、乱序 `[3,1,5,2,4]` 与稳定性） | `rxList.spec.ts:1136-1150` | Q-02 适用 | **M-02 + M-03 补齐**：`src/list/list_test.mbt:381-447` + `src/list/stress_test.mbt`（乱序 `[3,1,5,2,4]`） |
| `reorder trigger includes operation metadata` | `rxList.spec.ts:1204-1234` | Q-02 适用 | **M-03 补齐**：`src/list/stress_test.mbt`（同一列表连续 `swap(1,3) -> reposition(1,3) -> sort_self` 逐字段验证 `kind`/`affected_range`/`moved_count`/`start`/`new_start`/`limit`/`old_to_new`） |
| `mapped reorder preserves metadata for downstream consumers` | `rxList.spec.ts:1236-1252` | Q-02 适用（以链式 `RxList::derived` 核验） | **M-02 已覆盖**：`src/list/derived_test.mbt:179-307`（`source -> d1 -> d2` 透传 `ReorderInfo`） |
| `reposition supports head tail and multi-item boundary moves` | `rxList.spec.ts:1254-1270` | Q-02 适用 | **M-02 已覆盖**：`src/list/list_test.mbt:317-412` |
| `swap supports tail boundary moves and rejects invalid ranges` | `rxList.spec.ts:1272-1285` | Q-02 适用 | **M-02 已覆盖**：`src/list/list_test.mbt:342-344, 940-1113`（含 `DEF-02` `Int32` 防溢出边界） |
| `rxList metas: run once on length` | `rxList.spec.ts:1288-1315` | Q-02 适用（同步 `once`） | **M-02 已覆盖**：`src/list/list_test.mbt:600-685`（含临时 `autorun` 首读 `length()` 存活与连续两次 `once`） |
| `onChange destroy stops list change notifications` | `coverage.spec.ts:703-713` | Q-02 适用 | **M-03 补齐**：`src/list/stress_test.mbt`（显式 `sub.dispose()` 立即停止回调并令 `subscriber_count()` 减 1） |
| `map`/`filter`/`toSorted`/`slice`/`concat`/`reduceToAtom`/`find`/`findIndex`/`every`/`some` | `rxList.spec.ts:18-42, 60-98, 147-610, 665-779, 1317-1562` | 非 Q-02（留归 Q-03） | 范围外（底层 `RxList::derived`/`RxListWriter`/`PatchableComputed` 底座均已就绪） |
| `groupBy`/`indexBy`/`toMap`/`toSet`/`createSelection` | `rxList.spec.ts:631-664, 780-990, 1152-1202` | 非 Q-02（留归 Q-06） | 范围外 |
| `chained with async` / `AsyncRxSlice` | `rxList.spec.ts:991-1097` | 非首期目标（异步 Promise/Generator） | 范围外 |

### 1.2 `computed.ts` & `computed.spec.ts`（同步双阶段 `PatchableComputed`）

| 参考语义 | 来源位置 | 适用性 | `fluxionlab/delta` 覆盖位置与状态 |
|---|---|---|---|
| `FULL_RECOMPUTE_PHASE` -> `PATCH_PHASE` 切换 | `computed.ts:86-88, 402-404` | Q-02 适用 | **M-01 已覆盖**：`src/patch/patch_test.mbt:312-445` |
| `applyPatch` 返回 `false`（`FallbackFullRecompute`）清空 `triggerInfos` 并回退全量重算 | `computed.ts:430-442` | Q-02 适用 | **M-01 已覆盖**：`src/patch/patch_test.mbt:312-445`、`src/patch/patch_wbtest.mbt:45-175` |
| `forceRecompute`（含同批 `emit` 前后顺序与 clean 态强制重算） | `computed.ts:471-494` | Q-02 适用 | **M-01 + M-03 补齐**：`src/patch/patch_test.mbt`（`parity: nested batch coalescing, force_recompute + emit batch order...`） |
| `nested batches flush only at the outer boundary` | `computed.spec.ts:229-251` | Q-02 适用 | **M-03 补齐**：`src/patch/patch_test.mbt` 与 `src/list/stress_test.mbt` 双包验证嵌套 `rt.batch` 仅在外层退出时冲刷一次 |
| `onCleanup` / `onDestroy` 幂等单次触发 | `computed.spec.ts:86-113` | Q-02 适用 | **M-03 补齐**：`src/patch/patch_test.mbt`（`pc.dispose()` 幂等调用 `on_cleanup` 仅触发 1 次，销毁后 `force_recompute`/`emit` 为空操作） |
| `should destroy inner computed` | `computed.spec.ts:114-142` | Q-02 适用 | **M-03 补齐**：`src/patch/patch_test.mbt`（验证 `compute` 内创建的子 `Computed` 在回退重算与 `dispose` 时确定性销毁） |
| `scheduleRecompute` 延迟调度合并 | `computed.ts:166-173`, `computed.spec.ts:182-205` | Q-02 适用（以同步确定性 `QueueScheduler` 核验） | **M-01 + M-02 已覆盖**：`src/patch/patch_test.mbt:652-724`、`src/list/derived_test.mbt:749-807` |
| 异步 `async` / `Generator` getter & `applyPatch` | `computed.ts:189-239, 518-550` | 非首期目标 | 范围外 |

---

## 2. `.mbti` 下游并行 worktree 契约就绪核查（清单项 3）

核查文件：
- `src/patch/pkg.generated.mbti`（`fluxionlab/delta/patch`，仅导入 `fluxionlab/delta/core` 与 `moonbitlang/core/debug`）
- `src/list/pkg.generated.mbti`（`fluxionlab/delta/list`，仅导入 `fluxionlab/delta/core` 与 `fluxionlab/delta/patch`）

| 下游并行任务 | 所需公开契约 | 实际导出核验 | 私有类型泄漏 |
|---|---|---|---|
| **Q-03（`src/list_ops/`）**：`map`/`map_with_index`/`filter`/`to_sorted`/`slice`/`concat`/`reduce_to_atom`/`find`/`find_index`/`every`/`some` | `RxList::derived[T, P]`、`RxListWriter[T]`（全部 15 个写方法 + `peek_*` + `is_alive`）、`ListPatch[T]`（`pub(all)`）、`ReorderKind`（`pub(all)`）、`ReorderInfo`（全部 8 公开只读字段 + `from_moves`/`new_index_of`）、`PatchTrackContext`（`track_channel`/`track_channel_same`/`track_atom_*`/`track_computed_*`/`track_signal_*`/`on_cleanup`/`scope`/`runtime`）、`PatchableComputed[T, P]`（含 `get`/`peek`/`raw`/`signal_id`/`scope`/`force_recompute`/`dispose`）、`RxList::patch_channel`/`peek_*`/`scope`/`runtime` | **全部完整导出，零缺口** | 零泄漏（所有内部结构体字段均为 `// private fields`） |
| **Q-04（`src/map/`、`src/set/`）**：`RxMap[K, V]`（`keys`/`values`/`entries`/`size`）与 `RxSet[T]`（`to_list`/`union`/`intersection`/`difference`/`symmetric_difference`/`is_subset_of`/`is_superset_of`/`is_disjoint_from`） | `MapPatch[K, V]`（`pub(all)` 含 `Add`/`Update`/`Delete`/`Replace`/`Clear`）、`SetPatch[T]`（`pub(all)` 含 `Add`/`Delete`/`Replace`）、`PatchChannel[P]`（`new`/`emit`/`emit_batch`/`on_patch`/`signal_id`/`subscriber_count`/`is_alive`/`dispose`）、`PatchSubscription`、`PatchableComputed[T, P]`、`PatchApplyResult`、`PatchOutcome[T]`、`RxList::derived` + `RxListWriter`（供 `keys`/`values`/`entries`/`to_list` 在集合自身 `OwnerScope` 内构造只读派生列表） | **全部完整导出，零缺口** | 零泄漏 |
| **Q-06（`src/relational/`、`src/selection/`）**：`group_by`/`index_by`/`to_map`/`to_set`/`create_selection`/`create_index_key_selection` | 多源异构 `PatchTrackContext::track_channel` + `track_atom_with` + `track_computed_with` + `track_signal_with`、`RxList::patch_channel`/`on_change`/`peek_*`/`at`/`length`、`RxList::derived` + `RxListWriter`、`MapPatch`/`SetPatch`/`ListPatch` 全变体 | **全部完整导出，零缺口** | 零泄漏 |

结论：两个 `.mbti` 文件无需任何补丁即可直接支撑 Q-03、Q-04、Q-06 隔离 worktree 并行开发，签名正交、无内部类型泄漏、无 `src/core/` 或根包改动。
