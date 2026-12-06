# 验收记录：`delta-relational-selection`

## 未闭合缺陷

无（首次立项评审通过，尚未进入实现圈）。

## 根因与范围

无（首次立项评审通过；`d0` 阻塞项 `B-01`、`B-02` 已在 `d1` 设计阶段闭合，详见 `delta-relational-selection-review.md`）。

## 下一步要达成的结果

- **归属里程碑与步**：`M-01`（竖切片：`src/relational/` 跨集合增量关系算子全集）— `M-01-S1`。
- **要成立的不变量**：
  1. `src/relational/`（包 `fluxionlab/delta/relational`）生产依赖严格仅含 `core`、`patch`、`list`、`map`、`set`（跨包测试导入如 `list_ops` 仅限 `for "test"`），公开导出 `group_by`、`index_by`、`index_by_with_eq`、`to_map`、`to_map_with_eq`、`to_set`（均支持可选 `scheduler? : &@core.Scheduler`），无私有类型泄漏进 `pkg.generated.mbti`。
  2. `group_by` 完整增量处理 `Splice`、`SetAt`、`Reorder`、`Clear`、`ReplaceAll` 全部 5 类 `ListPatch` 及动态分组键 `Atom`/`Computed` 变化：桶内严格保持源序、支持重复元素且不要求 `T : Eq`；`Reorder` 调用 `get_key` 严格 `0` 次且向受影响桶透传诱导重排、外层 `RxMap` 零 `MapPatch`；同 `Splice`/`SetAt` 保持同键时不拆重建桶（同时销毁旧值动态键订阅）；空桶自动从外层 `RxMap` 移除并立即销毁其子 `OwnerScope`；支持 `QueueScheduler` 延迟刷新与中途销毁。
  3. `index_by`/`index_by_with_eq` 与 `to_map`/`to_map_with_eq` 缓存槽位键：删除与 `Reorder` 调用 `get_key` 严格 `0` 次，`Reorder` 零 `MapPatch`；重复键明确 `abort` 报错；同键原位更新发单条 `MapPatch::Update`（不产生冗余 `Delete`+`Add`）；`_with_eq` 变体无缝支持非 `Eq` 值类型（如 `Atom[Int32]` / `Atom[Bool]`）。
  4. `to_set` 基于多重引用计数增量维护：含重复元素时删除其中一份不误删集合成员，仅计数 `0 <-> 1` 穿越发 `SetPatch::Add` / `SetPatch::Delete`，同 `Splice` 删插同值零 `SetPatch`，`Reorder` 零重算零 `SetPatch`。
  5. 规模与零残留不变量：≥100 项 `push` 增量计数符合 $O(|\Delta|)$（伪增量容忍 `0`）；所有算子场景在 `OwnerScope::dispose` 后 `RetainedDiagnostics::is_clean() == true`（残留容忍 `0`）。
- **输入范围与判定标准**：
  - 对照 `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts` 中 `groupBy`、`indexBy`、`toMap`、`toSet` 相关用例，补齐 5 类 `ListPatch`、动态分组键迁移、空桶即时销毁、重复元素、重复键报错、`QueueScheduler`、≥100 项增量计数与零残留白盒/黑盒测试；
  - 交付前执行至少 `3` 组真实代码变异自查（应失败时失败、还原后通过），留证于 `docs/delta-relational-selection/evidence/cycle-1/`；
  - `src/` 下仅允许新增/修改 `src/relational/`；`/Users/camus/Work/axii/data0` 零修改。
- **完成条件**：
  - `moon info && moon fmt` 完成后 `.mbti` 零未提交漂移；
  - `bash scripts/ci.sh` 六段门禁（`native`/`js`/`wasm-gc`）零警告全绿；
  - `moon test -p fluxionlab/delta/relational --target native/js/wasm-gc -v` 全部通过；
  - 退休 `R-04` 所需测试与 ≥3 组变异自查证据已落盘，检查点已提交并在本文件末尾写明「工作者提案」，可将 `M-01` 标为 `待审`。
- **下一圈可二元判定的预期（`cycle 1`）**：
  1. 工作者在 `src/relational/` 完成 `group_by`、`index_by`/`index_by_with_eq`、`to_map`/`to_map_with_eq`、`to_set` 与白盒/黑盒契约测试并留下检查点提交，验收者在干净克隆复跑 `bash scripts/ci.sh` 三后端全绿、零警告、`.mbti` 零漂移，且 `git diff --name-only e5e7a8e -- src/` 仅含 `src/relational/`、`data0` 零修改。
  2. `src/relational/` 测试覆盖全部 5 类 `ListPatch`、动态键迁移、空桶即时销毁、`Reorder` 0 次 `get_key`、重复元素 `to_set`、≥100 项增量计数及 `RetainedDiagnostics::is_clean() == true`，且 `evidence/cycle-1/` 留存 ≥3 组真实变异自查的正负对照证据。
  3. `M-01` 验收通过标为 `已完成`，`R-04` 标为 `已退休`，`未完成里程碑数(down)` 由 `3` 推进至 `2`。
- **预计投入**：工作者 `M-01-S1` 约 `8–12 分钟` + 验收者 `cycle 1` 约 `4–6 分钟`（总计 `1 圈`，费用 `0 美元`）。

## 门禁

- **当前应红（开始实现前）**：`moon test -p fluxionlab/delta/relational --target native`（包尚未创建）。
- **完成应绿**：
  - `bash scripts/ci.sh`（六段全绿、`native`/`js`/`wasm-gc` 零警告、`.mbti` 零漂移）；
  - `moon test -p fluxionlab/delta/relational --target native -v`
  - `moon test -p fluxionlab/delta/relational --target js -v`
  - `moon test -p fluxionlab/delta/relational --target wasm-gc -v`
  - `git diff --name-only e5e7a8e -- src/`（输出仅含 `src/relational/...`）
  - `git -C /Users/camus/Work/axii/data0 diff --stat`（输出为空）
- **不得退化**：基线既有 387 条测试在 `native`/`js`/`wasm-gc` 三后端全部保持通过且零警告。

## 工作者提案

- **步编号与代码检查点提交**：`M-01-S1`，检查点提交 `aad0dd3`（`aad0dd35af46305bb4b162328a3a8d5bbbddbd6e`：`feat(relational): implement incremental group_by, index_by, to_map, and to_set (M-01-S1)`）。
- **本步做了什么**：
  1. 在 `src/relational/` 创建 `fluxionlab/delta/relational` 包（`moon.pkg` 生产依赖严格仅含 `core`、`patch`、`list`、`map`、`set`，跨包联测依赖 `list_ops` 隔离在 `for "test"`），生成并核对 `pkg.generated.mbti`（公开导出 `group_by`、`index_by`、`index_by_with_eq`、`to_map`、`to_map_with_eq`、`to_set`，均支持可选 `scheduler? : &@core.Scheduler`，零私有类型泄漏）。
  2. 实现 `helpers.mbt`（`splice_array`、`apply_reorder`）与 `group_by.mbt`（`GroupSlot`/`GroupBucket` 双向位置索引、$O(1)$ 首尾快路径 + $O(\log |B|)$ 二分插入维持严格源序、逐元素 `item_scope` + 逐桶 `bucket_scope`、5 类 `ListPatch` 全增量处理、`Reorder` `0` 次 `get_key` 且仅对相对顺序变化桶透传诱导重排、同 `Splice`/`SetAt` 同键保留桶身份同时立即销毁旧 `item_scope`（落实 `N-02(2)`）、空桶自动移除并立即 `bucket.scope.dispose()`、动态 `Atom`/`Computed` 键增量迁移、新桶挂靠 `eval_scope` 避免随创建项删除误杀、`QueueScheduler` 双顺序与中途销毁安全）。
  3. 实现 `index_by.mbt`（`index_by`/`index_by_with_eq`）与 `to_map.mbt`（`to_map`/`to_map_with_eq`）：缓存 `slot_keys`（删除、`SetAt` 旧键、`Reorder` 均 `0` 次调用 `get_key`，`Reorder` 零 `MapPatch`）、重复键全部 4 条路径早失败（`abort`）、同键 `SetAt`/同 `Splice` 删插同键发单条原位 `MapPatch::Update`（不产生冗余 `Delete`+`Add`）、`_with_eq` 支持无 `Eq` 值类型并与 `map_with_index` 对接。
  4. 实现 `to_set.mbt`（`to_set`）：基于多重引用计数 `counts` 维护集合成员，重复元素删除不误删，净变化为 `0` 的 `Splice` 与 `Reorder` 零 `SetPatch`，仅 `0 <-> 1` 穿越发射 `SetPatch::Add`/`SetPatch::Delete`。
  5. 编写 29 条测试（23 条黑盒契约测试 `relational_test.mbt` + 6 条白盒测试 `relational_wbtest.mbt`），覆盖 `rxList.spec.ts` `groupBy`/`indexBy`/`toMap`/`toSet` 与 `list to map with index atom`（精确 `map_runs`: `5 -> 9 -> 11 -> 14`）、全 5 类 `ListPatch`、动态键迁移、空桶即时销毁、`N=100` $O(|\Delta|)$ 计数、`QueueScheduler`、`force_recompute`、中途中止与全场景 `RetainedDiagnostics::is_clean() == true`。
  6. 完成 4 组真实代码变异自查（`M1` 注释空桶 `bucket.scope.dispose()`、`M2` 注释 `SetAt` 旧 `item_scope` 销毁、`M3` 破坏 `index_by` 同键原位 `Update`、`M4` 破坏 `to_set` 多重引用计数），均在变异后立即变红、还原后全绿（留证于 `docs/delta-relational-selection/evidence/cycle-1/mutation_checks.txt`）。
  7. 已将 `M-01` 标为 `待审`。
- **实际投入**：活动墙钟约 `11 分钟`，费用 `0 美元`（在预计投入 `8–12 分钟` 区间内）。
- **对照预期的完成情况**：
  - 预期 1（完成 `src/relational/` 全部 6 个公开 API、测试与检查点提交，`bash scripts/ci.sh` 三后端全绿、零警告、`.mbti` 零漂移，`src/` 仅含 `src/relational/`，`data0` 零修改）：自检已全部满足（`416/416 passed` across `native`/`js`/`wasm-gc`，证据：`evidence/cycle-1/ci_full.txt`、`evidence/cycle-1/boundary_check.txt`），待验收者在干净克隆独立复验。
  - 预期 2（全 5 类 `ListPatch`、动态键迁移、空桶即时销毁、`Reorder` 0 次 `get_key`、重复元素 `to_set`、`N=100` 增量计数、`is_clean() == true` 及 ≥3 组变异自查留证）：自检已全部满足（29/29 专项测试三后端全绿 + 4 组真实代码变异正负对照留证，证据：`evidence/cycle-1/relational_tests.txt`、`evidence/cycle-1/mutation_checks.txt`），待验收者独立复验。
  - 预期 3（`M-01` 标 `已完成`、`R-04` 标 `已退休`、`未完成里程碑数(down)` 推进至 `2`）：待验收者裁定。
- **进度量的本步值及来源**：当前进度量 `未完成里程碑数(down)` 由验收者裁定 `M-01` 后记录（工作者已将 `M-01` 置为 `待审`，如验收通过应由 `3` 推进至 `2`；证据来源：`evidence/cycle-1/ci_full.txt` 与 `evidence/cycle-1/relational_tests.txt`）。
- **下一步提案及理由**：建议 `M-01` 验收通过并退休 `R-04` 后，推进至 `M-02-S1`（在 `src/selection/` 实现 `SelectionSource[T]`、`create_selection`/`create_single_selection`/`create_multi_selection`、`create_selections`、`create_index_key_selection`/`create_single_index_key_selection`/`create_multi_index_key_selection` 及完整测试集，与 `src/relational::to_map_with_eq` 在 `for "test"` 联测）。理由：`M-01` 全部计划产出、门禁与自查已齐备，未发现需要修改设计或返工的阻塞问题。
- **复评或换量提案**：无（设计决定 `D-01`–`D-04`、`D-07` 与估算均吻合实测，无需复评或换量）。
- **向主 agent 提过的问题及得到的回答**：无（设计文档、验收记录与项目规则已完整回答全部实现边界）。
