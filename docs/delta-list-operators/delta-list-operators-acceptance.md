# 验收记录：`delta-list-operators`

## 未闭合缺陷

无（首次立项评审已通过，尚未进入实现圈）。

## 根因与范围

无（基线 `b53a8fd9872140b7474ad44f1156bde6967bd1a4` 经 `bash scripts/ci.sh` 核实三后端 `189/189 passed`，零警告，`.mbti` 零漂移）。

## 下一步要达成的结果

- **目标里程碑与步**：`M-01` / `M-01-S1`（竖切：新建 `src/list_ops/` 包 + 实现 `map`、`map_with_index`、`filter` 与配套白盒/黑盒契约测试，退休 `R-03`）。
- **须成立的不变量与输入范围**：
  1. **包边界与依赖**：新建 `src/list_ops/moon.pkg`（仅依赖 `fluxionlab/delta/core`、`fluxionlab/delta/patch`、`fluxionlab/delta/list`）；`src/` 下仅改动 `src/list_ops/`（`src/core/`、`src/patch/`、`src/list/`、`src/moon.pkg` 与仓库根共享文件及 `/Users/camus/Work/axii/data0` 均零改动）；公开索引类型统一为 `Int32`，不要求元素类型 `T : Eq` 或 `U : Eq`；支持可选 `scheduler? : &@core.Scheduler`。
  2. **`map` 与 `map_with_index`（R-01）**：
     - 完整增量处理全部 5 类 `ListPatch`（`Splice`、`SetAt`、`Reorder`、`Clear`、`ReplaceAll`），并支持可选 `before_patch` 回调；
     - 每元素独立子 `OwnerScope`，支持作用域内 `rt.on_cleanup`、`MapContext::on_cleanup` 及统一 `on_cleanup : (U) -> Unit`（项替换、移除、`Clear`、`ReplaceAll` 与作用域销毁均精确触发且不重复）；
     - `map` 默认响应外部及元素内部信号重算并局部 `writer.set`；`skip_item_effect = true` 跳过逐项 Effect 追踪（白盒断言无多余逐项 Effect 槽位）但保留 `item_scope` 清理能力；`map_with_index` 类型签名禁止 `skip_item_effect`；
     - `Reorder` 复用既有映射结果、级联透传 `ReorderInfo` 元数据，并仅更新 `info.moves` 中实际发生移动的项对应的响应式索引 `Atom[Int32]`（不重跑未读取索引的映射闭包）；
     - 100 项 `RxList` 上 `push` 1 项时映射闭包仅新增调用 `1` 次；覆盖单批复合 `Splice`+`Reorder`+外部/元素内部 `Atom` 并发更新、`pause_collect_child` 脱离与 `QueueScheduler` 延迟调度场景。
  3. **`filter`（R-02）**：
     - 支持纯谓词与读取外部或元素内部响应式信号的动态谓词，严格保持源顺序不变量（支持重复值与非 `Eq` 元素）；
     - 完整增量处理全部 5 类 `ListPatch`：`Reorder` 零谓词调用并正确诱导重排输出，100 项 `RxList` 上 `push` 1 项谓词仅新增调用 `1` 次；
     - 元素删除、替换、`Clear`、`ReplaceAll` 及作用域销毁时精确释放对应子 `OwnerScope`。
  4. **零残留（R-07 / R-03）**：全部测试场景在元素移除与 `OwnerScope::dispose` 后均满足 `RetainedDiagnostics::is_clean() == true`（残留节点与边严格为 `0`）。
- **完成条件**：
  - `moon info && moon fmt` 后生成并纳入 `src/list_ops/pkg.generated.mbti`（无未提交漂移）；
  - `bash scripts/ci.sh` 六段门禁（格式、`.mbti`、`--deny-warn`、`native`/`js`/`wasm-gc` 测试）全绿；
  - 交付前完成真实代码变异自查（确认测试能拒绝伪增量/残留/索引错位退化并还原通过），证据输出写入 `docs/delta-list-operators/evidence/cycle-1/`；
  - 检查点提交推送至 `origin delta-list-operators`，并在验收记录末尾写明「工作者提案」，标 `M-01` `待审`。
- **下一圈可二元判定的预期（供 `c=1` 验收者核对）**：
  1. `bash scripts/ci.sh` 在干净克隆上三后端（`native`/`js`/`wasm-gc`）零警告全绿且测试总数较基线 `189` 显著增加（覆盖 `src/list_ops` 的 `map`/`map_with_index`/`filter` 全部 5 类 `ListPatch`、100 项 `push` +1 调用计数与 `RetainedDiagnostics::is_clean()`）。
  2. `git diff --name-only origin/main...HEAD -- src/` 仅含 `src/list_ops/` 下文件，且 `/Users/camus/Work/axii/data0` 零修改。
  3. 交付检查点已推送至 `origin delta-list-operators`，验收记录末尾包含完整「工作者提案」且 `M-01` 已标 `待审`。
- **预计投入**：工作者 `M-01-S1` 约 `10–15 分钟` + 验收者 `c=1` 约 `5–7 分钟`（费用 `0 美元`）。

## 门禁

- **当前应红（尚未交付）**：`moon test -p fluxionlab/delta/list_ops --target native`（`src/list_ops/` 尚未建立）。
- **完成应绿**：
  - `bash scripts/ci.sh`（六段全绿：`moon fmt --check`、`.mbti` 零漂移、三后端 `moon check --deny-warn`、三后端 `moon test` 全通过）；
  - `git diff --name-only origin/main...HEAD -- src/` 仅包含 `src/list_ops/` 下文件；
  - `docs/delta-list-operators/evidence/cycle-1/` 含本步测试与变异自查证据。
- **不得退化**：基线 `src/core/`、`src/patch/`、`src/list/` 原有 `189/189` 三后端测试全部保持通过且零改动。

## 工作者提案

- **检查点提交**：代码检查点 `ce50d8b`（`feat(list_ops): implement incremental map, map_with_index, and filter (M-01-S1)`），已随文档与证据提交一并推送至 `origin delta-list-operators`；`M-01` 已在设计文档第 6 节标为 `待审`。
- **本步做了什么**：
  1. 新建独立子包 `src/list_ops/`（`moon.pkg` 仅依赖 `fluxionlab/delta/core`、`fluxionlab/delta/patch`、`fluxionlab/delta/list`）与共享数组原地拼接工具 `src/list_ops/helpers.mbt`，并通过 `moon info && moon fmt` 生成并纳入 `src/list_ops/pkg.generated.mbti`（公开符号：`MapContext`、`MapContext::on_cleanup`、`MapContext::scope`、`map`、`map_with_index`、`filter`；全部索引为 `Int32`，无 `T : Eq` / `U : Eq` 约束，均支持可选 `scheduler? : &@core.Scheduler`）。
  2. 按 `D-02` 实现 `src/list_ops/map.mbt`（`map` 与 `map_with_index`）：基于 `@list.RxList::derived` 维护逐项 `MapSlot[T, U]` 与独立子 `OwnerScope`；完整增量处理 `Splice`、`SetAt`、`Reorder`（复用既有槽位、透传 `ReorderInfo`、仅更新 `old_idx != new_idx` 的响应式索引 `Atom[Int32]`）、`Clear`、`ReplaceAll`；支持 `before_patch`、`rt.on_cleanup`、`MapContext::on_cleanup`、统一 `on_cleanup : (U) -> Unit` 及 `skip_item_effect = true` 零逐项 Effect 静态快路径（`map_with_index` 在类型签名层面禁止 `skip_item_effect`）；修复并加固 `Splice` / `ReplaceAll` 循环中重入销毁时的 `new_slots` 清理路径。
  3. 按 `D-03` 实现 `src/list_ops/filter.mbt`（`filter`）：维护按源序排列的 `FilterSlot[T]` 与独立子 `OwnerScope`，支持纯谓词与外部/元素内部响应式动态谓词，完整增量处理全部 5 类 `ListPatch`（`Reorder` 零谓词调用并计算诱导置换、`Splice` 仅评估新增项、无匹配变动零下游 Patch），支持重复值与非 `Eq` 类型，并在移除、替换、`Clear`、`ReplaceAll` 与销毁时精确释放子作用域。
  4. 建立白盒测试 `src/list_ops/list_ops_wbtest.mbt`（4 项：验证 `splice_array`、`skip_item_effect = true` 零逐项 Effect 槽位、`map`/`filter` 活跃 Effect 计数随移除严格下降）与黑盒契约测试 `src/list_ops/map_test.mbt`（9 项）、`src/list_ops/filter_test.mbt`（6 项），合计新增 `19` 项测试（全仓 `189 -> 208`），覆盖全部 5 类 `ListPatch`、100 项列表 `push` +1 调用计数、单批复合 `Splice`+`Reorder`+外部/元素内部 `Atom` 并发更新、`pause_collect_child` 脱离、`QueueScheduler` 双顺序收敛、重入销毁、`ReplaceAll`/`SetAt`/`Clear`/销毁清理与 `RetainedDiagnostics::is_clean() == true`。
  5. 完成 3 组真实代码变异自查（证据：`docs/delta-list-operators/evidence/cycle-1/mutation_self_check.txt`）：
     - 变异 1（`map.mbt` `Splice` 退化为 `FallbackFullRecompute` 伪增量）：`list_ops` 拒绝（`8/19 failed`，100 项 `push` 报 `201 != 101`）；
     - 变异 2（`filter.mbt` `dispose_filter_slot` 跳过 `item_scope.dispose()` 造成残留）：`list_ops` 拒绝（`3/19 failed`，活跃 Effect 报 `6 != 4` 及清理失败）；
     - 变异 3（`map.mbt` `Reorder` 跳过 `index_atom.set(new_idx)`）：`list_ops` 拒绝（`5/19 failed`，重排索引与移动项更新断言失败）；
     - 还原代码后 `list_ops` `19/19 passed`，全量 `bash scripts/ci.sh` 六段门禁全绿（`native`/`js`/`wasm-gc` 三后端 `208/208 passed`，零警告，`.mbti` 零漂移）。
- **实际投入**：本次续接会话活动墙钟约 `5 分钟`（审计并加固既有在途 `src/list_ops/`、补齐清理测试断言、运行三组变异自查、全量 CI、提交与推送；费用 `0 美元`）。
- **对照预期的完成情况**：
  - 预期 1（三后端 `bash scripts/ci.sh` 零警告全绿且测试总数显著增加，覆盖 5 类 `ListPatch`、100 项 `push` +1 计数与 `RetainedDiagnostics::is_clean()`）：已完成自验（`208/208 passed`，证据：`docs/delta-list-operators/evidence/cycle-1/ci_and_boundary.txt`），待验收者独立复验。
  - 预期 2（`git diff --name-only origin/main...HEAD -- src/` 仅含 `src/list_ops/` 且 `/Users/camus/Work/axii/data0` 零修改）：已核实（仅 8 个 `src/list_ops/*` 文件，`/Users/camus/Work/axii/data0` 零修改）。
  - 预期 3（检查点推送至 `origin delta-list-operators`、写明工作者提案、标 `M-01` `待审`）：已完成。
- **进度量的本步值及来源**：当前口径 `未完成里程碑数(down)`：工作者自验阶段仍为 `4`（待 `c=1` 验收者独立复验确认 `M-01` `已完成` 后更新为 `3` 并按 `M-02` 换量）。
- **下一步提案及理由**：建议 `c=1` 验收者在代码提交干净克隆上独立核验 `M-01`（及退休 `R-03`）；若通过，下一步推进 `M-02-S1`（实现 `to_sorted`、`slice`、`concat`、`concat_all` 及对应白盒/黑盒契约测试）。
- **复评或换量提案**：无复评提案；`M-01` 验收通过后由验收者按设计第 6 节将进度量切换为 `M-02 算子剩余数(down)`（初值 `3`）。
- **向主 agent 提过的问题及得到的回答**：无（设计 `D-01`/`D-02`/`D-03` 与验收标准均已清晰覆盖本步全部边界）。
