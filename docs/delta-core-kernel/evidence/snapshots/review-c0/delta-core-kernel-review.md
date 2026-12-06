# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| N-01 | d0 | note | D-06 | D-06 中自定义信号在 RetainedDiagnostics 的归属（归入 active_atoms 或独立 active_custom_signals 字段）留有二选一，M-01 实现时需确定唯一口径并确保 C-01 零残留断言覆盖自定义信号；另 Q-02 若基于 create_manual_effect 实现 PatchableComputed，需关注其与 Phase-2 Computed 拓扑波次的执行顺序（Q-02 边界已允许必要时最小增量补钩子）。 | note | |
| N-02 | d0 | note | evidence/d0 | evidence/d0/moonbit_probe.txt 与 panic_probe.txt 仅保存了 moon stdout 输出而未附实验源码与命令；本次评审已在独立临时 MoonBit 1.0 模块中复跑全部声明语法（#valtype、#derive(Eq, Hash, Debug)、suberror、(&Scheduler)?、defer+raise?、Ref(x)、test panic）三后端 --deny-warn 通过，后续实验证据建议连同探针代码或命令一并留存以便直查。 | note | |
| N-03 | d0 | note | D-03/D-05 | 两处边界语义在对应里程碑实现时明确即可：1）Atom::Lazy 若不持有 Runtime，在追踪帧内调用 peek() 时需明确是否免追踪（或由 Lazy 持有 Runtime）；2）on_change 在 batch 内经历多次写入（含写回原值）时的合并快照与回调口径需在 M-02 测试固定。 | note | |

## d0 首次立项评审结论：通过

- **时间 / 轮次**：d0（`design-round: 0/3`）
- **角色与模型**：独立评审 · Gemini 4 Neon / High
- **四项评审条件核验**：
  1. **无未反驳阻塞问题**：通过。已逐条核对 `D-01`–`D-06`、`R-01`–`R-05`、`C-01`–`C-02`、`M-01`–`M-03` 及只读参考 `/Users/camus/Work/axii/data0/src/`（`atom.ts`、`computed.ts`、`reactiveEffect.ts`、`notify.ts`、`common.ts`）与 `__tests__/`（`atom.spec.ts`、`computed.spec.ts`、`common.spec.ts`），未发现符合概念 6 的阻塞问题（记入非阻塞 `note` 3 条：`N-01`、`N-02`、`N-03`）。
  2. **验收契约与编号要求确立方式完整**：通过。核心目标 1、2 分别对应 `C-01`、`C-02`，字段齐全，残余容忍与 Task 价值判断一致（销毁后存活节点与边残留容忍 `0`、三后端警告与失败容忍 `0`）；编号要求 `R-01`–`R-07`（含全称性质要求）均写明确立方式。
  3. **真实切片运行、单位成本与估算/硬预算分离**：通过。独立复跑基线 `bash scripts/ci.sh` 六段门禁（`native`、`js`、`wasm-gc`）1/1 passed 零警告；未验证部分已列为 `R-03`、`R-04`、`R-05`；第 7 节估算 `C = 4` 引用了实测门禁耗时并明确标注工作者/验收者墙钟为假设，且硬预算（`0 美元`、`0 次`外部服务调用）与估算独立列明。
  4. **风险清单与首个里程碑竖切**：通过。独立搭建临时 MoonBit 1.0 模块复跑验证了 `R-01`、`R-02` 声明的全部语法与运行时特性（`#valtype`、`#derive(Eq, Hash, Debug)`、`suberror`、`pub trait Scheduler` 与 `(&Scheduler)?`、`defer` + `raise?` 错误多态、`Ref(x)`、`test "panic ..."`）在三后端 `--deny-warn` 下编译零警告且测试 2/2 全绿，确认 `R-01`、`R-02` 退休有效；剩余开放风险 `R-03`、`R-04`、`R-05` 均有清晰消除方式与分支；`M-01` 端到端竖切 `src/core/` 包与三后端门禁并率先退休 `R-05`。
- **结论**：**通过**，状态置为 `实现中`，`next-step` 指向 `M-01-S1`，并初始化 `docs/delta-core-kernel/delta-core-kernel-acceptance.md` 的「下一步要达成的结果」。
