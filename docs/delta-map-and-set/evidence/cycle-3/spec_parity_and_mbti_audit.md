# `rxMap.spec.ts` / `rxSet.spec.ts` 逐条规格对照与 `.mbti` 下游契约审查（Cycle 3）

- **对照只读参考源**：
  - `/Users/camus/Work/axii/data0/__tests__/rxMap.spec.ts`（8 条用例）
  - `/Users/camus/Work/axii/data0/__tests__/rxSet.spec.ts`（8 条用例）
  - `/Users/camus/Work/axii/data0/__tests__/coverage.spec.ts`（涉及 `RxMap` / `RxSet` 的 5 条用例）
  - `/Users/camus/Work/axii/data0/__tests__/common.spec.ts`（涉及 `RxMap` / `RxSet` 的 2 条 `onChange` 用例）
- **只读基线检查**：`git -C /Users/camus/Work/axii/data0 diff --stat` 为空（零修改）。

---

## 一、`rxMap.spec.ts` 及相关规格逐条对照表

| # | 原版只读参考文件与用例名 | 本仓库对应测试文件与用例名 | 对齐结论与刻意取舍说明 |
|---|---|---|---|
| 1 | `rxMap.spec.ts`: `get entries` | `src/map/map_test.mbt`: `rxMap.spec.ts alignment: entries, keys, values, lazy map, iteration snapshot, chained views` | 完全对齐：`entries().to_array()` 在 `set`/`delete`/`clear` 下精确同步，且归属 `own_scope` 惰性初始化。 |
| 2 | `rxMap.spec.ts`: `get keys` | `src/map/map_test.mbt`: `rxMap.spec.ts alignment: entries, keys, values, lazy map, iteration snapshot, chained views` | 完全对齐：`keys().to_array()` 精确同步，并额外断言更新已有键值时 `keys()` 与 `size()` 零通知。 |
| 3 | `rxMap.spec.ts`: `get values` | `src/map/map_test.mbt`: `rxMap.spec.ts alignment: entries, keys, values, lazy map, iteration snapshot, chained views` | 完全对齐：`values().to_array()` 精确同步，单键更新产出精确 `ListPatch::SetAt`。 |
| 4 | `rxMap.spec.ts`: `get values of lazy RxMap` | `src/map/map_test.mbt`: `rxMap.spec.ts alignment: entries, keys, values, lazy map, iteration snapshot, chained views` | 完全对齐：空 `RxMap::empty` 先取 `values()` 后 `set("d", 4)` 增量产出 `[4]`。 |
| 5 | `rxMap.spec.ts`: `iterator yields each entry once in key-value order` | `src/map/map_test.mbt`: `rxMap.spec.ts alignment: ...` + `src/map/map_wbtest.mbt`: `wb: to_array and each inside tracking never allocate key_sigs` | 语义对齐 + 刻意取舍（`D-02`）：MoonBit 无 JS `[Symbol.iterator]` 协议，以 `each((K, V) -> Unit)` 与 `to_array() -> Array[(K, V)]` 保持严格插入顺序与快照安全迭代，且仅追踪 `iterate_sig` 不批量分配 `key_sigs`。 |
| 6 | `rxMap.spec.ts`: `chained computed`（`RxMap.values()` + `RxSet` `createSelection`） | `src/map/map_test.mbt`: `rxMap.spec.ts alignment: ...`（单包 `values() -> RxList::derived`）+ `evidence/cycle-3/downstream_mbti_probe.txt`: `Q-06 + Q-07 probe: rxMap.spec.ts chained computed`（跨包 `RxMap.values() + RxSet::has` 选区链） | 语义对齐 + 范围分层（`R-06`）：`src/map/` 不依赖 `src/set/`，跨包 `createSelection` 归属下游 `Q-06`，已在独立下游契约探针完整验证原用例全部 4 步断言三后端全绿。 |
| 7 | `rxMap.spec.ts`: `derived from RxList.indexBy` | `src/map/map_test.mbt`: `spec parity: non-empty indexBy-style derivation, replace views parity, and on_change unsubscribe`（`M-03-S1` 补齐） | 语义对齐：`RxList.indexBy` 算子封装归属 `Q-06`，本仓库以 `RxMap::derived` 验证非空 `RxList` 建表、`keys()`/`values()` 同步及后续 `set`/`splice` 增量更新。 |
| 8 | `rxMap.spec.ts`: `derived from RxList.indexBy with empty source` | `src/map/map_test.mbt`: `rxMap.spec.ts alignment: entries, keys, values, lazy map, iteration snapshot, chained views` | 完全对齐：空源 `RxList` 派生 `RxMap`，`values()` 触发 `autorun` 初始 `recomputed == 1`，`splice` 插入 3 项后精确增量至 `recomputed == 2`。 |
| 9 | `coverage.spec.ts`: `RxMap forEach and iterator expose tracked entries` | `src/map/map_wbtest.mbt`: `wb: to_array and each inside tracking never allocate key_sigs` + `src/map/map_test.mbt`: `rxMap.spec.ts alignment: ...` | 完全对齐：`each` 与 `to_array` 在追踪上下文响应变更且按插入顺序产出条目。 |
| 10 | `coverage.spec.ts`: `RxMap replace updates existing keys and removes old keys` / `accepts plain objects and entry arrays` | `src/map/map_test.mbt`: `set, delete, clear, replace exact MapPatch emissions...` + `spec parity: non-empty indexBy-style derivation, replace views parity, and on_change unsubscribe` | 语义对齐 + 刻意取舍（`D-01`）：MoonBit 强类型统一接收 `Array[(K, V)]`（last-wins 去重、无变化短路），精确更新/删旧键并同步视图。 |
| 11 | `common.spec.ts`: `onChange call on map change` | `src/map/map_test.mbt`: `spec parity: non-empty indexBy-style derivation, replace views parity, and on_change unsubscribe` | 完全对齐：每次变更回调 `on_change`，`PatchSubscription::dispose()` 后停止投递。 |
| + | 原版 `RxMap.ts` `FIXME` 历史缺陷修复 | `src/map/map_test.mbt`: `regression: first reading keys/values/entries/size inside transient autorun...` & `...inside transient Computed...` & `explicit view disposal rebuilds on demand...` | 超越原版：4 个元数据视图按需惰性初始化并归属 `RxMap.own_scope`，在临时 `autorun` / `Computed` 多次重跑及销毁后仍存活有效，且销毁后 `RetainedDiagnostics::is_clean() == true`。 |

---

## 二、`rxSet.spec.ts` 及相关规格逐条对照表

| # | 原版只读参考文件与用例名 | 本仓库对应测试文件与用例名 | 对齐结论与刻意取舍说明 |
|---|---|---|---|
| 1 | `rxSet.spec.ts`: `basic operations` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: basic, has, difference, intersection, union, symmetricDifference, isSubsetOf, isSupersetOf, isDisjointFrom` | 完全对齐：`size()`、`has()`、`add()`、`delete()`、`clear()` 行为一致。 |
| 2 | `rxSet.spec.ts`: `has` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: ...` + `fine-grained has(v): 0 unrelated recomputes...` | 超越原版：`has(v) -> Atom[Bool]` 升级为单元素细粒度缓存，修改无关元素重算次数严格为 `0`。 |
| 3 | `rxSet.spec.ts`: `difference` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: ...` + `src/set/set_wbtest.mbt`: `wb: 100-element set algebra operators stay in Patch phase with compute_count == 1` | 完全对齐：插入顺序与结果完全匹配原版用例（`[1] -> [] -> [2] -> [2] -> [2,1] -> [2,1,4]`），且严格 $O(|\Delta|)$ 增量无全量重算。 |
| 4 | `rxSet.spec.ts`: `intersection` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: ...` + `src/set/set_wbtest.mbt`: `wb: 100-element set algebra...` | 完全对齐（`[2,3] -> [3] -> [] -> [1] -> [1,4]`），严格 $O(|\Delta|)$ 增量。 |
| 5 | `rxSet.spec.ts`: `union` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: ...` + `src/set/set_wbtest.mbt`: `wb: 100-element set algebra...` | 完全对齐（`[1,2,3,4] -> [1,2,3,4] -> [1,2,3,4] -> [1,2,4] -> [1,4] -> [1,4,5] -> [1,4,5,6]`），严格 $O(|\Delta|)$ 增量。 |
| 6 | `rxSet.spec.ts`: `isSubsetOf` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: ...` + `boolean predicates: early cutoff...` + `B-01 ... zero glitch` | 完全对齐，返回只读 `@core.Computed[Bool]`，具备未翻转 0 唤醒与菱形批处理零闪烁（`D-05`）。 |
| 7 | `rxSet.spec.ts`: `symmetricDifference` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: ...` + `set algebra: dual-source same-batch interleaving...` | 完全对齐（`[1,4] -> [4] -> [4,1] -> [1] -> [1,5]`），同 `batch` 交错变更零冗余 Patch。 |
| 8 | `rxSet.spec.ts`: `isDisjointFrom` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: ...` + `boolean predicates: ...` | 完全对齐（`true -> false -> true -> false`），零闪烁且四类生命周期零残留。 |
| 9 | `coverage.spec.ts`: `RxSet superset forEach and toList update incrementally` | `src/set/set_test.mbt`: `rxSet.spec.ts alignment: ...` + `to_list incremental patches...` + `src/set/set_wbtest.mbt`: `wb: to_array and each inside tracking never allocate item_atoms` | 完全对齐：`is_superset_of`、`each`、`to_list()` 均增量更新且 `to_list()` / `size()` / `has(v)` 归属 `own_scope`。 |
| 10 | `coverage.spec.ts`: `RxSet derived boolean destroy stops internal updates` | `src/set/set_test.mbt`: `spec parity: disposed boolean predicates freeze value and stop internal updates, on_change unsubscribe`（`M-03-S1` 补齐） | 完全对齐：销毁 `is_disjoint_from` / `is_subset_of` / `is_superset_of` 后立即释放内部 Arena 节点与边，后续源集合变更不再更新已销毁断言。 |
| 11 | `common.spec.ts`: `onChange call on set change` | `src/set/set_test.mbt`: `spec parity: disposed boolean predicates freeze value and stop internal updates, on_change unsubscribe` | 完全对齐：每次集合变更触发 `on_change`，`PatchSubscription::dispose()` 后停止投递。 |

---

## 三、`.mbti` 公开接口与下游 `Q-06` / `Q-07` 契约审查

### `src/map/pkg.generated.mbti` 审查结论
- **导入边界**：仅导入 `fluxionlab/delta/core`、`fluxionlab/delta/list`、`fluxionlab/delta/patch`（严格满足 `R-01`、`R-06`）。
- **导出符号**：仅导出 `pub struct RxMap[K, V]`（32 个公开方法）与 `pub struct RxMapWriter[K, V]`（10 个公开方法），**零内部类型或辅助闭包泄漏**。
- **下游 `Q-06` 支撑度**：
  - `group_by`（`RxList[T] -> RxMap[K, RxList[T]]`）：由 `RxMap::derived_with_eq` + `RxMap::empty_with_eq` + `RxMapWriter::peek_get`/`set`/`delete`/`clear`/`replace` 无阻支撑（所有读写方法不强加 `V : Eq`，完美承载无 `Eq` 的 `@list.RxList[T]`）。
  - `index_by` / `to_map`：由 `RxMap::derived` + `patch_channel()` 直接支撑。
  - 选区联动：由 `keys()` / `values()` / `entries()` 返回只读 `@list.RxList` 直接对接 `Q-06` `create_selection`。
- **下游 `Q-07` 门面支撑度**：`RxMap` / `RxMapWriter` 可由根包直接 `pub type` 重导出，三后端 `--deny-warn` 零警告通过。

### `src/set/pkg.generated.mbti` 审查结论
- **导入边界**：仅导入 `fluxionlab/delta/core`、`fluxionlab/delta/list`、`fluxionlab/delta/patch`（严格满足 `R-03`、`R-06`）。
- **导出符号**：仅导出 `pub struct RxSet[T]`（28 个公开方法）与 `pub struct RxSetWriter[T]`（8 个公开方法）；私有 `DualSetPatch[T]` 与 `derive_overlap_predicate` 均未泄漏到 `.mbti`。
- **下游 `Q-06` 支撑度**：
  - `to_set`：由 `RxSet::derived` + `RxSetWriter::add`/`delete`/`clear`/`replace` 直接支撑。
  - `create_selection` / `create_index_key_selection`：由单元素细粒度 `has(v) -> @core.Atom[Bool]`（$O(1)$ 局部精准唤醒）与 `patch_channel()` 直接支撑。
- **下游 `Q-07` 门面支撑度**：`RxSet` / `RxSetWriter` 可由根包直接 `pub type` 重导出，三后端 `--deny-warn` 零警告通过。

### 独立外部消费者探针验证
- 已在隔离干净克隆中建立外部消费者包 `src/q06_q07_probe/`（导入 `core`/`patch`/`list`/`map`/`set`），模拟 `Q-07` 门面类型别名重导出、`Q-06` `group_by`（`RxMap[Int32, RxList[Int32]]` via `derived_with_eq`）、`to_set`、`create_selection`（含 `rxMap.spec.ts` `chained computed` 全流程）及 ≥100 节点跨 `RxMap`/`RxSet`/`RxList` 动态嵌套图销毁零残留测试。
- 结果：`moon check --deny-warn` 三后端 0 警告，`moon test` 在 `native`、`js`、`wasm-gc` 均 `2/2 passed`、`RetainedDiagnostics::is_clean() == true`（完整输出见 `docs/delta-map-and-set/evidence/cycle-3/downstream_mbti_probe.txt`；临时克隆已删除，未污染仓库工作树）。
