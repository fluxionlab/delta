# 验收记录：`delta-facade-and-parity`

## 未闭合缺陷

无（`cycle 1` 已在独立干净克隆上复验代码检查点 `6fe1334cdb6318392ddbab911567202fa8c996e6` 通过，`M-01` 标为 `已完成`，无实现缺陷与验证缺口）。

## 根因与范围

无（`M-01` 在干净克隆 `/tmp/delta_q07_c1_verify` 独立核验：`bash scripts/ci.sh` 三后端 `464/464 passed` 零警告、`moon test -p fluxionlab/delta --target native/js/wasm-gc -v` 全部 `10/10 passed` 显式执行 `README.mbt.md` 4 组 doctest、`moon test --target all --release` 四目标 `464/464 passed`、9 子包 `.mbti` 符号全覆盖 `34/34` 值 / `35/35` 类型 + `1/1` 错误 / `2/2` Trait 零遗漏且无内部类型泄漏、无反向依赖、独立对抗探针（`rx_list_computed` 在 `autorun` 内不泄漏依赖、`QueueScheduler` 多写合批单次求值、内部资源清理、`force_recompute` 与 `ListChain` 调度器透传）与篡改 `README.mbt.md` 负例（exit `2`）均符合契约、`/Users/camus/Work/axii/data0` `git diff --stat` 为空；临时克隆已清理）。

## 下一步要达成的结果

- **目标里程碑与步**：`M-02` · `M-02-S1`（全栈同步查漏补缺、9 子包端到端复合流水线与 ≥2,000 轮 Perceus 零泄漏压力门禁，退休风险 `R-05`）。
- **要成立的不变量与覆盖范围**：
  1. **同步语义逐项审计与查漏补缺（`R-05`、`D-05`）**：在 `docs/delta-facade-and-parity/evidence/cycle-2/parity_audit.md` 产出对照 `/Users/camus/Work/axii/data0/__tests__/miscellaneous.spec.ts`（全部 3 条）与 `coverage.spec.ts` 全部同步用例的逐项审计矩阵，逐条映射至本仓库既有测试或新增回归测试名，明确列出首期非目标排除项（异步 `Promise`/`Generator` `Computed`、`AsyncRxSlice`、JS 宿主工具等）；将所有同步缺口回归测试经 `@delta` 纳入 `src/parity_stress_test.mbt`（若发现子包隐藏同步缺口或残留，按 `R-08` 在对应子包做最小根因修复，不破坏单向分层与既有测试，且同步更新 `.mbti` 与设计决定）。
  2. **仅经 `@delta` 的 9 子包端到端复合流水线（`R-06`、`D-06`）**：在 `src/parity_stress_test.mbt`（仅导入 `@delta`，不直接引用任何子包）构建完整串联 `Atom -> rx_list_computed / RxList -> filter -> map / map_with_index -> group_by -> RxMap -> create_selection (+ RxSet 多选) -> RxTime (VirtualClock)` 的多层复合流水线测试，验证：
     - 增删改与重排后各层输出严格一致；
     - 单元素变更仅触发 $O(|\Delta|)$ 闭包执行（显式计数断言）；
     - 选区切换时非相关项下游派生计算执行次数严格为 `0`；
     - `VirtualClock` 推进越过临界点时线性时间不等式准确翻转且定时器归零；
     - `OwnerScope::dispose()` 后 `rt.diagnostics().is_clean() == true` 且 `clock.pending_count() == 0`。
  3. **≥2,000 轮确定性 Perceus 零泄漏压力门禁（`R-07`、`D-06`）**：在 `src/parity_stress_test.mbt` 构建固定种子确定性压力循环，执行不少于 `2,000` 轮动态作用域创建、集合随机增删改重排、跨集合 `group_by`/选区/时间联动（含未到期即销毁取消定时器路径），以及 `QueueScheduler` 延迟合批与销毁路径；在阶段检查点与终态断言 `RetainedDiagnostics` 全部 6 项 `active_*` 计数严格为 `0`（`is_clean() == true`）且 `VirtualClock::pending_count() == 0`。
  4. **门禁、分层边界与自查证据（`R-08`、`C-02`）**：在 `docs/delta-facade-and-parity/evidence/cycle-2/` 留存完整门禁输出与 ≥3 组真实代码变异正负对照自查记录（应失败时失败，还原后通过）；全量 `bash scripts/ci.sh` 与 `moon test --target all --release` 零警告全绿，`.mbti` 零未提交漂移，`/Users/camus/Work/axii/data0` `git diff --stat` 为空。
- **完成条件**：上述 4 项交付清单全部完成（`M-02 交付清单剩余项(down)` 归 `0`）、全部门禁命令零警告通过、工作树干净（含检查点提交）、在验收记录末尾写明「工作者提案」，并在设计文档中将 `M-02` 标为 `待审`（不标 `已完成`，待独立验收者复验通过并退休 `R-05`）。
- **下一圈可二元判定的预期（供 `cycle 2` 验收者核对）**：
  1. `docs/delta-facade-and-parity/evidence/cycle-2/parity_audit.md` 逐项覆盖 `miscellaneous.spec.ts` 与 `coverage.spec.ts` 全部同步用例并映射到真实测试名，且 `src/parity_stress_test.mbt` 仅导入 `@delta`。
  2. `src/parity_stress_test.mbt` 在独立干净克隆上经 `bash scripts/ci.sh`（`native`/`js`/`wasm-gc`）与 `moon test --target all --release`（`wasm`/`wasm-gc`/`js`/`native`）全部零警告通过，包含 9 子包端到端复合流水线（显式增量计数 + 选区非相关项 `0` 误触发 + `RxTime` 翻转 + 销毁归零）与 ≥2,000 轮确定性 Perceus 零泄漏压测（含 `QueueScheduler` 与未到期定时器取消，阶段与终态 `active_* == 0`、`pending_count() == 0`）。
  3. `docs/delta-facade-and-parity/evidence/cycle-2/` 留存 ≥3 组真实代码变异正负对照记录，`git diff --exit-code -- '*.mbti'` 零漂移，且 `/Users/camus/Work/axii/data0` `git diff --stat` 为空。
- **预计投入**：`1 步`（工作者约 `12–18 分钟` + 验收者约 `5–7 分钟`，费用 `0 美元`；与估算核对点 `cycle 1` 实测一致，维持总估算 `C = 3`）。

## 门禁

- **当前应红**：
  - `src/parity_stress_test.mbt` 与 `docs/delta-facade-and-parity/evidence/cycle-2/parity_audit.md` 尚未创建（`M-02 交付清单剩余项 = 4`）
- **完成应绿**：
  - `bash scripts/ci.sh`
  - `moon test -p fluxionlab/delta --target native -v`（输出须显式包含 `README.mbt.md` 全部 doctest 与 `parity_stress_test.mbt` 测试项）
  - `moon test --target all --release`
- **不得退化**：
  - 既有 9 个子包与 `M-01` 根包全部 `464` 条测试（含 `README.mbt.md` 4 条 doctest）在 `native`、`js`、`wasm-gc`、`wasm --release` 零失败、零警告
  - `src/pkg.generated.mbti` 100% 覆盖 9 子包公开符号、无内部实现类型泄漏、`git diff --exit-code -- '*.mbti'` 零漂移
  - `git -C /Users/camus/Work/axii/data0 diff --stat` 为空

## 工作者提案

- **步编号与代码检查点提交**：`M-02-S1` · 代码检查点提交 `52052df119c31190c64ec9cc4570f84813cde171`（`src/parity_stress_test.mbt`，`+1228` 行，新增 13 条仅经 `@delta` 的根包黑盒测试；零子包源码或 `.mbti` 改动）。
- **本步做了什么**：
  1. **同步语义逐项审计矩阵（`R-05`、`D-05`）**：完成对 `/Users/camus/Work/axii/data0/__tests__/miscellaneous.spec.ts`（`3/3`）与 `coverage.spec.ts`（`28/28`）全部 `31` 条用例的逐项盘点并落盘至 `docs/delta-facade-and-parity/evidence/cycle-2/parity_audit.md`（完整同步 `18` + 混合同步子集 `6` = `24` 项同步全覆盖，纯非目标 `7` 项明文排除；未检出子包隐藏同步缺陷或残留，命中 `R-05` 分支 A）。
  2. **同步查漏补缺回归套件（`src/parity_stress_test.mbt` Part 1，11 条测试）**：仅经 `@delta` 覆盖 `miscellaneous.spec.ts` 全部 3 条（含 `rx_list_computed` 只读拒收 `sort_self` 守卫与 `sort_self`/`splice` 零额外 mapper 调用）与 `coverage.spec.ts` 全部同步项（`Atom::fixed`/`lazy_atom`、`Computed` `peek`/`raw`/`try_get` 环检测、`PatchableComputed::force_recompute`、`QueueScheduler` 合批、自定义信号多层脏传播、`RxMap` `each`/`replace`/视图存活/相等短路/删缺失键、`RxSet` `is_superset_of`/`is_subset_of`/`is_disjoint_from`/`each`/`to_list`/`replace`/销毁冻结、`RxTime` 线性化简/`Atom` 操作数/`eq`/`subscribe`/`destroy`/已解析保护、`map_with_index` 双重 `on_cleanup`、`find`/`every`/`some` 销毁冻结与 `find_index` 提前 `set` 复查、`create_index_key_selection` `auto_reset` 及索引 0 `unshift`/`shift`/`clear` 完整序列、`create_selections` 销毁清理、`on_change` 销毁停更及 `RetainedDiagnostics` 归零）。
  3. **9 子包端到端复合流水线（`R-06`、`D-06`，`src/parity_stress_test.mbt` Part 2）**：仅经 `@delta` 串联 `Atom -> rx_list_computed / RxList -> filter -> map / map_with_index -> group_by -> RxMap -> create_selection (+ RxSet 多选与 intersection) -> RxTime (VirtualClock) + PatchChannel`，显式断言单元素推入/过滤/更新/重排/删除的 $O(|\Delta|)$ 闭包执行次数、单选切换仅触发 `2` 项（非相关 `8` 项为 `0`）、多选切换仅触发 `1` 项（非相关 `9` 项为 `0`）、`VirtualClock` 临界翻转与动态 `grace_ms` 重调度、上游 `min_score` 级联清空与 `auto_reset`，以及 `OwnerScope::dispose()` 后 6 项 `active_* == 0`、`pending_count() == 0`。
  4. **2,048 轮确定性 Perceus 零泄漏压测（`R-07`、`D-06`，`src/parity_stress_test.mbt` Part 3）**：以固定种子 LCG 驱动 `2,048` 轮（`>= 2,000`）动态 `OwnerScope` / 嵌套子作用域创建销毁、随机集合变更（`push`/`unshift`/`pop`/`shift`/`set`/`swap`/`sort_self`/`splice`/`replace_data`/`clear`/`reposition`）、全 9 子包联动、`RxTime` 正常触发与未到期取消双路径，以及 `QueueScheduler` 延迟合批与销毁后再 `flush()` 零复活路径；每 `256` 轮及终态严格断言 `RetainedDiagnostics` 全部 6 项 `active_* == 0` 且 `VirtualClock::pending_count() == 0`。
  5. **全量门禁与 4 组真实代码变异自查（`R-08`、`C-02`）**：执行全量门禁（留存于 `docs/delta-facade-and-parity/evidence/cycle-2/gates.txt`）与 4 组真实代码变异正负对照（留存于 `docs/delta-facade-and-parity/evidence/cycle-2/mutations.txt`，覆盖压测漏销毁、`src/time/rx_time.mbt` 禁用定时器取消、`src/list_ops/map.mbt` `Reorder` 退化全量重算、`src/selection/index_key_selection.mbt` `Clear` 漏 `auto_reset`，全部运行时以 exit `2` 拦截并在还原后 `23/23` 全绿），将 `M-02` 标为 `待审`。
- **实际投入**：活动墙钟约 `11 分钟`，费用 `0 美元`（处于预计 `12–18 分钟` 内）。
- **对照预期的完成情况**（供 `cycle 2` 独立验收者复核）：
  1. 预期 1（`parity_audit.md` 逐项覆盖 `miscellaneous.spec.ts` 与 `coverage.spec.ts` 全部同步用例并映射到真实测试名，且 `src/parity_stress_test.mbt` 仅导入 `@delta`）：已自验满足（`31/31` 条全覆盖，非 `@delta` 引用 grep 为空；证据：`evidence/cycle-2/parity_audit.md`、`evidence/cycle-2/gates.txt`）。
  2. 预期 2（`src/parity_stress_test.mbt` 经 `bash scripts/ci.sh` 与 `moon test --target all --release` 全目标零警告通过，包含 9 子包端到端复合流水线与 ≥2,000 轮压测）：已自验满足（`bash scripts/ci.sh` 三后端 `477/477 passed` 零警告、`moon test -p fluxionlab/delta --target native -v` `23/23 passed` 显式含 `README.mbt.md` 4 组 doctest 与 `parity_stress_test.mbt` 13 组测试、`moon test --target all --release` 四目标 `477/477 passed`；证据：`evidence/cycle-2/gates.txt`）。
  3. 预期 3（`evidence/cycle-2/` 留存 ≥3 组真实代码变异正负对照记录、`.mbti` 零漂移且 `data0` `git diff --stat` 为空）：已自验满足（4 组正负对照均以 exit `2` 拦截并还原全绿、`.mbti` 零漂移、`data0` `git diff --stat` 为空；证据：`evidence/cycle-2/mutations.txt`、`evidence/cycle-2/gates.txt`）。
- **进度量的本步值及来源**：`M-02 交付清单剩余项(down)` 自验已由 `4` 降至 `0`（4/4 项交付清单全部完成：`parity_audit.md`、同步回归与 9 子包 E2E 流水线、2,048 轮 Perceus 压测、4 组真实变异自查与全目标 `--release` 门禁；待独立验收者在干净克隆复验后执行 `progress append 0`）。
- **下一步提案及理由**：建议 `cycle 2` 独立验收者在独立干净克隆上复验代码检查点 `52052df119c31190c64ec9cc4570f84813cde171`；若全部验收命令、契约 `C-01`/`C-02`、核心目标与编号要求 `R-01`–`R-08` 复验通过，则退休风险 `R-05`（`risks: 5/5`）、将 `M-02` 标为 `已完成`（`milestones: 2/2`），并以 `status: 已完成` 结束本任务。
- **复评或换量提案**：无。
- **向主 agent 提过的问题及得到的回答**：无（设计决定 `D-01`–`D-06` 与验收契约清晰完备，无未决歧义）。
