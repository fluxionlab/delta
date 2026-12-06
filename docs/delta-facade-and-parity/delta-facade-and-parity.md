```text
status: 已完成
design-round: 1/3
cycle: 2/3
current-milestone: M-02
milestones: 2/2
risks: 5/5
progress: M-02 交付清单剩余项(down): 2, 1 || 4, 0
reentries: 0
next-step: 已完成
```

# `delta-facade-and-parity` 设计文档

## 1. 背景与基线

- **任务来源**：队列 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md` `Q-07`（任务文件 `docs/delta-facade-and-parity/delta-facade-and-parity-task.md`）。
- **基线 Git Revision 与工作树**：`7f851cc88ca5f54df816929cd3bb1eb5ad39ee6a`（`main` 分支，工作树干净，`/Users/camus/Work/axii/data0` 零修改）。
- **基线工具链与测试结果**（证据：`docs/delta-facade-and-parity/evidence/d0/baseline_ci.txt`）：
  - 工具链：`moon 0.1.20261126 (ccd306a 2026-11-26)`、`node v26.11.1`。
  - `bash scripts/ci.sh` 六段全绿：`moon fmt --check`、`.mbti` 零漂移、`moon check --deny-warn` 三后端零警告、`moon test` 在 `native` / `js` / `wasm-gc` 均 `455/455 passed`。
  - `moon test --target all --release` 四目标（`wasm`、`wasm-gc`、`js`、`native`）全部 `455/455 passed`。
- **代码现状与调研发现**：
  - 仓库已建成 9 个单向分层子包：`src/core`、`src/patch`、`src/list`、`src/list_ops`、`src/map`、`src/set`、`src/time`、`src/relational`、`src/selection`，各子包 `pkg.generated.mbti` 完整且无私有字段泄漏。
  - 根包 `src/`（`fluxionlab/delta`）目前仅含 `version() -> String` 脚手架，`src/moon.pkg` 为空，`README.mbt.md` 仅有 9 行简介与 CI 命令。
  - 经 `d0` 实验实测（`evidence/d0/d0_experiments.txt` EXP 3A/3B），因 `moon.mod` 设置 `source = "src"`，`moon test` 不会自动运行根目录 `README.mbt.md` 中的代码块，必须通过 `src/README.mbt.md -> ../README.mbt.md` 软链将单一文档源纳入 `moon test` doctest。

## 2. 目标与完成定义

| Task 条目 | 承重 | 确立方式与验收位置 |
|---|---|---|
| 核心目标 1（统一门面与可执行文档） | 顶层目标 | 验收契约 `C-01`（`src/pkg.generated.mbti`、`src/delta_test.mbt`、`README.mbt.md` doctest、`bash scripts/ci.sh`、`moon test --target all --release`） |
| 核心目标 2（全栈综合回归与 Perceus 压力门禁） | 顶层目标 | 验收契约 `C-02`（`src/parity_stress_test.mbt`、`parity_audit.md`、`RetainedDiagnostics::is_clean()`、`VirtualClock::pending_count() == 0`、`bash scripts/ci.sh`、`moon test --target all --release`） |
| `R-01` 聚合重导出 9 大子包 | 核心目标 1 | `M-01`：`src/moon.pkg` + `src/facade.mbt`（`pub using`）+ `src/delta_test.mbt` 仅导入 `@delta` 覆盖全 9 子包符号 |
| `R-02` 统一构造与集合链式扩展 | 核心目标 1 | `M-01`：便捷构造器 + `|>` 原生管道 + `#valtype ListChain[T]`（`D-02`）+ 100 项增量计数断言 |
| `R-03` `.mbti` 清晰无内部泄漏与零漂移 | 核心目标 1 | `M-01` & `M-02`：`moon info && moon fmt` + `git diff --exit-code -- '*.mbti'` + `.mbti` 公开符号审计 |
| `R-04` `README.mbt.md` 可执行 doctest | 核心目标 1 | `M-01`：`README.mbt.md` + `src/README.mbt.md -> ../README.mbt.md`（`D-03`），`moon test -v` 显式运行且负例拦截 |
| `R-05` `coverage.spec.ts` / `miscellaneous.spec.ts` 查漏补缺 | 核心目标 2 | `M-02`：`evidence/cycle-2/parity_audit.md` 逐项审计矩阵 + `src/parity_stress_test.mbt` 同步回归测试（`D-05`） |
| `R-06` 9 子包端到端复合流水线 | 核心目标 2 | `M-02`：`src/parity_stress_test.mbt` 仅经 `@delta` 串联 `Atom -> RxList -> filter -> map -> group_by -> RxMap -> create_selection -> RxTime`，验证增量计数、选区 0 误触发、时钟翻转与零残留 |
| `R-07` ≥2,000 轮 Perceus 零泄漏压测 | 核心目标 2 | `M-02`：`src/parity_stress_test.mbt` 确定性 ≥2,000 轮复合压测，三后端与 `--target all --release` 断言全部 `active_* == 0`、`pending_count() == 0` |
| `R-08` 分层边界、零警告与 `data0` 只读 | 核心目标 1、2 | `M-01` & `M-02`：无反向依赖、既有 455 测不退化、`data0` `git diff` 为空、`bash scripts/ci.sh` 与 `moon test --target all --release` 零警告全绿 |

**完成定义**：验收契约 `C-01` 与 `C-02` 全部通过，风险 `R-01`–`R-05` 全部标为 `已退休`，里程碑 `M-01` 与 `M-02` 全部由独立验收者复验标为 `已完成`。

## 3. 决定登记

### D-01：根包门面采用 `pub using` 零包装聚合全部 9 个子包 + 精简便捷构造器

- **结论**：在 `src/moon.pkg` 导入全部 9 个子包（`core`、`patch`、`list`、`list_ops`、`map`、`set`、`time`、`relational`、`selection`），在根包中使用 `pub using @<subpkg> { ... }` 完整重导出各子包的全部公开类型、错误、Trait 与自由函数，并补充精简的高频便捷构造器（`atom`、`atom_with_eq`、`fixed_atom`、`lazy_atom`、`computed`、`computed_with_eq`、`rx_list`、`rx_list_empty`、`rx_list_computed`、`rx_map`、`rx_map_empty`、`rx_set`、`rx_set_empty`、`rx_time`）。
- **理由**：`d0` 实验 EXP 1 证实 `pub using` 完整保留底层类型的全部固有方法、`pub(all) enum` 构造与模式匹配、`CoreError` 错误匹配、`pub(open) trait`（`Scheduler`、`Clock`）外包实现与 trait object 转换，且 `src/pkg.generated.mbti` 简洁清晰、零私有字段或内部 Arena 类型泄漏；下游仅导入 `@delta` 即可同时使用 `@delta.atom(rt, 1)` 或 `@delta.Atom::new(rt, 1)`。
- **证据位置**：`docs/delta-facade-and-parity/evidence/d1/d1_experiments.txt`（全 9 子包零警告 `pub using` 三后端 `moon check --deny-warn`、`moon test -v` 与 `--target all --release` 日志）、`docs/delta-facade-and-parity/evidence/d1/generated_root.mbti`（完整生成接口摘要，无内部类型泄漏）。
- **被否的替代方案**：为 9 个子包类型各写一层包装 `struct`（造成双套类型互操作摩擦、额外堆分配与冗余维护）；仅重导出部分高频类型（违反 `R-01`，迫使下游同时导入子包）。
- **若它错了的返工后果**：若下游黑盒测试无法仅凭 `@delta` 完成任意子包类型/Trait/错误访问，需在 `M-01` 补全 `pub using` 列表并重新生成 `src/pkg.generated.mbti`。

### D-02：集合流水线采用「原生 `|>` 管道 + `#valtype ListChain[T]`」双轨链式扩展

- **结论**：根包一方面通过 `pub using` 直接重导出 `list_ops`、`relational`、`selection` 全部自由函数以支持 MoonBit 原生 `|>` 管道组合；另一方面提供零堆分配的 `#valtype pub struct ListChain[T]`（仅持 `priv inner : RxList[T]`）与入口函数 `chain(list : RxList[T]) -> ListChain[T]`，暴露全套点链式转换方法（`filter`、`map`、`map_with_index`、`to_sorted`、`slice`、`concat` 返回 `ListChain[_]`）与终端/转换方法（`list`、`to_array`、`peek_array`、`length`、`at`、`reduce_to_atom`、`reduce_to_atom_with_eq`、`find`、`find_with_eq`、`find_index`、`every`、`some`、`group_by`、`index_by`、`index_by_with_eq`、`to_map`、`to_map_with_eq`、`to_set`、`create_selection`、`create_single_selection`、`create_multi_selection`、`create_selections`、`create_index_key_selection`、`create_single_index_key_selection`、`create_multi_index_key_selection`），全部 1:1 透传至底层增量算子。
- **理由**：MoonBit 1.0 禁止跨包为外部类型定义固有方法，且 `d0` 实验 EXP 2B 已实证局部 Trait 无法在跨包通过点语法（`list.ext_filter(...)`）调用（报 `Error [4015]`）。双轨设计既支持惯用的 `|>` 管道，也支持流畅的点链式组合 `@delta.chain(src).filter(...).map(...).group_by(...)`，不破坏子包单向分层（严禁 `src/list` 反向依赖上层算子包），且 `#valtype` 包装零额外分配、不退化底层 $O(|\Delta|)$ 增量复杂度。
- **证据位置**：`docs/delta-facade-and-parity/evidence/d0/d0_experiments.txt`（EXP 1、EXP 2B 证伪跨包 Trait 点语法 `[4015]`）、`docs/delta-facade-and-parity/evidence/d1/d1_experiments.txt`（全 9 子包零警告下 `ListChain[(K, V)]::to_map` 与双轨链式组合全目标通过日志）。
- **被否的替代方案**：在 `src/list` 中直接实现高阶算子（违反 `docs/agent-project-profile.md` 第 4 节单向分层职责）；仅用局部 Trait 扩展（EXP 2B 证伪跨包点语法不可用且 MoonBit Trait 方法不支持跨方法泛型 `fn[U] map`）。
- **若它错了的返工后果**：若某算子签名转发参数顺序或约束不兼容，需在 `M-01` 调整 `ListChain` 方法签名并刷新 `.mbti`。

### D-03：`README.mbt.md` 以单一真相源 + `src/README.mbt.md -> ../README.mbt.md` 软链纳入 `moon test`

- **结论**：根目录 `README.mbt.md` 保持为唯一可读与可执行文档源文件（与既有 `README.md -> README.mbt.md` 一致），新增 Git 跟踪的相对符号链接 `src/README.mbt.md -> ../README.mbt.md`；文档内使用 ` ```mbt check ` 代码块编写仅依赖 `@delta` 的完整可执行示例（覆盖信号/作用域、集合增量流水线 `|>` 与 `chain`、关系分组与选区、`RxTime` 线性时间及 `RetainedDiagnostics` 销毁断言）。
- **理由**：`d0` 实验 EXP 3A 证实由于 `moon.mod` 设置 `source = "src"`，`moon test` 忽略根目录 `README.mbt.md`（破坏断言仍退出 0）；`d1` 零警告联合实验证实建立 `src/README.mbt.md -> ../README.mbt.md` 软链后，`moon test -v` 在 `native`/`js`/`wasm-gc` 显式执行 `README.mbt.md` doctest、`moon test --target all --release` 全四目标零警告通过（负例立即退出 2），`moon fmt --check` 与 `moon check --deny-warn` 均零警告通过，且避免双份副本漂移。
- **证据位置**：`docs/delta-facade-and-parity/evidence/d0/d0_experiments.txt`（EXP 3A、EXP 3B）、`docs/delta-facade-and-parity/evidence/d1/d1_experiments.txt`（全 9 子包零警告三后端 `moon check --deny-warn`、`moon fmt --check`、`moon test -v` 显式含 `README.mbt.md`、`--target all --release` 及负例 exit 2）。
- **被否的替代方案**：维护 `README.mbt.md` 与 `src/README.mbt.md` 两份独立文件（引入多副本漂移）；仅放根目录不建软链（doctest 实为死代码，违反 `R-04`）。
- **若它错了的返工后果**：若软链在跨工具检查中引发异常（`d1` 干净克隆已实测零警告全绿），可改为在 `src/delta.mbt` 写包级文档注释 doctest 并保持 README 同步。

### D-04：在根包提供单次求值、支持 `scheduler?` 且作用域闭合的 `rx_list_computed`

- **结论**：在根包提供 `pub fn[T] rx_list_computed(rt : Runtime, scheduler? : &Scheduler, getter : () -> Array[T]) -> RxList[T]`：
  1. 在 `rt.without_owner(...)` 内创建唯一实例 `comp : Computed[Array[T]] = Computed::new_with_options(rt, eq=fn(_, _) { false }, scheduler?, fn(_tc) { getter() })`（确保不挂载到调用方外层作用域而在单独销毁 `list` 时泄漏）；
  2. 以 `RxList::derived(rt, compute=fn(ctx : PatchTrackContext[Unit], _writer) { ctx.track_computed_with(comp, fn() { () }); comp.peek() }, apply_patch=fn(_ctx : PatchTrackContext[Unit], writer, _patches : Array[Unit]) { writer.replace_data(comp.peek()); PatchApplyResult::Applied }, scheduler?)` 创建只读派生列表（初始求值只读 `comp.peek()`，后续变更走 `Patch` 阶段经 `writer.replace_data(comp.peek())` 更新，不销毁重建 `comp`）；
  3. 创建后立即绑定生命周期：`if list.is_alive() { list.scope().on_cleanup(fn() { comp.dispose() }) } else { comp.dispose() }`，保证独立调用 `list.dispose()` 或销毁外层 `OwnerScope` 均精确释放 `comp`。
- **理由**：完整对齐 `data0` `__tests__/miscellaneous.spec.ts` 中 `new RxList(() => data()) -> filter -> map` 的同步派生语义，同时彻底规避 `compute` 内建 `Computed` 导致的每次更新双重求值（`init=1, after_1_set=3`）、`QueueScheduler` 失效以及独立 `list.dispose()` 泄漏问题；且不改动 `src/list/` 既有稳定接口。
- **证据位置**：`docs/delta-facade-and-parity/evidence/d1/d1_experiments.txt`（`d1 exp2 (B-01)` 三后端 + `--target all --release` 正例：单次 `Atom::set` `calls 1 -> 2`、`batch` 多次写入 `2 -> 3`、动态分支切换与非活跃分支 `0` 次重算、`QueueScheduler` `flush()` 前保持 `1` / `flush()` 后为 `2`、独立 `list.dispose()` 后 `active_computeds/effects/edges == 0`、外层 `scope.dispose()` 后 `is_clean() == true`；及负例：回退到 `compute` 内建方案立即触发 `3 != 2` exit 2）。
- **被否的替代方案**：在 `RxList::derived` 的 `compute` 回调内新建 `Computed::new_with_eq` 并走 `track_computed_fallback`（`d0` 独立评审与 `d1` 负例已实证存在每次更新双重求值、`QueueScheduler` 失效问题）；在当前外层作用域创建 `comp` 而不挂靠 `list.scope().on_cleanup`（单独 `list.dispose()` 会泄漏 `comp`）；修改 `src/list/` 新增构造器（不必要地变动底层子包 `.mbti`）。
- **若它错了的返工后果**：若 `rx_list_computed` 在复杂嵌套调度或下游联动中出现多算或残留，需在 `M-01`/`M-02` 修订实现并回归测试。

### D-05：`coverage.spec.ts` 与 `miscellaneous.spec.ts` 同步语义审计与非目标裁定口径

- **结论**：在 `M-02` 产出 `docs/delta-facade-and-parity/evidence/cycle-2/parity_audit.md`，逐条核对 `/Users/camus/Work/axii/data0/__tests__/miscellaneous.spec.ts`（全部 3 条）与 `coverage.spec.ts` 中全部同步用例（`Atom::fixed`/`from_lazy`、`RxMap` `each`/`keys`/`values`/`entries`/`replace`/相等短路/删缺失键、`RxSet` `is_superset_of`/`is_subset_of`/`is_disjoint_from`/`each`/`to_list`/销毁停更、`RxTime` 含 `Atom` 操作数算术/`simplify`/`eq`/`subscribe`/`dispose`/已解析防改、`RxList` `map`/`map_with_index` 双重 `on_cleanup` 含 `splice`/`set`/`dispose`、`find`/`every`/`some` 销毁停更、`find_index` 提前 `set` 复查、`create_index_key_selection` `Atom`/`RxSet`/`auto_reset` 含索引 0 `unshift`/`shift`/`clear`、`create_selections` 销毁清理 `auto_reset`、`Computed` `raw`/`peek`/`try_get` 自环报错、`force_recompute`、`on_change` 销毁停更、`RetainedDiagnostics`），并在 `src/parity_stress_test.mbt` 经 `@delta` 补齐所有同步回归测试；明确排除 `AsyncRxSlice`、异步/生成器 `Computed`、`Promise`/`scheduleNextTick`/`nextTick` 与 JS 宿主工具（`util.ts`/`debug.ts`/`LinkedList`/`Notifier.targetMap`）。
- **理由**：严格贯彻 `docs/agent-project-profile.md` 首期非目标与 Q-07 边界，保证同步语义无遗漏且不污染纯粹响应式门面。
- **证据位置**：`/Users/camus/Work/axii/data0/__tests__/miscellaneous.spec.ts`、`/Users/camus/Work/axii/data0/__tests__/coverage.spec.ts`、`docs/agent-project-profile.md`。
- **被否的替代方案**：省略逐条审计直接凭印象写测试（容易漏掉 `miscellaneous.spec.ts` 或 `coverage.spec.ts` 中的同步细节）；移植 JS 杂项工具（越界）。
- **若它错了的返工后果**：若审计暴露某子包真实同步缺陷，在 `M-02` 内对对应子包做最小根因修复并回归全仓测试。

### D-06：`src/parity_stress_test.mbt` 全栈端到端流水线与 ≥2,000 轮确定性 Perceus 零泄漏压测

- **结论**：`src/parity_stress_test.mbt` 作为根包黑盒测试（仅导入 `@delta`）包含三部分：
  1. `D-05` 同步查漏补缺回归套件；
  2. 串联全部 9 大子包的端到端复合流水线：`Atom -> rx_list_computed / RxList -> filter -> map / map_with_index -> group_by -> RxMap -> create_selection (+ RxSet 多选) -> RxTime (VirtualClock)`，带显式增量闭包执行计数（单元素变更仅触发 $O(1)$ 回调，选区切换非相关 $N-2$ 项下游 `Computed` 执行严格为 `0`）、`VirtualClock` 翻转断言与销毁后 `is_clean() == true`、`pending_count() == 0` 断言；
  3. 确定性 ≥2,000 轮 Perceus 压力循环（固定种子 LCG 驱动动态作用域创建、集合随机增删改重排、跨集合 `group_by`/选区/时间联动含未到期即销毁取消路径，以及长生命周期 `QueueScheduler` 延迟合批销毁用例），分阶段及终态断言 `RetainedDiagnostics` 全部 6 项 `active_*` 计数严格为 `0` 且 `VirtualClock::pending_count() == 0`。
- **理由**：`d0` 实验 EXP 4 实证 2,000 轮复合压测在全 4 目标 `--release` 下仅耗时 `3.57s`，兼顾充分覆盖与 CI 速度，且负例实验已证实漏销毁立即被 `RetainedDiagnostics` 拦截（`79 != 0`）。
- **证据位置**：`docs/delta-facade-and-parity/evidence/d0/d0_experiments.txt`（EXP 4 正负对照）。
- **被否的替代方案**：在压测中直接导入子包（无法端到端证明 `@delta` 门面自足）；轮数低于 2,000 或只用真实时间（违反 `R-07` 与确定性要求）。
- **若它错了的返工后果**：若 ≥2,000 轮全算子随机交错暴露子包内存或边界缺陷，进入根因修复并重跑三后端与 `--target all --release`。

## 4. 风险清单

| 编号 | 状态 | 不确定的量 | 依赖它的决定 | 消除方式与分支 |
|---|---|---|---|---|
| `R-01` | `已退休` | `pub using` 重导出 9 子包是否保留方法、枚举匹配、错误与 Trait 实现且 `.mbti` 无泄漏 | `D-01` | 已在立项期由 `evidence/d1/d1_experiments.txt` 与 `evidence/d1/generated_root.mbti` 在全 9 子包零警告三后端 `moon check --deny-warn`、`moon test -v` 与 `--target all --release` 实证通过并退休。 |
| `R-02` | `已退休` | MoonBit 1.0 跨包链式扩展可行性（Trait 点语法 vs `|>` + `#valtype ListChain[T]`） | `D-02` | 已在立项期由 `evidence/d0/d0_experiments.txt` EXP 2B 证伪跨包 Trait 点语法 `[4015]`、由 `evidence/d1/d1_experiments.txt` 实证全 9 子包零警告下 `|>` + `#valtype ListChain[T]`（含 `ListChain[(K, V)]::to_map`）全目标通过并退休。 |
| `R-03` | `已退休` | `source = "src"` 布局下 `README.mbt.md` doctest 是否被 `moon test` 真实执行 | `D-03` | 已在立项期由 `evidence/d0/d0_experiments.txt` EXP 3A/3B 及 `evidence/d1/d1_experiments.txt` 正负对照实证 `src/README.mbt.md -> ../README.mbt.md` 软链在三后端 `moon check --deny-warn`、`moon fmt --check`、`moon test -v`（显式含 `README.mbt.md`）与 `--target all --release` 零警告真实执行（负例 exit 2）并退休。 |
| `R-04` | `已退休` | 2,000 轮复合压测跨 4 目标 `--release` 耗时及 `RetainedDiagnostics` 漏销毁检出能力 | `D-06` | 已在立项期由 EXP 4 实测全 4 目标 `--release` `3.57s`、漏 `dispose` 立即失败（`79 != 0`）并退休。 |
| `R-05` | `已退休` | 逐项核对 `coverage.spec.ts`/`miscellaneous.spec.ts` 及 2,000 轮全算子（含 `QueueScheduler`、未到期定时器取消、`map_with_index` + `group_by` + `create_selection` 随机交错）是否暴露某子包隐藏同步缺口或残留 | `D-05`、`D-06` | 已在 `M-02`（`cycle 2`）经 `evidence/cycle-2/parity_audit.md`（`31/31` 条逐项核对）与 `src/parity_stress_test.mbt`（13 条仅经 `@delta` 的同步回归、9 子包 E2E 流水线与 2,048 轮确定性 Perceus 压测）在独立干净克隆三后端及 `--target all --release` 全绿复验；命中分支 A（零子包隐藏同步缺口、零残留、`pending_count() == 0`），风险退休。 |

## 5. 验收契约

### 契约 `C-01`（对应核心目标 1：统一门面、链式扩展、`.mbti` 与 `README.mbt.md` doctest）

- **类型**：A 类（确定性可执行门禁与契约测试）。
- **人口的权威来源**：根包 `src/`（`src/moon.pkg`、`src/*.mbt`、`src/pkg.generated.mbti`、`src/delta_test.mbt`）、`README.mbt.md` 及其软链 `src/README.mbt.md`，对照 9 个子包 `src/*/pkg.generated.mbti` 公开符号全集。
- **信任基**：MoonBit 1.0 工具链（`moon fmt`、`moon info`、`moon check --deny-warn`、`moon test`）、Node.js 26、仓库门禁 `scripts/ci.sh`、`core` 包 `RetainedDiagnostics`。
- **未知即失败**：任一子包公开类型/Trait/错误/核心算子遗漏重导出、任何编译警告、`.mbti` 漂移、内部实现类型泄漏、`README.mbt.md` 未在 `moon test -v` 中真实运行或任一测试失败，均判失败。
- **残余容忍**：编译警告 `0`、`.mbti` 未提交漂移 `0`、存活节点/边残留 `0`（与 Task 价值判断一致）。
- **资格化方式**：正向运行 `bash scripts/ci.sh`、`moon test -p fluxionlab/delta --target native -v`（核实输出含 `README.mbt.md` doctest 项）及 `moon test --target all --release`；负向对照已在 `d1` 联合实验验证篡改 `README.mbt.md` 断言以 exit `2` 失败且回退 `rx_list_computed` 朴素实现立即报 `3 != 2`（exit `2`），`M-01` 交付时另做 ≥3 组真实代码变异正负对照。
- **`d1` 真实切片运行记录**（`evidence/d1/d1_experiments.txt`、`evidence/d1/generated_root.mbti`）：
  - 结果：全 9 子包 `pub using` 重导出 + `ListChain[(K, V)]::to_map` + 修正后 `rx_list_computed` + `src/README.mbt.md -> ../README.mbt.md` 软链在 `moon fmt --check`、三后端 `moon check --deny-warn`、`moon test -p fluxionlab/delta --target native/js/wasm-gc -v`（显式输出 `README.mbt.md:5`）与 `moon test -p fluxionlab/delta --target all --release` 全部零警告通过 `3/3`（失败 `0`、未知 `0`），生成的 `src/pkg.generated.mbti` 无内部实现类型泄漏。
  - 实测单位成本：`moon check --deny-warn` 三后端合计 `0.55s`；`moon test -p fluxionlab/delta --target all --release` `2.69s`；完整 `bash scripts/ci.sh` 455 测热态 `~1.5s`（干净克隆冷态约 `15s`）；实际核查切片成员 `9` 个子包（`>= 5`）。

### 契约 `C-02`（对应核心目标 2：全栈综合回归与 ≥2,000 轮 Perceus 零泄漏压力门禁）

- **类型**：A 类（确定性可执行门禁与压力测试）。
- **人口的权威来源**：`src/parity_stress_test.mbt`（仅导入 `@delta`）、`/Users/camus/Work/axii/data0/__tests__/coverage.spec.ts` 与 `miscellaneous.spec.ts` 同步项全集（记录于 `parity_audit.md`）、`RetainedDiagnostics` 6 项 `active_*` 计数与 `VirtualClock::pending_count()`。
- **信任基**：同 `C-01`，加 `moon test --target all --release` 全 4 目标优化模式执行环境。
- **未知即失败**：任一同步对照项缺失、任一端到端或 2,000 轮压测断言失败、任一 `active_* != 0`、`VirtualClock::pending_count() != 0` 或非相关选区项下游重算计数 `!= 0`，均判失败。
- **残余容忍**：销毁后存活残留 `0`、挂起定时器泄漏 `0`、非相关项误触发 `0`、编译警告 `0`（与 Task 价值判断一致）。
- **资格化方式**：正向运行 `bash scripts/ci.sh` 与 `moon test --target all --release`；负向对照已在 `d0` EXP 4 验证省略 `scope.dispose()` 立即触发 `79 != 0`（exit `2`），`M-02` 交付时另做 ≥3 组真实代码变异正负对照。
- **`d0` 真实切片运行记录**（`evidence/d0/d0_experiments.txt` EXP 4）：
  - 结果：2,000 轮复合压测切片通过 `4/4` 目标（`wasm`、`wasm-gc`、`js`、`native` `--release`），失败 `0` / 未知 `0`，每 500 轮及终态 `is_clean() == true`、`pending_count() == 0`。
  - 实测单位成本：`native` `2.14s`、`js` `0.40s`、`wasm-gc` `0.32s`、`--target all --release` 合计 `3.57s`（实际处理 2,000 轮循环，单轮中位成本 `< 0.5ms`）。

## 6. 圈计划

### `M-01`（`已完成`）：根包统一对外门面、双轨链式扩展与 `README.mbt.md` 可执行文档（竖切片）

- **可观察结果**：
  1. 根包 `src/` 导入全部 9 个子包，完整重导出全部公开类型、错误、Trait 与自由函数，提供精简便捷构造器（含 `rx_list_computed`）及完整的 `#valtype ListChain[T]` 链式扩展方法；
  2. `src/pkg.generated.mbti` 清晰稳定、无内部实现类型泄漏、经 `moon info && moon fmt` 后零漂移；
  3. `src/delta_test.mbt`（仅导入 `@delta`）全面测试 9 大子包重导出、枚举/错误匹配、自定义 `Clock`/`Scheduler` 实现、`|>` 与 `ListChain` 链式流水线及 $O(|\Delta|)$ 增量计数不退化；
  4. `README.mbt.md` 补齐可执行文档示例并通过 `src/README.mbt.md -> ../README.mbt.md` 软链在全目标及 `--release` 下由 `moon test` 真实编译执行通过。
- **覆盖的 Task 要求**：`R-01`、`R-02`、`R-03`、`R-04`、`R-08`（门面部分）。
- **前置里程碑**：无。
- **验收命令**：
  - `bash scripts/ci.sh`
  - `moon test -p fluxionlab/delta --target native -v`（确认包含 `README.mbt.md` 测试项）
  - `moon test --target all --release`
  - `git -C /Users/camus/Work/axii/data0 diff --stat`（须为空）
- **退休的风险**：无（`R-01`–`R-04` 已在立项期退休）。
- **进度量**：`未完成里程碑数(down)`（初值 `2`，`M-01` 完成后为 `1`）。
- **量反映不了的完成条件**：
  - 9 大子包 `.mbti` 公开类型/错误/Trait/函数全覆盖无遗漏且 `src/pkg.generated.mbti` 无内部实现类型泄漏；
  - `README.mbt.md` 覆盖信号/作用域、集合流水线（`|>` 与 `chain`）、分组与选区、`RxTime` 与 `RetainedDiagnostics` 清理检查，并经负例证实被 `moon test` 执行；
  - `evidence/cycle-1/` 留存 ≥3 组真实代码变异自查正负对照证据。
- **估算圈数及依据**：`1 圈`（引用前序 `delta-relational-selection` 实测均值：工作者 `11.0 分钟/步`、验收者 `4.7 分钟/圈`；本里程碑为薄门面聚合与文档示例，无底层算法风险）。
- **初始步划分**：
  - `M-01-S1`：在 `src/` 完成 9 子包聚合重导出、便捷构造器、`#valtype ListChain[T]`、仅导入 `@delta` 的契约测试 `src/delta_test.mbt`、以及 `README.mbt.md` + `src/README.mbt.md` 软链可执行文档；执行 `moon info && moon fmt`、全量门禁与 ≥3 组变异自查，提交检查点并标 `M-01` 为 `待审`。

### `M-02`（`已完成`）：全栈同步查漏补缺、9 子包端到端复合流水线与 ≥2,000 轮 Perceus 零泄漏压力门禁

- **可观察结果**：
  1. 在 `docs/delta-facade-and-parity/evidence/cycle-2/parity_audit.md` 产出对照 `coverage.spec.ts` 与 `miscellaneous.spec.ts` 的逐项同步语义审计矩阵；
  2. 在 `src/parity_stress_test.mbt`（仅导入 `@delta`）完整实现同步查漏补缺回归测试、串联 `Atom -> RxList -> filter -> map -> group_by -> RxMap -> create_selection -> RxTime` 的多层复合流水线端到端测试（含 $O(1)$ 增量计数、选区 0 误触发、时钟翻转与销毁归零），以及确定性 ≥2,000 轮 Perceus 零泄漏压力测试（含 `QueueScheduler` 延迟合批与未到期定时器取消销毁路径，分阶段及终态断言全部 `active_* == 0`、`pending_count() == 0`）；
  3. 若审计或压测发现某子包隐藏同步缺口，完成最小根因修复且不破坏分层与既有 455 测；全量 `bash scripts/ci.sh` 与 `moon test --target all --release` 零警告通过，`.mbti` 零漂移，`data0` 零修改。
- **覆盖的 Task 要求**：`R-05`、`R-06`、`R-07`、`R-08`（终态全量）。
- **前置里程碑**：`M-01`。
- **验收命令**：
  - `bash scripts/ci.sh`
  - `moon test -p fluxionlab/delta --target native -v`
  - `moon test --target all --release`
  - `git -C /Users/camus/Work/axii/data0 diff --stat`（须为空）
- **退休的风险**：`R-05`。
- **进度量**：承接 `未完成里程碑数(down)`（降至 `0`；验收者在 `M-01` 完成切换 `M-02` 时可按需换量为 `M-02 交付清单剩余项(down)` 初值 `4`：1. `parity_audit.md`、2. 同步回归与 9 子包端到端复合流水线、3. ≥2,000 轮 Perceus 压测、4. ≥3 组变异自查与全目标 `--release` 终态门禁）。
- **量反映不了的完成条件**：
  - `parity_audit.md` 逐项覆盖 `coverage.spec.ts` 与 `miscellaneous.spec.ts` 全部同步项并映射到真实测试名；
  - 端到端复合流水线仅导入 `@delta` 且实际串联 `Atom -> RxList -> filter -> map -> group_by -> RxMap -> create_selection -> RxTime`，含显式闭包执行次数断言；
  - ≥2,000 轮 Perceus 压力测试在 `wasm`、`wasm-gc`、`js`、`native` 及 `--release` 优化模式下全部通过且全部 `active_* == 0`、`pending_count() == 0`；
  - `evidence/cycle-2/` 留存 ≥3 组真实代码变异自查正负对照证据。
- **估算圈数及依据**：`1–2 圈`（主路径 `1 圈`，预留 `1 圈` 缓冲用于应对 `R-05` 可能暴露的子包隐藏边界修复）。
- **初始步划分**：
  - `M-02-S1`：完成 `parity_audit.md` 逐项同步审计、实现 `src/parity_stress_test.mbt` 全栈回归/端到端流水线/≥2,000 轮 Perceus 压测（及必要的子包最小修复）、执行 `bash scripts/ci.sh` 与 `moon test --target all --release` 以及 ≥3 组变异自查，提交检查点并标 `M-02` 为 `待审`。

## 7. 估算与硬预算

- **预计总圈数 `C = 3`**：
  - 依据：前序同仓任务 `delta-relational-selection` 实测单位成本为工作者 `11.0 分钟/步`、验收者 `4.7 分钟/圈`、独立评审 `4.0 分钟/次`、运行期复评率 `0%`（来源：`docs/delta-relational-selection/retro.md`）。本任务含 2 个计划实现圈（`M-01-S1`、`M-02-S1`），另加 1 圈缓冲以覆盖 `R-05` 压测可能触发的修复或复验；下一次估算核对点为 `cycle 1` 验收结束时。
- **硬预算（独立于估算，来自 Task 价值判断）**：
  - 付费验证上限：`0 美元`（来源：Task「价值判断」；当前已用量：`0 美元`）。
  - 时间或圈数硬限额：无（用户未设定硬上限）。
