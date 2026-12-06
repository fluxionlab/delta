```text
status: 已完成
design-round: 1/3
cycle: 3/5
current-milestone: M-03
milestones: 3/3
risks: 6/6
progress: M-03 收口清单剩余数(down): 3, 2, 1 || 4, 0
reentries: 0
next-step: 已完成
```

# 设计文档：`delta-relational-selection`（跨集合增量关系算子与高性能选区原语实现）

## 1. 背景与基线

- **仓库基线**：
  - Git revision：`e5e7a8ea1aff4cd6931f7f44defcc8c399d1249c`（分支 `main`，与 `origin/main` 同步）。
  - 工作树状态：除本任务新建文档目录 `docs/delta-relational-selection/` 外完全干净；只读外部参考 `/Users/camus/Work/axii/data0` 零修改。
  - 基线全量门禁：`bash scripts/ci.sh` 六段全绿，`native` / `js` / `wasm-gc` 三后端均 `387/387 passed`，零警告，`.mbti` 零漂移（暖缓存实测 `0.51s`，冷编译实测 `4.30s`；证据：`docs/delta-relational-selection/evidence/d0/baseline_ci.txt`）。
- **既有基础设施核实**：
  - `src/core/`：提供 `Runtime`、`OwnerScope`、`Atom[T]`（无 `Eq` 实例，含 `get`/`peek`/`set`/`dispose`）、`Computed[T]`、`autorun_with_options`、`batch`、`untrack`、`Scheduler`/`QueueScheduler` 与 `RetainedDiagnostics::is_clean()`；`Runtime::dispose_signal` 静默解绑边而不误触发下游重算。
  - `src/patch/`：提供 `ListPatch[T]`（`Splice`/`SetAt`/`ReplaceAll`/`Clear`/`Reorder(ReorderInfo)`）、`MapPatch[K, V]`、`SetPatch[T]`、`PatchChannel[P]`、`PatchTrackContext[P]`（`track_channel`/`track_channel_same`/`track_atom_with`/`on_cleanup`）与 `PatchableComputed[T, P]`。`PatchableComputed::new` 与 `apply_patch` 均在 `rt.untrack(fn() { eval_scope.with_scope(...) })` 下执行，且 `eval_scope` 深度 `d+2` 严格浅于 `main_effect` 深度 `d+3`，而 `item_scope` 内的 `autorun` 深度 `d+4` 严格深于 `main_effect`。
  - `src/list/`、`src/map/`、`src/set/`：均提供 `::derived`（`RxMap` 另提供 `derived_with_eq` 支持无 `Eq` 值类型如 `RxList[T]`、`Atom[Bool]`）、`Writer` 句柄、`patch_channel()`、`peek_*` 非追踪读取、`is_readonly()` 与 `is_alive()`。
- **立项期最小验证实验（d0 / d1）**：
  - `d0`：在干净克隆 `/tmp/delta_q06_d0_probe` 上运行三后端（`native`、`js`、`wasm-gc`）`--deny-warn` 检查与正负对照探针，全部通过并退休 `R-01`、`R-02`、`R-03`（原始日志：`docs/delta-relational-selection/evidence/d0/d0_experiments.txt`）。
  - `d1`：在干净克隆 `/tmp/delta_q06_d1_probe` 上运行三后端（`native`、`js`、`wasm-gc`）`--deny-warn` 检查与 `B-01`/`B-02` 正负对照探针（`d1_exp1`–`d1_exp3` 覆盖 `D-05`/`D-06` 全部 `Splice`/`SetAt`/`Clear`/`ReplaceAll` 并发 `batch` `Single + auto_reset` 与 `D-06` 越界索引 `Splice` 增长/缩容安全，均三后端全绿且 `RetainedDiagnostics::is_clean() == true`；`B-01-neg` 精确复现 `[true, false] != [false, false]`、`B-02-neg` 精确复现 `Array::at` 越界 panic；原始日志：`docs/delta-relational-selection/evidence/d1/d1_experiments.txt`）。

## 2. 目标与完成定义

| 任务项 | 对应范围 | 确立方式与判定器 |
|---|---|---|
| 核心目标 1 | `src/relational/`（`group_by`、`index_by`/`index_by_with_eq`、`to_map`/`to_map_with_eq`、`to_set`） | 验收契约 `C-01`（三后端 `bash scripts/ci.sh` + 白盒/黑盒增量计数、空桶销毁、重复计数与 `RetainedDiagnostics::is_clean()` 断言） |
| 核心目标 2 | `src/selection/`（`SelectionSource`、`create_selection`、`create_single/multi_selection`、`create_selections`、`create_index_key_selection`、`create_single/multi_index_key_selection`） | 验收契约 `C-02`（三后端 `bash scripts/ci.sh` + `createSelection.spec.ts` 全 8 条用例精确 `innerRuns` 断言 + 100 项 $O(1)$ 非相关项 0 重算 + `auto_reset` 0 多余重算 + `RetainedDiagnostics::is_clean()` 断言） |
| R-01（承重：核心目标 1） | `group_by` 5 类 `ListPatch` + 动态分组键迁移 + 空桶自动移除销毁 | `C-01` + `src/relational/relational_test.mbt` / `relational_wbtest.mbt` |
| R-02（承重：核心目标 1） | `index_by`/`index_by_with_eq`、`to_map`/`to_map_with_eq` 增量维护与非 `Eq` 值衔接 | `C-01` + 跨包联测（`selection_test.mbt` 中 `create_selection |> to_map_with_eq` 与 `map_with_index |> to_map_with_eq`） |
| R-03（承重：核心目标 1） | `to_set` 多重引用计数增量维护与重复元素安全 | `C-01` + `src/relational/relational_test.mbt` 重复元素/计数边界测试 |
| R-04（承重：核心目标 2） | `SelectionSource[T]`、`create_selection`、`create_single/multi_selection`、`create_selections` 全 5 类 `ListPatch` + 单/多选（含派生 `RxSet`） | `C-02` + `src/selection/selection_test.mbt` / `selection_wbtest.mbt` |
| R-05（承重：核心目标 2） | `create_index_key_selection` 及单/多选便捷入口、全 5 类 `ListPatch` + 越界索引 `auto_reset` | `C-02` + `src/selection/selection_test.mbt` / `selection_wbtest.mbt` |
| R-06（承重：核心目标 2） | $N \ge 100$ 切换 $O(1)$ 通知（非相关项 0 重算）与 `auto_reset` 0 多余重算 | `C-02` + 精确 `innerRuns` 断言与变异自查 |
| R-07（承重：核心目标 1、2） | 逐条移植 `createSelection.spec.ts`（8 条）与 `rxList.spec.ts` 相关用例、随机差分压测、三后端零警告与零残留 | `C-01`、`C-02` + `evidence/cycle-3/spec_alignment.md` 逐项核对表 |
| R-08（边界约束） | 仅新增/修改 `src/relational/`、`src/selection/` 与 `docs/delta-relational-selection/`，`data0` 零修改 | `git diff --name-only e5e7a8e -- src/` + `git -C /Users/camus/Work/axii/data0 diff --stat` |

- **完成定义**：`C-01` 与 `C-02` 全部通过，风险 `R-01`–`R-06` 全部 `已退休`，里程碑 `M-01`–`M-03` 全部 `已完成`，且 `bash scripts/ci.sh` 在干净克隆上三后端全绿、目录边界与 `data0` 只读核查无违例。

## 3. 决定登记

### D-01：包边界、依赖声明与公开 API 形态
- **结论**：
  - `src/relational/moon.pkg` 生产依赖仅含 `core`、`patch`、`list`、`map`、`set`；`for "test"` 引入 `list_ops`。
  - `src/selection/moon.pkg` 生产依赖仅含 `core`、`patch`、`list`、`set`（不引入未使用的 `map`，满足 `--deny-warn`）；`for "test"` 引入 `list_ops`、`relational`。
  - `src/relational` 公开导出：`group_by`、`index_by`、`index_by_with_eq`、`to_map`、`to_map_with_eq`、`to_set`（均支持可选 `scheduler? : &@core.Scheduler`）。
  - `src/selection` 公开导出：`pub(all) enum SelectionSource[T] { Single(@core.Atom[T?]); Multi(@set.RxSet[T]) }`、`create_selection`、`create_single_selection`、`create_multi_selection`、`create_selections`、`create_index_key_selection`、`create_single_index_key_selection`、`create_multi_index_key_selection`（均支持 `auto_reset? : Bool = false` 与 `scheduler? : &@core.Scheduler`；`create_selections` 接收 `Array[(SelectionSource[T], Bool)]`）。
- **理由**：MoonBit 无无标签联合类型与属性反射 `keyof T`，`pub(all) enum SelectionSource[T]` 允许外部构造并在 `create_selections` 中自由混排单选与多选；`index_by_with_eq`/`to_map_with_eq` 解除对 `RxList`/`Atom` 等非 `Eq` 值的静态限制（对齐 `RxMap::derived_with_eq` 与 `list_ops::find_with_eq`）；测试依赖隔离在 `for "test"` 中不污染生产依赖图。
- **证据位置**：`docs/delta-relational-selection/evidence/d0/d0_experiments.txt`（`[1]`、`[2]` 证实三后端 `--deny-warn` 零警告通过）。
- **被否的替代方案**：(1) 仅提供要求 `V : Eq` 的 `to_map`——无法对接 `RxList[(T, Atom[Bool])]` 与 `RxList[(T, Atom[Int32])]`；(2) 用 `pub enum` 替代 `pub(all) enum`——MoonBit 1.0 下外部包无法构造变体（d0 探针已实证 `[0006]` 警告）；(3) 在 `src/selection/moon.pkg` 生产导入 `map`——触发 `[0029] unused_package` 错误。
- **错了的返工后果**：公开签名或包依赖错误会迫使 Q-07 门面与跨包测试全部重写，必须在立项期锁定（已由 `R-01` 退休）。

### D-02：`group_by` 架构（逐元素动态键 `item_scope` + 逐桶 `bucket_scope` + 严格源序 + 空桶即时销毁）
- **结论**：
  - 使用 `@map.RxMap::derived_with_eq(rt, eq=fn(a, b) { physical_equal(a, b) }, scheduler?, ...)` 驱动外层 `RxMap[K, RxList[T]]`。
  - 维护与源列表 1-to-1 对齐的 `slots : Array[GroupSlot[T, K]]` 与 `buckets : Map[K, GroupBucket[T]]`：
    - 每个源元素在 `eval_scope` 下拥有独立 `item_scope`（深度 `d+3`）与 `autorun_with_options(rt, scheduler?, ...)`（深度 `d+4` > `main_effect` 深度 `d+3`），支持静态键与读取 `Atom`/`Computed` 的动态键；因深度顺序，`batch` 内同时删除元素与修改该元素键 `Atom` 时 `main_effect` 先销毁 `item_scope`，杜绝过期迁移。
    - 每个非空分组键 `k` 在 `eval_scope` 下拥有独立 `bucket_scope` 与内部 `@list.RxList::new(rt, ...)`。
  - 所有桶内元素严格保持**源列表顺序**（不要求 `T : Eq`，天然支持重复元素）：
    - `Splice`：倒序/按桶移除被删槽位元素并销毁被删 `item_scope`（暂不销毁变空桶），再为 `inserted` 创建新槽位并按源序插入桶（追加/头插走 $O(1)$ 快路径），最后对所有仍为空的受触及桶执行 `buckets.remove(k)`、`writer.delete(k)`、`bucket.scope.dispose()`（避免同一次 `Splice` 替换同键唯一元素时误拆重建桶）。
    - `SetAt`：若 `old_key == new_key`，直接 `bucket.list.set(pos, new_value)` 原位更新（零 `MapPatch`、零桶重建）；若键变化，则迁移并销毁变空的旧桶。
    - `Reorder`：仅重排 `slots` 并对相对顺序发生变化的桶调用 `bucket.list.reorder(induced_moves)`，**`get_key` 调用次数严格为 `0`**，外层 `RxMap` 零 `MapPatch`。
    - `Clear` / `ReplaceAll`：先销毁全部旧槽位、更新 `writer`（`clear` / `replace`），再销毁全部旧桶 `bucket_scope`。
    - 单元素动态键 `autorun` 触发且 `next_key != old_key` 时，在 `rt.untrack(fn() { rt.batch(...) })` 内将该元素从旧桶原位移除（空则移除并 `dispose` 旧桶 `scope`）并按源序插入新桶（不存在则创建新桶与 `bucket_scope` 并 `writer.set`）。
- **理由**：彻底消除原 `data0` 的三处历史缺陷（空桶泄漏、重复元素 `indexOf` 错删、中间 `splice` 失序），严格满足 Q-06 “空桶自动移除并销毁其子作用域”与动态键增量迁移语义。
- **证据位置**：`docs/delta-relational-selection/evidence/d0/d0_experiments.txt`（`d0_probe_r01_r02` 正负对照三后端通过）。
- **被否的替代方案**：(1) 照搬 `data0` 仅按 `start == 0` 决定 `unshift`/`push` 且保留空桶——违反 Q-06 空桶销毁要求且需 `T : Eq`；(2) 用 `RxList::derived` 包装每个桶——每桶多分配一整套 `PatchableComputed` 的 2 个 Scope + 2 个 Signal + 1 个 Effect，无收益且增加复杂度。
- **错了的返工后果**：若深度顺序或空桶清理存在竞态/泄漏，将直接破坏 `R-01` 与零残留不变量（立项期已由 `R-02` 探针验证）。

### D-03：`index_by` 与 `to_map` 增量状态机（槽位键缓存 + 同键原位更新 + 重复键断言）
- **结论**：
  - `index_by` / `index_by_with_eq` 与 `to_map` / `to_map_with_eq` 均基于 `@map.RxMap::derived_with_eq` 构建，维护与源列表 1-to-1 对齐的 `slot_keys : Array[K]`（删除、替换旧值与 `Reorder` 均直接读缓存键，`get_key` 调用次数为 `0`）。
  - 重复键严格报错（`abort("index_by: duplicate key")` / `abort("to_map: duplicate key")`）：覆盖初算、`ReplaceAll`、`Splice`（新插入键之间冲突，或与未被本 `Splice` 删除的存活键冲突）与 `SetAt`（`new_key != old_key && writer.peek_has(new_key)`）。
  - **相对 `data0` 的增量改进**：`SetAt` 且 `old_key == new_key` 或同一次 `Splice` 删旧键同时插同键时，直接调用 `writer.set(k, new_val)` 发射单条 `MapPatch::Update`（保持键位置不变，`keys()`/`size()` 零触发），而非 `data0` 的 `delete`+`set` 产生冗余 `Delete`+`Add` 与键尾移；移植 `rxList.spec.ts` `indexBy` 用例时明确按此改进口径断言。
  - `Reorder`：仅按 `info.moves` 置换 `slot_keys`，调用 `get_key` `0` 次、`writer` `0` 次（`MapPatch` 为 `0`），确保 `list.map_with_index(...) |> to_map_with_eq(...)` 在 `sort_self`/`swap`/`reposition` 时仅变动索引的条目重算（对齐 `rxList.spec.ts:1152-1202`）。
- **理由**：消除删除/重排时的冗余 `get_key` 调用与同键更新的伪 `Delete`+`Add` 抖动，同时保留重复键早失败契约。
- **证据位置**：`src/map/derived.mbt`、`src/map/pkg.generated.mbti`、`/Users/camus/Work/axii/data0/src/RxList.ts:1003-1091`。
- **被否的替代方案**：照搬 `data0` 在 `SetAt` 中无条件 `delete(oldKey); set(newKey, newValue)`——会触发多余的 `keys()` 变更与 `entries()` 尾移。
- **错了的返工后果**：仅局限于 `src/relational/` 内部，实现期测试可直接覆盖。

### D-04：`to_set` 多重引用计数增量维护
- **结论**：基于 `@set.RxSet::derived` 维护 `counts : Map[T, Int32]`（在 `ctx.on_cleanup` 清理）。`Splice` 先汇总本批次所有 `deleted`（-1）与 `inserted`（+1）的净变化，仅在 `old_count > 0 && new_count == 0` 时 `writer.delete(k)`，仅在 `old_count == 0 && new_count > 0` 时 `writer.add(k)`；`SetAt` 在 `old_value == new_value` 时短路，否则按计数增减；`Reorder` 为零操作；`Clear` 清空 `counts` 并 `writer.clear()`；`ReplaceAll` 重建 `counts` 并 `writer.replace(distinct)`。
- **理由**：直接落实 Q-06 “基于 `ListPatch` 增量维护集合计数”要求，根治原 `data0` 列表存在重复元素时删除一份即误删集合成员的缺陷，同时消除同 `Splice` 删插同值的冗余 `Delete`+`Add`。
- **证据位置**：`src/set/derived.mbt`、`/Users/camus/Work/axii/data0/src/RxList.ts:1092-1123`。
- **被否的替代方案**：不维护 `counts` 直接逐项 `delete`/`add`——遇到 `[1, 2, 1]` 删去一个 `1` 时结果错误。
- **错了的返工后果**：仅限 `src/relational/to_set.mbt`。

### D-05：`create_selection` 与 `create_selections`（`O(1)` 指标映射 + `applied_selected` 镜像 + `auto_reset` 零多余重算）
- **结论**：
  - `create_selection` 与 `create_selections` 共用同一套多选区槽位状态机（`create_selection` 直接产出 `(T, @core.Atom[Bool])` 避免单选区每项多分配 1 元素 `Array`）。
  - 每个选区规格维护：
    - `item_to_indicators : Map[T, Array[@core.Atom[Bool]]]`：唯一元素时数组长度为 `1`（严格 $O(1)$ 查找与翻转），同时天然支持源列表含重复元素；
    - 镜像状态 `applied_single : Ref[T?]`（`Single`）或 `applied_multi : Map[T, Unit]`（`Multi`），在 `compute` 中初始化，仅在 `apply_patch` 处理对应 `SingleChanged`/`MultiChanged` 或 `auto_reset` 时更新，保证同一 `batch` 内并发修改 `source` 与 `selected` 时新创建指标与后续选区 Patch 绝对一致、无状态漂移；
    - 跨 `Runtime` 校验（`Multi(set)` 校验 `physical_equal(source.runtime(), set.runtime())`）及只读 `RxSet` + `auto_reset == true` 构造期早失败校验（`abort("create_selection: auto_reset requires a mutable RxSet")`）。
  - 指标 `Atom[Bool]` 在 `eval_scope` 下创建，并在 `Splice` 删除、`SetAt` 替换、`Clear`、`ReplaceAll` 时立即调用 `ind.dispose()`（长生命周期反复增删无孤立 `Atom` 累积，且 `dispose_signal` 不误触下游重算）。
  - `auto_reset == true`：在 `Splice` / `SetAt` / `Clear` / `ReplaceAll` 应用完本 Patch 的插入与删除后，对任何在 `item_to_indicators` 中剩余数量归零的被删元素，检查实时选中源：
    - `Single(atom)`：若 `atom.peek() == Some(it)`，调用 `atom.set(None)` 并**经由唯一写者 `reconcile_single(None)` 结算 `applied_single`**（`reconcile_single(next)` 读取旧 `applied_single` 并将仍存活的旧指标复位为 `false`、再更新 `applied_single = next` 并点亮新指标，`SingleChanged` 与全部 `auto_reset` 路径均只经此唯一写者修改 `applied_single`）。因此即使同一 `batch` 内并发执行 `selected.set(Some(b)); source.splice(1, 1)`（或 `set`/`clear`/`replace_data`）导致 `SourcePatch` 先于 `SingleChanged` 到达，`reconcile_single(None)` 也会把尚未结算的旧 `applied_single`（如 `Some(a)`）指标立即复位为 `false`，杜绝旧指标永久滞留 `true`；在常规非并发删除路径下，被删元素指标已先解绑销毁，`reconcile_single(None)` 命中空映射零操作，剩余项下游 `Computed` 重算仍严格为 `0`。
    - `Multi(set)`：若 `set.peek_has(it)`，仅调用 `set.delete(it)`（不绕过 `MultiChanged` 提前手改 `applied_multi`，由随之发出的 `SetPatch::Delete(it)` 按序同步 `applied_multi`；被删元素指标已先销毁，零多余重算）。
  - `Reorder`：直接 `writer.reorder_with_info(info)`，复用既有指标，零重算。
- **理由**：满足 $O(1)$ 切换、`batch` 合并零闪烁、`auto_reset` 零多余重算、并发 `batch` 绝对状态一致、重复元素安全、派生 `RxSet`（`SetPatch::Replace`）兼容以及长周期零内存泄漏。
- **证据位置**：`docs/delta-relational-selection/evidence/d0/d0_experiments.txt`（`d0_probe_r03`）、`docs/delta-relational-selection/evidence/d1/d1_experiments.txt`（`d1_exp1` 与 `B-01-neg` 正负对照三后端通过）；`src/core/runtime.mbt:730-765`。
- **被否的替代方案**：(1) 像 `data0` 那样另建独立 `stopAutoResetValue` `Computed` 监听 `source` 且仅支持 `splice`——在 `Clear`/`SetAt`/`ReplaceAll` 下崩溃且额外增加依赖边与波次开销；(2) 用 `Map[T, Atom[Bool]]` 忽略重复元素——源列表含重复项时覆盖前项指标导致静默失联。
- **错了的返工后果**：影响整个 `src/selection/` 性能与一致性不变量（已由 `R-03` 探针验证核心路径）。

### D-06：`create_index_key_selection`（`applied_selected` 镜像 + $O(|\text{selected}| + |\Delta|)$ 偏移更新）
- **结论**：
  - 不要求 `T : Hash + Eq`；维护与源列表 1-to-1 对齐的 `indicators : Array[@core.Atom[Bool]]`（归属 `eval_scope`，删除时即时 `dispose`）与镜像选中集 `applied_single : Ref[Int32?]` / `applied_multi : Map[Int32, Unit]`。
  - `SingleChanged` / `MultiChanged`：直接按索引 `0 <= idx < len` 翻转 `indicators[idx]`（越界或负索引安全忽略），严格 $O(1)$ / $O(|\Delta|)$。
  - `Splice(start, delete_count, deleted, inserted)`：
    - 记 `old_len` 为本次 `Splice` 前 `indicators.length()`，移除并 `dispose` `[start, start + del_len)` 旧指标，为 `inserted` 按 `is_applied_selected(start + i)` 创建新指标并同步 `writer.splice`，记 `new_len = old_len - del_len + ins_len`。
    - 仅当 `del_len != ins_len` 时，遍历 `applied_selected` 中的少量选中索引：
      1. 清理偏移旧槽位：严格限定 **`s >= start + del_len && s < old_len`**（此时 `shifted = s - del_len + ins_len` 必然满足 `start + ins_len <= shifted < new_len`，绝不越界），若 `!is_applied_selected(shifted)` 则 `indicators[shifted].set(false)`；
      2. 点亮落入选中集的新偏移槽位：严格限定 **`s >= start + ins_len && s < new_len`**，执行 `indicators[s].set(true)`（`Atom::set` 等值短路）。
      复杂度 $O(|\text{selected}| + |\text{deleted}| + |\text{inserted}|)$，彻底修复 `data0` `Array.at(-1)` 负索引回绕、越界索引增长/缩容 panic 与并发 `batch` 脏位缺陷。
    - 若 `auto_reset == true` 且 `new_len < old_len`：对 `Single` 检查 `atom.peek() is Some(idx) && idx >= new_len` 时调用 `atom.set(None)` 并**经由唯一写者 `reconcile_single(None)`** 将尚未结算的旧 `applied_single` 指标复位为 `false` 后置 `None`（闭合 `B-01` 同类路径）；对 `Multi` 仅调用 `set.delete(idx)` 删除实时 `set` 中所有 `idx >= new_len`（由 `SetPatch::Delete` 按序同步 `applied_multi`）。
  - `SetAt(index, _, new_value)`：索引未变，复用 `indicators[index]` 并调用 `writer.set(index, (new_value, indicators[index]))`。
  - `Reorder(info)`：按 `info.moves` 置换 `indicators`、调用 `writer.reorder_with_info(info)`，仅对被移动的 `new_i` 同步 `indicators[new_i].set(is_applied_selected(new_i))`。
  - `Clear` / `ReplaceAll`：销毁全部旧指标、按 `is_applied_selected(i)` 重建新指标，并统一调用上述 `maybe_auto_reset(new_len)`（`Single` 经 `reconcile_single(None)` 结算旧 `applied_single`，`Multi` 调用 `set.delete`）。
- **理由**：保证与 `createSelection.spec.ts` 中 `innerRuns`（`4 -> 5 -> 6 -> 7 -> 10 -> 14` 与 `4 -> 6 -> 8`）完全一致，同时修复 `data0` 负索引回绕、越界索引 panic 与并发 `batch` 错位/滞留根因。
- **证据位置**：`/Users/camus/Work/axii/data0/__tests__/createSelection.spec.ts:239-325`、`/Users/camus/Work/axii/data0/src/RxList.ts:1527-1662`、`docs/delta-relational-selection/evidence/d1/d1_experiments.txt`（`d1_exp2`、`d1_exp3` 及 `B-01-neg`/`B-02-neg` 三后端正负对照通过）。
- **被否的替代方案**：在 `Splice` 中读取实时 `atom.peek()` / `set.peek_has()` 而非 `applied_selected`——同一 `batch` 内并发 `source.splice(0, 1)` + `selected.delete(2)` 会漏清已偏移旧指标导致永久脏位。
- **错了的返工后果**：仅局限于 `src/selection/index_key_selection.mbt`，在 `M-02` 并发 `batch` 专项与随机差分测试中直接检出。

### D-07：MoonBit 1.0 零警告编码约定
- **结论**：空 Map 统一使用 `Map([])`（避免 `Map::new()` `[0020]` 与 `{}` `[0082]` 警告）；测试闭包在 `with_scope` 内使用 `assert_*` 时采用 `() => { ... }` 或显式 `fn() raise { ... }`（避免 `[0027]` 警告）；每次检查点前执行 `moon info && moon fmt` 并验证 `bash scripts/ci.sh` 六段全绿。
- **理由**：d0 探针实证这三类写法在 MoonBit 1.0 `--deny-warn` 下会直接报错。
- **证据位置**：`docs/delta-relational-selection/evidence/d0/d0_experiments.txt`。
- **被否的替代方案**：无。
- **错了的返工后果**：CI 第 3 段 `moon check --deny-warn` 直接拦截。

## 4. 风险清单

| 编号 | 不确定的量 | 依赖它的决定 | 消除方式与分支 | 状态 |
|---|---|---|---|---|
| R-01 | `src/relational` 与 `src/selection` 的 `moon.pkg`（含 `for "test"` 跨包导入）、`pub(all) enum SelectionSource[T]` 及 `physical_equal` 在 `RxList`/`Atom` 上是否三后端 `--deny-warn` 零警告 | D-01, D-07 | 立项期义务：d0 干净克隆三后端编译与测试探针已通过（`evidence/d0/d0_experiments.txt`）；已锁定 `pub(all) enum`、`Map([])` 与精简生产导入 | **已退休** |
| R-02 | `group_by` 动态分组键 `item_scope` 与 `main_effect` 在同 `batch` 删除+改键下的执行顺序，以及空桶 `bucket_scope.dispose()` 即时释放与零残留是否三后端成立 | D-02 | 立项期义务：d0 `d0_probe_r01_r02` 正负对照三后端通过（`evidence/d0/d0_experiments.txt`），确认 `main_effect` 先于 `item_scope` 执行且空桶销毁后 `active_scopes` 即时下降、总销毁 `is_clean() == true` | **已退休** |
| R-03 | `create_selection` 在 100 项 `RxList` 切换、同 `batch` 连续/往返切换及 `auto_reset` 删除已选项时是否严格满足 $O(1)$ 非相关项 0 重算、0 闪烁与零残留 | D-05 | 立项期义务：d0 `d0_probe_r03` 正负对照三后端通过（`evidence/d0/d0_experiments.txt`），确认 `100 -> 102 -> 104 -> 104 -> 104` 且负向对照（200 != 102）被立即拒绝 | **已退休** |
| R-04 | `group_by` 完整 5 类 `ListPatch`（含同 `Splice` 删插同键保留桶、中间 `Splice` 严格源序、`Reorder` 诱导重排与 `QueueScheduler` 延迟刷新/中途销毁）及 `index_by`/`to_map`/`to_set` 全边界是否存在遗漏 | D-02, D-03, D-04 | 排入 `M-01`：已由 `M-01-S1`（提交 `aad0dd3`）29 条白盒/黑盒测试、4 组真实代码变异自查与 `cycle 1` 验收者干净克隆三后端复验 + 5 组独立对抗差分测试（含 200 步 `group_by`、100 步 `QueueScheduler`、150 步 `to_set`/`index_by`/`to_map`）+ 第 5 组独立变异检验全部通过消除 | **已退休** |
| R-05 | `create_selection`、`create_selections`、`create_index_key_selection` 在重复元素、并发 `batch`（`source` 与 `selected` 同批变更）、派生只读 `RxSet`、`Reorder`、越界索引与 `QueueScheduler` 下的精确计数与零残留 | D-05, D-06 | 排入 `M-02`：已由 `M-02-S1`（提交 `18207c1`）27 条白盒/黑盒测试（含 `createSelection.spec.ts` 全 8 条精确 `innerRuns` 用例、100 项 $O(1)$ / 并发 `batch` / 越界索引 / 重复元素 / `QueueScheduler`）、4 组变异自查与 `cycle 2` 验收者干净克隆三后端复验 + 5 组独立对抗差分测试（含 200 步 `create_selection`、200 步 `create_index_key_selection`、150 步 `create_selections` 共享源、100 步 `QueueScheduler`、`MultiChanged` 合并零闪烁）+ 2 组独立变异检验全部通过消除 | **已退休** |
| R-06 | `rxList.spec.ts` 与 `createSelection.spec.ts` 全量规格条目、跨包组合链路（`map_with_index -> to_map_with_eq`、`create_selection -> to_map_with_eq` + `intersection(to_set)`）与随机多步差分模型一致性 | D-01..D-06 | 排入 `M-03`：已由 `M-03-S1`（提交 `c0c9ee4`）`evidence/cycle-3/spec_alignment.md` 全量对照表（`createSelection.spec.ts` 8/8、`rxList.spec.ts` 9/9、`coverage.spec.ts` 3/3、`rxMap.spec.ts` 3/3）、跨包联测、两包 7 算子族各 150 步 `SyncScheduler` + 120 步 `QueueScheduler` 随机差分压测、4 组变异自查及 `cycle 3` 验收者干净克隆终态全量核验（三后端 `455/455 passed`、2 组独立变异拦截、目录与 `data0` 边界核查）全部通过消除 | **已退休** |

## 5. 验收契约

### C-01：跨集合增量关系算子契约（对应核心目标 1；A 类）
- **人口的权威来源**：`src/relational/` 全部公开导出符号（由 `moon info` 生成的 `src/relational/pkg.generated.mbti` 权威列举）及对应白盒/黑盒测试集（对照 `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts` 中全部 `groupBy`、`indexBy`、`toMap`、`toSet` 规格项）。
- **信任基**：MoonBit 1.0 编译器与测试运行器（`native`/`js`/`wasm-gc`）、仓库既有的 `scripts/ci.sh` 六段门禁与 `src/core` `RetainedDiagnostics`。
- **未知即失败**：任何编译警告（`--deny-warn`）、`.mbti` 漂移、测试失败、非归属子包改动或 `RetainedDiagnostics::is_clean() == false` 均直接判定失败。
- **残余容忍**（抄录自 Task「价值判断」）：伪增量全量重算容忍 `0`；销毁与空桶移除后 `RetainedDiagnostics` 存活节点与边残留容忍 `0`；三后端编译警告与测试失败容忍 `0`。
- **执行命令与预期结果**：
  - `bash scripts/ci.sh`（退出码 `0`，三后端全绿、0 警告、`.mbti` 零漂移）；
  - `moon test -p fluxionlab/delta/relational --target native/js/wasm-gc -v`（全绿，含 `get_key` 调用次数断言、空桶即时销毁断言、重复元素计数断言与 `RetainedDiagnostics::is_clean() == true`）；
  - `git diff --name-only e5e7a8e -- src/` 仅含 `src/relational/`（及 `M-02` 后的 `src/selection/`）。
- **资格化方式**：在真实代码路径上执行正向与负向对照（例如人为注释空桶 `bucket.scope.dispose()` 或破坏 `to_set` 计数/引入全量重算，验证对应契约测试立即变红，还原后变绿）。
- **d0 真实切片运行记录**（`docs/delta-relational-selection/evidence/d0/d0_experiments.txt`）：
  - 成员数：`1` 项探针用例（覆盖 `group_by` 动态键迁移、空桶销毁、同 `batch` 删改顺序、`to_map_with_eq`、`to_set`、`list_ops` 测试导入，三后端共 `3` 次运行 + `1` 次负向对照）。
  - 计数：正向 `3/3 通过、0 失败、0 未知`；负向对照（移除 `ob.scope.dispose()`）`1/1 预期失败`（拒绝空桶泄漏）。
  - 单位成本：基线全量 `bash scripts/ci.sh` 暖缓存 `0.51s`（冷编译 `4.30s`）；单包测试中位耗时 `0.03s`（5 次采样：`0.03, 0.03, 0.03, 0.03, 0.03s`）。

### C-02：高性能选区管理原语契约（对应核心目标 2；A 类）
- **人口的权威来源**：`src/selection/` 全部公开导出符号（由 `moon info` 生成的 `src/selection/pkg.generated.mbti` 权威列举）及对应白盒/黑盒测试集（逐条覆盖 `/Users/camus/Work/axii/data0/__tests__/createSelection.spec.ts` 全部 `8` 条用例与 `rxList.spec.ts` `chained with createSelection` 用例）。
- **信任基**：MoonBit 1.0 编译器与测试运行器（`native`/`js`/`wasm-gc`）、仓库既有的 `scripts/ci.sh` 六段门禁与 `src/core` `RetainedDiagnostics`。
- **未知即失败**：任何编译警告、`.mbti` 漂移、测试失败、非相关项误触发（`innerRuns` 超预期）或 `RetainedDiagnostics::is_clean() == false` 均判定失败。
- **残余容忍**（抄录自 Task「价值判断」）：选区切换时非相关项误触发重算容忍 `0`；伪增量全量重算容忍 `0`；销毁后 `RetainedDiagnostics` 存活节点与边残留容忍 `0`；三后端编译警告与测试失败容忍 `0`。
- **执行命令与预期结果**：
  - `bash scripts/ci.sh`（退出码 `0`，三后端全绿、0 警告、`.mbti` 零漂移）；
  - `moon test -p fluxionlab/delta/selection --target native/js/wasm-gc -v`（全绿，含 `createSelection.spec.ts` 全 8 条精确 `innerRuns` 断言、$N \ge 100$ 单/多选切换 $O(1)$ 断言、`auto_reset` 零多余重算断言与 `RetainedDiagnostics::is_clean() == true`）；
  - `git diff --name-only e5e7a8e -- src/` 严格仅含 `src/relational/` 与 `src/selection/`。
- **资格化方式**：正向 + 负向对照（人为在切换选中项时触碰无关指标，验证 `inner_runs` 断言立即失败，如 d0 负向对照 `200 != 102`，还原后变绿）。
- **d0 / d1 真实切片运行记录**（`docs/delta-relational-selection/evidence/d0/d0_experiments.txt`、`docs/delta-relational-selection/evidence/d1/d1_experiments.txt`）：
  - `d0` 成员数：`1` 项 100 元素探针用例（覆盖单选切换、同 `batch` 连续/往返合并、`auto_reset` 删除与 `to_map_with_eq` 联测，三后端共 `3` 次运行 + `1` 次负向对照）；正向 `3/3 通过、0 失败、0 未知`，负向对照（触碰无关指标）`1/1 预期失败`（`200 != 102` 精准拦截）。
  - `d1` 成员数：`3` 项边界探针用例（`d1_exp1` 覆盖 `D-05` `Splice`/`SetAt`/`Clear`/`ReplaceAll` 并发 `batch` `Single + auto_reset` 与常规 0 多余重算、`d1_exp2` 覆盖 `D-06` 并发 `batch` `Single + auto_reset`、`d1_exp3` 覆盖 `D-06` 越界/负索引增长与缩容安全，三后端共 `9` 次运行 + `2` 次负向对照）；正向 `9/9 通过、0 失败、0 未知`，负向对照 `B-01-neg`（`[true, false] != [false, false]`）与 `B-02-neg`（`Array::at` 越界 panic）`2/2 预期失败`。
  - 单位成本：单包测试 5 次采样中位 `0.03s`（`0.03, 0.03, 0.03, 0.03, 0.03s`）。

## 6. 圈计划

### M-01（竖切片）：`src/relational/` 跨集合增量关系算子全集
- **状态**：`已完成`
- **可观察结果**：建成 `fluxionlab/delta/relational` 包，完整交付 `group_by`、`index_by`/`index_by_with_eq`、`to_map`/`to_map_with_eq`、`to_set` 与白盒/黑盒契约测试，在三后端通过 `bash scripts/ci.sh` 且全部增量计数、空桶销毁、重复计数与零残留断言全绿。
- **覆盖的 Task 要求**：核心目标 1、`R-01`、`R-02`、`R-03`、`R-07`（关系算子部分）、`R-08`。
- **前置里程碑**：无（首个竖切片里程碑）。
- **验收命令**：`bash scripts/ci.sh`；`moon test -p fluxionlab/delta/relational --target native/js/wasm-gc -v`；`git diff --name-only e5e7a8e -- src/`。
- **退休的风险**：`R-04`。
- **进度量**：`未完成里程碑数(down)`（初值 `3`，完成后记 `2`）。
- **估算圈数及依据**：`1–2 圈`（参考前序任务 Q-04 `src/map/` 与 `src/set/` 各自 1 圈一次收敛，每步工作者 `7–12 分钟`、验收 `4–6 分钟`）。
- **量反映不了的完成条件**：
  1. `group_by` 完整处理 5 类 `ListPatch` + 动态键 `Atom` 迁移 + 空桶自动移除与 `bucket_scope.dispose()` + 同 `Splice`/`SetAt` 同键不重建桶 + `Reorder` `get_key` 调用 `0` 次 + `QueueScheduler`；
  2. `index_by`/`index_by_with_eq` 与 `to_map`/`to_map_with_eq` 缓存槽位键（删除/重排 0 次调用 `get_key`）、重复键早失败、同键原位 `Update`、`Reorder` 零 `MapPatch`；
  3. `to_set` 多重引用计数（含重复元素删除不误删与同 `Splice` 删插同值 0-Patch）；
  4. ≥100 项 `push` 增量计数断言 + 全生命周期 `RetainedDiagnostics::is_clean() == true` + ≥3 组真实代码变异自查留证于 `evidence/cycle-<c>/`；
  5. `src/` 改动仅限 `src/relational/`，`/Users/camus/Work/axii/data0` 零修改。
- **初始步划分**：
  - **`M-01-S1`**：实现 `src/relational/`（`moon.pkg`、`helpers.mbt`、`group_by.mbt`、`index_by.mbt`、`to_map.mbt`、`to_set.mbt`、`relational_wbtest.mbt`、`relational_test.mbt`、`pkg.generated.mbti`），完成 `moon info && moon fmt`、≥3 组变异自查、`bash scripts/ci.sh` 全绿并提交检查点。

### M-02：`src/selection/` 高性能选区管理原语全集
- **状态**：`已完成`
- **可观察结果**：建成 `fluxionlab/delta/selection` 包，完整交付 `SelectionSource[T]`、`create_selection`/`create_single_selection`/`create_multi_selection`、`create_selections`、`create_index_key_selection`/`create_single_index_key_selection`/`create_multi_index_key_selection` 与白盒/黑盒契约测试，逐条通过 `createSelection.spec.ts` 全部 8 条用例及 100 项 $O(1)$ / `auto_reset` / 并发 `batch` / 零残留断言。
- **覆盖的 Task 要求**：核心目标 2、`R-04`、`R-05`、`R-06`、`R-07`（选区部分）、`R-08`。
- **前置里程碑**：`M-01`。
- **验收命令**：`bash scripts/ci.sh`；`moon test -p fluxionlab/delta/selection --target native/js/wasm-gc -v`；`git diff --name-only e5e7a8e -- src/`。
- **退休的风险**：`R-05`。
- **进度量**：`未完成里程碑数(down)`（承接值 `2`，完成后记 `1`）。
- **估算圈数及依据**：`1–2 圈`（参考前序任务 Q-03/Q-04 单包实现均值 `10–14 分钟/步`、验收 `5–6 分钟/圈`）。
- **量反映不了的完成条件**：
  1. 逐条移植并通过 `createSelection.spec.ts` 全部 8 条用例（含精确 `innerRuns`：`4/5/6/7/7`、`4/6/8/9/10/10`、`4/6/6/7`、`3/6/8`、`4/5/6/7/10/14`、`4/6/8`）及 `rxList.spec.ts` `chained with createSelection`（派生 `RxSet` `SetPatch::Replace` + `to_map_with_eq`）；
  2. 100 项源列表上单选切换（+2，98 项 0 重算）、多选单增删（+1，99 项 0 重算）、同 `batch` 连续/往返切换（0 闪烁）与 `auto_reset == true` 删除已选项（0 多余重算）全部断言通过；
  3. 重复元素、并发 `batch`（`source` 与 `selected` 同批修改）、5 类 `ListPatch`、`QueueScheduler`、越界索引与只读 `RxSet + auto_reset` 早失败均覆盖且 `RetainedDiagnostics::is_clean() == true`；
  4. ≥3 组真实代码变异自查留证于 `evidence/cycle-<c>/`；`src/` 改动仅限 `src/relational/` 与 `src/selection/`。
- **初始步划分**：
  - **`M-02-S1`**：实现 `src/selection/`（`moon.pkg`、`selection.mbt`、`index_key_selection.mbt`、`selection_wbtest.mbt`、`selection_test.mbt`、`pkg.generated.mbti`），完成 `moon info && moon fmt`、≥3 组变异自查、`bash scripts/ci.sh` 全绿并提交检查点。

### M-03：全量规格对齐、随机差分模糊压测与终态收口
- **状态**：`已完成`
- **可观察结果**：完成 `createSelection.spec.ts`（8 条）与 `rxList.spec.ts`（`groupBy`/`indexBy`/`toMap`/`toSet` 与 `createSelection` 联测，含 `map_with_index -> to_map_with_eq` 与 `create_selection -> to_map_with_eq + intersection(to_set)`）逐项规格对照表及补测；新增 ≥100 步确定性随机差分模糊测试（对比朴素参考模型验证 `group_by`/`index_by`/`to_map`/`to_set`/`create_selection`/`create_index_key_selection` 在 5 类 `ListPatch` + 动态键/选区切换 + `batch` + `QueueScheduler` 下零偏差与零残留）；全仓六段 CI 在干净克隆三后端全绿。
- **覆盖的 Task 要求**：核心目标 1、2、`R-06`、`R-07`、`R-08`。
- **前置里程碑**：`M-01`、`M-02`。
- **验收命令**：`bash scripts/ci.sh`；`moon test -p fluxionlab/delta/relational -p fluxionlab/delta/selection --target native/js/wasm-gc -v`；`git diff --name-only e5e7a8e -- src/`；`git -C /Users/camus/Work/axii/data0 diff --stat`。
- **退休的风险**：`R-06`。
- **进度量**：进入 `M-03` 时换量为 `M-03 收口清单剩余数(down)`（初值 `4`：1. 规格逐项对照表与补测；2. 跨包联测与 ≥100 步随机差分压测；3. ≥3 组变异自查；4. 全仓三后端 CI 与目录边界核查）。
- **估算圈数及依据**：`1 圈`（参考前序任务 Q-03 `M-04` 收口步实测工作者 `8 分钟`、验收 `4 分钟`）。
- **量反映不了的完成条件**：
  1. `docs/delta-relational-selection/evidence/cycle-<c>/spec_alignment.md` 逐行对照 `createSelection.spec.ts`（8/8）与 `rxList.spec.ts` 全部相关用例（100% 对齐，显式标注 D-02/D-03 改进差异）；
  2. 确定性随机差分压测在 `native`/`js`/`wasm-gc` 全绿且结束后 `RetainedDiagnostics::is_clean() == true`；
  3. 干净克隆 `bash scripts/ci.sh` 六段全绿、`.mbti` 整洁无私有类型泄漏、`src/` 仅含 `src/relational/` 与 `src/selection/`、`data0` 零修改。
- **初始步划分**：
  - **`M-03-S1`**：补充跨包联测与确定性随机差分测试，产出 `spec_alignment.md` 与 ≥3 组变异自查证据，通过 `bash scripts/ci.sh` 并提交检查点。

## 7. 估算与硬预算

- **预计总圈数 `C = 5`**（历史实测参考来源：前序相邻任务 `docs/delta-list-operators/retro.md` 终态总结——4 个实现步共 `4/6` 圈收官，工作者均值 `10.0 分钟/步`、验收者均值 `5.5 分钟/圈`、独立评审均值 `4.5 分钟/次`、运行期复评率 `0%`；本任务共 3 个计划实现步，理想 `3 圈` + `2 圈` 缺陷/复验缓冲 = `5 圈`）。
- **测试单位成本实测**（`d0_experiments.txt`）：单包定向测试中位 `0.03s`（5 次采样），全仓 6 段 `bash scripts/ci.sh` 暖缓存 `0.51s` / 冷编译 `4.30s`。
- **假设与下一次核对点**：假设 `M-01`、`M-02`、`M-03` 各在 `1 圈` 内收敛且不触发架构再设计；核对点为 `M-01` 验收结束时（若 `M-01` 超 1 圈或暴露跨包结构缺陷，由验收者/复评修正 `C`）。
- **硬预算**（独立于估算，不可上调）：
  - 付费验证上限：`0 美元`（来源：Task「价值判断」与队列 `各项共同约定`）；当前已用量：`0 美元`。
  - 圈数与墙钟：用户未设硬上限；受协议首次立项修订上限 `d <= 3` 约束。
