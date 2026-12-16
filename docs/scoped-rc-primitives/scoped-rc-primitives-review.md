# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| N-01 | d0 | note | C-02 | 分支基线 d229dec 相对 origin/main 预先修改了 4 个非 src 文件（docs/agent-project-profile.md、prompt/skill/new-antigravity-session.md、prompt/skill/new_antigravity_session.sh、scripts/ci.sh）；C-02 以 d229dec..HEAD 核验本任务目录边界合理，建议 M-01/M-02 验收时顺带核验 git diff --name-only origin/main..HEAD -- src/ 仅含 src/core/ 与根包 src/ 文件（其余 8 个子包零改动）。 | note | |
| N-02 | d0 | note | R-02 | M-01-S1 退休 R-02 时，除正常与跨 Runtime 场景外，请确保显式覆盖：（1）父销毁期间兄弟子作用域（逆序先销毁的 child2）清理回调访问尚未运行自身清理但已预置 SCOPE_FLAG_DISPOSING 的 child1 上 ScopedCell/ScopedCallback/ScopedAction；（2）同一作用域 LIFO 后注册 on_cleanup 访问先注册 ScopedCell/ScopedCallback/ScopedAction（slot.flags=0 且 gen 已递增）；（3）回调重入期间自 clear、自 set、自 dispose 及自 dispose 后再 set 返回 false 且不滞留；（4）被拒绝的 new/empty 不改变 ambient/replacement 的 is_scope_empty 与 diagnostics。 | note | |
| N-03 | d0 | note | C-03 | M-02-S1 推送与创建 PR 前应确保 c1 验收更新的 docs/scoped-rc-primitives/ 文档处于干净已提交状态；M-02 验收通过且 status 置为 已完成 后，仍须由主 agent 按 R-08 将终态总结写入 retro.md 并提交推送至保留的 origin feat/scoped-rc-primitives。 | note | |


---

## d0 · 独立评审结论（首次立项评审）

- **结论**：**通过**（`status: 立项中 -> 实现中`，`next-step: M-01-S1`；`design-round: 0/3`；账本 `blocking: 0`，`note: 3`：`N-01`、`N-02`、`N-03`，`out-of-scope: 0`）。
- **四项评审条件核验**：
  1. **设计中没有未反驳的阻塞问题（概念 6）**：**满足** — 独立核验全部 5 条决定（`D-01`–`D-05`）、3 条风险（`R-01`–`R-03`）、3 份契约（`C-01`–`C-03`）与 2 个里程碑（`M-01`、`M-02`），无未反驳阻塞项；登记 3 条非阻塞注意事项（`N-01`–`N-03`）。
  2. **核心目标契约与全称编号要求确立方式**：**满足** — 核心目标 1、2、3 分别对应 A 类契约 `C-01`、`C-02`、`C-03`，字段齐全（含适用条件、应有结果、结束依据、人口权威来源、信任基、未知即失败、残余容忍、资格化方式与真实切片运行），残余容忍均为 `0`（与 Task 价值判断一致）；编号要求 `R-01`–`R-08` 均已逐条映射明确立方式与承重关系。
  3. **真实切片运行、单位成本与估算/硬预算分离**：**满足** — `C-01`（`core` 121 项 × 3 后端 + 独立探针三后端正负对照 `api_probe.txt` 负例 exit `2`，核心测试三后端合计 `25.3s`）、`C-02`（根包 26 项 + 全仓 563 项 × 3 后端，`bash scripts/ci.sh` 实测热身 `26.00s`）、`C-03`（`gh auth status`、`gh pr list`、`.github/workflows/ci.yml` 3/3 通过，本地 `gh < 2s`，远端双平台 CI `2–5 分钟`标明假设）均已在真实切片运行；未验证项列为 `R-02`、`R-03`；总圈数估算 `C = 3` 引用同仓历史终态任务 `docs/delta-facade-and-parity/retro.md` 与 `docs/delta-core-kernel/retro.md` 实测单位成本，硬预算（付费 `0 美元`、无时间/圈数硬限额）与估算分开列明。
  4. **风险消除方式、立项期义务退休与首个里程碑竖切**：**满足** — `R-01`（MoonBit 1.0 三后端 `--deny-warn` 类型/方法名/保留字/`pub using` 兼容与 `.mbti` 输出）已凭 `evidence/d0/api_probe.txt` 退休；`R-02`（真实 `Runtime`/`OwnerScope` 边界矩阵，位于唯一实现里程碑 `M-01-S1`，按返工检验非立项期义务）与 `R-03`（远端双平台 CI/冲突，位于 `M-02-S1`）均有明确消除方式与触发分支；`M-01` 为端到端竖切片（贯通 `src/core/` -> `src/` 门面 -> `README.mbt.md` doctest -> `bash scripts/ci.sh` 全量门禁）。
- **独立源码与基线复验事实**：
  - 核读 `src/core/scope.mbt`、`src/core/runtime.mbt`（`ScopeSlot::push_cleanup`、`is_scope_active_raw`、`current_scope_idx`、`materialize_lazy_scope_frame_idx`、`mark_subtree_disposing_raw`、`dispose_scope_entry_raw`、`dispose_scope_isolated_raw`、`run_tracked_effect_raw`）、`src/core/arena_pool.mbt`、`src/core/scope_test.mbt`、`src/core/pkg.generated.mbti`、`src/facade.mbt`、`README.mbt.md`（及软链 `src/README.mbt.md -> ../README.mbt.md`）、`scripts/ci.sh` 与 `.github/workflows/ci.yml`，确认 `D-01`–`D-05` 引用的全部代码位置、语义与 Perceus 无环分析均成立（`ScopeSlot::push_cleanup` 递增 `item_count` 保证非空清理路径，`dispose_scope_isolated_raw` 先置 `DISPOSING`/根槽位清零与递增 `gen` 再弹出清理回调并覆写 `noop_cleanup`，分离状态盒不反向捕获 `Runtime` 或 `ScopedCell`）。
  - 独立复跑基线 `bash scripts/ci.sh`（耗时 `25s`，六段全绿：`native` `424/563 passed, 139 unsupported`、`js` `563/563 passed`、`wasm-gc` `563/563 passed`，零警告、`.mbti` 零漂移；已核实 `src/core/` 5 个 `unsupported` 均来自既有 `test "panic ..."`，新增非 panic 原语测试将在三后端 100% 运行）。
  - 独立核验 Git 基线 `d229decc334da73c60721843570e11c57ce7dcc4`、`gh auth status`（`sskyy` 已认证含 `repo` 权限）、`gh pr list --head feat/scoped-rc-primitives`（`[]`）以及估算引用来源 `docs/delta-facade-and-parity/retro.md`（均值 `11.0 分钟/步`、`4.0 分钟/圈`、`4.5 分钟/次`）。
- **下一步**：状态头已置 `status: 实现中`、`next-step: M-01-S1`，验收记录已写入 `M-01-S1` 完成条件、可二元判定预期与预计投入，交主 agent 派发工作者执行 `M-01-S1`。
