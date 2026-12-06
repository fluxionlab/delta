# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| B-01 | d0 | blocking | D-06（find/find_with_eq 基于 find_index + source.at(idx) 组合方案） | 关键技术主张未在 d0 验证且在当前 src/core+src/patch+src/list 调度下可证伪（src/patch/computed.mbt:245-253、src/core/runtime.mbt:1455-1471,1638-1682、src/list/list.mbt:594-615）：find_index 主驱动 Effect 在 driver_inner（Phase 3、深度 d+5），source.at(idx) 订阅 index_sigs[idx]；执行 set(found_idx, non_matching)（rxList.spec.ts:374）、unshift 或 splice(found_idx, 1) 时，无论 find 用 Computed（Phase 2 < Phase 3）还是 op_scope 内 autorun（深度 d+1 < d+5）组合，都会先于 find_index 读取过期 idx + 新 source.at(idx)，向观察者发射不满足谓词的闪烁（glitch）值与重复通知，违反项目画像 2.2 节无闪烁拓扑脏传播规则并会在 M-03 迫使更改已冻结的 D-06 方案（返工检验第二种返工）。同类检查范围：find、find_with_eq 及 some/every 与 find_index 的共享驱动方式。请修订 D-06（如共享内部 PatchableComputed 引擎单波原子更新输出 Atom）并补做三后端零闪烁最小验证实验。 | open | |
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
