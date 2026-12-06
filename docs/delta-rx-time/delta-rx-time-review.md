# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| N-01 | d0 | note | D-05 | 状态枚举宜显式建模 Unresolved \| Resolved(...) \| Disposed 第三终态以支持未解析即 dispose() 后的 is_alive() == false 及后续修改/解析拒绝（不分配 Arena 槽位）；同时 subscribe(interval_ms) 的周期回调内切勿像单次 set_timeout 那样清零 timer_ref，否则 dispose() 无法取消活跃周期定时器。 | note | |
| N-02 | d0 | note | D-04 | eq 精确命中回调调用 result.set(hit) 时可能触发同步 flush 并由下游修改上游 Atom 重跑 autorun（新状态可能恰好无需定时器，使 timer_ref 仍为 None）；建议在状态盒中维护单调递增 run_epoch : Ref[Int64]，回调在 result.set(hit) 后同时核验 alive_flag.val && run_epoch.val == expected_epoch 再注册 +2.0ms 退出定时器；autorun 注册定时器前亦核验 alive_flag.val 防自定义 compare 内同步自毁。 | note | |
| N-03 | d0 | note | D-02 | VirtualClock 在 set_timeout / set_interval / advance_by 中对有限输入相加后应校验结果 due_ms 或 target_ms 不溢出为 +Inf（否则按非法参数 abort），且 advance_* 的重入锁 advancing 宜使用 defer 释放。 | note | |

---

## d0 首次立项评审结论：**通过**

- **核验范围**：任务正文 `docs/delta-rx-time/delta-rx-time-task.md`、设计文档 `docs/delta-rx-time/delta-rx-time.md`（七部分全量）、立项证据 `evidence/d0/baseline_ci.txt` 与 `evidence/d0/d0_experiments.txt`、仓库内核 `src/core/runtime.mbt` / `src/core/atom.mbt` / `src/core/effect.mbt` / `src/core/pkg.generated.mbti`、前序任务单位成本出处 `docs/delta-patch-and-list/retro.md`（第 455–460 行）、只读行为参考 `/Users/camus/Work/axii/data0/src/RxTime.ts` 与 `__tests__/rxTime.spec.ts`。
- **独立复跑验证**：
  1. 在当前基线 `9d32af9e0ca061407b66b4fa1e22abcd169e5f7f`（分支 `delta-rx-time`）亲自运行 `bash scripts/ci.sh`，六段门禁全绿（`native`/`js`/`wasm-gc` 均 `189/189 passed`，0 warnings，`.mbti` 零漂移）；确认只读参考 `/Users/camus/Work/axii/data0` 未被本任务修改。
  2. 在独立临时克隆 `/tmp/delta_review_rx_time_probe` 上实测 `Double::is_nan()`/`Double::is_inf()` 与自引用递归操作树快照 `Array[TimeOp]`（含自加 `t.add_time(t)` 与 `RetainedDiagnostics::is_clean()`），`native`/`js`/`wasm-gc` 三后端 `moon check --deny-warn` 与 `moon test` 均 `1/1 passed`（验证后已删除临时克隆）。
- **四项评审条件核对**：
  1. **无未反驳的阻塞问题（概念 6）**：成立。`D-01`–`D-06` 逻辑自洽、无跨层反向依赖、严格遵守 `src/time/` 隔离边界与只读参考纪律；记录 3 条非阻塞注意事项（`N-01`、`N-02`、`N-03`）。
  2. **验收契约字段齐全且与价值判断一致**：成立。`C-01`、`C-02` 覆盖全部核心目标，字段齐全，残余容忍与 Task「价值判断」逐字一致（挂起定时器泄漏 `0`、存活节点与依赖边残留 `0`、三后端编译警告与测试失败 `0`）；阻塞性全称编号要求 `R-06`、`R-07` 均写明确立方式。
  3. **真实切片运行、单位成本与估算/硬预算分离**：成立。两份契约均在真实切片上运行并记录通过/失败/未知计数、单位成本及负向对照拒绝证明；总圈数估算 `C = 4` 引用经核实的 `docs/delta-patch-and-list/retro.md` 实测单位成本并标明假设与核对点，硬预算（付费上限 `0 美元`）独立列明。
  4. **风险消除方式完备、立项期义务已退休且首个里程碑竖切**：成立。立项期义务 `R-01`、`R-02` 均已实测退休（`risks: 2/4`）；`R-03`、`R-04` 各有明确消除里程碑与分支；`M-01` 为完整可编译可验收的 `src/time/` 端到端竖切片。
- **状态更新**：已置 `status: 实现中`，`next-step` 设为 `M-01-S1`，并在 `docs/delta-rx-time/delta-rx-time-acceptance.md` 写入 `M-01-S1` 的完成条件、可二元判定预期与预计投入。
