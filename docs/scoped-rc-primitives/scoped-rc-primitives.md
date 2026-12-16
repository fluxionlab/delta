```text
status: 已完成
design-round: 0/3
cycle: 2/3
current-milestone: M-02
milestones: 2/2
risks: 3/3
progress: M-02 远端交付项剩余数(down): 6, 0 || 4, 0
reentries: 0
next-step: 已完成（请主 agent 按 R-08 与 N-03 补充终态总结到 retro.md 并提交推送至 origin feat/scoped-rc-primitives）
```

# 设计文档：`scoped-rc-primitives`

## 1. 背景与基线

- **工作目录与分支**：隔离 worktree `/Users/draco/Work/fluxionlab/delta-scoped-rc`，当前分支 `feat/scoped-rc-primitives`。
- **任务基线 Git revision**：`d229decc334da73c60721843570e11c57ce7dcc4`（`d229dec`，工作树除新生成的 `docs/scoped-rc-primitives/` 外完全干净）。
  - 注：`d229dec` 相对 `origin/main`（`fdbb1a3`）预先包含 4 个环境/脚本提交文件（`docs/agent-project-profile.md`、`prompt/skill/new-antigravity-session.md`、`prompt/skill/new_antigravity_session.sh`、`scripts/ci.sh`）；本任务产出的目录边界核验以 `d229dec..HEAD` 为基准，确保本任务仅改动 `src/core/`、`src/`、`README.mbt.md` 与 `docs/scoped-rc-primitives/`。
- **工具链与远端环境基线**（证据：`docs/scoped-rc-primitives/evidence/d0/baseline_env.txt`）：
  - MoonBit：`moon 0.1.20261207 (454d7df 2026-12-07)`；Node.js：`v26.13.0`。
  - Git remote：`origin -> git@github.com:fluxionlab/delta.git`；`gh auth status` 已认证（`sskyy`，含 `repo` 权限）；`feat/scoped-rc-primitives` 当前无既有 PR（`[]`）。
  - GitHub Actions 工作流 `.github/workflows/ci.yml`：对 `pull_request` 在 `ubuntu-latest` 与 `macos-latest` 双平台运行 `moon fmt --check`、三后端 `moon check --deny-warn` 与三后端 `moon test`。
- **基线测试与门禁实测**（证据：`docs/scoped-rc-primitives/evidence/d0/baseline_ci.txt`）：
  - `moon test -p fluxionlab/delta/core`：`121` 个测试（`native` `116 passed, 0 failed, 5 unsupported` [`8.87s`]；`js` `121/121 passed` [`10.04s`]；`wasm-gc` `121/121 passed` [`6.38s`]）。
  - `moon test -p fluxionlab/delta`：`26` 个测试（`native` `24 passed, 0 failed, 2 unsupported` [`0.19s`]；`js` `26/26 passed` [`0.43s`]；`wasm-gc` `26/26 passed` [`0.19s`]；已包含 `src/README.mbt.md -> ../README.mbt.md` 软链 doctest）。
  - 全量 `bash scripts/ci.sh`：六段全部退出 `0`，热身运行 `26.00s`（冷启动 `30.18s`），三后端共 `563` 个测试全部零失败（`native` `424 passed, 139 unsupported`；`js` `563/563`；`wasm-gc` `563/563`）。
- **现有 `OwnerScope` 生命周期源码事实**（核验自 `src/core/scope.mbt`、`src/core/runtime.mbt`）：
  - `Runtime::is_scope_active_raw(idx, gen)` 判定 `(slot.flags & (SCOPE_FLAG_ALIVE | SCOPE_FLAG_DISPOSING)) == SCOPE_FLAG_ALIVE && slot.gen == gen`（`runtime.mbt:882-893`）。
  - `Runtime::current_scope_idx()` 检查栈顶帧是否活跃（拒绝已销毁与 `DISPOSING`）、忽略 `pause_collect_child`、尊重 `without_owner` 并按需物化惰性作用域帧（`runtime.mbt:1609-1626`）。
  - `Runtime::dispose_scope_isolated_raw` 在执行任何子作用域或清理回调前先通过 `mark_subtree_disposing_raw` 为整个子树置 `SCOPE_FLAG_DISPOSING`，并对根销毁槽位立即置 `slot.flags = 0; slot.gen += 1`（`runtime.mbt:2135-2148`），随后按 LIFO 执行 `slot.cleanups` 并在每次弹出前将数组槽位覆写为 `noop_cleanup` 释放闭包引用（`runtime.mbt:2256-2266`）。
  - `ScopeSlot::push_cleanup` 递增 `slot.item_count`（`runtime.mbt:203-209`），使挂靠了清理回调的作用域不会误走 `dispose_empty_scope_slot_raw` 空快路径。

## 2. 目标与完成定义

| Task 条目 | 对应确立方式 | 承重关系 |
|---|---|---|
| 核心目标 1（作用域托管防环原语语义正确且零残留） | 契约 `C-01` | — |
| 核心目标 2（根门面重导出、文档示例与三后端门禁） | 契约 `C-02` | — |
| 核心目标 3（PR 远端 CI 全绿与无干扰合入 `origin/main`） | 契约 `C-03` | — |
| `R-01`（`ScopedCell[T]` API 与生命周期语义） | 契约 `C-01`（`src/core/scoped.mbt` + 白盒/黑盒单测 + `src/core/pkg.generated.mbti`） | 承重：核心目标 1 |
| `R-02`（`ScopedCallback[A, R]` 与 `ScopedAction` API 与断环语义） | 契约 `C-01`（`src/core/scoped.mbt` + 白盒/黑盒单测 + `src/core/pkg.generated.mbti`） | 承重：核心目标 1 |
| `R-03`（Perceus 无环内存结构与单次清理注册） | 契约 `C-01`（`D-01` 分离状态盒源码审查 + 白盒单测验证重复 `set` 不增 `cleanups` 长度） | 承重：核心目标 1 |
| `R-04`（完备单测覆盖全部场景与边界） | 契约 `C-01`（`src/core/scoped_test.mbt`、`src/core/scoped_wbtest.mbt` 三后端全量通过） | 承重：核心目标 1 |
| `R-05`（根门面重导出与 `README.mbt.md` 示例） | 契约 `C-02`（`src/facade.mbt`、`src/pkg.generated.mbti`、`src/delta_test.mbt`、`README.mbt.md`） | 承重：核心目标 2 |
| `R-06`（目录边界与 `.mbti` 契约纪律） | 契约 `C-02`（`git diff --name-only d229dec..HEAD` + `moon info` 零漂移） | 承重：核心目标 2 |
| `R-07`（本地三后端零警告门禁） | 契约 `C-02`（`bash scripts/ci.sh` 六段全绿） | 承重：核心目标 2 |
| `R-08`（PR 创建、远端 CI 全绿与 `--merge` 合入） | 契约 `C-03`（`gh pr checks --watch` + `gh pr view` + `retro.md` 终态推送） | 承重：核心目标 3 |

**完成定义**：核心目标 1–3 的验收契约 `C-01`、`C-02`、`C-03` 全部通过（残余容忍 `0`），风险 `R-01`–`R-03` 全部 `已退休`，里程碑 `M-01`、`M-02` 均为 `已完成`。

## 3. 决定登记

### D-01：分离式可变状态盒 `ScopedCellState[T]` 与单次清理注册
- **结论**：`ScopedCell[T]` 持有 `priv rt : Runtime`、`priv scope_idx : Int32`、`priv scope_gen : Int32` 与 `priv state : ScopedCellState[T]`（其中 `priv struct ScopedCellState[T] { mut val : T? }` 不包含 `Runtime` 或 `ScopedCell` 反向引用）。仅在构造（`new`/`empty`）成功绑定活跃 `OwnerScope` 时调用一次 `rt.scopes[scope_idx].push_cleanup(fn() { state.val = None })`，该闭包仅捕获 `state`。后续 `set` 只覆盖 `self.state.val`，不追加新的 `on_cleanup` 闭包。
- **理由**：若清理闭包直接捕获持有 `rt : Runtime` 的 `ScopedCell` 本体，将引入 `Runtime -> ScopeSlot.cleanups -> cb -> ScopedCell -> Runtime` 的隐式 Perceus RC 环；分离状态盒彻底消除该环，同时避免高频 `set` 导致 `ScopeSlot.cleanups` 无界增长。
- **证据位置**：`docs/scoped-rc-primitives/evidence/d0/api_probe.txt`（三后端 `--deny-warn` 编译通过且负例验证清零有效）；`src/core/runtime.mbt:2256-2266`（清理执行前即以 `noop_cleanup` 弹出释放闭包）。
- **被否的替代方案**：① 让 `ScopedCell[T]` 直接持有 `mut val : T?` 并令 `on_cleanup` 捕获 `self`（引入 `Runtime <-> ScopedCell` 环）；② 在 `Runtime` Arena 中为 `ScopedCell` 增设独立泛型槽位表（MoonBit 泛型擦除/多态存储复杂度高且破坏零依赖图职责边界）。
- **若错了的返工后果**：需重构 `ScopedCell` 内部表示与白盒不变量测试，影响 `M-01` 全部原语。

### D-02：统一 `Runtime::resolve_active_scope_idx` 活跃性解析与 `DISPOSING` 严格拒绝
- **结论**：在 `src/core/scope.mbt` 抽出包内单一权威辅助函数 `fn Runtime::resolve_active_scope_idx(self : Runtime, owner : OwnerScope?) -> Int32`，由 `Runtime::try_create_child_scope` 与 `ScopedCell::new`/`ScopedCell::empty` 共同调用：
  - `Some(parent)`：仅当 `physical_equal(self, parent.rt) && self.is_scope_active_raw(parent.idx, parent.gen)` 时返回 `parent.idx`，否则返回 `-1`（绝不回退 `current_scope_idx()`，不物化惰性作用域，不触碰外域 `Runtime`）。
  - `None`：返回 `self.current_scope_idx()`（尊重 `without_owner`、忽略 `pause_collect_child`、按需物化惰性作用域、拒绝已销毁或 `DISPOSING` 顶层帧）。
  构造期解析返回 `-1` 时，立即返回未附着死槽 `{ rt, scope_idx: -1, scope_gen: 0, state: { val: None } }`（不保存初始值、不注册 `on_cleanup`、不修改任何 Arena 诊断计数）。运行期：
  - `is_alive()` 判定 `self.scope_idx >= 0 && self.rt.is_scope_active_raw(self.scope_idx, self.scope_gen)`。
  - `get()` 若 `!self.is_alive()` 则立即 `self.state.val = None` 并返回 `None`，否则返回 `self.state.val`。
  - `set(v)` 若 `!self.is_alive()` 则立即 `self.state.val = None` 并返回 `false`（绝不滞留 `v`），否则写入 `Some(v)` 并返回 `true`。
  - `clear()` 幂等执行 `self.state.val = None`（活跃作用域下 `is_alive()` 保持 `true`，允许后续重新 `set`）。
- **理由**：与 `try_create_child_scope` 共享单一实现彻底杜绝多副本漂移；在 `get`/`set` 中对 `!is_alive()` 做前置清零确保即使在 `DISPOSING` 窗口中（其它 LIFO 清理或兄弟子作用域清理先于本槽清理执行时）也不会暴露或滞留对象引用。
- **证据位置**：`src/core/scope.mbt:33-52`、`src/core/runtime.mbt:882-893,1609-1626,2135-2148`。
- **被否的替代方案**：① 在 `ScopedCell` 中复制粘贴 `try_create_child_scope` 的分支逻辑（易产生多副本漂移）；② `get()` 只读 `self.state.val` 而不检查 `is_alive()`（会在 `DISPOSING` 窗口内、本槽 LIFO 清理执行前向后注册的清理回调暴露濒死对象或触发濒死回调）。
- **若错了的返工后果**：会导致 `DISPOSING` 窗口行为违背核心目标 1，需返工 `M-01`。

### D-03：`ScopedCallback[A, R]` 与 `ScopedAction` 组合复用 `ScopedCell`
- **结论**：在 `src/core/scoped.mbt` 中以组合方式定义：
  - `pub struct ScopedCallback[A, R] { priv cell : ScopedCell[(A) -> R] }`：提供 `new(rt, f, owner?)`、`empty(rt, owner?)`、`set(Self, f) -> Bool`、`clear(Self) -> Unit`、`call(Self, A) -> R?`、`is_alive(Self) -> Bool`。
  - `pub struct ScopedAction { priv cell : ScopedCell[() -> Unit] }`：提供 `new(rt, f, owner?)`、`empty(rt, owner?)`、`set(Self, f) -> Bool`、`clear(Self) -> Unit`、`run(Self) -> Bool`、`is_alive(Self) -> Bool`。
  `call(arg)` 与 `run()` 均先通过 `self.cell.get()` 取出局部闭包引用再调用，确保回调执行期间重入调用 `clear()`、`set()` 或 `scope.dispose()` 均安全无残留。
- **理由**：所有生命周期校验、`DISPOSING` 拒绝与自动置空逻辑完全收口到 `ScopedCell` 单一真相源；方法名与参数标签经 `api_probe.txt` 实测三后端 `--deny-warn` 零警告。
- **证据位置**：`docs/scoped-rc-primitives/evidence/d0/api_probe.txt`（全部 18 个公开方法与生成的 `.mbti` 实测输出）。
- **被否的替代方案**：为 `ScopedCallback` 与 `ScopedAction` 各自独立实现槽位与清理注册（制造三份重复逻辑与漂移面）。
- **若错了的返工后果**：公开 API 签名变更会影响 `src/core/pkg.generated.mbti` 与根门面重导出。

### D-04：根门面 `pub using @core` 重导出与 `README.mbt.md` 单一真相源 doctest
- **结论**：在 `src/facade.mbt` 的 `pub using @core { ... }` 中增加 `type ScopedCell`、`type ScopedCallback`、`type ScopedAction`（与 `Runtime`/`OwnerScope`/`QueueScheduler` 风格一致，不增设冗余小写函数别名）；在 `src/delta_test.mbt` 增加门面端到端断环与生命周期测试；在 `README.mbt.md` 增加 1 个 `mbt check` 防环示例（经既有软链 `src/README.mbt.md -> ../README.mbt.md` 在三后端 `moon test` 自动执行）。
- **理由**：`api_probe.txt` 已实测 `pub using @core { type ScopedCell, type ScopedCallback, type ScopedAction }` 允许下游直接调用 `@delta.ScopedCell::new(...)`、`@delta.ScopedCallback::new(...)`、`@delta.ScopedAction::new(...)` 且三后端零警告。
- **证据位置**：`docs/scoped-rc-primitives/evidence/d0/api_probe.txt`、`src/facade.mbt:1-25`、`README.mbt.md:1-68`。
- **被否的替代方案**：在根包再新增 6 个小写自由函数包装（与 Task 明确列出的 `ScopedCell::new`/`empty`、`ScopedCallback::new`/`empty`、`ScopedAction::new`/`empty` 重导出诉求相比增加不必要 API 表面积）。
- **若错了的返工后果**：只需调整 `src/facade.mbt` 并重新运行 `moon info && moon fmt`，返工局限在 `M-01`。

### D-05：隔离目录边界与无干扰 PR 合入协议
- **结论**：全部实现与测试在 `/Users/draco/Work/fluxionlab/delta-scoped-rc`（分支 `feat/scoped-rc-primitives`）进行；改动边界以 `git diff --name-only d229dec..HEAD` 核验仅限 `src/core/`、`src/`、`README.mbt.md` 与 `docs/scoped-rc-primitives/`。待 `M-01` 独立验收通过后，在 `M-02` 执行推送、`gh pr create --base main --head feat/scoped-rc-primitives --fill`、等待检查注册并 `gh pr checks feat/scoped-rc-primitives --watch` 全绿、`gh pr merge feat/scoped-rc-primitives --merge`（不传 `--delete-branch`），严禁触碰 `/Users/draco/Work/fluxionlab/delta`。终态总结写入 `docs/scoped-rc-primitives/retro.md` 后提交并推送到 `origin feat/scoped-rc-primitives`。
- **理由**：防止干扰并行只读引用 `/Users/draco/Work/fluxionlab/delta` 的下游仓库，同时确保合入 `origin/main` 前代码已在本地干净克隆三后端验收通过且远端双平台 GitHub Actions 全绿。
- **证据位置**：`docs/scoped-rc-primitives/evidence/d0/baseline_env.txt`、`.github/workflows/ci.yml`。
- **被否的替代方案**：在 `M-01` 中直接推送并合入 PR（跳过独立验收者干净克隆对抗审查即执行不可逆远端合入，违背返工检验与固定约束 2）。
- **若错了的返工后果**：若提前合并缺陷代码到 `origin/main` 将触发不可逆合入撤回。

## 4. 风险清单

| 编号 | 不确定的量 | 依赖它的决定 | 消除方式与触发分支 | 状态 |
|---|---|---|---|---|
| `R-01` | `ScopedCell`/`ScopedCallback`/`ScopedAction` 全部类型名、18 个方法名、`owner?` 参数标签及 `pub using @core` 在 MoonBit 1.0 三后端 `--deny-warn` 下是否触发保留字 `[0035]` 或类型警告 | `D-01`、`D-03`、`D-04` | **立项期义务**：在临时独立模块 `/tmp/delta_scoped_rc_d0_probe` 实跑三后端 `moon check --deny-warn`、`moon test`、`moon info` 及负例对照。已全部通过（证据：`evidence/d0/api_probe.txt`）。 | **已退休** |
| `R-02` | 真实 `Runtime` / `OwnerScope` 中 `DISPOSING` 预置子树（父销毁期间兄弟子作用域清理回调访问另一子作用域的 `ScopedCell`/`ScopedCallback`/`ScopedAction`）、同作用域 LIFO 清理顺序交错、`ScopeSlot` 回收复用代际、惰性作用域（`enter_lazy_scope` 与 `autorun` 重跑）及回调重入自销毁是否存在未预见的残留或状态不一致 | `D-01`、`D-02`、`D-03` | 在 `M-01-S1` 编写覆盖上述全部矩阵的白盒（含 `ScopeSlot.cleanups` 长度与内部状态核验）与黑盒单测并在三后端运行 `bash scripts/ci.sh`；`c=1` 独立验收者在干净克隆复验三后端全绿与 3 组真实代码负向变异均被拦截。 | **已退休** |
| `R-03` | 远端 GitHub Actions（`ubuntu-latest` & `macos-latest`、Node 22、官方最新 MoonBit 安装脚本）是否存在与本地环境不同的编译器告警/测试差异，或 `feat/scoped-rc-primitives` 与 `origin/main` 产生合并冲突 | `D-05` | 在 `M-02-S1` 推送分支并创建 PR #15，双平台 GitHub Actions CI（`check (ubuntu-latest)` `1m50s`、`check (macos-latest)` `2m19s`）零冲突全绿通过并已 `--merge` 合入 `origin/main`（`9947f159ee23a0d987e41d677568ac80f855c9c3`），`c=2` 独立验收者实时复验通过。 | **已退休** |

## 5. 验收契约

### 契约 `C-01`（核心目标 1：`src/core/` 作用域托管防环原语语义与零残留）
- **适用条件**：`src/core/` 包内全部新增与既有源码及测试，涵盖 `ScopedCell[T]`、`ScopedCallback[A, R]`、`ScopedAction` 全部公开与包内交互入口。
- **应有结果**：
  1. `src/core/pkg.generated.mbti` 准确声明 `ScopedCell[T]`（6 方法）、`ScopedCallback[A, R]`（6 方法）、`ScopedAction`（6 方法），无内部状态类型（如 `ScopedCellState`）泄漏；
  2. 全部黑盒与白盒单测覆盖 `R-01`–`R-04`（正常读写/调用/重复 `set` 不增 `cleanups` 长度、`empty` 构造、双向「组件结构体 <-> 回调闭包捕获组件 `ScopedCell`」环在 `scope.dispose()` 后内部引用全部清为 `None` 且 `rt.diagnostics().is_clean() == true`、父作用域 `DISPOSING` 清理回调与子树预置 `DISPOSING` 期间 `new`/`set`/`get`/`call`/`run` 严格拒绝且零残留、跨 `Runtime` 与已回收复用槽位 `owner` 拒绝且零诊断污染、`pause_collect_child`/`without_owner`/惰性作用域与 effect 重跑、手动提前 `clear()` 幂等安全与重用、回调重入自销毁与自清空）；
  3. `moon test -p fluxionlab/delta/core --target native/js/wasm-gc` 零失败，`moon check --deny-warn` 三后端零警告。
- **结束依据**：上述三后端测试全部通过、负例对照证明删除清理或 `DISPOSING` 守卫时目标测试立即失败，且验收者干净克隆对抗审查零阻塞缺陷。
- **人口的权威来源**：`src/core/` 全量测试集（既有 121 项 + 新增白盒/黑盒防环原语测试项）与 `src/core/pkg.generated.mbti` 全量导出符号表。
- **信任基**：MoonBit 1.0 编译器类型检查与三后端运行器、仓库既有 `scripts/ci.sh` 与 `RetainedDiagnostics` 机制。
- **未知即失败**：任一后端编译警告、测试失败、未知状态或未覆盖的 `R-01`–`R-04` 场景均判失败。
- **残余容忍**：`0`（抄录自 Task 价值判断）。
- **资格化方式**：正向全量运行 + 负向变异对照（临时禁用 `on_cleanup` 置空或禁用 `DISPOSING` 拒绝后运行目标测试，证实必须非零退出并在目标断言失败；立项期已完成 `evidence/d0/api_probe.txt` 负例验证 exit 2）。
- **一次真实切片上的运行**：基线 `moon test -p fluxionlab/delta/core` 三后端实跑（证据：`evidence/d0/baseline_ci.txt`）：
  - 实际处理成员数：`121` 个核心测试 × 3 后端（外加独立探针 `1` 组完整三原语双向环测试 × 3 后端 + 负例 1 次）。
  - 计数：`native` `116 passed / 0 failed / 5 unsupported`、`js` `121 passed / 0 failed`、`wasm-gc` `121 passed / 0 failed`；未知 `0`。
  - 单位成本：`core` 三后端合计约 `25.3s`（`native 8.87s + js 10.04s + wasm-gc 6.38s`）。

### 契约 `C-02`（核心目标 2：根门面重导出、文档示例、目录边界与本地三后端全量门禁）
- **适用条件**：根包 `src/`、`README.mbt.md` 及整个仓库 10 个包。
- **应有结果**：
  1. `src/facade.mbt` 通过 `pub using @core` 重导出 `ScopedCell`、`ScopedCallback`、`ScopedAction`，`src/pkg.generated.mbti` 与之完全同步且无未提交漂移；
  2. `src/delta_test.mbt` 包含经 `@delta` 门面调用全部三原语的契约测试，`README.mbt.md` 包含经 `mbt check` 实跑通过的防环示例（通过 `src/README.mbt.md` 软链覆盖三后端）；
  3. `git diff --name-only d229dec..HEAD` 所有变更路径严格位于 `src/core/`、`src/`、`README.mbt.md`、`docs/scoped-rc-primitives/` 之内，且 `/Users/draco/Work/fluxionlab/delta` 零修改；
  4. `bash scripts/ci.sh` 六段门禁（格式、`moon info` + `.mbti`、`--deny-warn` 三后端、`moon test` 三后端）全部退出 `0`。
- **结束依据**：干净克隆上 `bash scripts/ci.sh` 全绿、`moon test -p fluxionlab/delta -v` 显式运行新增门面测试与 `README.mbt.md` 新增 doctest、目录边界检查零越界。
- **人口的权威来源**：仓库全部包测试集（基线 `563` 项 + 新增项）、`src/pkg.generated.mbti` 与 `git diff --name-only d229dec..HEAD` 变更文件全集。
- **信任基**：`scripts/ci.sh` 六段门禁与 Git 变更清单。
- **未知即失败**：任一包测试失败、任一 `.mbti` 漂移、任一越界文件改动均判失败。
- **残余容忍**：`0`（抄录自 Task 价值判断）。
- **资格化方式**：`bash scripts/ci.sh` 全量执行 + `moon test -p fluxionlab/delta --target native/js/wasm-gc -v` 确认新增 doctest 与门面测试实际执行（非空跳过）。
- **一次真实切片上的运行**：基线全仓 `bash scripts/ci.sh` 与根包测试实跑（证据：`evidence/d0/baseline_ci.txt`）：
  - 实际处理成员数：根包 `26` 个测试 × 3 后端 + 全仓 `563` 个测试 × 3 后端。
  - 计数：根包 `native 24/26 (2 unsupported), js 26/26, wasm-gc 26/26`；全仓 `native 424/563 (139 unsupported), js 563/563, wasm-gc 563/563`，失败 `0`，未知 `0`。
  - 单位成本：根包三后端合计 `0.81s`；全仓 `bash scripts/ci.sh` 热身 `26.00s`（冷启动 `30.18s`）。

### 契约 `C-03`（核心目标 3：远端 PR、GitHub Actions CI 全绿与无干扰合入 `origin/main`）
- **适用条件**：`M-01` 已验收通过后的分支 `feat/scoped-rc-primitives` 远端交付阶段。
- **应有结果**：
  1. `git push -u origin feat/scoped-rc-primitives` 成功；
  2. `gh pr create --base main --head feat/scoped-rc-primitives --fill` 成功创建 PR；
  3. `until gh pr checks feat/scoped-rc-primitives >/dev/null 2>&1; do sleep 3; done` 与 `gh pr checks feat/scoped-rc-primitives --watch` 全部 checks（`ubuntu-latest` & `macos-latest`）状态为 `pass`；
  4. `gh pr merge feat/scoped-rc-primitives --merge` 成功合入 `origin/main`（不传 `--delete-branch`），`gh pr view feat/scoped-rc-primitives --json state,mergeCommit` 显示 `state == "MERGED"` 且远程分支 `origin/feat/scoped-rc-primitives` 仍存在；
  5. 未在主检出目录 `/Users/draco/Work/fluxionlab/delta` 执行 `git pull` 或任何修改。
- **结束依据**：`gh pr view` 返回 `MERGED` 与 `mergeCommit` SHA、全部远端 CI 检查全绿、`git ls-remote --heads origin feat/scoped-rc-primitives` 非空。
- **人口的权威来源**：GitHub PR `feat/scoped-rc-primitives` 上由 `.github/workflows/ci.yml` 触发的全部 checks 集合与 PR 状态对象。
- **信任基**：GitHub CLI (`gh`) 与 GitHub Actions 执行结果。
- **未知即失败**：任一远端 check 处于 pending/fail/cancelled 或 PR 未 `MERGED` 均判失败。
- **残余容忍**：`0`（抄录自 Task 价值判断）。
- **资格化方式**：直接检查 `gh pr checks` 退出码 `0` 与 `gh pr view --json state,mergeCommit,statusCheckRollup` 全量字段。
- **一次真实切片上的运行**：基线环境检查 `gh auth status` 与 `gh pr list --head feat/scoped-rc-primitives`（证据：`evidence/d0/baseline_env.txt`）：
  - 实际处理成员数：1 个远端仓库权限检查 + 1 个 PR 列表查询 + 1 份 `.github/workflows/ci.yml` 双平台矩阵核对。
  - 计数：通过 `3/3`，失败 `0`，未知 `0`。
  - 单位成本：本地 `gh` 查询 `< 2s`；远端双平台 GitHub Actions CI 预计 `2–5 分钟`（假设，将在 `M-02` 实测）。

## 6. 圈计划

### `M-01`（`已完成` · 竖切核心交付：`src/core/` 防环原语 + 根门面重导出 + 文档示例 + 本地三后端全量门禁）
- **前置里程碑**：无（第一个里程碑，竖切端到端贯通 `core` 到根门面与 `README.mbt.md`）。
- **可观察的结果**：
  1. `src/core/scope.mbt` 抽出 `Runtime::resolve_active_scope_idx`（供 `try_create_child_scope` 与 `ScopedCell` 共享），`src/core/scoped.mbt` 实现 `ScopedCell[T]`、`ScopedCallback[A, R]`、`ScopedAction`；
  2. `src/core/scoped_test.mbt` 与 `src/core/scoped_wbtest.mbt` 完整覆盖 `R-01`–`R-04` 及 `R-02` 风险矩阵；
  3. `src/facade.mbt` 重导出三类型，`src/delta_test.mbt` 增加门面契约测试，`README.mbt.md` 增加经 `mbt check` 实跑的防环示例；
  4. `moon info && moon fmt` 同步更新 `src/core/pkg.generated.mbti` 与 `src/pkg.generated.mbti`，`bash scripts/ci.sh` 六段全绿。
- **覆盖的 Task 要求**：`R-01`、`R-02`、`R-03`、`R-04`、`R-05`、`R-06`、`R-07`（核心目标 1、2）。
- **验收命令**：
  - `bash scripts/ci.sh`
  - `moon test -p fluxionlab/delta/core --target native && moon test -p fluxionlab/delta/core --target js && moon test -p fluxionlab/delta/core --target wasm-gc`
  - `moon test -p fluxionlab/delta --target native -v && moon test -p fluxionlab/delta --target js -v && moon test -p fluxionlab/delta --target wasm-gc -v`
  - `git diff --name-only d229dec..HEAD`（仅含允许目录内文件）
- **退休的风险**：`R-02`。
- **进度量**：`M-01 交付项剩余数(down)`（初值 `6`：1. `ScopedCell[T]` 与 `resolve_active_scope_idx` 实现；2. `ScopedCallback[A, R]` 与 `ScopedAction` 实现；3. `src/core/` 白盒/黑盒全矩阵单测；4. 根门面重导出与 `src/delta_test.mbt` 测试；5. `README.mbt.md` doctest 示例；6. `.mbti` 同步 + 目录边界 + `bash scripts/ci.sh` 三后端全绿）。
- **量反映不了的完成条件**：`evidence/cycle-<c>/` 包含至少 2 组负向变异对照证据（分别验证取消 `on_cleanup` 清零与取消 `DISPOSING` 拒绝均被测试明确捕获）。
- **估算圈数及依据**：预计 `1` 圈（参考 `delta-facade-and-parity` 同规模竖切 1 圈完成，工作者 `~11 分钟` + 验收者 `~4–5 分钟`）。
- **初始步划分**：
  - `M-01-S1`（单步合并，因为核心实现与门面重导出/文档示例紧密耦合且单步返工成本远低于拆步后多跑一次干净克隆全量验收）：完成全部 `6` 项交付、正负变异自查、全量 `bash scripts/ci.sh` 与检查点提交，标 `待审`。

### `M-02`（`已完成` · 远端交付：推送分支、PR 门禁全绿与合入 `origin/main`）
- **前置里程碑**：`M-01`（必须 `已完成`）。
- **可观察的结果**：
  1. `feat/scoped-rc-primitives` 推送至 `origin`；
  2. PR 成功创建且 GitHub Actions 双平台 CI 全部 checks 注册并 `--watch` 全绿；
  3. `gh pr merge feat/scoped-rc-primitives --merge`（不传 `--delete-branch`）成功合入 `origin/main`，远程分支保留，主检出目录 `/Users/draco/Work/fluxionlab/delta` 零触碰。
- **覆盖的 Task 要求**：`R-08`（核心目标 3）。
- **验收命令**：
  - `gh pr view feat/scoped-rc-primitives --json number,state,mergeCommit,statusCheckRollup,url`
  - `git ls-remote --heads origin feat/scoped-rc-primitives`
  - `git diff --name-only d229dec..HEAD`
- **退休的风险**：`R-03`。
- **进度量**：`M-02 远端交付项剩余数(down)`（初值 `4`：1. 推送分支到 `origin`；2. 创建 PR；3. GitHub Actions 双平台 checks 全绿；4. `--merge` 合入 `origin/main` 且保留分支、未触碰主检出目录）。
- **量反映不了的完成条件**：`evidence/cycle-<c>/` 留存 PR URL、全部 checks 输出与 `mergeCommit` SHA。
- **估算圈数及依据**：预计 `1` 圈（工作者执行推送/等待 CI/合入约 `4–7 分钟` + 验收者核验远端 PR/CI 状态与终态全量核验约 `2–3 分钟`）。
- **初始步划分**：
  - `M-02-S1`：执行推送、`gh pr create`、等待检查注册并 `--watch` 全绿、`gh pr merge --merge`，留存证据提交检查点，标 `待审`。

## 7. 估算与硬预算

- **预计总圈数 `C = 3`**：
  - 计划执行 `2` 圈（`c=1` 完成 `M-01-S1`，`c=2` 完成 `M-02-S1`），预留 `1` 圈缓冲应对潜在边界缺陷修复或远端 CI 差异。
  - **实测单位成本依据**（取自同仓已终态任务 `docs/delta-facade-and-parity/retro.md` 与 `docs/delta-core-kernel/retro.md`）：
    - 工作者墙钟：均值 `11.0 分钟/步`（`delta-facade-and-parity` 2 步实测）。
    - 验收者墙钟：均值 `4.0–7.1 分钟/圈`（`delta-facade-and-parity` 4.0m，`delta-core-kernel` 7.1m）。
    - 独立评审墙钟：均值 `4.5–4.7 分钟/次`；运行期复评比 `0%–20%`。
    - 本分支 `bash scripts/ci.sh` 实测：`26.0s` / 次（热身）。
    - 下一次核对点：`c=1` 验收后对照实测墙钟与缺陷数核对是否维持 `C=3`。
- **用户硬预算（独立于估算，不得上调）**：
  - 付费验证上限：`0 美元`（来源：Task 价值判断）；当前已用量：`0 美元`。
  - 时间/圈数硬限额：无（无人值守运行至终态）。
