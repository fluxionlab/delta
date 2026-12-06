# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| B-01 | d0 | blocking | D-06（find/find_with_eq 基于 find_index + source.at(idx) 组合方案） | 关键技术主张未在 d0 验证且在当前 src/core+src/patch+src/list 调度下可证伪（src/patch/computed.mbt:245-253、src/core/runtime.mbt:1455-1471,1638-1682、src/list/list.mbt:594-615）：find_index 主驱动 Effect 在 driver_inner（Phase 3、深度 d+5），source.at(idx) 订阅 index_sigs[idx]；执行 set(found_idx, non_matching)（rxList.spec.ts:374）、unshift 或 splice(found_idx, 1) 时，无论 find 用 Computed（Phase 2 < Phase 3）还是 op_scope 内 autorun（深度 d+1 < d+5）组合，都会先于 find_index 读取过期 idx + 新 source.at(idx)，向观察者发射不满足谓词的闪烁（glitch）值与重复通知，违反项目画像 2.2 节无闪烁拓扑脏传播规则并会在 M-03 迫使更改已冻结的 D-06 方案（返工检验第二种返工）。同类检查范围：find、find_with_eq 及 some/every 与 find_index 的共享驱动方式。请修订 D-06（如共享内部 PatchableComputed 引擎单波原子更新输出 Atom）并补做三后端零闪烁最小验证实验。 | closed | d1: 修订 D-06（及第 1/5/6 节关联表述）：find_index/find/find_with_eq/some/every 统一由共享内部 PatchableComputed 引擎 find_engine[T, R] 直接原子更新唯一输出 Atom，彻底移除 find_index+source.at(idx) 次级组合；已在 d1 三后端实测验证 set(found_idx, non_matching)、set(found_idx, matching_new)、unshift 与 splice(found_idx, 1) 下零闪烁、零多余通知且 RetainedDiagnostics::is_clean() == true（证据：evidence/d1/d1_find_glitch_probe.txt）。 |
| N-01 | d0 | note | D-02/D-03（map/map_with_index/filter 自定义 scheduler? 透传） | 当调用方传入 QueueScheduler 等延迟调度器时，RxList::derived 的 main_effect 走自定义调度器；若逐项 autorun 未同步传入 scheduler?（autorun_with_options），同批 Splice + 外部 Atom 变更时逐项效应会早于延迟的 main_effect 同步触发并写入过期 slot.idx。M-01 实现与退休 R-03 时建议透传 scheduler? 保持同队列有序刷新。 | note | |
| N-02 | d0 | note | D-06（find_index 同批 ListPatch 与 CandDirty 求值顺序） | 无命中（found == -1）时若同批并发 CandDirty(0)（索引 0 变匹配）与尾部 push(x)，若先对 ListPatch 补扫调用 pred(x) 再处理 CandDirty(0) 会产生 1 次多余谓词调用。M-03 实现时建议先用 ListPatch 仅更新 mirror 与 slots 结构/索引，再按升序统一求值脏槽与新槽并短路。 | note | |


## d0 评审结论（首次立项评审）

- **评审结论**：`需要修订`（`design-round` 已更新为 `1/3`，`status` 保持 `立项中`）。
- **四项评审条件核验**：
  1. **无未反驳阻塞问题**：**未满足**——存在 1 项阻塞问题 `B-01`（`D-06` 中 `find`/`find_with_eq` 基于 `find_index` + `source.at(idx)` 组合方案在当前 `src/core`+`src/patch`+`src/list` 调度下必然产生闪烁与多余通知，且未在 `d0` 实验验证）。另记 2 条不阻塞的注意事项 `N-01`、`N-02` 供实现阶段参考。
  2. **核心目标契约与全称/阻塞要求确立方式**：**满足**——`C-01`、`C-02`、`C-03` 字段齐全，残余容忍与 Task「价值判断」一致；`R-01`–`R-08` 均有明确确立方式，强隔离边界（仅 `src/list_ops/`）与只读参考约束核对无误。
  3. **真实切片运行、单位成本、估算与硬预算**：**满足**——已在当前 worktree 复跑 `bash scripts/ci.sh` 核实基线三后端 `189/189 passed` 零警告；已核对 `evidence/d0/d0_experiments.txt`（`R-01` 全 14 符号 `--deny-warn`、`R-02` 候选深度分层合批三后端通过与负向对照拒绝）；已核对 `docs/delta-patch-and-list/retro.md` 实测单位成本引用一致，`C = 6` 与硬预算（`0 美元`）清晰分离。
  4. **风险清单、立项期义务退休与首里程碑竖切**：**满足**——`R-01`、`R-02` 已由 `d0` 实验退休，`R-03`–`R-06` 均有明确消除里程碑与分支，`M-01` 为 `src/list_ops/` 端到端竖切片（建包 + `map`/`map_with_index`/`filter` + 三后端门禁）；`D-01`–`D-05` 及 `D-06` 的 `reduce_to_atom`/`find_index` 经源码核对成立。
- **下一轮进入条件**：主 agent 先 `snapshot design-d0`，在 `d1` 修订 `D-06` 闭合 `B-01`（并用三后端最小验证实验证明 `find`/`find_with_eq` 在 `set(found_idx, non_matching)`、`set(found_idx, matching_new)` 与 `unshift` 下观察者零闪烁且 `RetainedDiagnostics::is_clean() == true`），更新账本状态后重新派发首次立项独立评审。

## d1 评审结论（首次立项复审）

- **评审结论**：`通过`（`status` 已更新为 `实现中`，`next-step` 已设置为 `M-01-S1`）。
- **上轮阻塞项复核（`diff design-d1`）**：
  - `B-01`（`closed` 成立）：主 agent 先留存快照 `evidence/snapshots/design-d1`，将 `D-06`（及第 1 节、契约 `C-02`、`M-03` 完成条件）统一修订为共享内部 `PatchableComputed` 引擎 `find_engine[T, R]` 直接原子更新唯一输出 `@core.Atom[R]`，彻底移除 `find_index + source.at(idx)` 次级组合；经核对 `src/core/runtime.mbt:1480-1682`、`src/patch/computed.mbt:222-383` 与 `evidence/d1/d1_find_glitch_probe.txt`（三后端 `--deny-warn` 编译与无闪烁/零残留实验均 `1/1 passed`），`set(found_idx, non_matching)`、`set(found_idx, matching_new)`、`unshift(non_matching)` 与 `splice(found_idx, 1)` 下的跨 Phase 2/Phase 3 闪烁根因已消除，深度层级（`eval_scope` `d+3` < `driver_inner` `d+4`）与 `same_item_preserved` 短路语义自洽。
  - `N-01`、`N-02` 保持为账本 `note`（不阻塞，未写入设计），供 `M-01`/`M-03` 实现参考。
- **四项评审条件核验**：
  1. **无未反驳阻塞问题**：**满足**——账本 `open` 阻塞项为 `0`（`B-01` 已验证闭合，本轮无新增阻塞问题）。
  2. **核心目标契约与全称/阻塞要求确立方式**：**满足**——`C-01`、`C-02`、`C-03` 字段齐全、残余容忍与 Task 价值判断完全一致；`R-01`–`R-08` 确立方式与强隔离目录边界明确。
  3. **真实切片运行、单位成本、估算与硬预算**：**满足**——`C-01`/`C-02`/`C-03` 均在真实基线与三后端探针切片上运行过（含 `d0` 14 符号编译/深度分层合批/负向对照与 `d1` `find_engine` 零闪烁切片）；单位成本引用前序任务实测值，`C = 6` 与用户硬预算（`0 美元`）清晰分离。
  4. **风险清单、立项期义务退休与首里程碑竖切**：**满足**——立项期义务 `R-01`、`R-02` 已退休，`R-03`–`R-06` 均有明确消除里程碑与分支；`M-01`（`M-01-S1`）为端到端竖切片（建包 `src/list_ops/` + `map`/`map_with_index`/`filter` + 白盒/黑盒测试 + 三后端 `bash scripts/ci.sh` 全绿）。
- **已落盘交接**：状态头已通过 `cycle.mjs` 更新为 `status: 实现中`、`next-step: M-01-S1`，并在 `docs/delta-list-operators/delta-list-operators-acceptance.md` 写明 `M-01-S1` 的验收标准、预期与预计投入。
