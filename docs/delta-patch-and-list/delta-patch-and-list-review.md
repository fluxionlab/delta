# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| N-01 | d0 | note | D-04 | RxList::derived 应保持对上游补丁类型 P 的泛型多态（RxList::derived[T, P]），以确保并行 worktree 中的 Q-03 concat、Q-04 RxMap/RxSet 派生视图与 Q-06 create_selection 可直接复用而不改动 src/list/；同时 RxListWriter[T] 宜提供无追踪读取入口（peek_at/peek_length/peek_array）供 apply_patch 与嵌套项效果使用。 | note | |
| N-02 | d0 | note | D-02/D-03 | PatchableComputed 主效果在 !needs_full && pending.is_empty() 时应直接短路无操作（避免同批并发回退或批内 force_recompute() 后次波残余通知触发多余执行），且销毁旧 eval_scope 后须先检查 is_alive() 再重建 eval_scope，防止清理回调销毁自身导致泄漏。 | note | |
| N-03 | d0 | note | D-01/D-05 | sort_self 在已排序列表（moved_count == 0）及 reorder 在恒等置换时的行为（短路无操作 vs 发射 affected_range == None）应在 M-02 测试中明确口径；同时确保 ListPatch::Clear/ReplaceAll、MapPatch::Replace 与 SetPatch::Replace 携带下游（Q-03/Q-04/Q-06）增量维护所需的被删/新元素负载。 | note | |

---

## d0 首次立项评审结论：**通过**

- **核验范围**：任务正文 `docs/delta-patch-and-list/delta-patch-and-list-task.md`、设计文档 `docs/delta-patch-and-list/delta-patch-and-list.md`（七部分全量）、立项证据 `evidence/d0/baseline_ci.txt` 与 `evidence/d0/d0_experiments.txt`、仓库内核 `src/core/runtime.mbt` 及 `src/core/pkg.generated.mbti`、前序任务单位成本出处 `docs/delta-core-kernel/retro.md`（第 626–631 行）、只读行为参考 `/Users/camus/Work/axii/data0/src/computed.ts` / `RxList.ts` / `__tests__/rxList.spec.ts`。
- **独立复跑验证**：
  1. 在当前基线 `cf5ad27bbfc71e787f7a6e48b417513d74b686ea` 亲自运行 `bash scripts/ci.sh`，六段门禁全绿（`native`/`js`/`wasm-gc` 均 `86/86 passed`，0 warnings，`.mbti` 零漂移）。
  2. 在独立干净克隆 `/tmp/delta_review_q02_probe` 上实测 `pub(all) enum` 及 `D-02` 深度分层机制（含上游经 `Computed` 传播的回退信号与 `PatchChannel` 同批并发触发、纯 Patch 触发、纯回退触发及 `root.dispose()` 后 `RetainedDiagnostics::is_clean() == true`），`native`/`js`/`wasm-gc` 三后端 `moon check --deny-warn` 与 `moon test` 均 `1/1 passed`（验证后已删除临时克隆）。
- **四项评审条件核对**：
  1. **无未反驳的阻塞问题（概念 6）**：成立。`D-01`–`D-06` 逻辑自洽、无跨层反向依赖、不修改 `src/core/`，完整覆盖单源/多源/异构派生及 Q-03/Q-04/Q-06 下游需求；记录 3 条非阻塞注意事项（`N-01`、`N-02`、`N-03`）。
  2. **验收契约字段齐全且与价值判断一致**：成立。`C-01`、`C-02` 覆盖全部核心目标，字段齐全，残余容忍与 Task 价值判断完全一致（存活节点/边残留 `0`、无关索引误触发 `0`、编译警告与测试失败 `0`）；阻塞性全称编号要求 `R-06`、`R-07` 均写明确立方式。
  3. **真实切片运行、单位成本与估算/硬预算分离**：成立。两份契约均已有真实切片计数与负向对照验证；估算 `C = 6` 引用经核实的 `delta-core-kernel/retro.md` 实测单位成本并标明假设与核对点，硬预算（付费上限 `0 美元`）独立列明。
  4. **风险消除方式完备、立项期义务已退休且首个里程碑竖切**：成立。立项期义务 `R-01`、`R-02` 均已通过实测退休；`R-03`–`R-05` 各有明确消除里程碑与验证方式；`M-01` 为完整可编译可验收的 `src/patch/` 竖切片。
- **状态更新**：已置 `status: 实现中`，`next-step` 设为 `M-01-S1`，并在 `docs/delta-patch-and-list/delta-patch-and-list-acceptance.md` 写入 `M-01-S1` 的预期与预计投入。
