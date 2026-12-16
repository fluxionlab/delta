# 验收记录：`scoped-rc-primitives`

## 未闭合缺陷

无（`cycle 1` 对 `M-01-S1` 在干净克隆 `/tmp/delta-scoped-rc-accept-c1` 上完成全量三后端门禁、接口契约、目录边界与 3 组真实代码负向变异独立复验，零实现缺陷、零验证缺口；`M-01` 已标 `已完成`，风险 `R-02` 已退休，已推进至 `M-02` / `M-02-S1`）。

## 根因与范围

无新增或复发缺陷。`cycle 1` 独立复验与对抗审查结论摘要：
- 干净克隆 `/tmp/delta-scoped-rc-accept-c1` 检出 `2282551`（代码检查点 `25d9e3e` + 文档证据 `2282551`），`bash scripts/ci.sh` 六段全绿（`28.5s`：`native` `437/576 passed, 0 failed, 139 unsupported`、`js` `576/576 passed`、`wasm-gc` `576/576 passed`，净增 `13` 项测试在三后端 100% 运行、零新增 `unsupported`、零警告、`.mbti` 零漂移）。
- `moon test -p fluxionlab/delta/core` 三后端 `132/132`（`native` `127 passed / 5` 既有 panic unsupported、`js` `132/132`、`wasm-gc` `132/132`）；`moon test -p fluxionlab/delta -v` 在三后端均显式运行并通过 `delta_test.mbt:1011` 与 `README.mbt.md:83` 新增 doctest（`28` 项：`native` `26/28` + 2 既有 unsupported、`js` `28/28`、`wasm-gc` `28/28`）。
- 独立复跑 3 组负向变异（禁用 `on_cleanup` 物理置空 `M1_RC=2`、弱化 `DISPOSING` 守卫 `M2_WB_RC=2`/`M2_BB_RC=2`、无效显式 `owner` 回退当前作用域 `M3_RC=2`，还原后 `11/11` 通过 `RESTORED_RC=0`），证实判定器对核心防环与生命周期不变量具备真实判别力。
- 对抗源码审查确认 `D-01`–`D-05`、`R-01`–`R-07` 与 `N-01`–`N-02` 全部落实：`Runtime::resolve_active_scope_idx` 单一权威无副本漂移、`ScopedCellState[T]` 清理闭包不捕获 `Runtime`/容器本体、重复 `set` 不增 `cleanups` 长度、`git diff --name-only d229dec..HEAD` 与 `git diff --name-only origin/main..HEAD -- src/` 严格零越界，临时克隆已清理且未触碰 `/Users/draco/Work/fluxionlab/delta`。

## 下一步要达成的结果

- **归属**：`M-02` / `M-02-S1`（远端交付：推送 `feat/scoped-rc-primitives`、创建 PR、等待 GitHub Actions 双平台 CI 全绿并以 `--merge` 合入 `origin/main`，退休风险 `R-03`）。
- **要成立的不变量**：
  1. **分支干净推送与目录边界保持（`R-06`、`R-08`、`N-03`）**：推送与创建 PR 前，将 `c1` 验收更新的 `docs/scoped-rc-primitives/` 文档纳入干净提交；`git diff --name-only d229dec..HEAD` 仍严格限定在 `src/core/`、`src/`、`README.mbt.md` 与 `docs/scoped-rc-primitives/` 之内，`git diff --name-only origin/main..HEAD -- src/` 仅含 `src/core/` 与根包 `src/` 文件。
  2. **PR 创建与远端双平台 CI 全绿（`R-08`、`C-03`、`R-03`）**：分支 `feat/scoped-rc-primitives` 成功推送至 `origin`，创建指向 `main` 的 PR（`gh pr create --base main --head feat/scoped-rc-primitives --fill`），等待全部 GitHub Actions 检查注册并完成 `gh pr checks feat/scoped-rc-primitives --watch`，`ubuntu-latest` 与 `macos-latest` 全部检查项状态为 `pass`（残余容忍 `0`）。若远端 CI 暴露差异或合并冲突，须在 `/Users/draco/Work/fluxionlab/delta-scoped-rc` 内根因修复、重新通过本地 `bash scripts/ci.sh` 后推送并再次确认远端全绿。
  3. **无干扰合入与远程分支保留（`R-08`、`D-05`）**：执行 `gh pr merge feat/scoped-rc-primitives --merge`（严禁传 `--delete-branch`），`gh pr view feat/scoped-rc-primitives --json number,state,mergeCommit,statusCheckRollup,url` 显示 `state == "MERGED"` 且带非空 `mergeCommit`；`git ls-remote --heads origin feat/scoped-rc-primitives` 非空（远程分支保留）；全过程严禁触碰或修改主检出目录 `/Users/draco/Work/fluxionlab/delta`（不在该目录执行 `git pull` 或任何命令）。
- **输入范围与判定标准**：覆盖设计文档契约 `C-03`、`R-08` 与风险 `R-03` 列明的全部远端交付与保护约束；残余容忍 `0`。
- **完成条件**：
  1. 将 `c1` 验收文档变更提交到 `feat/scoped-rc-primitives` 后，完成 `M-02` 全部 4 项远端交付（推送分支、创建 PR、远端双平台 CI 全绿、`--merge` 合入 `origin/main` 且保留远程分支）；
  2. 在 `docs/scoped-rc-primitives/evidence/cycle-2/` 留存 PR URL、`gh pr checks` 全绿输出、`gh pr view --json number,state,mergeCommit,statusCheckRollup,url` 输出、`git ls-remote --heads origin feat/scoped-rc-primitives` 输出及目录边界核验输出（若因远端差异有代码修复，同步留存修复后本地 `bash scripts/ci.sh` 日志）；
  3. 将 `M-02` 标为 `待审`，提交检查点（含证据与文档），在验收记录末尾填写「工作者提案」并追加 `retro.md`。
- **下一圈可二元判定的预期（供 `cycle 2` 验收者核对）**：
  1. `gh pr view feat/scoped-rc-primitives --json number,state,mergeCommit,statusCheckRollup,url` 返回 `state == "MERGED"`、非空 `mergeCommit`，且 `statusCheckRollup` 中 GitHub Actions 双平台（`ubuntu-latest` & `macos-latest`）全部 checks 均为成功（0 失败、0 跳过异常、0 挂起）。
  2. `git ls-remote --heads origin feat/scoped-rc-primitives` 非空（远程分支已保留），`git diff --name-only d229dec..HEAD` 与 `git diff --name-only origin/main..HEAD -- src/` 零目录越界（若 `M-02-S1` 有代码改动，干净克隆复跑 `bash scripts/ci.sh` 六段全绿），且主检出目录 `/Users/draco/Work/fluxionlab/delta` 零触碰。
  3. `docs/scoped-rc-primitives/evidence/cycle-2/` 完整留存 PR URL、全部 checks 输出与 `mergeCommit` SHA；全部里程碑与风险收口后满足终态核验条件（按 `N-03` 由主 agent 写入终态总结并推送至保留分支 `origin feat/scoped-rc-primitives`）。
- **预计投入**：1 步工作者（约 `4–7 分钟`，含等待 GitHub Actions 双平台 CI）+ 1 圈验收者（约 `2–4 分钟`），付费验证 `0 美元`。

## 门禁

- **当前应红**：
  - `git ls-remote --heads origin feat/scoped-rc-primitives` 当前为空（分支尚未推送）
  - `gh pr list --head feat/scoped-rc-primitives --json number,state` 当前返回 `[]`（PR 尚未创建与合入）
- **完成应绿**：
  - `gh pr view feat/scoped-rc-primitives --json number,state,mergeCommit,statusCheckRollup,url`（`state == "MERGED"` 且全部 checks 成功）
  - `git ls-remote --heads origin feat/scoped-rc-primitives`（非空，远程分支保留）
  - `git diff --name-only d229dec..HEAD`（仅含 `src/core/`、`src/`、`README.mbt.md`、`docs/scoped-rc-primitives/`）
  - `git diff --name-only origin/main..HEAD -- src/`（仅含 `src/core/` 与根包 `src/` 文件）
- **不得退化**：
  - 已完成里程碑 `M-01` 的全量三后端 `bash scripts/ci.sh`（`576` 项测试、`--deny-warn`、`.mbti` 零漂移）
  - 主检出目录 `/Users/draco/Work/fluxionlab/delta` 零触碰、零修改

## 工作者提案

- **本步完成内容（`M-02-S1`）**：
  1. 在推送前将 `c1` 验收更新的文档（`docs/scoped-rc-primitives/{retro,scoped-rc-primitives-acceptance,scoped-rc-primitives}.md`）干净提交为 `d020cec0da8a740fcf5ebb3a585016f8db765888`；确认无代码修改、目录边界零越界。
  2. 执行 `git push -u origin feat/scoped-rc-primitives`，成功创建远程分支 `origin/feat/scoped-rc-primitives`（指向 `d020cec`）。
  3. 执行 `gh pr create --base main --head feat/scoped-rc-primitives --fill`，创建 PR #15（`https://github.com/fluxionlab/delta/pull/15`）。
  4. 等待 GitHub Actions 检查注册（首次轮询即注册 2 项检查）并执行 `gh pr checks feat/scoped-rc-primitives --watch`，双平台检查全部成功（0 失败、0 取消、0 跳过、0 挂起）：
     - `check (ubuntu-latest)`：`pass`（`1m50s`，`https://github.com/fluxionlab/delta/actions/runs/49726608976/job/153182535839`）
     - `check (macos-latest)`：`pass`（`2m19s`，`https://github.com/fluxionlab/delta/actions/runs/49726608976/job/153182536362`）
  5. 执行 `gh pr merge feat/scoped-rc-primitives --merge`（严格未传 `--delete-branch`），成功合入 `origin/main`（`mergeCommit`: `9947f159ee23a0d987e41d677568ac80f855c9c3`，`state`: `"MERGED"`）；`git ls-remote --heads origin feat/scoped-rc-primitives` 返回 `d020cec0da8a740fcf5ebb3a585016f8db765888 refs/heads/feat/scoped-rc-primitives`（远程分支完好保留）；全过程严格限定在 `/Users/draco/Work/fluxionlab/delta-scoped-rc`，未触碰 `/Users/draco/Work/fluxionlab/delta`。
  6. 在 `docs/scoped-rc-primitives/evidence/cycle-2/` 完整留存 `pr_create.txt`、`pr_checks.txt`、`pr_merge.txt`、`pr_view.json`、`remote_branch.txt` 与 `diff_boundary.txt`，并将 `M-02` 标为 `待审`。
- **实际投入**：约 `4 分钟` 墙钟（含 `2m25s` 等待远端 GitHub Actions 双平台 CI 完成），付费验证 `0 美元`。
- **对照预期的完成情况**：
  - 预期 1（`gh pr view` 返回 `MERGED`、非空 `mergeCommit`、双平台 checks 全绿）：自查全部满足（PR #15，`state: MERGED`，`mergeCommit: 9947f159ee23a0d987e41d677568ac80f855c9c3`，`ubuntu-latest` & `macos-latest` 均 `SUCCESS`）。
  - 预期 2（远程分支保留、目录边界零越界、主检出目录零触碰）：自查全部满足（`git ls-remote --heads origin feat/scoped-rc-primitives` 非空；`git diff --name-only d229dec..HEAD` 仅含允许目录；`git diff --name-only origin/main..HEAD -- src/` 仅含 `src/core/` 与根包 `src/`；无源码改动，未退化 `M-01`）。
  - 预期 3（`evidence/cycle-2/` 留存完整证据）：自查全部满足。
- **进度量的本步值及来源**：`M-02 远端交付项剩余数(down)` = `0`（初值 `4` 中全部 4 项均已完成：1. 推送分支；2. 创建 PR #15；3. 双平台 GitHub Actions 全绿；4. `--merge` 合入 `origin/main` 且保留远程分支；来源：`evidence/cycle-2/{pr_create.txt,pr_checks.txt,pr_merge.txt,pr_view.json,remote_branch.txt,diff_boundary.txt}`）。
- **下一步提案及理由**：建议 `cycle 2` 独立验收者复验 `C-03` 与终态核验条件（PR #15 `MERGED`、双平台 CI 全绿、远程分支保留、目录边界零越界及全量里程碑/风险收口），验收通过后将 `M-02` 标为 `已完成`、退休 `R-03` 并将 `status` 推进至 `已完成`；随后由主 agent 按 `R-08` 与 `N-03` 写入终态总结到 `retro.md` 并提交推送至保留分支 `origin feat/scoped-rc-primitives`。
- **复评或换量提案**：无。
- **向主 agent 提过的问题及得到的回答**：无（本步无歧义或阻塞）。
