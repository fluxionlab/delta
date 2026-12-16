# 验收记录：`scoped-rc-primitives`

## 未闭合缺陷

无（首次立项评审 `d0` 已通过，尚未进入实现与验收周期）。

## 根因与范围

无（本文件由 `d0` 独立评审初始化；`M-01-S1` 完成后由 `cycle 1` 独立验收者在干净克隆 `/tmp/delta-scoped-rc-accept-c1` 上复验并覆盖填写）。

## 下一步要达成的结果

- **归属**：`M-01` / `M-01-S1`（竖切核心交付：`src/core/` 防环原语 + 根门面重导出 + `README.mbt.md` 示例 + 本地三后端全量门禁，并退休风险 `R-02`）。
- **要成立的不变量**：
  1. **公开 API 与契约完整（`R-01`、`R-02`、`R-05`）**：`src/core/pkg.generated.mbti` 导出 `ScopedCell[T]`（`new`/`empty`/`get`/`set`/`clear`/`is_alive`）、`ScopedCallback[A, R]`（`new`/`empty`/`set`/`clear`/`call`/`is_alive`）与 `ScopedAction`（`new`/`empty`/`set`/`clear`/`run`/`is_alive`）全部 18 个公开方法，不泄漏内部状态盒类型；根门面 `src/facade.mbt` 及 `src/pkg.generated.mbti` 通过 `pub using @core` 重导出三类型。
  2. **生命周期与 `DISPOSING` 严格一致（`R-01`、`R-02`、`R-04`）**：显式 `owner?` 校验同 `Runtime`、活跃（`ALIVE` 且非 `DISPOSING`）且代际匹配，无效时拒绝附着、不回退 `current_scope()`、不物化惰性作用域、不改变外域或当前/复用作用域的 `is_scope_empty` 与 `diagnostics()`、不保存初始值且后续 `set` 返回 `false`；省略 `owner` 时复用 `current_scope()`（含 `pause_collect_child` 期间仍附着、`without_owner` 或无活跃作用域拒绝、惰性作用域与 effect 重跑按需物化与清理）；作用域 `dispose()` 及 `DISPOSING` 窗口期间（含父销毁时兄弟子作用域逆序清理访问预置 `DISPOSING` 的兄弟、以及同作用域后注册 LIFO 清理访问先注册原语）`is_alive()` 为 `false`、`get`/`call`/`run` 返回 `None`/`false` 且不残留引用、`set` 返回 `false` 不滞留值；手动 `clear()` 幂等且活跃期内允许再次 `set`；回调重入期间自 `clear()`、自 `set()`、自 `dispose()` 及自 `dispose()` 后再 `set()` 均安全无异常、无残留。
  3. **Perceus 无环结构与零残留（`R-03`、`R-04`）**：`on_cleanup` 闭包不反向捕获 `Runtime` 或容器句柄本体；重复 `set` 不增加 `ScopeSlot.cleanups` 长度；双向「组件结构体 <-> 回调闭包捕获组件 `ScopedCell`」环在 `scope.dispose()` 后所有内部引用自动置 `None` 且 `rt.diagnostics().is_clean() == true`。
  4. **文档可执行性与目录边界（`R-05`、`R-06`、`R-07`）**：`README.mbt.md` 新增经 `mbt check` 在三后端实际执行的防环示例；`src/delta_test.mbt` 验证经 `@delta` 入口调用全部三原语；`git diff --name-only d229dec..HEAD` 严格限定在 `src/core/`、`src/`、`README.mbt.md` 与 `docs/scoped-rc-primitives/` 之内，且 `git diff --name-only origin/main..HEAD -- src/` 仅含 `src/core/` 与根包 `src/` 文件；`/Users/draco/Work/fluxionlab/delta` 零修改。
- **输入范围与判定标准**：覆盖设计文档 `C-01`、`C-02` 与 `R-01`–`R-07` 列明的全量输入与边界场景（含白盒与黑盒测试、根包测试与 `README.mbt.md` doctest）；残余容忍 `0`。
- **完成条件**：
  1. 完成 `M-01` 全部 6 项交付，运行 `moon info && moon fmt` 同步 `.mbti` 且全量门禁通过；
  2. 在 `docs/scoped-rc-primitives/evidence/cycle-1/` 留存门禁实测输出与至少 2 组真实代码负向变异对照证据（分别临时禁用 `on_cleanup` 置空与禁用 `DISPOSING` 守卫，证实目标测试以非零退出在目标断言失败，还原后全绿）；
  3. 提交代码检查点，将 `M-01` 标为 `待审`，在验收记录末尾填写「工作者提案」并追加 `retro.md`。
- **下一圈可二元判定的预期（供 `cycle 1` 验收者核对）**：
  1. 在 `M-01-S1` 检查点的干净克隆 `/tmp/delta-scoped-rc-accept-c1` 上运行 `bash scripts/ci.sh` 六段门禁全绿（`native`/`js`/`wasm-gc` 零警告零失败、`.mbti` 零漂移），且 `moon test -p fluxionlab/delta --target native/js/wasm-gc -v` 显式执行新增门面测试与 `README.mbt.md` 新增防环 doctest。
  2. `src/core/pkg.generated.mbti` 与 `src/pkg.generated.mbti` 准确声明并重导出三原语全部 18 个公开方法且无内部状态类型泄漏；`src/core/` 白盒/黑盒测试完整覆盖 `R-01`–`R-04` 与 `R-02` 风险矩阵（含重复 `set` 不增 `cleanups` 长度、双向环 `dispose()` 后归 `None` 与 `is_clean() == true`、兄弟与同作用域 `DISPOSING` 拒绝及回调重入自销毁）。
  3. `docs/scoped-rc-primitives/evidence/cycle-1/` 留存 ≥2 组真实代码负向变异对照（均在目标断言拦截并还原全绿），`git diff --name-only d229dec..HEAD` 无目录越界，且主检出目录 `/Users/draco/Work/fluxionlab/delta` 零修改。
- **预计投入**：1 步工作者（约 `10–14 分钟`）+ 1 圈验收者（约 `4–6 分钟`），付费验证 `0 美元`。

## 门禁

- **当前应红**：
  - `src/core/pkg.generated.mbti` 与 `src/pkg.generated.mbti` 尚未包含 `ScopedCell`、`ScopedCallback`、`ScopedAction` 声明与重导出
  - 新增的 `ScopedCell`/`ScopedCallback`/`ScopedAction` 核心测试、门面测试与 `README.mbt.md` 防环 doctest 尚未存在
- **完成应绿**：
  - `bash scripts/ci.sh`（六段全绿，三后端 `--deny-warn` 零警告、`.mbti` 零漂移）
  - `moon test -p fluxionlab/delta/core --target native && moon test -p fluxionlab/delta/core --target js && moon test -p fluxionlab/delta/core --target wasm-gc`
  - `moon test -p fluxionlab/delta --target native -v && moon test -p fluxionlab/delta --target js -v && moon test -p fluxionlab/delta --target wasm-gc -v`（显式列出并执行新增门面测试与 `README.mbt.md` doctest）
  - `git diff --name-only d229dec..HEAD`（仅含 `src/core/`、`src/`、`README.mbt.md`、`docs/scoped-rc-primitives/`）
  - `git diff --name-only origin/main..HEAD -- src/`（仅含 `src/core/` 与根包 `src/` 文件）
- **不得退化**：
  - 基线全仓 563 项测试在 `native`/`js`/`wasm-gc` 三后端零新增失败、零新增 `unsupported`、零警告
  - 既有 `Runtime::try_create_child_scope` 与 `OwnerScope` 全部测试（`src/core/scope_test.mbt` 等）行为完全保持一致
  - 主检出目录 `/Users/draco/Work/fluxionlab/delta` 零触碰、零修改

## 工作者提案

- **步编号与里程碑状态**：`M-01-S1`（代码检查点提交 `25d9e3ecf020f61529c288e93272e2cc57d9da2e`；里程碑 `M-01` 已标 `待审`，等待 `cycle 1` 独立验收者在干净克隆 `/tmp/delta-scoped-rc-accept-c1` 上复验）。
- **本步完成了什么**：
  1. **`src/core/scope.mbt`**：抽出包内单一权威辅助函数 `fn Runtime::resolve_active_scope_idx(self : Runtime, owner : OwnerScope?) -> Int32`，由 `Runtime::try_create_child_scope` 与 `ScopedCell` 共同调用（落实 `D-02`，消除多副本漂移）。
  2. **`src/core/scoped.mbt`**：按 `D-01`、`D-02`、`D-03` 实现 `priv struct ScopedCellState[T]`（不捕获 `Runtime` 或容器本体）、`pub struct ScopedCell[T]`（`new`/`empty`/`get`/`set`/`clear`/`is_alive`）、`pub struct ScopedCallback[A, R]`（`new`/`empty`/`set`/`clear`/`call`/`is_alive`）与 `pub struct ScopedAction`（`new`/`empty`/`set`/`clear`/`run`/`is_alive`），共计 18 个公开方法；仅在构造成功绑定活跃作用域时注册一次 `on_cleanup`，重复 `set` 不追加清理回调。
  3. **`src/core/scoped_wbtest.mbt` 与 `src/core/scoped_test.mbt`**：新增 4 个白盒测试与 7 个黑盒测试（三后端均 100% 运行、0 `unsupported`），完整覆盖 `R-01`–`R-04` 与风险 `R-02` 及账本 `N-02` 全部场景（单次清理注册与重复 `set`/`clear` 不增 `cleanups` 长度、物理状态盒在 `dispose()` 后直接置 `None`、双向「组件结构体 <-> 回调闭包/互引 `ScopedCell`」环断开且 `rt.diagnostics().is_clean() == true`、父销毁时兄弟预置 `SCOPE_FLAG_DISPOSING` 与同作用域 LIFO 清理窗口严格拒绝与清零、跨 `Runtime`/已销毁/复用代际 `owner` 拒绝且不污染 `is_scope_empty` 与 `diagnostics()`、`pause_collect_child`/`without_owner`/惰性作用域/惰性 effect 与标准 `autorun` 重跑、回调重入期间自 `clear`/`set`/`dispose`/自 `dispose` 后再 `set` 返回 `false` 且物理无残留）。
  4. **`src/facade.mbt`、`src/delta_test.mbt`、`README.mbt.md`**：在根门面通过 `pub using @core` 重导出 `ScopedCell`、`ScopedCallback`、`ScopedAction`；在 `src/delta_test.mbt` 新增门面契约测试覆盖三原语全方法与断环语义；在 `README.mbt.md` 新增 `mbt check` 防环示例（经 `src/README.mbt.md` 软链在三后端实跑通过）。
  5. **接口同步与门禁验证**：运行 `moon info && moon fmt` 同步 `src/core/pkg.generated.mbti` 与 `src/pkg.generated.mbti`（准确声明并重导出 18 个方法且零内部类型泄漏）；全量 `bash scripts/ci.sh` 六段全绿（`native`: `437 passed, 0 failed, 139 unsupported`；`js`: `576/576 passed`；`wasm-gc`: `576/576 passed`；较基线 `563` 净增 `13` 项三后端全绿测试）；完成 2 组真实代码负向变异对照（禁用 `on_cleanup` 清零 exit `2`、弱化 `DISPOSING` 守卫 exit `2`，还原后均 exit `0`）。
- **实际投入**：活动墙钟约 `9 分钟`（低于预计 `10–14 分钟`），付费验证 `0 美元`。
- **对照预期的完成情况**：
  - 预期 1（`bash scripts/ci.sh` 六段全绿 + `moon test -p fluxionlab/delta -v` 显式执行新增门面测试与 `README.mbt.md` doctest）：自测全部达成（证据：`docs/scoped-rc-primitives/evidence/cycle-1/ci.txt`、`docs/scoped-rc-primitives/evidence/cycle-1/facade_tests.txt`），待验收者在干净克隆独立复验。
  - 预期 2（`.mbti` 准确导出 18 个方法无泄漏 + `core` 白盒/黑盒覆盖 `R-01`–`R-04` 与 `R-02` 风险矩阵）：自测全部达成（证据：`docs/scoped-rc-primitives/evidence/cycle-1/core_tests.txt`、`git diff d229dec..HEAD -- '*.mbti'`），待验收者独立复验。
  - 预期 3（`evidence/cycle-1/` 留存 ≥2 组真实代码负向变异对照 + 目录边界零越界 + `/Users/draco/Work/fluxionlab/delta` 零修改）：自测全部达成（证据：`docs/scoped-rc-primitives/evidence/cycle-1/negative_mutations.txt`、`docs/scoped-rc-primitives/evidence/cycle-1/diff_boundary.txt`），待验收者独立复验。
- **进度量的本步值及来源**：`M-01 交付项剩余数(down)` 自测值 `0`（初值 `6` 项已全部实现并经 `evidence/cycle-1/{ci,core_tests,facade_tests,negative_mutations,diff_boundary}.txt` 验证；最终进度由验收者独立核定）。
- **下一步提案及理由**：建议 `cycle 1` 验收通过后将 `M-01` 标为 `已完成`、退休风险 `R-02`，并将 `next-step` 推进至 `M-02-S1`（推送 `feat/scoped-rc-primitives`、创建 PR、等待 GitHub Actions 双平台 CI 全绿并 `--merge` 合入 `origin/main`）。
- **复评或换量提案**：无（`M-01` 一次性按设计 `D-01`–`D-05` 达成，无决定被证伪或估算失准；验收通过切换到 `M-02` 时由验收者按计划 `progress redefine` 至 `M-02 远端交付项剩余数(down)`）。
- **向主 agent 提过的问题及得到的回答**：无（Task、设计与项目规则均已明确，未遇歧义）。
