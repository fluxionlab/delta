# 验收记录：`delta-relational-selection`

## 未闭合缺陷

无（`M-01` 已在 `cycle 1` 独立复验通过并标为 `已完成`，`R-04` 已退休；`M-02` 已在 `cycle 2` 独立复验通过并标为 `已完成`，`R-05` 已退休；当前尚无未闭合实现缺陷或验证缺口）。

## 根因与范围

无实现缺陷或验证缺口（`cycle 2` 在干净克隆复验提交 `18207c1`，并核实 `git diff --stat 18207c1..HEAD -- src/` 为空：`bash scripts/ci.sh` 六段全绿、`native`/`js`/`wasm-gc` 三后端 `443/443 passed`、零警告、`.mbti` 零漂移；`src/selection/` 27 条测试三后端全绿；5 组独立对抗差分与边界测试在三后端 `32/32 passed` 且 `RetainedDiagnostics::is_clean() == true`；2 组独立变异检验——省略 `index_key_selection` `Reorder` 同步与禁用 `MultiChanged` 区间合并——分别被 `selection_test.mbt:1123` 与 `selection_test.mbt:696` 立即拦截；目录边界仅含 `src/relational/` 9 个文件与 `src/selection/` 6 个文件，`src/relational/` 相对 `aad0dd3` 零改动，`/Users/camus/Work/axii/data0` 零修改）。

## 下一步要达成的结果

- **归属里程碑与步**：`M-03`（全量规格对齐、随机差分模糊压测与终态收口）— `M-03-S1`。
- **要成立的不变量**：
  1. **全量规格逐项对齐不变量（`R-07`、`R-06`）**：`/Users/camus/Work/axii/data0/__tests__/createSelection.spec.ts` 全部 `8` 条用例与 `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts` 中全部 `groupBy`、`indexBy`、`toMap`、`toSet`、`createSelection` 相关同步用例均有明确对应的 MoonBit 测试与断言（D-02/D-03 相对 `data0` 的增量改进差异显式标注），任何核对出的遗漏场景均已补齐测试并通过。
  2. **跨包组合链路与随机多步差分模型一致不变量（`R-01`–`R-07`）**：
     - 跨包链路（包括 `map_with_index -> to_map_with_eq` 在 `Reorder`/`Splice` 下仅变动索引条目重算、`create_selection -> to_map_with_eq + intersection(to_set)` 等组合）全程增量、行为一致且零泄漏；
     - 确定性随机差分压测（每个算子族不少于 `100` 步，覆盖 `group_by`、`index_by`、`to_map`、`to_set`、`create_selection`、`create_selections`、`create_index_key_selection`，混合全部 5 类 `ListPatch`、动态键变更、选区切换、并发 `batch` 与 `QueueScheduler` 延迟刷新）在每一步后与独立朴素参考模型 100% 一致，且结束后 `OwnerScope::dispose` 使 `RetainedDiagnostics::is_clean() == true`（残留容忍 `0`）。
  3. **契约判别力与三后端同构门禁不变量（`C-01`、`C-02`、`R-07`、`R-08`）**：新增/现有测试能精准拦截核心不变量破坏（≥3 组真实代码变异自查正负对照）；`src/relational/pkg.generated.mbti` 与 `src/selection/pkg.generated.mbti` 整洁无私有类型泄漏；生产包 `moon.pkg` 导入不污染分层依赖（跨包测试导入仅限 `for "test"`）；`bash scripts/ci.sh` 在 `native`、`js`、`wasm-gc` 三后端零警告全绿且 `.mbti` 零未提交漂移；`src/` 目录改动严格仅限 `src/relational/` 与 `src/selection/`，`/Users/camus/Work/axii/data0` 零修改。
- **输入范围与判定标准**：
  - 规格对照输入：只读参考 `/Users/camus/Work/axii/data0/__tests__/createSelection.spec.ts`（8 条）与 `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts`（全部 `groupBy`、`indexBy`、`toMap`、`toSet` 与选区联测条目），逐条产出 `docs/delta-relational-selection/evidence/cycle-3/spec_alignment.md`；
  - 压测输入：确定性伪随机操作序列（≥100 步/族），覆盖单步与并发 `batch`、`SyncScheduler` 与 `QueueScheduler`、重复元素、越界/负索引、空桶创建与销毁；
  - 变异自查输入：至少 `3` 组真实代码变异（应失败时失败、还原后通过），留证于 `docs/delta-relational-selection/evidence/cycle-3/`；
  - 边界输入：`git diff --name-only e5e7a8e -- src/` 严格仅含 `src/relational/` 与 `src/selection/`，`git -C /Users/camus/Work/axii/data0 diff --stat` 为空。
- **完成条件**：
  - `M-03 收口清单剩余数(down)` 4 项全部归零：
    1. `docs/delta-relational-selection/evidence/cycle-3/spec_alignment.md` 已落盘且逐条核对覆盖 100%（含补测）；
    2. 跨包联测与 ≥100 步确定性随机差分压测已合入仓库测试并在 `native`/`js`/`wasm-gc` 全绿且 `RetainedDiagnostics::is_clean() == true`；
    3. ≥3 组真实代码变异自查正负对照证据已落盘于 `docs/delta-relational-selection/evidence/cycle-3/`；
    4. `moon info && moon fmt` 零漂移，`bash scripts/ci.sh` 六段全绿，`.mbti` 整洁无私有类型泄漏，目录边界与 `data0` 只读核查零违例。
  - 代码与证据检查点已提交，将 `M-03` 标为 `待审`，并在本文件末尾写明「工作者提案」。
- **下一圈可二元判定的预期（`cycle 3`）**：
  1. 工作者完成 `spec_alignment.md`、跨包联测（含 `map_with_index -> to_map_with_eq`）、≥100 步确定性随机差分压测与 ≥3 组变异自查并留下检查点提交，验收者在干净克隆复跑全量终态核验（`bash scripts/ci.sh`、`moon test -p fluxionlab/delta/relational -p fluxionlab/delta/selection --target native/js/wasm-gc -v`）三后端全绿、零警告、`.mbti` 零漂移且无私有类型泄漏，`git diff --name-only e5e7a8e -- src/` 仅含 `src/relational/` 与 `src/selection/`、`data0` 零修改。
  2. `evidence/cycle-3/spec_alignment.md` 逐条核对通过（`createSelection.spec.ts` 8/8 与 `rxList.spec.ts` 全部相关同步条目无遗漏），确定性随机差分压测覆盖两包 7 组核心算子且全用例 `RetainedDiagnostics::is_clean() == true`，`evidence/cycle-3/` 留存 ≥3 组有效变异自查证据。
  3. `M-03` 验收通过标为 `已完成`，`R-06` 标为 `已退休`，`M-03 收口清单剩余数(down)` 由 `4` 归零至 `0`，任务终态核验全部通过并置为 `status: 已完成`。
- **预计投入**：工作者 `M-03-S1` 约 `8–12 分钟` + 验收者 `cycle 3`（含终态全量核验）约 `4–6 分钟`（总计 `1 圈`，费用 `0 美元`）。

## 门禁

- **当前应红（开始 `M-03-S1` 前）**：
  - `test -f docs/delta-relational-selection/evidence/cycle-3/spec_alignment.md`（规格对照表尚未生成）；
  - 仓库正式测试中尚未合入覆盖两包 7 组算子的 ≥100 步确定性随机差分压测与 `map_with_index -> to_map_with_eq` `Reorder` 跨包专项联测。
- **完成应绿**：
  - `bash scripts/ci.sh`（六段全绿、`native`/`js`/`wasm-gc` 零警告、`.mbti` 零漂移）；
  - `moon test -p fluxionlab/delta/relational -p fluxionlab/delta/selection --target native -v`
  - `moon test -p fluxionlab/delta/relational -p fluxionlab/delta/selection --target js -v`
  - `moon test -p fluxionlab/delta/relational -p fluxionlab/delta/selection --target wasm-gc -v`
  - `test -f docs/delta-relational-selection/evidence/cycle-3/spec_alignment.md`
  - `git diff --name-only e5e7a8e -- src/`（输出严格仅含 `src/relational/...` 与 `src/selection/...`）
  - `git -C /Users/camus/Work/axii/data0 diff --stat`（输出为空）
- **不得退化**：已有 443 条测试（基线 387 + `M-01` `src/relational/` 29 + `M-02` `src/selection/` 27）在 `native`/`js`/`wasm-gc` 三后端全部保持通过且零警告。

## 工作者提案

- **本步做了什么（`M-03-S1`）**：
  1. **全量规格逐项核对与补测**：逐行核对只读参考 `/Users/camus/Work/axii/data0/__tests__/createSelection.spec.ts`（`8/8`）、`rxList.spec.ts` 全部关系/选区同步条目（`9/9`，注明 `chained with async` 异步 `Promise` 非首期目标、同步组合链路 100% 覆盖）以及关联文件 `coverage.spec.ts`（`3/3`）和 `rxMap.spec.ts`（`3/3`），落盘 `docs/delta-relational-selection/evidence/cycle-3/spec_alignment.md`；并在 `src/relational/differential_test.mbt` 与 `src/selection/differential_test.mbt` 补齐 `indexBy with custom key` 完整序列、`indexBy` 空源派生 `keys()`/`values()` 精确重算计数（`1 -> 2`）、`index_key_selection` `auto_reset`/`unshift`/`shift` 0 号位语义、`create_selections` 子作用域销毁清理 `auto_reset` 副作用、`RxMap::values() -> create_multi_selection` 等全部关联边界测试。
  2. **跨包组合链路与 7 算子族确定性随机差分压测**：
     - 在 `src/relational/differential_test.mbt` 新增 `map_with_index -> to_map_with_eq` 全操作增量计数测试（覆盖 `sort_self`/`swap`/`reposition` 0 `MapPatch` + `push`/中段 `splice`/`set`/`replace_data`/`clear` 精确 `map_runs`），以及 `group_by`、`index_by`/`index_by_with_eq`、`to_map`/`to_map_with_eq`、`to_set` 四大算子族各 `150 步 SyncScheduler + 120 步 QueueScheduler` 确定性随机差分压测（覆盖全部 5 类 `ListPatch`、动态键迁移、同 `batch` 删改、空桶销毁、重复元素计数、`Reorder` 0 次 `get_key` / 0 Patch 及 `RetainedDiagnostics::is_clean() == true`）。
     - 在 `src/selection/differential_test.mbt` 新增 `filter -> map -> create_multi_selection -> to_map_with_eq + group_by(QueueScheduler) + intersection(to_set)` 端到端全链路测试，以及 `create_selection`、`create_selections`、`create_index_key_selection` 三大选区算子族各 `150 步 SyncScheduler + 120 步 QueueScheduler` 确定性随机差分压测 + `120` 步 3-op 延迟合批 `QueueScheduler` 压测（覆盖重复元素、`auto_reset=false/true`、共享选中源、非 `Eq` 元素、负/越界索引 `[-2..9]`、`B-01` 并发 `batch` 与 `RetainedDiagnostics::is_clean() == true`）。
  3. **4 组真实代码变异自查（正负对照）**：执行 `M1`（破坏 `group_by.mbt` 源序插入）、`M2`（省略 `to_map.mbt` `Reorder` 槽位重排）、`M3`（移除 `selection.mbt` 重复元素 `auto_reset` 守卫）、`M4`（省略 `index_key_selection.mbt` `Multi` `Splice` Pass 2），4 组变异全部被新建差分测试与契约测试立即红灯拦截（其中 `M2` 由新建 `diff fuzz: to_map` 独家捕获），还原后 `68/68` 全绿，原始日志落盘于 `docs/delta-relational-selection/evidence/cycle-3/mutation_checks.txt`。
  4. **终态三后端 CI、`.mbti` 与目录边界核查**：运行 `moon info && moon fmt`、`bash scripts/ci.sh`（六段全绿，`native`/`js`/`wasm-gc` 均 `455/455 passed`，零警告，`.mbti` 零漂移且无私有类型泄漏）、三后端详细包测试（`relational` 35/35 + `selection` 33/33 = `68/68 passed`）及边界检查（`git diff --name-only e5e7a8e -- src/` 仅含 `src/relational/` 10 文件与 `src/selection/` 7 文件，`data0` 零修改），全部证据落盘于 `docs/delta-relational-selection/evidence/cycle-3/`。
- **实际投入**：约 `10 分钟`（与预计 `8–12 分钟` 吻合，费用 `0 美元`）。
- **代码检查点提交**：`c0c9ee4`（仅新增 `src/relational/differential_test.mbt` 与 `src/selection/differential_test.mbt`，未改动任何既有生产代码与 `.mbti`）。
- **对照预期的完成情况**：
  - `M-03` 四项收口清单（1. `spec_alignment.md` 与补测；2. 跨包联测与 7 算子族 ≥100 步随机差分压测；3. 4 组变异自查；4. 三后端全量 CI、`.mbti` 与目录边界核查）全部产出并落盘，已将 `M-03` 标为 `待审`，交由 `cycle 3` 验收者独立复验并裁定。
- **进度量的本步值及来源**：建议由 `cycle 3` 验收者独立复验后核实 `M-03 收口清单剩余数(down)` 自 `4` 归零至 `0`（来源：`evidence/cycle-3/{spec_alignment.md,ci_full.txt,package_tests.txt,mutation_checks.txt,boundary_check.txt}` 与检查点 `c0c9ee4`）。
- **下一步提案及理由**：交由 `cycle 3` 验收者在干净克隆上执行 `M-03` 独立验收与任务终态全量核验（`bash scripts/ci.sh`、三后端包测试、`spec_alignment.md` 核对、目录边界与 `data0` 只读核查）；若通过则将 `M-03` 标为 `已完成`、退休 `R-06` 并进入任务终态 `status: 已完成`（预计验收 `4–6 分钟`，费用 `0 美元`）。
- **复评或换量提案**：无。
- **向主 agent 提过的问题及得到的回答**：无。
