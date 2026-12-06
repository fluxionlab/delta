# 验收记录：`delta-list-operators`

## 未闭合缺陷

无（`c=2` 独立验收 `M-02` 零阻塞缺陷，`M-02` 已标 `已完成`，`R-04` 已退休；进入 `M-03`）。

## 根因与范围

无（`c=2` 在代码检查点 `6de2176` 的干净克隆上独立执行 `bash scripts/ci.sh` 六段全绿，三后端 `225/225 passed` 零警告、`.mbti` 零漂移，`src/` 改动严格限于 `src/list_ops/`，`/Users/camus/Work/axii/data0` 零修改；并独立追加 6 项对抗与随机模糊测试在三后端 `42/42 passed` 且 `RetainedDiagnostics::is_clean() == true`，证据见 `docs/delta-list-operators/evidence/cycle-2/accept_c2.txt`）。

## 下一步要达成的结果

- **目标里程碑与步**：`M-03` / `M-03-S1`（在 `src/list_ops/` 实现列表到标量 `@core.Atom` 增量算子 `reduce_to_atom`、`reduce_to_atom_with_eq`、`find_index`、`find`、`find_with_eq`、`some`、`every` 与配套白盒/黑盒契约测试，退休风险 `R-05`）。
- **须成立的不变量与输入范围**：
  1. **包边界与公开契约（R-08 / D-01）**：`src/list_ops/moon.pkg` 仅依赖 `fluxionlab/delta/core`、`fluxionlab/delta/patch`、`fluxionlab/delta/list`；`src/` 下仅改动 `src/list_ops/`（`src/core/`、`src/patch/`、`src/list/`、`src/moon.pkg`、仓库根共享文件及 `/Users/camus/Work/axii/data0` 均零改动）；全部 7 项公开函数返回 `@core.Atom[...]`、索引统一为 `Int32`、支持可选 `scheduler? : &@core.Scheduler`，且 `find_index`/`find`/`find_with_eq`/`some`/`every`/`reduce_to_atom_with_eq` 均不要求 `T : Eq`（`reduce_to_atom` 仅要求 `U : Eq`）。
  2. **`reduce_to_atom` 与 `reduce_to_atom_with_eq`（R-05 / D-06）**：
     - 尾部纯粹追加（`Splice` 且 `delete_count == 0 && deleted.is_empty() && start == cur_len`，含单批多次 `push`/`push_all`）走 $O(|\Delta|)$ 快路径增量折叠，传入严格递增且准确的当前元素索引（100 项 `RxList` 追加 1 项时 `reduce_fn` 仅新增调用 1 次）；
     - 任一包含删除、非尾部插入（如 `unshift`、中间 `splice`）、`SetAt`、`Reorder`、`ReplaceAll` 的批次按 `PatchableComputed` 协议返回 `FallbackFullRecompute` 触发完整重算；
     - 单纯 `Clear` 直接归位 `initial`（0 次 `reduce_fn` 调用），且 `Clear` 后再次追加仍走正确增量快路径与索引 `0` 起步；
     - 输出 `@core.Atom[U]` 满足相等短路（`reduce_to_atom` 按 `Eq`，`reduce_to_atom_with_eq` 按自定义 `eq`），相等结果不触发下游冗余通知；`reduce_fn` 读取外部响应式信号时依赖变更可触发正确重算或回退。
  3. **`find_index`、`find`、`find_with_eq`、`some`、`every`（R-06 / D-06）**：
     - 统一由共享增量引擎在单波内直接原子更新唯一输出 `@core.Atom[...]`，无跨 Phase 闪烁、无多余通知（在 `set(found_idx, non_matching)`、`set(found_idx, matching_new)`、`unshift(non_matching)` 与 `splice(found_idx, 1)` 下观察者均零闪烁，且 `find` 在命中项本身未变仅平移索引时不触发冗余通知）；
     - 维护前缀候选响应式监听（深度严格浅于主驱动 Effect），完整增量处理全部 5 类 `ListPatch`（`Splice`、`SetAt`、`Reorder`、`Clear`、`ReplaceAll`）以及元素内部/外部响应式信号变更，含单批混合 `ListPatch` + 候选脏信号并发更新；
     - **增量与短路不变量**：100 项 `RxList` 上命中位置之后的变更（`push`/`set`/`splice`/`reorder`）新增谓词调用 `0` 次；命中前移立即销毁多余后缀候选监听（白盒验证 `active_effects` 严格下降）；同批多个候选变脏时按源索引升序短路停止（命中更小索引后跳过更大索引候选求值）；原命中失效仅从原命中之后局部重搜，不重扫已验证未命中的前缀；
     - `every` 空列表返回 `true`，`some` 空列表返回 `false`，`find_index` 未命中返回 `-1`，`find`/`find_with_eq` 未命中返回 `None`。
  4. **生命周期、调度与零残留（R-07 / R-05 / D-06）**：全部标量算子支持自定义 `QueueScheduler`、外层 `autorun` 创建零依赖泄漏、外层 `OwnerScope::dispose()` 后 `RetainedDiagnostics::is_clean() == true`（存活节点与依赖边严格归零）；提前单独调用 `out.dispose()` 后不崩溃且后续源变更能自清理无残留。
- **完成条件**：
  - `moon info && moon fmt` 后更新并纳入 `src/list_ops/pkg.generated.mbti`（无未提交漂移、无私有类型泄漏）；
  - `bash scripts/ci.sh` 六段门禁（格式、`.mbti`、`--deny-warn`、`native`/`js`/`wasm-gc` 测试）全绿；
  - 交付前完成真实代码变异自查（确认测试能拒绝 `reduce_to_atom` 伪全量回退、`find_engine` 命中后冗余谓词调用或后缀候选泄漏、`find` 闪烁/冗余通知等退化并还原通过），证据输出写入 `docs/delta-list-operators/evidence/cycle-3/`；
  - 检查点提交推送至 `origin delta-list-operators`，在验收记录末尾写明「工作者提案」，标 `M-03` `待审`。
- **下一圈可二元判定的预期（供 `c=3` 验收者核对）**：
  1. `bash scripts/ci.sh` 在代码检查点干净克隆上三后端（`native`/`js`/`wasm-gc`）零警告全绿，测试总数较 `c=2`（`225`）显著增加，且覆盖 `reduce_to_atom`/`reduce_to_atom_with_eq`（100 项追加 +1 调用、单批多次追加精确索引、非尾变更回退、`Clear` 归位 0 调用、相等短路）与 `find_index`/`find`/`find_with_eq`/`some`/`every`（命中后变更 0 谓词调用、前移命中销毁后缀监听、同批升序短路、单波零闪烁、5 类 `ListPatch` 与动态信号组合、提前 `out.dispose()` 自清理）及 `RetainedDiagnostics::is_clean() == true`。
  2. `git diff --name-only origin/main...HEAD -- src/` 仅含 `src/list_ops/` 下文件，且 `/Users/camus/Work/axii/data0` 零修改。
  3. 交付检查点已推送至 `origin delta-list-operators`，`docs/delta-list-operators/evidence/cycle-3/` 含完整测试与变异自查证据，验收记录末尾包含完整「工作者提案」且 `M-03` 已标 `待审`。
- **预计投入**：工作者 `M-03-S1` 约 `12–18 分钟` + 验收者 `c=3` 约 `5–8 分钟`（费用 `0 美元`）。

## 门禁

- **当前应红（尚未交付）**：`src/list_ops/pkg.generated.mbti` 尚未导出 `reduce_to_atom`、`reduce_to_atom_with_eq`、`find_index`、`find`、`find_with_eq`、`some`、`every`（`M-03` 算子族剩余数 = `2`）。
- **完成应绿**：
  - `bash scripts/ci.sh`（六段全绿：`moon fmt --check`、`.mbti` 零漂移、三后端 `moon check --deny-warn`、三后端 `moon test` 全通过）；
  - `git diff --name-only origin/main...HEAD -- src/` 仅包含 `src/list_ops/` 下文件；
  - `docs/delta-list-operators/evidence/cycle-3/` 含本步 CI、边界与真实代码变异自查证据。
- **不得退化**：既有 `src/core/`、`src/patch/`、`src/list/`（`189` 项）与已完成 `M-01`/`M-02` 的 `src/list_ops/`（`36` 项）合计 `225/225` 三后端测试全部保持通过且不新增残留。

## 工作者提案

- **本步完成内容（`M-03-S1`）**：
  - 在 `src/list_ops/` 新增 [reduce.mbt](file:///Users/camus/Work/fluxionlab/delta-list-operators/src/list_ops/reduce.mbt) 与 [find.mbt](file:///Users/camus/Work/fluxionlab/delta-list-operators/src/list_ops/find.mbt)，实现全部 7 项标量 `@core.Atom` 增量算子：
    - `reduce_to_atom`、`reduce_to_atom_with_eq`：基于 `PatchableComputed` 与 `op_scope` 实现，纯尾部追加（含单批多次 `push`/`push_all`）走 $O(|\Delta|)$ 增量快路径并传入精确索引；纯 `Clear`（及同批 `Clear + 尾追`）直接归位 `initial`（0 次多余调用）并释放旧监听；含删除、非尾插、`SetAt`、`Reorder`、`ReplaceAll` 任一项的批次先校验再返回 `FallbackFullRecompute`；读取外部/元素内部响应式信号时经深度 `d+2` 一次性 `@core.once` 监听自动触发全量重算，纯函数不保留多余监听（`active_effects == 1`）；支持 `out.dispose()` 后自清理。
    - `find_index`、`find`、`find_with_eq`、`some`、`every`：统一由共享内部增量引擎 `find_engine[T, R]` 驱动，单波内原子写入唯一输出 `@core.Atom[R]`，无跨 Phase 闪烁；维护 `mirror` 与前缀候选槽位 `slots`（`0..=found`），每个候选 `autorun` 直接挂靠 `eval_scope`（深度 `d+2 < driver_inner d+3`）实现同批多候选合批与按索引升序短路，命中前移立即截断销毁后缀监听；严格处理 5 类 `ListPatch`（含跨界 `Reorder`、命中后 O(1) 零谓词调用快路径），通过 `physical_equal` 槽位身份判定使 `find` 在命中项仅平移索引时零多余通知，且 `out.dispose()` 后无论后续是列表变更还是响应式信号变更均立即自清理 `op_scope`。
  - 新增黑盒契约测试 [reduce_test.mbt](file:///Users/camus/Work/fluxionlab/delta-list-operators/src/list_ops/reduce_test.mbt)（7 项）、[find_test.mbt](file:///Users/camus/Work/fluxionlab/delta-list-operators/src/list_ops/find_test.mbt)（9 项，含 120 步确定性随机差分测试）与白盒不变量测试 [list_ops_wbtest.mbt](file:///Users/camus/Work/fluxionlab/delta-list-operators/src/list_ops/list_ops_wbtest.mbt)（+3 项），并运行 `moon info && moon fmt` 更新 [pkg.generated.mbti](file:///Users/camus/Work/fluxionlab/delta-list-operators/src/list_ops/pkg.generated.mbti)（共导出 14 项算子 + `MapContext`，无私有类型泄漏）。
  - 执行 5 组真实代码变异自查（`reduce.mbt` 伪全量回退、`reduce.mbt` `Clear` 漏清 watcher、`find.mbt` 禁用后缀截断、`find.mbt` 命中后冗余标脏、`find.mbt` 禁用 `same_item_short_circuit`），全部被测试集稳定拒绝并还原全绿（证据：`docs/delta-list-operators/evidence/cycle-3/mutation_self_check.txt`）。
  - 代码检查点提交 `b09c292` 已完成，六段 CI 门禁 `bash scripts/ci.sh` 全绿（三后端 `native`/`js`/`wasm-gc` 均 `244/244 passed`，+19 项，零警告，`.mbti` 零漂移），目录边界仅含 `src/list_ops/`，`/Users/camus/Work/axii/data0` 零跟踪修改（证据：`docs/delta-list-operators/evidence/cycle-3/ci_and_boundary.txt`）；已将 `M-03` 标为 `待审`。
- **实际投入**：约 `15 分钟`（费用 `0 美元`；处于预计投入 `12–18 分钟` 区间内）。
- **对照预期的完成情况**：
  1. `bash scripts/ci.sh` 三后端零警告全绿且测试总数较 `225` 增至 `244`（+19 项），覆盖 `reduce_to_atom`/`reduce_to_atom_with_eq` 与 `find_index`/`find`/`find_with_eq`/`some`/`every` 全部核心不变量与 `RetainedDiagnostics::is_clean() == true`：自查完成，待 `c=3` 验收者独立判定。
  2. `git diff --name-only origin/main...HEAD -- src/` 仅含 `src/list_ops/`（18 文件）且 `/Users/camus/Work/axii/data0` 零修改：自查完成，待 `c=3` 验收者独立判定。
  3. 检查点已推送至 `origin delta-list-operators`，`evidence/cycle-3/` 含完整 CI、边界与 5 组变异自查证据，本提案已填写且 `M-03` 已标 `待审`：完成。
- **进度量的本步值及来源**：`M-03 算子族剩余数(down)` 本步自查实测为 `0`（`reduce_to_atom` 族与 `find_index`/`find`/`find_with_eq`/`some`/`every` 族均已实现并导出于 `src/list_ops/pkg.generated.mbti` 且通过三后端测试；正式计数与换量由 `c=3` 验收者核验后写入状态头）。
- **下一步提案及理由**：建议 `c=3` 验收者在代码检查点 `b09c292` 的干净克隆上独立复验并做对抗审查，若通过则将 `M-03` 标为 `已完成`、退休 `R-05`，并将进度量换量为 `M-04 清单项剩余数(down)`，推进 `next-step` 至 `M-04-S1`（完成 `rxList.spec.ts` 全量对齐、≥100 项级联压测、合并 `origin/main` 与 PR 合入 `main`）。
- **复评或换量提案**：无复评请求；`M-03` 通过后按设计第 6 节自然换量至 `M-04 清单项剩余数(down)`（初值 4）。
- **向主 agent 提过的问题及回答**：无。
