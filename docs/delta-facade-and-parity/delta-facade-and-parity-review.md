# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| B-01 | d0 | blocking | D-04 | rx_list_computed 采用 RxList::derived + Computed::new_with_eq + track_computed_fallback 存在三重缺陷：（1）Computed::new_with_eq 不转发 scheduler?，传入 QueueScheduler 时 getter 仍同步求值；（2）在 compute 内创建 comp 经独立实测每次 Atom::set 会导致 getter 双重求值（init=1, after_1_set=3），违背项目画像 §5.1 并在 M-02（R-06 执行计数断言）导致已完成里程碑 M-01 返工；（3）若置于外层作用域且未挂靠 list.scope() 清理，则单独 list.dispose() 泄漏 comp。同类检查范围：D-04 及引用 rx_list_computed 的 D-01/D-06/M-01。需修订 D-04 明确单次求值、scheduler? 透传及独立 list.dispose()/外层 scope.dispose() 零残留，并在 d1 三后端实测验证。 | closed | d1: 已修订 D-04：在 rt.without_owner 内建唯一 Computed::new_with_options(scheduler?)，经 track_computed_with + apply_patch(writer.replace_data(comp.peek())) 保持单次求值并透传 scheduler?，绑定 list.scope().on_cleanup(comp.dispose)；已在 evidence/d1/d1_experiments.txt 三后端及 all --release 通过正负对照（init=1->after_1_set=2、QueueScheduler 延迟与单次 flush、独立与外层 dispose 归零、朴素回退负例 3!=2 exit 2）。 |
| B-02 | d0 | blocking | D-03 | 立项验证证据与实际日志不符（验证不真实）：d0_experiments.txt 中 EXP 5（L94-L295）的三后端 moon check --deny-warn（native/js/wasm-gc）全部 exit=1 失败（各 5 条 Error [0029] Unused package），moon test --target all --release 含 5 条 Warning [0029] 且无 -v 证实 README.mbt.md 执行项；同时 D-01（L51）宣称 d0_experiments.txt 包含生成的 src/pkg.generated.mbti 实际缺失。同类检查范围：引用 EXP 5 或生成 .mbti 的 D-01、D-02、D-03、R-01、R-02、R-03、C-01。需在干净克隆用完整 9 子包 pub using + ListChain[(K, V)]::to_map + 修正后 rx_list_computed + src/README.mbt.md 软链跑通零警告三后端 moon check --deny-warn、moon fmt --check、moon test -v（显式含 README.mbt.md）与 --target all --release，落盘生成 .mbti 与日志至 evidence/d1/ 并修正上述证据引用。 | closed | d1: 已在干净克隆跑通全 9 子包 pub using + ListChain[(K,V)]::to_map + 修正后 rx_list_computed + src/README.mbt.md 软链的零警告联合实验（moon fmt --check、三后端 moon check --deny-warn、moon test -v 显式含 README.mbt.md、all --release 零警告与负例 exit 2），将完整日志与生成 .mbti 落盘 evidence/d1/d1_experiments.txt 与 evidence/d1/generated_root.mbti，并已更新 D-01/D-02/D-03/R-01..R-03/C-01 全部引用。 |
| N-01 | d0 | note | D-05 | D-05（L81）提及 Computed 的 force_recompute，但 src/core/pkg.generated.mbti 中 Computed[T] 无此方法（仅 PatchableComputed/RxList/RxMap/RxSet 提供 force_recompute）；另 miscellaneous.spec.ts 第 2 测对回调构造的 RxList 调用 sortSelf 与 delta 只读 RxList::derived 有意不同。建议在 M-02 parity_audit.md 如实记录对照口径，勿无故修改 src/core 接口。 | note | |
| N-02 | d0 | note | D-04 | 在 RxList::derived 中若不消费 PatchChannel，需显式标注未使用的补丁类型参数（如 ctx : PatchTrackContext[Unit]），否则 moon check --deny-warn 会报 Error [0013] unresolved_type_variable。 | note | |


---

## d0 · 独立评审结论（首次立项评审）

- **结论**：**需要修订**（`design-round: 0/3 -> 1/3`，`status` 保持 `立项中`）。
- **四项评审条件核验**：
  1. **无未反驳的阻塞问题（概念 6）**：**未满足** — 登记 2 条阻塞问题 `B-01`（`D-04` `rx_list_computed` 双重求值、`scheduler?` 未转发与独立 `dispose` 清理语义缺陷）与 `B-02`（`D-03` 及同类引用 `EXP 5` 的证据不真实：`d0_experiments.txt` 中 `EXP 5` 三后端 `moon check --deny-warn` 均 `exit=1` 失败且缺失 `D-01` 宣称的生成 `src/pkg.generated.mbti`）；另登记 2 条非阻塞注意事项 `N-01`、`N-02`。
  2. **核心目标契约与全称要求确立方式**：**基本满足** — 核心目标 1、2 分别对应 `C-01`、`C-02`，字段齐全，残余容忍与 Task 价值判断一致，编号要求 `R-01`–`R-08` 均有确立方式（待 `B-02` 补齐 `C-01` 的真实零警告切片日志）。
  3. **真实切片运行、单位成本与估算/硬预算分离**：**部分未满足** — `C-02` 切片实测真实有效，估算 `C = 3` 引用前序 `docs/delta-relational-selection/retro.md` 实测均值（`11.0 分钟/步`、`4.7 分钟/圈`、`4.0 分钟/次`、`0%` 复评率）经核对完全一致，硬预算（`0 美元`）与估算分离；但 `C-01` 切片记录引用了 `exit=1` 失败的 `EXP 5`（见 `B-02`）。
  4. **风险消除方式、立项期义务退休与首个里程碑竖切**：**部分未满足** — 风险 `R-01`–`R-05` 均有消除方式与分支，`M-01` 为完整竖切片，但 `R-01`/`R-02`/`R-03` 退休依据误引了 `exit=1` 的 `EXP 5`（见 `B-02`）。
- **独立核验事实摘要**：
  - 复跑 `bash scripts/ci.sh` 确认基线 `7f851cc` 六段全绿（`native`/`js`/`wasm-gc` 均 `455/455 passed` 零警告），`/Users/camus/Work/axii/data0` 工作树干净零修改。
  - 在独立干净克隆中验证：9 子包全量 `pub using`（含全部类型、错误、Trait 与自由函数）+ `ListChain[(K, V)]::to_map` + `src/README.mbt.md -> ../README.mbt.md` 软链在 `bash scripts/ci.sh` 六段及 `moon test -p fluxionlab/delta --target all --release` 均零警告通过且生成的 `src/pkg.generated.mbti` 无内部实现类型泄漏——说明总体门面方案可行，只需在 `d1` 补齐真实的零警告联合实证日志（`B-02`）。
  - 在独立干净克隆中复现 `D-04`：`compute` 内建 `Computed::new_with_eq` 在单次 `Atom::set` 后执行 `getter` 达 3 次（`init=1, after_1_set=3`，即单次更新双重求值）；改用单实例且透传 `scheduler?` 并绑定 `list.scope().on_cleanup` 销毁后，单次更新严格 1 次求值（`init=1, after_1_set=2`），`QueueScheduler` 在 `flush()` 前保持 `1`、`flush()` 后为 `2`，独立 `list.dispose()` 与外层 `scope.dispose()` 后 `RetainedDiagnostics::is_clean() == true`。
- **下一步**：交主 agent 进入「再设计」（先执行 `node prompt/skill/cycle.mjs docs/delta-facade-and-parity snapshot design-d1`，修订并补齐 `d1` 三后端实验以闭合 `B-01`、`B-02`，用 `ledger set` 更新账本后重新派发独立评审）。


---

## d1 · 独立评审结论（首次立项复审）

- **结论**：**通过**（`status: 立项中 -> 实现中`，`next-step: M-01-S1`；`design-round: 1/3`）。
- **`d0` 阻塞项闭合核验（对照 `diff design-d1` 与独立实测）**：
  - **`B-01`（`closed` 成立）**：设计 `D-04` 已修订为在 `rt.without_owner(...)` 内创建唯一 `Computed::new_with_options(rt, eq=fn(_, _) { false }, scheduler?, fn(_tc) { getter() })`，由 `RxList::derived` 经 `ctx.track_computed_with(comp, fn() { () })` 与 `apply_patch(writer.replace_data(comp.peek()))` 驱动更新，并绑定 `list.scope().on_cleanup(fn() { comp.dispose() })`。已查阅 `src/core/{computed,scheduler}.mbt`、`src/patch/computed.mbt`、`src/list/derived.mbt` 及 `evidence/d1/d1_experiments.txt`（正例 + 朴素回退负例 `3 != 2` exit 2），并在独立干净克隆中额外复测了单次 `Atom::set`（`calls: 1 -> 2`）、`batch` 合并（`2 -> 3`）、动态分支裁剪（非活跃分支 `0` 次重算）、下游 `map` 同步联动、`QueueScheduler` + 下游 `filter` 延迟与单次 `flush()` 级联完成、活作用域内独立 `list.dispose()` 归零（`active_computeds/effects/edges == 0` 且后续写入不触发 `getter`）及外层 `scope.dispose()` 后 `is_clean() == true`，全 4 目标 `--release` 均通过。
  - **`B-02`（`closed` 成立）**：已核查 `evidence/d1/d1_experiments.txt` 与 `evidence/d1/generated_root.mbti`，全 9 子包 `pub using`（逐项核对全部 9 个 `src/*/pkg.generated.mbti`：34 个公开值、36 个公开类型/错误、2 个公开 Trait 100% 覆盖且无内部实现类型泄漏）+ `ListChain[(K, V)]::to_map` + 修正后 `rx_list_computed` + `src/README.mbt.md -> ../README.mbt.md` 软链在 `moon info && moon fmt`、`moon fmt --check`、三后端 `moon check --deny-warn`、`moon test -p fluxionlab/delta -v`（三后端均显式输出 `README.mbt.md:5`）与 `moon test -p fluxionlab/delta --target all --release` 均零警告通过（负例破坏 README 断言立即 exit 2）；`D-01`/`D-02`/`D-03`/`R-01`–`R-03`/`C-01` 证据引用均已更新至 `evidence/d1/`。
  - 既有非阻塞注意事项 `N-01`、`N-02` 保持 `note`；本次核验未发现新阻塞问题。
- **四项评审条件核验**：
  1. **无未反驳的阻塞问题（概念 6）**：**满足** — 账本 `open` 阻塞项为 `0`（`B-01`、`B-02` 均已验证闭合）。
  2. **核心目标契约与全称要求确立方式**：**满足** — 核心目标 1、2 分别对应 A 类契约 `C-01`、`C-02`，字段齐全，残余容忍与 Task 价值判断一致，`R-01`–`R-08` 确立方式完整清晰。
  3. **真实切片运行、单位成本与估算/硬预算分离**：**满足** — `C-01`（`d1` 9 子包联合切片 `3/3` 通过，零警告，`0.55s` 三后端 check、`2.69s` all `--release`）与 `C-02`（`d0` EXP 4 2,000 轮压测 `4/4` 目标 `--release` `3.57s`）均具真实切片计数、正负对照与实测单位成本；未验证项列为风险 `R-05`；估算 `C = 3` 基于前序实测均值且与硬预算（`0 美元`）分离。
  4. **风险消除方式、立项期义务退休与首个里程碑竖切**：**满足** — `R-01`–`R-04` 已凭实测证据退休，`R-05` 具明确 Branch A/B 消除路径，`M-01` 为端到端竖切片。
- **基线核验**：复跑 `bash scripts/ci.sh` 确认基线 `7f851cc` 六段全绿（三后端 `455/455 passed` 零警告），`/Users/camus/Work/axii/data0` `git diff --stat` 为空。
- **下一步**：状态头已推进至 `status: 实现中`、`next-step: M-01-S1`，验收记录「下一步要达成的结果」已写入 `M-01-S1` 完成标准、可二元判定预期与预计投入，交主 agent 派发工作者执行 `M-01-S1`。
