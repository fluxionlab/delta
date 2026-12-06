# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| N-01 | d0 | note | D-06 | D-06 中自定义信号在 RetainedDiagnostics 的归属（归入 active_atoms 或独立 active_custom_signals 字段）留有二选一，M-01 实现时需确定唯一口径并确保 C-01 零残留断言覆盖自定义信号；另 Q-02 若基于 create_manual_effect 实现 PatchableComputed，需关注其与 Phase-2 Computed 拓扑波次的执行顺序（Q-02 边界已允许必要时最小增量补钩子）。 | note | |
| N-02 | d0 | note | evidence/d0 | evidence/d0/moonbit_probe.txt 与 panic_probe.txt 仅保存了 moon stdout 输出而未附实验源码与命令；本次评审已在独立临时 MoonBit 1.0 模块中复跑全部声明语法（#valtype、#derive(Eq, Hash, Debug)、suberror、(&Scheduler)?、defer+raise?、Ref(x)、test panic）三后端 --deny-warn 通过，后续实验证据建议连同探针代码或命令一并留存以便直查。 | note | |
| N-03 | d0 | note | D-03/D-05 | 两处边界语义在对应里程碑实现时明确即可：1）Atom::Lazy 若不持有 Runtime，在追踪帧内调用 peek() 时需明确是否免追踪（或由 Lazy 持有 Runtime）；2）on_change 在 batch 内经历多次写入（含写回原值）时的合并快照与回调口径需在 M-02 测试固定。 | note | |
| REV-01 | c0 | blocking | D-03 | Atom::lazy 在 MoonBit 1.0 --deny-warn 下触发 Error [0035] Warning (reserved_keyword): lazy 为保留字，导致 src/core 无法通过 scripts/ci.sh 门禁；同类普查 D-01..D-07 其余 40+ 计划公开 API 名均零保留字告警 | closed | c0: c1 运行期复评批准采用选项 A：Atom::from_lazy(getter : () -> T) -> Atom[T]，保留 lazy 语义与零开销无 Runtime 变体（维持 D-07 其余内容），同步修订 D-03/D-07/R-03 口径、M-01 与验收记录并保留历史 |

## d0 首次立项评审结论：通过

- **时间 / 轮次**：d0（`design-round: 0/3`）
- **角色与模型**：独立评审 · Gemini 4 Neon / High
- **四项评审条件核验**：
  1. **无未反驳阻塞问题**：通过。已逐条核对 `D-01`–`D-06`、`R-01`–`R-05`、`C-01`–`C-02`、`M-01`–`M-03` 及只读参考 `/Users/camus/Work/axii/data0/src/`（`atom.ts`、`computed.ts`、`reactiveEffect.ts`、`notify.ts`、`common.ts`）与 `__tests__/`（`atom.spec.ts`、`computed.spec.ts`、`common.spec.ts`），未发现符合概念 6 的阻塞问题（记入非阻塞 `note` 3 条：`N-01`、`N-02`、`N-03`）。
  2. **验收契约与编号要求确立方式完整**：通过。核心目标 1、2 分别对应 `C-01`、`C-02`，字段齐全，残余容忍与 Task 价值判断一致（销毁后存活节点与边残留容忍 `0`、三后端警告与失败容忍 `0`）；编号要求 `R-01`–`R-07`（含全称性质要求）均写明确立方式。
  3. **真实切片运行、单位成本与估算/硬预算分离**：通过。独立复跑基线 `bash scripts/ci.sh` 六段门禁（`native`、`js`、`wasm-gc`）1/1 passed 零警告；未验证部分已列为 `R-03`、`R-04`、`R-05`；第 7 节估算 `C = 4` 引用了实测门禁耗时并明确标注工作者/验收者墙钟为假设，且硬预算（`0 美元`、`0 次`外部服务调用）与估算独立列明。
  4. **风险清单与首个里程碑竖切**：通过。独立搭建临时 MoonBit 1.0 模块复跑验证了 `R-01`、`R-02` 声明的全部语法与运行时特性（`#valtype`、`#derive(Eq, Hash, Debug)`、`suberror`、`pub trait Scheduler` 与 `(&Scheduler)?`、`defer` + `raise?` 错误多态、`Ref(x)`、`test "panic ..."`）在三后端 `--deny-warn` 下编译零警告且测试 2/2 全绿，确认 `R-01`、`R-02` 退休有效；剩余开放风险 `R-03`、`R-04`、`R-05` 均有清晰消除方式与分支；`M-01` 端到端竖切 `src/core/` 包与三后端门禁并率先退休 `R-05`。
- **结论**：**通过**，状态置为 `实现中`，`next-step` 指向 `M-01-S1`，并初始化 `docs/delta-core-kernel/delta-core-kernel-acceptance.md` 的「下一步要达成的结果」。

## c1 运行期复评结论：继续

- **时间 / 轮次**：c1（由 `cycle: 0/4` 推进至 `1/5`，修订前快照 `docs/delta-core-kernel/evidence/snapshots/review-c0/`）
- **角色与模型**：独立评审 · Gemini 4 Neon / High
- **触发原因**：主 agent 提请修订冻结决定 `D-03`/`D-07` 中的构造器名 `Atom::lazy`（`M-01-S1` 编译验证命中 MoonBit 1.0 保留字告警）。
- **两项核心复评判断**：
  1. **完成条件是否仍能以有界工作达成？** 是。独立在本仓复跑 `moon check --deny-warn` 亲测复现唯一错误：`src/core/atom.mbt:46:17 Error: [0035] Warning (reserved_keyword): The word 'lazy' is reserved for possible future use`。同时搭建临时 MoonBit 1.0 模块实测三个候选名（`from_lazy`、`lazy_value`、`deferred`）及 `D-01`–`D-07` 规划的全部 40+ 公开 API 名称（`new`/`new_with_eq`/`new_with_options`/`fixed`/`get`/`try_get`/`peek`/`raw`/`set`/`update`/`id`/`is_alive`/`dispose`/`autorun`/`autorun_with_options`/`once`/`on_change`/`untrack`/`batch`/`schedule`/`flush`/`pending_count`/`clear`/`create_scope`/`create_detached_scope`/`with_scope`/`pause_collect_child`/`resume_collect_child`/`without_owner`/`on_cleanup`/`create_custom_signal`/`dispose_signal`/`track_signal`/`notify_signal`/`create_manual_effect`/`manual_track`/`clear_effect_deps`/`in_batch`/`is_tracking`/`current_scope`），在 `--deny-warn` 下全部零警告通过（同类一次普查闭合，无其它保留字冲突）。
  2. **按此继续推进是否为合理投入？** 是。仅改名一个静态构造器，零架构返工；工作者续完 `M-01-S1` 即可进入 `c=2` 验收。
- **上一轮预期核对（d0 写下的 `M-01-S1` 预期）**：
  - 预期 1（竖切三后端闭环与 `R-05` 退休）：**无法判断**（尚未到达检查点提交与验收阶段，`M-01-S1` 因 `[0035]` 保留字阻断暂停等待裁定）。
  - 预期 2（无环 Arena / OwnerScope / Atom 契约成立）：**无法判断**（同上）。
- **主 agent 运行期决定 `D-07` 独立复核**：
  1. `RetainedDiagnostics` 增设独立字段 `active_custom_signals` 并提供 `total_active_nodes()` / `is_clean()`：成立，清晰区分用户 `Atom` 与下游集合内部信号并闭合 `N-01`，确保 `C-01` 零残留覆盖自定义信号。
  2. 惰性 `Atom` 保持 `Lazy(() -> T)` 无 `Runtime` 变体、`get`/`peek`/`raw` 直接调用 `getter()`：成立，对齐只读参考 `/Users/camus/Work/axii/data0/src/atom.ts` L202–205 并闭合 `N-03` 第一条。
  - **结论**：维持 `D-07` 语义，仅同步修订其构造器名称。
- **命名裁定（`REV-01` 已闭合）**：
  - 批准采纳**选项 A：`Atom::from_lazy(getter : () -> T) -> Atom[T]`**。
  - 理由：在满足 MoonBit 1.0 `--deny-warn` 硬门禁（固定约束 1 与 Task 价值判断降级分支）的前提下，`from_lazy` 保留了与 `R-03` 及 `data0` `atom.lazy` 的直接术语可搜索性，且 `from_*` 符合 MoonBit 标准库静态构造器惯例；相比之下，选项 B `lazy_value` 与 `getter : () -> T` 闭包入参略有歧义，选项 C `deferred` 脱离原术语且易与延迟调度混淆。
  - 同步修订范围：`docs/delta-core-kernel/delta-core-kernel.md`（`R-03` 口径、`D-03`、`D-07`、`M-01`、第 7 节 `C: 4 -> 5`）与 `docs/delta-core-kernel/delta-core-kernel-acceptance.md`（「下一步要达成的结果」及 `c=2` 预期与证据路径），并保留原名 `Atom::lazy` 与旧估算 `C = 4` 的历史记录。
- **结论**：**继续**（`status` 保持 `实现中`，`cycle` 推进为 `1/5`，`next-step` 指向 `M-01-S1` 按 `Atom::from_lazy` 续完并提交检查点标 `待审`）。
