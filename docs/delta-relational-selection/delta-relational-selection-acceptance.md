# 验收记录：`delta-relational-selection`

## 未闭合缺陷

无（`M-01` 已在 `cycle 1` 独立复验通过并标为 `已完成`，`R-04` 已退休；当前尚无未闭合实现缺陷或验证缺口）。

## 根因与范围

无实现缺陷或验证缺口（`cycle 1` 在干净克隆复验提交 `aad0dd3`：`bash scripts/ci.sh` 六段全绿、`native`/`js`/`wasm-gc` 三后端 `416/416 passed`、零警告、`.mbti` 零漂移；`src/relational/` 29 条测试三后端全绿；5 组独立对抗差分与边界测试在三后端 `34/34 passed` 且 `RetainedDiagnostics::is_clean() == true`；独立变异检验破坏 `group_by` `Reorder` 诱导重排透传立即被 `relational_test.mbt:259` 拦截；目录边界仅含 `src/relational/` 9 个文件、`/Users/camus/Work/axii/data0` 零修改）。

## 下一步要达成的结果

- **归属里程碑与步**：`M-02`（`src/selection/` 高性能选区管理原语全集）— `M-02-S1`。
- **要成立的不变量**：
  1. 包边界与公开契约（`D-01`、`R-04`、`R-05`、`R-08`）：`src/selection/`（包 `fluxionlab/delta/selection`）生产依赖严格仅含 `core`、`patch`、`list`、`set`（不引入未使用的 `map`，跨包联测依赖 `list_ops`、`relational` 仅限 `for "test"`）；公开导出 `pub(all) enum SelectionSource[T] { Single(@core.Atom[T?]); Multi(@set.RxSet[T]) }`、`create_selection`、`create_single_selection`、`create_multi_selection`、`create_selections`、`create_index_key_selection`、`create_single_index_key_selection`、`create_multi_index_key_selection`（均支持 `auto_reset? : Bool = false` 与 `scheduler? : &@core.Scheduler`；`create_selections` 接收 `Array[(SelectionSource[T], Bool)]`），无私有类型泄漏进 `pkg.generated.mbti`；跨 `Runtime` 与只读 `RxSet + auto_reset == true` 均在构造期明确 `abort`。
  2. `create_selection` / `create_selections` 正确性与并发一致不变量（`D-05`、`R-04`、`B-01`、`N-02(1)`）：返回只读派生 `RxList[(T, @core.Atom[Bool])]` / `RxList[(T, Array[@core.Atom[Bool]])]`；完整增量处理 `Splice`、`SetAt`、`Reorder`、`Clear`、`ReplaceAll` 全部 5 类 `ListPatch` 及单选 `Atom[T?]` / 多选 `RxSet[T]`（含派生只读 `RxSet` 的 `SetPatch::Replace`）变更；源列表含重复元素时删除某槽位仅移除并销毁该槽位对应指标，不误伤同值存活项；被删槽位指标 `Atom[Bool]` 即时 `dispose`；同 `batch` 内并发修改 `source` 与 `selected`（含 `Single + auto_reset == true` 的全部 `Splice`/`SetAt`/`Clear`/`ReplaceAll` 路径）不存在旧指标滞留 `true` 或状态漂移；支持 `QueueScheduler` 延迟刷新与中途销毁。
  3. `create_index_key_selection` 正确性与安全不变量（`D-06`、`R-05`、`B-01`、`B-02`）：不要求 `T : Hash + Eq`；支持单选 `Atom[Int32?]` 与多选 `RxSet[Int32]`、`auto_reset` 与 `scheduler`；完整增量处理 5 类 `ListPatch`，`Splice` 偏移更新满足 $O(|\text{selected}| + |\Delta|)$ 且当选中索引越界（`s >= old_len`）或为负值时增长/缩容均安全无 panic；`auto_reset == true` 时自动清理所有越界选中索引（`idx >= new_len`）且并发 `batch` 下无旧指标滞留 `true`。
  4. $O(1)$ 局部通知与 `auto_reset` 零多余重算不变量（`R-06`）：在 $N \ge 100$ 项源列表上切换单选时仅旧选中项与新选中项对应的 `Atom[Bool]` 翻转（`+2`，其余 98 项下游 `Computed` 重算严格为 `0`）；多选单元素增删仅受影响 1 项翻转（`+1`，其余 99 项重算严格为 `0`）；同 `batch` 内连续/往返切换零闪烁；`auto_reset == true` 下删除已选中项自动清空单选 `Atom` 或从多选 `RxSet` 移除被删项，且剩余项下游 `Computed` 重算严格为 `0`。
  5. 零残留不变量：全部选区场景（含长周期增删、中途销毁、`force_recompute` 与 `QueueScheduler` 未刷销毁）在 `OwnerScope::dispose` 后 `RetainedDiagnostics::is_clean() == true`（残留容忍 `0`）。
- **输入范围与判定标准**：
  - 逐条移植并通过 `/Users/camus/Work/axii/data0/__tests__/createSelection.spec.ts` 全部 `8` 条用例（含精确 `innerRuns`：`4/5/6/7/7`、`4/6/8/9/10/10`、`4/6/6/7`、`3/6/8`、`4/5/6/7/10/14`、`4/6/8`）及 `rxList.spec.ts` `chained with createSelection`（派生只读 `RxSet` + `relational::to_map_with_eq` 跨包联测）；
  - 补齐 `N >= 100` 单/多选 $O(1)$ 切换、同 `batch` 合并/往返切换、并发 `batch`（`B-01` 全部 `Splice`/`SetAt`/`Clear`/`ReplaceAll` 路径）、越界/负索引增长与缩容（`B-02`）、重复元素、5 类 `ListPatch`、`QueueScheduler`、跨 `Runtime` / 只读 `RxSet + auto_reset` 早失败、`force_recompute` 及零残留白盒/黑盒测试；
  - 交付前执行至少 `3` 组真实代码变异自查（应失败时失败、还原后通过），留证于 `docs/delta-relational-selection/evidence/cycle-2/`；
  - `src/` 下仅允许新增 `src/selection/`（不得改动已验收的 `src/relational/` 或任何非归属子包）；`/Users/camus/Work/axii/data0` 零修改。
- **完成条件**：
  - `moon info && moon fmt` 完成后 `.mbti` 零未提交漂移；
  - `bash scripts/ci.sh` 六段门禁（`native`/`js`/`wasm-gc`）零警告全绿；
  - `moon test -p fluxionlab/delta/selection --target native/js/wasm-gc -v` 全部通过；
  - 退休 `R-05` 所需测试与 ≥3 组变异自查证据已落盘于 `docs/delta-relational-selection/evidence/cycle-2/`，检查点已提交并在本文件末尾写明「工作者提案」，可将 `M-02` 标为 `待审`。
- **下一圈可二元判定的预期（`cycle 2`）**：
  1. 工作者在 `src/selection/` 完成 `SelectionSource[T]`、`create_selection`/`create_single_selection`/`create_multi_selection`、`create_selections`、`create_index_key_selection`/`create_single_index_key_selection`/`create_multi_index_key_selection` 与白盒/黑盒契约测试并留下检查点提交，验收者在干净克隆复跑 `bash scripts/ci.sh` 三后端全绿、零警告、`.mbti` 零漂移，且 `git diff --name-only e5e7a8e -- src/` 仅含 `src/relational/` 与 `src/selection/`（且 `src/relational/` 相对 `aad0dd3` 无回归改动）、`data0` 零修改。
  2. `src/selection/` 测试逐条覆盖 `createSelection.spec.ts` 全部 `8` 条精确 `innerRuns` 用例、`rxList.spec.ts` `chained with createSelection`、$N \ge 100$ $O(1)$ 非相关项 0 重算、并发 `batch`（`B-01`）、越界索引安全（`B-02`）、重复元素、`QueueScheduler` 与 `RetainedDiagnostics::is_clean() == true`，且 `evidence/cycle-2/` 留存 ≥3 组真实变异自查的正负对照证据。
  3. `M-02` 验收通过标为 `已完成`，`R-05` 标为 `已退休`，`未完成里程碑数(down)` 由 `2` 推进至 `1`。
- **预计投入**：工作者 `M-02-S1` 约 `10–14 分钟` + 验收者 `cycle 2` 约 `4–6 分钟`（总计 `1 圈`，费用 `0 美元`）。

## 门禁

- **当前应红（开始 `M-02-S1` 前）**：`moon test -p fluxionlab/delta/selection --target native`（包尚未创建）。
- **完成应绿**：
  - `bash scripts/ci.sh`（六段全绿、`native`/`js`/`wasm-gc` 零警告、`.mbti` 零漂移）；
  - `moon test -p fluxionlab/delta/selection --target native -v`
  - `moon test -p fluxionlab/delta/selection --target js -v`
  - `moon test -p fluxionlab/delta/selection --target wasm-gc -v`
  - `git diff --name-only e5e7a8e -- src/`（输出仅含 `src/relational/...` 与 `src/selection/...`）
  - `git diff --stat aad0dd3 -- src/relational/`（输出为空）
  - `git -C /Users/camus/Work/axii/data0 diff --stat`（输出为空）
- **不得退化**：已有 416 条测试（基线 387 + `M-01` `src/relational/` 29）在 `native`/`js`/`wasm-gc` 三后端全部保持通过且零警告。

## 工作者提案

- **本步做了什么（`M-02-S1`）**：
  - 在 `src/selection/`（包 `fluxionlab/delta/selection`）建成完整选区原语包并留下代码检查点提交 `18207c1`（仅含 `src/selection/` 6 个文件：`moon.pkg`、`selection.mbt`、`index_key_selection.mbt`、`selection_wbtest.mbt`、`selection_test.mbt`、`pkg.generated.mbti`）。
  - 公开导出精确匹配 `D-01`：`pub(all) enum SelectionSource[T] { Single(@core.Atom[T?]); Multi(@set.RxSet[T]) }`、`create_selection`、`create_single_selection`、`create_multi_selection`、`create_selections`、`create_index_key_selection`、`create_single_index_key_selection`、`create_multi_index_key_selection`（均支持 `auto_reset? : Bool = false` 与 `scheduler? : &@core.Scheduler`，`create_index_key_selection` 不要求 `T : Hash + Eq`，无私有类型泄漏进 `.mbti`）；生产 `import` 严格限定为 `core`、`patch`、`list`、`set`（`list_ops` 与 `relational` 仅位于 `for "test"`）。
  - 按 `D-05`、`D-06`、`B-01`、`B-02`、`N-02(1)` 实现完整增量状态机：
    - `create_selection` 与 `create_selections` 共享 `SelectionSpecState[T]`，维护 `item_to_indicators` + `slot_indicators`（重复元素按 `physical_equal` 精确解绑并即时 `ind.dispose()`，不误删同值兄弟指标）、唯一写者 `reconcile_single`（闭合全量 `Splice`/`SetAt`/`Clear`/`ReplaceAll` 的 `Single + auto_reset` 并发 `batch` 路径）、连续 `MultiChanged` 区间合并（同 `batch` 内往返 `add`+`delete` 严格 `+0` 重算、零闪烁）、构造期跨 `Runtime` 与只读 `RxSet + auto_reset` 早失败校验。
    - `create_index_key_selection` 支持任意非 `Eq`/非 `Hash` 元素类型 `T`，`Splice` 偏移更新满足 $O(|\text{selected}| + |\Delta|)$ 且具 `s >= start + del_len && s < old_len` 上界守卫（越界/负索引增长缩容无 panic），`SetAt` 原位复用指标、`Reorder` 仅同步被移动槽位、`auto_reset` 清理全部 `idx >= new_len` 且经 `reconcile_single(None)` 闭合并发 `batch`。
  - 新增 `27` 条测试（`5` 条白盒 + `22` 条黑盒）：逐条移植并通过 `createSelection.spec.ts` 全部 `8` 条用例（含全部精确 `innerRuns` 断言）、`rxList.spec.ts` `chained with createSelection` 与 `to_map_with_eq + intersection(to_set)` 跨包联测、$N = 100$ 单/多选与索引选区 $O(1)$ 非相关项 0 重算 + `batch` 零闪烁 + `auto_reset` 0 多余重算、`B-01` 全 4 类补丁并发 `batch`、`B-02` 越界/负索引安全、`N-02(1)` 重复元素、`QueueScheduler` 延迟刷新与中途销毁、6 条早失败 `panic` 测试及全用例 `RetainedDiagnostics::is_clean() == true`。
  - 完成 `4` 组真实代码变异自查（`M1` 破坏 `O(1)` 局部通知、`M2` 复现 `B-01` 绕过 `reconcile_single`、`M3` 复现 `B-02` 移除 `s < old_len` 守卫、`M4` 破坏删除槽位即时 `ind.dispose()`），全部按预期精准失败，还原后 `27/27` 全绿（证据：`docs/delta-relational-selection/evidence/cycle-2/mutation_checks.txt`）。
- **实际投入**：墙钟约 `12 分钟`，费用 `0 美元`（落在预计 `10–14 分钟` 区间内）。
- **对照预期的完成情况**：
  - `bash scripts/ci.sh` 六段全绿：`native`、`js`、`wasm-gc` 三后端均 `443/443 passed`（基线 `416` + 新增 `27`），零警告，`.mbti` 零未提交漂移（证据：`evidence/cycle-2/ci_full.txt`、`evidence/cycle-2/selection_tests.txt`）。
  - 目录边界与只读检查通过：`git diff --name-only e5e7a8e -- src/` 严格仅含 `src/relational/`（9 文件，相对 `aad0dd3` 零改动）与 `src/selection/`（6 文件），`/Users/camus/Work/axii/data0` 零修改（证据：`evidence/cycle-2/boundary_check.txt`）。
  - 已将 `M-02` 标为 `待审`，交由 `cycle 2` 验收者在干净克隆独立复验。
- **进度量的本步值及来源**：当前进度量 `未完成里程碑数(down)` 仍为 `2`（本步已将 `M-02` 标为 `待审`，待 `cycle 2` 验收者复验通过后更新为 `1` 并退休 `R-05`）。
- **下一步提案及理由**：若 `cycle 2` 验收者复验通过 `M-02` 并退休 `R-05`，建议进入 `M-03-S1`（按设计文档在 `M-03` 换量并完成 `createSelection.spec.ts` / `rxList.spec.ts` 逐项规格对照表 `spec_alignment.md`、跨包联测、≥100 步确定性随机差分压测与终态收口）。
- **复评或换量提案**：无需复评；按设计文档圈计划，进入 `M-03` 时由验收者换量为 `M-03 收口清单剩余数(down)`（初值 `4`）。
- **向主 agent 提过的问题及得到的回答**：无（设计文档与 `d1` 闭合后的 `D-01`/`D-05`/`D-06` 契约完整明确，无歧义）。
