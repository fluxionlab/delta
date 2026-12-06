# 验收记录：`delta-list-operators`

## 未闭合缺陷

无（`c=1` 独立验收 `M-01` 零阻塞缺陷，`M-01` 已标 `已完成`，`R-03` 已退休；进入 `M-02`）。

## 根因与范围

无（`c=1` 在代码检查点 `ce50d8b` 的干净克隆上独立执行 `bash scripts/ci.sh` 六段全绿，三后端 `208/208 passed` 零警告、`.mbti` 零漂移，`src/` 改动严格限于 `src/list_ops/`，`/Users/camus/Work/axii/data0` 零修改；并独立追加 6 项对抗测试在三后端 `25/25 passed` 且 `RetainedDiagnostics::is_clean() == true`，证据见 `docs/delta-list-operators/evidence/cycle-1/accept_c1.txt`）。

## 下一步要达成的结果

- **目标里程碑与步**：`M-02` / `M-02-S1`（在 `src/list_ops/` 实现 `to_sorted`、`slice`、`concat`、`concat_all` 与配套白盒/黑盒契约测试，退休风险 `R-04`）。
- **须成立的不变量与输入范围**：
  1. **包边界与公开契约（R-08 / D-01）**：`src/list_ops/moon.pkg` 仅依赖 `fluxionlab/delta/core`、`fluxionlab/delta/patch`、`fluxionlab/delta/list`；`src/` 下仅改动 `src/list_ops/`（`src/core/`、`src/patch/`、`src/list/`、`src/moon.pkg` 及仓库根共享文件与 `/Users/camus/Work/axii/data0` 均零改动）；4 项算子均返回只读派生 `@list.RxList[T]`、公开索引统一为 `Int32`、不要求 `T : Eq`、支持可选 `scheduler? : &@core.Scheduler`。
  2. **`to_sorted`（R-03）**：
     - 支持自定义 `compare : (T, T) -> Int32`，相等排序键在 `native`/`js`/`wasm-gc` 三后端均保持确定性稳定顺序（按源索引升序决胜）；
     - 完整增量处理全部 5 类 `ListPatch`（`Splice`、`SetAt`、`Reorder`、`Clear`、`ReplaceAll`）与 `force_recompute`：`Splice` 与 `SetAt` 无需 `T : Eq` 即可精确定位并维护排序视图；`Reorder` 同步源索引并在相等键相对源序反转时恢复稳定顺序、唯一键列表零多余下游写入；`Clear` 零 `compare` 调用；
     - **增量复杂度判定**：100 项 `RxList` 上 `push` 1 项时 `compare` 新增调用次数满足二分查找上界 $\le 8$ 次（$\lceil \log_2(101) \rceil + 1$）。
  3. **`slice`（R-04）**：
     - 起止索引支持正数、负数、省略、越界（含 `start > end`、`start >= len`、负值绝对值大于长度）以及 `Int32` 极值（`Int32::min` / `Int32::max`）不发生整型溢出或回绕，语义与 JS `Array.prototype.slice` 对齐；
     - 完整增量处理全部 5 类 `ListPatch`（含单批多 Patch 连续重放一致）：窗口外 `push`/`set`/`unshift`/`reorder` 零下游写入与零多余 Patch；窗口内 `SetAt` 仅局部 `set`；完全落在窗口内的 `Reorder` 透传平移后的 `Reorder`；跨越窗口边界的 `Reorder` 仅更新窗口内实际变化位置；`Clear`/`ReplaceAll` 正确收敛。
  4. **`concat` 与 `concat_all`（R-04）**：
     - 支持 0 个源、空源、多个异源以及同一 `RxList` 在参数中重复出现（如 `concat(a, [a])` 或 `concat_all(rt, [a, b, a])`），无需 `T : Eq`；
     - 完整增量处理全部 5 类 `ListPatch` 及多源同批并发变更：各源变更均精确平移至对应偏移位，不发生同批多 Patch 或同源重复偏移错位；100 项列表拼接后对单个源 `push` 1 项仅发出 1 次局部追加（无全表重建）。
  5. **生命周期、调度与零残留（R-07 / R-04）**：全部算子支持提前 `.dispose()`、自定义 `QueueScheduler` 与外层 `OwnerScope::dispose()`，销毁后 `RetainedDiagnostics::is_clean() == true`（存活节点与依赖边严格归零）。
- **完成条件**：
  - `moon info && moon fmt` 后更新并纳入 `src/list_ops/pkg.generated.mbti`（无未提交漂移、无私有类型泄漏）；
  - `bash scripts/ci.sh` 六段门禁（格式、`.mbti`、`--deny-warn`、`native`/`js`/`wasm-gc` 测试）全绿；
  - 交付前完成真实代码变异自查（确认测试能拒绝 `to_sorted` 伪全量/线性扫描、`slice` 窗口外多余写或极值溢出、`concat` 同源偏移错位等退化并还原通过），证据输出写入 `docs/delta-list-operators/evidence/cycle-2/`；
  - 检查点提交推送至 `origin delta-list-operators`，在验收记录末尾写明「工作者提案」，标 `M-02` `待审`。
- **下一圈可二元判定的预期（供 `c=2` 验收者核对）**：
  1. `bash scripts/ci.sh` 在代码检查点干净克隆上三后端（`native`/`js`/`wasm-gc`）零警告全绿，测试总数较 `c=1`（`208`）显著增加，且覆盖 `to_sorted`（100 项 `push` `compare` $\le 8$、相等键 `Reorder` 稳定性）、`slice`（负/越界/`Int32` 极值索引、窗口外 0 写、窗口内 `Reorder` 透传、单批多 Patch）与 `concat`/`concat_all`（多源、空源、同源重复 `concat(a, [a])`、全部 5 类 `ListPatch`）及 `RetainedDiagnostics::is_clean() == true`。
  2. `git diff --name-only origin/main...HEAD -- src/` 仅含 `src/list_ops/` 下文件，且 `/Users/camus/Work/axii/data0` 零修改。
  3. 交付检查点已推送至 `origin delta-list-operators`，`docs/delta-list-operators/evidence/cycle-2/` 含完整测试与变异自查证据，验收记录末尾包含完整「工作者提案」且 `M-02` 已标 `待审`。
- **预计投入**：工作者 `M-02-S1` 约 `10–15 分钟` + 验收者 `c=2` 约 `5–7 分钟`（费用 `0 美元`）。

## 门禁

- **当前应红（尚未交付）**：`src/list_ops/pkg.generated.mbti` 尚未导出 `to_sorted`、`slice`、`concat`、`concat_all`（`M-02` 算子剩余数 = `3`）。
- **完成应绿**：
  - `bash scripts/ci.sh`（六段全绿：`moon fmt --check`、`.mbti` 零漂移、三后端 `moon check --deny-warn`、三后端 `moon test` 全通过）；
  - `git diff --name-only origin/main...HEAD -- src/` 仅包含 `src/list_ops/` 下文件；
  - `docs/delta-list-operators/evidence/cycle-2/` 含本步 CI、边界与真实代码变异自查证据。
- **不得退化**：既有 `src/core/`、`src/patch/`、`src/list/`（`189` 项）与已完成 `M-01` 的 `src/list_ops/`（`19` 项）合计 `208/208` 三后端测试全部保持通过且不新增残留。

## 工作者提案

- **本步做了什么（`M-02-S1`）**：
  1. 在 `src/list_ops/` 实现 `to_sorted`（`src/list_ops/to_sorted.mbt`）：维护双视图 `by_source` / `by_sorted`（`SortEntry[T]`），以确定性底向上稳定归并排序建表并按 `(compare(a, b), src_idx)` 决胜；完整增量处理 5 类 `ListPatch`（`Splice` 直接按 `by_source` 降序删除 + 更新后缀 `src_idx` 后二分查找 $O(\log N)$ 插入；`SetAt` 原位发 `writer.set` 否则删除后二分插入；`Reorder` 同步 `src_idx`、唯一键零下游写入、仅在相等键相对源序反转时局部重排并 `writer.reorder`；`Clear` 零 `compare` 调用；`ReplaceAll` 稳定重建），无需 `T : Eq`。
  2. 在 `src/list_ops/` 实现 `slice`（`src/list_ops/slice.mbt`）：采用 `Int64` 溢出安全的 `normalize_slice_bounds` 完整对齐 JS `Array.prototype.slice`（含正负、省略、越界及 `Int32::min`/`Int32::max` 极值），基于轻量 `mirror` 严格按序重放单批多 Patch；`Splice` 以双段存活区间 `H`/`T` 右到左最小修补（窗口外变更零下游写）；`SetAt` 仅窗口内写入；`Reorder` 区分窗口外（0 写）、全窗口内/无跨界（透传平移 `Reorder`/`ReorderInfo`，正确跳过窗口外固定点）与跨边界（仅对窗口内变化槽位发 `writer.set`）；`Clear`/`ReplaceAll` 精确收敛，无需 `T : Eq`。
  3. 在 `src/list_ops/` 实现 `concat` 与 `concat_all`（`src/list_ops/concat.mbt`）：基于内部 `ConcatPatch::SourcePatch(slot_idx, ListPatch[T])` 与逐源实时长度数组 `lengths`，完整支持 0 源、空源、多源、单批并发多源以及同一 `RxList` 重复出现（`concat(a, [a])`、`[a, b, a]`、`[a, a, a]`）；精确平移 5 类 `ListPatch`（含平移 `ReorderInfo` 元数据与多源局部 `Splice` 隔离），无需 `T : Eq`。
  4. 新增黑盒契约测试 `to_sorted_test.mbt`（5 项）、`slice_test.mbt`（5 项）、`concat_test.mbt`（5 项）与白盒测试 `list_ops_wbtest.mbt`（+2 项），覆盖 100 项 `to_sorted` `push` 比较次数 $\le 8$ 与删除 0 比较、`slice` 窗口外 0 写与极值边界、`concat` 100 项单次局部 `Splice`、同源重复、单批多 Patch、`QueueScheduler`、提前 `dispose()`、级联流水线与 `RetainedDiagnostics::is_clean() == true`；执行 `moon info && moon fmt` 更新 `src/list_ops/pkg.generated.mbti`（零私有类型泄漏）。
  5. 完成 5 组真实代码变异自查（`to_sorted` 退化线性扫描、`to_sorted` 跳过相等键重排修复、`slice` `Int32::min` 取反溢出、`slice` 窗口外冗余 `SetAt`、`concat` 误用 `sources[i].peek_length()` 偏移错位），均被测试套件直接拒绝且还原后全绿；证据落盘于 `docs/delta-list-operators/evidence/cycle-2/mutation_self_check.txt` 与 `docs/delta-list-operators/evidence/cycle-2/ci_and_boundary.txt`。
  6. 代码检查点提交：`6de2176`（`feat(list_ops): implement incremental to_sorted, slice, concat, and concat_all (M-02-S1)`），已随文档证据提交推送至 `origin delta-list-operators`。
- **实际投入**：约 `12 分钟`（费用 `0 美元`；处于 `10–15 分钟` 预计投入区间内）。
- **对照预期的完成情况**：
  1. 预期 1（三后端 `bash scripts/ci.sh` 零警告全绿、测试显著增加并覆盖 `to_sorted`/`slice`/`concat`/`concat_all` 核心不变量与零残留）：全部通过——`bash scripts/ci.sh` 六段全绿，三后端（`native`/`js`/`wasm-gc`）均 `225/225 passed`（较 `c=1` 的 `208` 新增 `+17` 项），零警告，`.mbti` 零漂移（证据：`docs/delta-list-operators/evidence/cycle-2/ci_and_boundary.txt`）。
  2. 预期 2（目录强隔离与 `data0` 只读）：通过——`git diff --name-only origin/main...HEAD -- src/` 仅包含 `src/list_ops/` 下 14 个文件，`src/list_ops/moon.pkg` 仅依赖 `core`/`patch`/`list`，`/Users/camus/Work/axii/data0` 零修改。
  3. 预期 3（检查点推送、证据落盘、提案与 `M-02` 标 `待审`）：已完成，`M-02` 已在设计文档中标为 `待审`。
- **进度量的本步值及来源**：`M-02 算子剩余数(down)` 本步工作者自测值为 `0`（`to_sorted`、`slice`、`concat`/`concat_all` 均已实现并导出于 `src/list_ops/pkg.generated.mbti` 且通过全部门禁；正式进度记录待 `c=2` 验收者独立复跑确认）。
- **下一步提案及理由**：建议 `c=2` 验收者于代码检查点 `6de2176` 的干净克隆上独立复验 `M-02`；若验收通过并退休 `R-04`，进入 `M-03-S1`（实现列表到标量 `Atom` 算子 `reduce_to_atom`/`reduce_to_atom_with_eq` 与共享 `find_engine` 驱动的 `find_index`/`find`/`find_with_eq`/`some`/`every`）。
- **复评或换量提案**：无需复评；无决定证伪或估算漂移（`M-02-S1` 实测 `12 分钟` 符合预期）；`M-02` 验收通过后由验收者按圈计划换量为 `M-03 算子族剩余数(down)`（初值 `2`）。
- **向主 agent 提过的问题及得到的回答**：无（设计 `D-01`、`D-04`、`D-05` 及验收记录规格无歧义）。
