# 规格逐项对照表：`delta-relational-selection`（`cycle-3`）

本表逐条对照只读参考源 `/Users/camus/Work/axii/data0/__tests__/` 中全部与跨集合关系算子（`groupBy` / `indexBy` / `toMap` / `toSet`）和选区原语（`createSelection` / `createSelections` / `createIndexKeySelection`）相关的规格用例，并与 `fluxionlab/delta/relational` 和 `fluxionlab/delta/selection` 中的 MoonBit 契约测试、设计决定（`D-01`–`D-06`）差异及确定性随机差分压测建立 1-to-1 映射。

---

## 1. `createSelection.spec.ts` 全量对照（8/8，100% 覆盖）

| # | `data0` 规格条目与行号 | MoonBit 对应测试与行号 | 核心断言与精确计数对齐 | 差异说明 |
|---|---|---|---|---|
| 1 | `createSelection.spec.ts:9-51` — `createMultiMatch using object item as key` | `src/selection/selection_test.mbt:44-94` (`spec 1: createMultiMatch using object item as key`) | `inner_runs: 4 -> 5 -> 6 -> 7 -> 7`；`auto_reset=true` 删首项自动从 `RxSet` 移除且剩余项 0 多余重算；`is_clean() == true` | 无（`RxSet` 包装为 `SelectionSource::Multi(selected)`，见 `D-01`） |
| 2 | `createSelection.spec.ts:53-98` — `create unique selection using object as key` | `src/selection/selection_test.mbt:98-149` (`spec 2: create unique selection using object as key`) | `inner_runs: 4 -> 6 -> 8 -> 9 -> 10 -> 10`；`auto_reset=true` 删首项将 `Atom` 同步重置为 `None` 且 0 多余重算；`is_clean() == true` | 无（`Atom[T?]` 包装为 `SelectionSource::Single(selected)`，见 `D-01`） |
| 3 | `createSelection.spec.ts:100-131` — `create unique selection using object as key with value not reset` | `src/selection/selection_test.mbt:153-193` (`spec 3: create unique selection using object as key with value not reset`) | `auto_reset=false` 删首项保留 `Some(first)`，后续 `list.set(1, first)` 恢复选中态（`inner_runs: 4 -> 5`）；`is_clean() == true` | 无 |
| 4 | `createSelection.spec.ts:133-164` — `create unique selection using primitive value as key with value not reset` | `src/selection/selection_test.mbt:197-231` (`spec 4: create unique selection using primitive value as key with value not reset`) | `inner_runs: 4 -> 6 -> 6 -> 7`；默认 `auto_reset=false` 删首项保留 `Some("a")` 且 `set(1, "a")` 命中；`is_clean() == true` | 无 |
| 5 | `createSelection.spec.ts:167-203` — `create unique selection using object value as key with value not reset` | `src/selection/selection_test.mbt:235-272` (`spec 5: create unique selection using object value as key with value not reset`) | `inner_runs: 3 -> 6 -> 8`；同值 `selected.set(Some(b))` 短路，全量 `splice(0, 100, inserted=[b,c,d])` 后精确映射并切换至 `d`；`is_clean() == true` | 无 |
| 6 | `createSelection.spec.ts:205-236` — `create multiple selection at once` | `src/selection/selection_test.mbt:276-336` (`spec 6: create multiple selection at once`) | 组合 `[Single(selected_item), false]` + `[Multi(selected_items), false]`，`inner_runs: 4 -> 4 -> 5 -> 6`；`is_clean() == true` | 无（返回 `(T, Array[Atom[Bool]])`，见 `D-01`） |
| 7 | `createSelection.spec.ts:240-283` — `createMultiMatch using index key` | `src/selection/selection_test.mbt:340-391` (`spec 7: createMultiMatch using index key`) | `inner_runs: 4 -> 5 -> 6 -> 7 -> 10 -> 14`；`splice(0, 1)` 与 `unshift` 精确同步索引 `[0, 2]` 选中状态；`is_clean() == true` | 无（底层修复 `data0` 负索引回绕与越界 panic，见 `D-06`） |
| 8 | `createSelection.spec.ts:286-324` — `createUniqueMatch using index key` | `src/selection/selection_test.mbt:395-448` (`spec 8: createUniqueMatch using index key`) | `inner_runs: 4 -> 6 -> 8 -> 9`；`push`/`unshift` 维持索引 `2` 选中，`set(None)` 清零；`is_clean() == true` | 无 |

---

## 2. `rxList.spec.ts` 关系与选区相关用例全量对照（9/9，同步规格 100% 覆盖）

| # | `data0` 规格条目与行号 | MoonBit 对应测试与行号 | 核心断言覆盖 | 差异与设计决定说明 |
|---|---|---|---|---|
| 1 | `rxList.spec.ts:632-663` — `groupBy` | `src/relational/relational_test.mbt:22-101` (`group_by: rxList.spec.ts core scenarios with source order and empty bucket disposal`) | `keys`、`set(2, ...)` 跨桶迁移、`splice(4, 0, ...)`、`splice(3, 0, ...)`、`splice(2, 100)` 清空 `high` 桶 | **D-02 刻意改进**：(1) 中间 `splice(3, 0, {id:5,score:3})` 严格保持源列表顺序 `[5, 4, 0]`（修复 `data0` 误追加为 `[4, 0, 5]`）；(2) `splice(2, 100)` 使 `high` 桶变空后**自动从 `RxMap` 删除并立即销毁其子 `OwnerScope`**（`grouped.peek_has("high") == false`、`high_bucket_ref.is_alive() == false`），而非 `data0` 保留空数组泄漏 |
| 2 | `rxList.spec.ts:780-798` — `groupBy with non-exist key` | `src/relational/relational_test.mbt:104-153` (`group_by: rxList.spec.ts non-exist key reactivity and push/unshift source order`) | 初始无 `"high"` 键时 `Computed` 返回 `[]`，`push({id:5,score:5})` 触发 `"high"` 键创建与下游 `Computed` 自动更新 | 无 |
| 3 | `rxList.spec.ts:800-822` — `groupBy grouped list order align with source` | `src/relational/relational_test.mbt:104-153`（同上） | `push` 尾插与 `unshift` 头插在 `"low"` / `"high"` 桶内严格与源列表首尾一致 | 无 |
| 4 | `rxList.spec.ts:825-888` — `indexBy` | `src/relational/relational_test.mbt:503-606` (`index_by: rxList.spec.ts core scenarios, in-place same-key Update, and 0-call delete/reorder`) | 初始 4 项、`set(2, {id:3,score:1})`、`splice(4,0,...)`、`splice(3,0,...)`、`splice(2,100)` 及 `Reorder`/`ReplaceAll`/`Clear` | **D-01 / D-03 刻意改进**：(1) MoonBit 无字符串属性反射，统一接收键提取函数 `fn(item) { item.id }`；(2) 同键 `set(2, {id:3,score:1})` 原位发射单条 `MapPatch::Update` 并保持键序 `[1, 2, 3, 4]`（不发冗余 `Delete`+`Add` 也不尾移至 `[1, 2, 4, 3]`） |
| 5 | `rxList.spec.ts:890-928` — `indexBy with custom key` | `src/relational/differential_test.mbt:713-795` (`rxList/rxMap spec: index_by custom key exact sequence and empty-source keys/values reactivity`) 与 `src/relational/relational_test.mbt:609-662` | 完整 4 项 `item.id + 1`、`set(2, {id:3,score:1})`、`splice(1, 1, inserted=[{id:0,score:3}])` 及 `index_by_with_eq` 非 `Eq` 值 | **D-03 刻意改进**：`set(2, {id:3,score:1})` 原位更新保持键序 `[(2,1),(3,2),(4,3_new),(5,4)]`，随后 `splice(1,1,{id:0,score:3})` 产出 `[(2,1),(4,3_new),(5,4),(1,0)]` |
| 6 | `rxList.spec.ts:930-940` — `toSet` | `src/relational/relational_test.mbt:936-1054` (`to_set: rxList.spec.ts, multiset duplicate counting, net-zero Splice, all 5 patches, QueueScheduler, and N=100`) | `[1, 2, 3]` -> `push(4)` -> `splice(1, 1)` -> `[1, 3, 4]`，并扩展重复元素多重引用计数与 0-Patch 净零 `Splice` | **D-04 刻意改进**：维护元素多重计数，修复 `data0` 重复元素删一份即误删集合成员的缺陷 |
| 7 | `rxList.spec.ts:957-988` — `chained with createSelection` | `src/selection/selection_test.mbt:452-515` (`rxList spec: chained with createSelection, derived RxSet Replace, and to_map_with_eq`) | 派生只读 `RxSet`（`SetPatch::Replace` 扩缩容）-> `create_multi_selection` -> `list_ops.map` + `relational.to_map_with_eq` | 无（使用 `to_map_with_eq` 支持非 `Eq` 的 `Atom[Bool]`，见 `D-01`） |
| 8 | `rxList.spec.ts:991-1096` — `chained with async`（异步 `Promise` 源不在首期目标；核心同步组合链路全量覆盖） | `src/selection/selection_test.mbt:519-568` (`rxList spec: create_selection + to_map_with_eq + intersection(to_set) allSelected chain`) 与 `src/selection/differential_test.mbt:897-1004` | `tasks |> map(id) |> create_multi_selection |> to_map_with_eq` + `selected_ids.intersection(to_set(task_ids))` + 双 `autorun` 监听 `all_selected` | 依据 `docs/agent-project-profile.md` 第 2 节明确非目标，首期不含 JS `Promise` 异步 `RxList`；该用例全部同步关系与选区组合链路均已 100% 移植并通过 |
| 9 | `rxList.spec.ts:1152-1202` — `list to map with index atom` | `src/relational/relational_test.mbt:723-788` 与 `src/relational/differential_test.mbt:798-877` (`cross-pkg: map_with_index -> to_map_with_eq incremental recomputes across Reorder and Splice`) | `sort_self` / `swap` / `reposition` 精确 `map_runs: 5 -> 9 -> 11 -> 14` 且 `0` `MapPatch`，并扩展 `push`/`splice`/`set`/`replace_data`/`clear` 精确增量计数验证 | 无（使用 `to_map_with_eq` 支持非 `Eq` 的 `Atom[Int32]`，见 `D-01`） |

---

## 3. 关联文件补充规格对照（`coverage.spec.ts` 与 `rxMap.spec.ts`，6/6 覆盖）

| # | `data0` 关联规格条目与行号 | MoonBit 对应测试与行号 | 覆盖内容 |
|---|---|---|---|
| 1 | `coverage.spec.ts:400-426` — `RxList index selection supports atom and set current values with auto reset` | `src/selection/differential_test.mbt:762-820` | 单/多索引选区在 `splice`/`clear`/`pop` 下自动重置越界索引并在作用域销毁后零残留 |
| 2 | `coverage.spec.ts:428-439` — `RxList multi-selection destroy cleans auto reset effects` | `src/selection/differential_test.mbt:822-842` | 子作用域 `dispose()` 销毁 `create_selections` 后，`source.clear()` 不再触发 `auto_reset` 修改外部 `Atom`/`RxSet` |
| 3 | `coverage.spec.ts:656-680` — `RxList index selection keeps index zero semantics through head changes` | `src/selection/differential_test.mbt:844-866` | `selectedIndex = 0` 在 `unshift("z")` 与 `shift()` 后始终保持 `0` 号位选中语义 |
| 4 | `rxMap.spec.ts:75-103` — `RxMap.values() -> createSelection` | `src/selection/differential_test.mbt:868-892` | `RxMap::values()` 派生列表直连 `create_multi_selection` 与 `list_ops.map` |
| 5 | `rxMap.spec.ts:105-113` — `derived from RxList.indexBy` | `src/relational/differential_test.mbt:746-760` | `index_by` 派生 `keys()` 与 `values()` 视图一致性 |
| 6 | `rxMap.spec.ts:115-135` — `derived from RxList.indexBy with empty source` | `src/relational/differential_test.mbt:762-790` | 空源列表 `index_by` 派生 `keys()`/`values()` 并在 `splice` 填充后 `Computed` 精确重算 `1 -> 2` |

---

## 4. 增量复杂度、并发边界与确定性随机差分压测矩阵（7 大算子族全覆盖）

| 算子族 | 确定性随机差分压测（步数与调度器） | 覆盖维度 | 位置 |
|---|---|---|---|
| `group_by` | 150 步 `SyncScheduler` + 120 步 `QueueScheduler`（3 步合批刷新） | 全 5 类 `ListPatch` + 动态 `Atom` 键迁移 + 同 `batch` 删改竞争 + 空桶销毁 + `Reorder` 0 次 `get_key` + `is_clean()` | `src/relational/differential_test.mbt:880` |
| `index_by` / `index_by_with_eq` | 150 步 `SyncScheduler` + 120 步 `QueueScheduler` | 全 5 类 `ListPatch` + 同键原位 `Update` + 键交换 `Splice` + `Reorder` 0 次 `get_key` / 0 `MapPatch` + `is_clean()` | `src/relational/differential_test.mbt:886` |
| `to_map` / `to_map_with_eq` | 150 步 `SyncScheduler` + 120 步 `QueueScheduler` | 全 5 类 `ListPatch` + 非 `Eq` 值类型 + `Reorder` 0 `MapPatch` + `is_clean()` | `src/relational/differential_test.mbt:892` |
| `to_set` | 150 步 `SyncScheduler` + 120 步 `QueueScheduler` | 高频重复元素多重计数 + 净零 `Splice` + 全 5 类 `ListPatch` + `Reorder` 0 `SetPatch` + `is_clean()` | `src/relational/differential_test.mbt:898` |
| `create_selection`（`Single` / `Multi`） | 150 步 `SyncScheduler` + 120 步 `QueueScheduler` + 120 步 3-op 延迟合批 | 重复元素 + `auto_reset=false/true` + `B-01` 并发 `batch` + 往返零闪烁 + 全 5 类 `ListPatch` + `is_clean()` | `src/selection/differential_test.mbt:1007,1026` |
| `create_selections` | 150 步 `SyncScheduler` + 120 步 `QueueScheduler` + 120 步 3-op 延迟合批 | 4 路混合 `Single`/`Multi` + 共享选中源 + 混合 `auto_reset` + 并发 `batch` + `is_clean()` | `src/selection/differential_test.mbt:1013,1026` |
| `create_index_key_selection`（`Single` / `Multi`） | 150 步 `SyncScheduler` + 120 步 `QueueScheduler` + 120 步 3-op 延迟合批 | 非 `Eq` 元素 + 负索引/越界索引 `[-2..9]`（`B-02`） + `auto_reset=false/true` + 并发 `batch`（`B-01`） + `is_clean()` | `src/selection/differential_test.mbt:1019,1026` |

- **专项性能与边界补充**：
  - `R-06` $N=100$ $O(1)$ 局部通知、同 `batch` 往返 0 闪烁与 `auto_reset` 0 多余重算：`src/selection/selection_test.mbt:572-767`
  - `group_by`/`index_by`/`to_map`/`to_set` $N=100$ $O(|\Delta|)$ 增量计数：`src/relational/relational_test.mbt:456,609,791,936`
  - 全链路跨包集成（`filter -> map -> create_multi_selection -> to_map_with_eq + group_by(QueueScheduler) + intersection(to_set)`）：`src/selection/differential_test.mbt:897-1004`
  - 重复键 / 跨 `Runtime` / 只读 `RxSet + auto_reset` / 写只读输出早失败 panic 测试：`src/relational/relational_test.mbt:665-720,881-933`、`src/selection/selection_test.mbt:1194-1255`
