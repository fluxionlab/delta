# `rxList.spec.ts` 全量同步用例逐项对照表（`M-04-S1`）

- **只读规格来源**：`/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts`（共 `65` 条 `test(...)`，`1562` 行；只读核查零修改）。
- **分类统计**：
  - 属于本任务 `src/list_ops/`（11 类算子 / 14 公开函数）的同步用例：**`46` 条**，已 **`46/46`（100%）** 在 `src/list_ops/*_test.mbt` 与 `src/list_ops/list_ops_wbtest.mbt` 中逐项对齐并通过三后端（`native`/`js`/`wasm-gc`）与 `RetainedDiagnostics::is_clean()` 验证；
  - 范围外用例：**`19` 条**（`src/list/` Q-02 基础容器 `8` 条、`src/relational/` & `src/selection/` Q-06 `9` 条、首期非目标异步 `Promise`/`setTimeout` `2` 条）。
- **架构演进说明（经 D-01/D-02/D-03 冻结）**：
  - `map` 默认使用 `autorun` 追踪依赖，静态无副作用/零 Effect 路径通过 `skip_item_effect=true` 显式启用（保留 `item_scope` 清理），`map_with_index` 在类型签名上静态禁止 `skip_item_effect`（D-02）；
  - `reduce<AtomComputed>` 由具名 `reduce_to_atom` / `reduce_to_atom_with_eq` 承载（D-01）；
  - `filter` 严格保持源索引升序输出（修复 `data0` 原版中间 `splice` 时 `push` 乱序与 `indexOf` 错删缺陷，D-03）。

## 逐条对照清单（65/65）

| # | 原行号 | `rxList.spec.ts` 用例名 | 归属算子 / 范围 | 对齐状态 | `src/list_ops/` 对齐位置与说明 |
|---:|---:|---|---|---|---|
| 1 | 18 | `map to another list` | `map` | 已对齐 | `map_test.mbt:14-44`（初始、`splice` 删/增、`set` 及精确调用次数 `3 -> 3 -> 4 -> 5`） |
| 2 | 44 | `destroy releases length computed retained diagnostics` | 范围外（Q-02 `src/list`） | 范围外 | `RxList::length` 归属 `src/list/`；`src/list_ops/` 全部 62 项测试均断言 `rt.diagnostics().is_clean()` |
| 3 | 60 | `map does not retain dependency-free item effects` | `map` | 已对齐 | `spec_alignment_test.mbt:14-38`、`list_ops_wbtest.mbt:29-74`（`skip_item_effect=true` 下 `active_effects == 1` 且 `splice(1,2)` 精确触发 `cleanups == [2, 3]`） |
| 4 | 80 | `map can skip item effect probing for known static factories` | `map` / `map_with_index` | 已对齐 | `map_test.mbt:77-145,148-212`、`list_ops_wbtest.mbt:29-74`；`map_with_index` 在类型签名层面禁止 `skip_item_effect`（D-02） |
| 5 | 100 | `append and clear without index dependencies keep map patch path` | `map` | 已对齐 | `spec_alignment_test.mbt:40-65`、`map_test.mbt:148-212`（`push_all([3,4])` + `splice(0, max_i32)` 通过 `before_patch` 校验精确 `Splice` 载荷） |
| 6 | 125 | `clear removes all items without a single full-length splice` | `map` | 已对齐 | `map_test.mbt:201-205`（`list.clear()` 直接派发 `ListPatch::Clear` 至 `before_patch`） |
| 7 | 147 | `map retains item effects with dependencies or child computeds` | `map` | 已对齐 | `map_test.mbt:215-270`、`list_ops_wbtest.mbt:77-105`（外部 `Atom` 与子 `Computed` 均响应且准确计数） |
| 8 | 163 | `map to another list with index` | `map_with_index` | 已对齐 | `map_test.mbt:312-340`（`splice(1,1)`、`splice(1,0,[5])`、`set(1,4)` 精确运行次数 `3 -> 4 -> 6 -> 7`） |
| 9 | 191 | `map to another list with inner computed` | `map` | 已对齐 | `map_test.mbt:243-270`（返回子 `Computed`，`pop()` 自动销毁、调用次数 `3 -> 6 -> 8`） |
| 10 | 217 | `map to another list with inner computed each` | `map` | 已对齐 | `map_test.mbt:272-306`（非 `Eq` 记录内含 `Atom` 字段 + `unshift` 新项响应，调用次数 `2 -> 3 -> 4 -> 6 -> 8`） |
| 11 | 254 | `map to another list with outer reactive` | `map` | 已对齐 | `map_test.mbt:219-241`（外部 `Atom` 更新 + `pop()` 销毁后仅剩余项重算 `3 -> 6 -> 8`） |
| 12 | 278 | `map to another list with cleanups` | `map_with_index` | 已对齐 | `spec_alignment_test.mbt:67-98`、`map_test.mbt:427-503`（`splice(1,1)` -> `unshift_all([0,1,2])` -> `splice(1,2)`，`ctx.on_cleanup` `[2,1,2]` 与 `on_cleanup` `[4,2,4]`） |
| 13 | 314 | `reduce to a atom` | `reduce_to_atom`（D-01 替代） | 已对齐 | `reduce_test.mbt:20-52`（`data0` 泛型类 `reduce<AtomComputed>` 在 MoonBit 中由 `reduce_to_atom` 承载，覆盖 `[1..4] -> push(5) -> unshift(6)` 得 `10 -> 15 -> 21`） |
| 14 | 335 | `reduce to a atom with reduceToAtom` | `reduce_to_atom` | 已对齐 | `reduce_test.mbt:20-52`（`10 -> 15 -> 21 -> 20 -> 119`，加 `reduce_test.mbt:55-118` 100 项尾部追加 `+1` 断言） |
| 15 | 362 | `find` | `find` | 已对齐 | `spec_alignment_test.mbt:226-250`、`find_test.mbt:153-214`（含 `set(2,{3,1})`、`splice(4,0)`、`splice(3,0)`、`splice(2,max_i32)` 及零闪烁验证） |
| 16 | 388 | `find with reactive in find condition` | `find` | 已对齐 | `spec_alignment_test.mbt:252-277`（空表 `splice` 插入 `i1,i2,i3`，`i1.score(3)` 命中 `i1`，`i2.score(4)` 0 额外调用） |
| 17 | 407 | `findIndex` | `find_index` | 已对齐 | `find_test.mbt:14-57`（`runs: 3 -> 5 -> 5 -> 6 -> 6`，结果 `2 -> 3 -> 3 -> 3 -> -1`） |
| 18 | 446 | `findIndex with inner reactive in find condition` | `find_index` | 已对齐 | `find_test.mbt:60-106`（`runs: 3 -> 4 -> 4 -> 6`，结果 `-1 -> 0 -> 0 -> 1`） |
| 19 | 478 | `findIndex with RxList and outer reactive` | `find_index` | 已对齐 | `find_test.mbt:109-150`（`runs: 1 -> 4 -> 6`，结果 `0 -> 2 -> 1`，加同批合批短路断言） |
| 20 | 503 | `filter` | `filter` | 已对齐 | `filter_test.mbt:14-98`、`spec_alignment_test.mbt:205-221`（按 D-03 严格保源序，覆盖 `set` 四种转移、前后 `splice`、`Reorder` 0 调用与 `splice(2, max_i32)`） |
| 21 | 540 | `filter with external reactive dep` | `filter` | 已对齐 | `filter_test.mbt:197-211`（外部阈值 `Atom` 双向切换 + 重复值安全） |
| 22 | 561 | `filter with new items` | `filter` | 已对齐 | `spec_alignment_test.mbt:186-203`（空表 + 外部 `Atom` + 逐个 `push` 增量输出 `[] -> [] -> [2] -> [2, 3]`） |
| 23 | 574 | `filter with computed in item` | `filter` | 已对齐 | `filter_test.mbt:216-243`（空表 `splice` 插入响应式项并逐项翻转） |
| 24 | 598 | `filter with unshift new item` | `filter` | 已对齐 | `spec_alignment_test.mbt:205-221`、`filter_test.mbt:65-68`（`[1..5]` + `unshift(6)` -> `[6, 4, 5]`） |
| 25 | 613 | `forEach` | 范围外（Q-02 `src/list`） | 范围外 | `RxList::each` 归属 `src/list/` |
| 26 | 632 | `groupBy` | 范围外（Q-06 `src/relational`） | 范围外 | Task 范围判定明确留归 Q-06 |
| 27 | 665 | `every with true to false` | `every` | 已对齐 | `find_test.mbt:266-281`（`push(10)`、`unshift(1)`、`unshift(-1)`、`shift()`：`true -> true -> true -> false -> true`） |
| 28 | 687 | `every with false to true` | `every` | 已对齐 | `find_test.mbt:283-307`（含首失配后 0 谓词调用计数及 `splice(1,100) -> true`） |
| 29 | 713 | `some` | `some` | 已对齐 | `spec_alignment_test.mbt:279-297`（`[1..9]` `push(4)` -> `unshift(6)` -> `shift()` -> `pop()` -> `splice(4,max_i32)` -> `false`） |
| 30 | 739 | `some with reactive in condition` | `some` | 已对齐 | `spec_alignment_test.mbt:299-319`（`i1(6)->true` -> `i2(6)->true` -> `i1(1)->true` -> `i2(1)->false`） |
| 31 | 763 | `some with complex internal computed` | `some` | 已对齐 | `find_test.mbt:309-329`（嵌套 `RxList[RxList[Int32]]` 监听 `c.length().get() > 0`） |
| 32 | 780 | `groupBy with non-exist key` | 范围外（Q-06） | 范围外 | 留归 Q-06 |
| 33 | 800 | `groupBy grouped list order align with source` | 范围外（Q-06） | 范围外 | 留归 Q-06 |
| 34 | 825 | `indexBy` | 范围外（Q-06） | 范围外 | 留归 Q-06 |
| 35 | 890 | `indexBy with custom key` | 范围外（Q-06） | 范围外 | 留归 Q-06 |
| 36 | 930 | `toSet` | 范围外（Q-06） | 范围外 | 留归 Q-06 |
| 37 | 945 | `chained computed` | `map`（及全算子链） | 已对齐 | `spec_alignment_test.mbt:129-184`（`show_more : Atom[Bool]` 驱动 `RxList::derived` 级联 `map`/`filter`/`to_sorted`/`slice`/`reduce_to_atom`/`find`/`find_index`/`some`/`every`） |
| 38 | 957 | `chained with createSelection` | 范围外（Q-06） | 范围外 | 留归 Q-06 `src/selection` |
| 39 | 991 | `chained with async` | 范围外（首期非目标） | 范围外 | 异步 `Promise` 版 `Computed` 不在首期范围 |
| 40 | 1101 | `reposition` | 范围外（Q-02 `src/list`） | 范围外 | 基础方法归属 `src/list/`，并在 `list_ops` 全算子测试中覆盖 |
| 41 | 1125 | `swap` | 范围外（Q-02 `src/list`） | 范围外 | 基础方法归属 `src/list/`，并在 `list_ops` 全算子测试中覆盖 |
| 42 | 1136 | `sortSelf` | 范围外（Q-02 `src/list`） | 范围外 | 基础方法归属 `src/list/`，并在 `list_ops` 全算子测试中覆盖 |
| 43 | 1152 | `list to map with index atom` | `map_with_index` | 已对齐 | `map_test.mbt:341-381`（无 `RxMap` 依赖下以快照列表订阅各 `index_atom`，`sort_self`/`swap`/`reposition` 精准调用 `5 -> 9 -> 11 -> 14`，外层 `map_fn` 0 次重跑） |
| 44 | 1204 | `reorder trigger includes operation metadata` | `map` / `before_patch` | 已对齐 | `map_test.mbt:382-421`（验证 `Swap`/`Reposition`/`Sort` 的 `kind`/`affected_range`/`moved_count`/`start`/`new_start`/`limit`/`new_index_of`） |
| 45 | 1236 | `mapped reorder preserves metadata for downstream consumers` | `map` / `map_with_index` | 已对齐 | `map_test.mbt:382-421`（`list -> map -> map_with_index(before_patch)` 透传 `ReorderInfo` 元数据） |
| 46 | 1254 | `reposition supports head tail and multi-item boundary moves` | 范围外（Q-02）+ `map_with_index` 加固 | 已对齐 | `spec_alignment_test.mbt:100-124` 额外通过 `map_with_index` 校验多元素块 `reposition(1,4,limit=2)` / `reposition(4,0,limit=2)` 精准索引更新 |
| 47 | 1272 | `swap supports tail boundary moves and rejects invalid ranges` | 范围外（Q-02 `src/list`） | 范围外 | 基础边界校验归属 `src/list/` |
| 48 | 1289 | `run once on length` | 范围外（Q-01/Q-02 + 异步 `setTimeout`） | 范围外 | `once` 与 `length` 分别归属 `src/core` 与 `src/list` |
| 49 | 1319 | `basic toSorted usage with incremental updates` | `to_sorted` | 已对齐 | `to_sorted_test.mbt:9-50`（`[3,1,4,2] -> push(0) -> splice(2,1,[9]) -> set(0,7)` 及 100 项 `compare <= 8`） |
| 50 | 1342 | `toSorted usage with custom compare` | `to_sorted` | 已对齐 | `to_sorted_test.mbt:311-320`（`["Kiwi","apple","banana"] -> push("Apricot")` 自定义字符串比较器） |
| 51 | 1353 | `concat with multiple lists` | `concat` | 已对齐 | `concat_test.mbt:8-46`（`[1,2],[3],[4,5]` -> `push(30)` -> `splice(1,1,[40,50])` -> `set(0,10)`） |
| 52 | 1375 | `concat with an empty list` | `concat` | 已对齐 | `spec_alignment_test.mbt:326-336`、`concat_test.mbt:72-91`（`["a","b"] + [] -> push("c") -> ["a","b","c"]`） |
| 53 | 1387 | `Array slice basic behavior` | `slice` | 已对齐 | `slice_test.mbt:8-58`、`list_ops_wbtest.mbt:138-152`（全部 8 组边界组合 + `Int32::min`/`Int32::max` 无溢出校验） |
| 54 | 1409 | `simple slice from start index` | `slice` | 已对齐 | `spec_alignment_test.mbt:338-346`、`slice_test.mbt:155-182`（`[10..50].slice(1,4)` -> `splice(2,1,[999])` -> `set(1,123)`） |
| 55 | 1429 | `slice partial overlap changes` | `slice` | 已对齐 | `spec_alignment_test.mbt:348-362`（`[1..5].slice(1,3)` -> `splice(2,1)` -> `splice(2,0,[99])` -> `set(4,1000)` -> `set(2,1234)`） |
| 56 | 1455 | `empty slice from out-of-range` | `slice` | 已对齐 | `spec_alignment_test.mbt:364-372`、`slice_test.mbt:86-118`（`[10,20].slice(5,10) -> push(30) -> []` 且 0 下游写） |
| 57 | 1466 | `slice with negative indices` | `slice` | 已对齐 | `slice_test.mbt:162-193`（`slice(-2)` -> `push` 滑窗 `[4,5] -> [5,6]`） |
| 58 | 1478 | `slice from some point to Infinite` | `slice` | 已对齐 | `slice_test.mbt:163-195`（`slice(start=2)` 无 `end` -> `push` 与 `splice`） |
| 59 | 1490 | `change one item in slice` | `slice` | 已对齐 | `spec_alignment_test.mbt:374-381`（`[1..5].slice(1,4)` + `set(2,999)` -> `[2,999,4]`） |
| 60 | 1499 | `push after sliced array should not affect slice` | `slice` | 已对齐 | `slice_test.mbt:114-120`（断言 `pos_patches.length() == 0`） |
| 61 | 1508 | `unshift before sliced array with negative index should not affect slice` | `slice` | 已对齐 | `slice_test.mbt:122-129`（断言 `neg_patches.length() == 0`） |
| 62 | 1517 | `insert in the middle of sliced array should affect slice` | `slice` | 已对齐 | `spec_alignment_test.mbt:383-391`（单插 `[999]` 与多插 `[1000,1001]`） |
| 63 | 1532 | `replace half of sliced array should affect slice` | `slice` | 已对齐 | `spec_alignment_test.mbt:393-399`（`splice(2,2,[999,1000]) -> [2,999,1000]`） |
| 64 | 1542 | `replace second half of sliced array should affect slice` | `slice` | 已对齐 | `spec_alignment_test.mbt:401-407`（`splice(3,2,[999,1000]) -> [2,3,999]`） |
| 65 | 1552 | `replace all of sliced array should affect slice` | `slice` | 已对齐 | `spec_alignment_test.mbt:409-415`、`slice_test.mbt:235-236`（`splice(1,3,[999,1000,1001]) -> [999,1000,1001]`） |

## 额外超规格覆盖（`src/list_ops/`）

除上述 46 条 `rxList.spec.ts` 同步规格 100% 对齐外，`src/list_ops/` 额外建立：
1. **≥100 项全算子级联流水线压测与复杂度断言**（`pipeline_stress_test.mbt`）：120 项 `RxList -> filter -> map_with_index -> to_sorted -> map(skip_item_effect=true) -> slice -> concat/concat_all -> reduce_to_atom/reduce_to_atom_with_eq/find_index/find/find_with_eq/some/every` 80 步全变更与线性参考模型 100% 一致 + 严格 $O(|\Delta|)/O(\log N)/O(0)$ 增量调用界 + `RetainedDiagnostics::is_clean() == true`。
2. **全算子 5 类 `ListPatch` 覆盖、非 `Eq` 载荷、重复源 `concat(a,[a])`、`QueueScheduler`、提前 `dispose()` 与 `pause_collect_child` 对抗测试**（`map_test.mbt`、`filter_test.mbt`、`to_sorted_test.mbt`、`slice_test.mbt`、`concat_test.mbt`、`reduce_test.mbt`、`find_test.mbt`、`list_ops_wbtest.mbt`）。
