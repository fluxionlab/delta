# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| N-01 | d0 | note | D-06 | D-06 中自定义信号在 RetainedDiagnostics 的归属（归入 active_atoms 或独立 active_custom_signals 字段）留有二选一，M-01 实现时需确定唯一口径并确保 C-01 零残留断言覆盖自定义信号；另 Q-02 若基于 create_manual_effect 实现 PatchableComputed，需关注其与 Phase-2 Computed 拓扑波次的执行顺序（Q-02 边界已允许必要时最小增量补钩子）。 | note | |
| N-02 | d0 | note | evidence/d0 | evidence/d0/moonbit_probe.txt 与 panic_probe.txt 仅保存了 moon stdout 输出而未附实验源码与命令；本次评审已在独立临时 MoonBit 1.0 模块中复跑全部声明语法（#valtype、#derive(Eq, Hash, Debug)、suberror、(&Scheduler)?、defer+raise?、Ref(x)、test panic）三后端 --deny-warn 通过，后续实验证据建议连同探针代码或命令一并留存以便直查。 | note | |
| N-03 | d0 | note | D-03/D-05 | 两处边界语义在对应里程碑实现时明确即可：1）Atom::Lazy 若不持有 Runtime，在追踪帧内调用 peek() 时需明确是否免追踪（或由 Lazy 持有 Runtime）；2）on_change 在 batch 内经历多次写入（含写回原值）时的合并快照与回调口径需在 M-02 测试固定。 | note | |
| REV-01 | c0 | blocking | D-03 | Atom::lazy 在 MoonBit 1.0 --deny-warn 下触发 Error [0035] Warning (reserved_keyword): lazy 为保留字，导致 src/core 无法通过 scripts/ci.sh 门禁；同类普查 D-01..D-07 其余 40+ 计划公开 API 名均零保留字告警 | closed | c0: c1 运行期复评批准采用选项 A：Atom::from_lazy(getter : () -> T) -> Atom[T]，保留 lazy 语义与零开销无 Runtime 变体（维持 D-07 其余内容），同步修订 D-03/D-07/R-03 口径、M-01 与验收记录并保留历史 |
| REV-02 | c7 | blocking | M-02 | M-02 已耗 5 圈（c=3..c=7）且生命周期未闭合累计 4 张卡片（新现 DEF-08：同节点清理/求值期重入与 QueueScheduler::flush() 重入覆写泄漏 eval_scope 并破坏值/依赖），同时原估算 C=5 已过期、M-02 缺少有界收敛边界 | closed | c7: c8 运行期复评核定：D-01..D-07 无架构证伪，无需再设计；明确 DEF-08 结构性重入保护不变量（I-1..I-4）与 M-02 五维度有界完成口径，基于 c=2..c=7 实测单位成本修正估算 C: 5 -> 11（保留历史），下一步续用 M-02-S2 闭合 DEF-08 后于 c=9 核验放行 M-02 |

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

## c8 运行期复评结论：继续

- **时间 / 轮次**：c8（由 `cycle: 7/5` 修正估算并推进至 `8/11`，修订前快照 `docs/delta-core-kernel/evidence/snapshots/review-c7/`）
- **角色与模型**：独立评审 · Gemini 4 Neon / High
- **触发原因**：`c=7` 验收者依「何时复评」提请运行期复评：`M-02` 原估算 `2` 圈、已耗 `5` 圈（`c=3`–`c=7`）仍为 `开放`；累计被不接受/未放行 4 次且进度序列停滞在 `1`；`生命周期未闭合 · src/core` 累计 4 张阻塞卡片（`DEF-01`、`DEF-05`、`DEF-06`、`DEF-08`）；已超原估算 `C = 5`。
- **历次预期核对与偏离/动作复核**：
  1. **上一圈（`c=6` 写下的 `c=7` 预期）核对**：
     - 预期 1（`DEF-07` 全部 5 类场景闭合与 `M-02`/`R-04` 全部契约成立）：**未命中**。`DEF-07` 原 5 类及 `c=7` 新增 3 项跨上下文对抗测试均已通过（62/62 零退化），但新暴露 `DEF-08` 在 6 条同节点/同队列重入路径上破坏 `eval_scope` 单一所有权，造成 `active_scopes == 1` 永久泄漏或外层过期帧覆写新值/新依赖（证据：`evidence/cycle-7/c7_acceptance.txt`）。
     - 预期 2（三后端门禁、`.mbti` 契约与目录边界全绿）：**命中**。干净克隆与本轮评审本地复跑 `bash scripts/ci.sh` 均 `62/62 passed` 零警告，`src/` 改动严格限定在 `src/core/`（14 文件）。
  2. **历次核对规律（分离门禁类与推进类预期）**：门禁类预期 `6/6` 全部命中；`DEF-01`–`DEF-07` 全部在下一圈一次性修复闭合、零回潮；但 `M-02` 推进类预期 `4` 次未命中，原因在于一方面 `src/core` 状态机的最后一层重入生命周期边界尚未统一收口，另一方面 `M-02` 此前缺少显式有界收敛口径，致使对抗探索逐圈向更深交错组合延伸。
  3. **偏离与运行期动作复核**：`c=5` 验收者将小体量 `DEF-06` 并入 `M-02-S2` 的偏离已在 `c=6` 实证闭合、满足目的；`c=7` 验收者因 429 中断后由主 agent 补齐 runner 落盘（`progress append 1`、`cycle advance`、`state set next-step`）完全忠实于 `delta-core-kernel-acceptance.md` 已写定的「提请复评」结论，未越权改判，符合固定约束 3、6、8。
- **两项核心复评判断（「复评与停止」）**：
  1. **当前的完成条件是否仍能以有界的工作达成？** **是。**
     - 亲自核验 `src/core/runtime.mbt`（`eval_computed` L1056–1095、`ensure_computed_fresh` L1191–1220、`run_scheduled_computed` L1268–1284、`run_scheduled_effect` L1291–1307、`run_tracked_effect` L1624–1671）与 `src/core/scheduler.mbt`（`QueueScheduler::flush` L77–94），确认 `DEF-08` 的 6 条失败路径（`DEF08-A..F`）完全归结为两处清晰、局部、有界的结构性缺失：
       1. `Runtime` 节点执行周期（`on_cleanup` 清理期 + `eval_fn`/`body` 求值期）缺少统一重入状态保护：`eval_computed` 在 `dispose_scope(old_eval_scope)` 之后才将 `id` 压入 `eval_stack`，导致同步 `on_cleanup` 直接或经下游读取自身时未触发自环检测而重入覆写 `eval_scope`；`eval_computed`/`run_scheduled_computed`/`run_tracked_effect`/`run_scheduled_effect` 亦缺少同节点执行中重入保护，导致外部或队列调度器重入同一节点时分配双份 `eval_scope` 并由外层过期帧回写旧值/旧依赖。
       2. `QueueScheduler::flush()` 缺少与 `Runtime::flush()`（L1345 `self.flushing`）对称的重入守卫，导致回调内调用 `q.flush()` 时嵌套抢跑并同步重入正在执行的节点。
     - 修复上述两处缺失不涉及推翻 `D-01`–`D-07` 任何架构决定，也不改动公开 `.mbti` 契约，**无需再设计**。
  2. **按它继续推进，是否仍是达成任务目标的合理投入？** **是。**
     - 硬预算已用量 `0 美元` / `0 次` 外部调用（上限 `0 美元`）。`M-01` 已完成、`M-02` 全部原语已实现并通过 62/62 三后端测试，仅剩 `DEF-08` 结构性闭合（预计 `c=9` 1 圈，工作者 ~6–8 分钟 + 验收者 ~4–6 分钟）与 `M-03-S1` 语义对齐补齐及 ≥100 动态嵌套零残留压测（预计 `c=10` 1 圈，留 1 圈缓冲至 `C = 11`）。以 2–3 圈有界投入交付经高强度对抗检验、零泄漏的 L0 核心内核，投入产出比高度合理。
- **为什么上次预期未兑现，以及本次依据有何不同**：
  - 上次（`c=6` 预期 `c=7`）仅针对 `DEF-07` 跨上下文隔离提出要求，未覆盖「同节点自身清理/求值期重入」与「`QueueScheduler::flush()` 自身重入」维度，也未对 `M-02` 划定有界收敛范围。
  - 本次复评已对 `src/core/runtime.mbt` 与 `src/core/scheduler.mbt` 的全部节点执行入口（`eval_computed`、`run_scheduled_computed`、`run_tracked_effect`、`run_scheduled_effect`）及全部刷新入口（`Runtime::flush`、`QueueScheduler::flush`）完成同类普查，给出结构性重入不变量 `I-1`–`I-4`（不仅修复 `QueueScheduler`，同时在 `Runtime` 层保护任意无守卫的自定义外部 `Scheduler` 同节点重入），并在设计文档 `M-02` 与验收记录中明确了五维度有界完成口径，避免继续开放式延展。
- **计划、口径与估算修正（`REV-02` 已闭合）**：
  - **架构决定**：`D-01`–`D-07` 全部维持有效，不触发再设计。
  - **结构性要求与有界口径**：在 `docs/delta-core-kernel/delta-core-kernel.md` 第 6 节 `M-02` 写入五维度有界收敛口径，并在 `docs/delta-core-kernel/delta-core-kernel-acceptance.md` 写明 `DEF-08` 的四项结构性不变量（`I-1`–`I-4`）与 `c=9` 二元预期。
  - **估算修正**：按 `c=1`–`c=7` 实测单位成本（工作者均值 ~11.7m/步、修复步均值 ~8.3m/步、验收均值 ~8.2m/圈），将预计总圈数 `C` 由 `5` 修正为 `11`（保留历史：`4 -> 5 -> 11`），下一次核对点设在 `c=9` `M-02` 验收后。
- **结论**：**继续**（`status` 保持 `实现中`，`cycle` 推进为 `8/11`，`next-step` 指向 `M-02-S2` 第 2 次续用闭合 `DEF-08` 并重新标 `待审`，于 `c=9` 按五维度有界口径核验并放行 `M-02`）。
