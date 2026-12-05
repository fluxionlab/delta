# delta 项目画像

## 1. 项目定位

`fluxionlab/delta` 是 FluxionLab 全栈与跨端软件栈的 L0 增量响应式与集合 Patch 代数内核（原 TypeScript 响应式库 `data0` 的 MoonBit 1.0 全新重构版）。它为上层声明式实体关系引擎 `axiom`（原 `interaqt`）、零虚拟 DOM Web 前端框架 `facet`（原 `axii`）、保留模式 2D 场景图引擎 `locus`（原 `axle`）、iOS/Android 编译到原生框架 `basis` 以及可编程浏览器 `cortex` 提供统一的细粒度状态与增量集合底座。

当前架构的核心方向是：**100% 纯 MoonBit 跨后端同构实现（零平台宿主 API 耦合），采用「Arena / SlotMap 整型句柄（`#valtype` ID）+ 显式层级作用域树（`OwnerScope`）」构建无环响应式依赖图**，从物理结构上根除 MoonBit Native 后端（Perceus 非原子引用计数）下的双向引用环内存泄漏，同时在 `native`、`js`、`wasm-gc` 三大编译目标上保证一致的确定性执行语义。

本仓库的权威工程规则为 `docs/agent-project-profile.md`（本文件）以及仓库门禁脚本 `scripts/ci.sh`。

## 2. 功能目标

### 长期产品目标与核心概念

1. **无环生命周期与运行时底座（`Runtime` & `OwnerScope`）**：提供显式的父子层级作用域管理、清理回调注册（`on_cleanup`）与确定性递归销毁（`dispose`），配合内置存活诊断计数（`RetainedDiagnostics`），保证任意动态订阅树销毁后存活节点与依赖边严格归零。
2. **原子信号、派生计算与事务调度（`Atom` / `Computed` / `Effect` / `batch`）**：
   - `Atom[T]`：支持追踪读取（`get`）、无追踪读取（`peek` / `raw`）、相等性短路写入（`set`）、常量包装（`fixed`）与惰性包装（`lazy`）。
   - `Computed[T]`：同时支持**自动依赖追踪重算模式**（含动态分支依赖裁剪、自环检测、无闪烁拓扑脏传播）与**增量修补模式（`PatchableComputed`）**（首次全量建图，后续优先走 `apply_patch` 局部更新，返回不可修补信号时自动回退全量重算）。
   - 副作用与监听原语：`autorun`、`once`、`on_change` 及可嵌套的 `batch` / `EffectSession` 合并通知机制与可注入调度器（`Scheduler`）。
3. **增量响应式集合与关系代数**：
   - **结构化变更协议（`Patch`）**：以代数数据类型精确表达 `ListPatch[T]`（含 `Splice`、`SetAt`、`ReplaceAll`、`Clear`、`Reorder` / `Reposition` / `Swap` 移动区间）、`MapPatch[K, V]` 与 `SetPatch[T]`。
   - **`RxList[T]` 及高阶算子**：支持全部就地变更方法、按索引细粒度依赖追踪与响应式 `length`，以及严格按 Patch 复杂度增量更新的 `map`（含逐项独立子 `OwnerScope`、销毁清理钩子与可选响应式 `index` Atom）、`filter`、`to_sorted`、`slice`、`concat`、`reduce_to_atom`、`find`、`find_index`、`every`、`some`。
   - **`RxMap[K, V]` 与 `RxSet[T]`**：支持细粒度键值追踪、挂靠集合自身作用域的 `keys`/`values`/`entries`/`size`/`to_list` 派生视图（不在调用方临时 `autorun` 清理时被误杀），以及 `union`、`intersection`、`difference`、`symmetric_difference`、`is_subset_of`、`is_superset_of`、`is_disjoint_from` 全套增量集合代数。
   - **跨集合关系与选区原语**：`group_by`（`RxList[T] -> RxMap[K, RxList[T]]`）、`index_by` / `to_map`、`to_set`，以及单选/多选 `O(1)` 精准局部触发且支持源列表删除自动重置的 `create_selection` 与 `create_index_key_selection`。
   - **线性时间不等式响应式解析（`RxTime`）**：通过可注入 `Clock` Trait 支持 `add`/`sub`/`mul`/`div` 线性化简（$c \cdot t + k$），精确计算下一次布尔翻转时刻并单次定时触发，无需轮询。

### 明确的非目标（首期边界）

- 不直接绑定浏览器 DOM、`window.setTimeout`、Node.js 事件循环或特定操作系统原生线程 API；所有时钟与异步微任务调度一律经可注入 Trait 提供默认同步/测试虚拟实现。
- 首期不纳入原 `data0` 中依赖 JS `Promise` / `Generator` 的异步 `Computed` 与 `AsyncRxSlice`（后续单独立项对接 `moonbitlang/async`）。
- 不支持跨 OS 线程直接共享同一个 `Runtime` 或响应式句柄（遵循 MoonBit Native 非原子引用计数边界，多线程场景下每线程独立持有各自 `Runtime`）。

## 3. 技术目标

1. **Perceus 零泄漏保证**：禁止在 `Atom`、`Computed`、`Effect`、集合实例之间建立双向对象强引用闭环；所有图拓扑边必须以 `#valtype` 整型 ID 存储于 Arena 槽位表中，并通过 `RetainedDiagnostics` 自动化门禁验证销毁后零残留。
2. **严格的增量时间复杂度**：所有声称增量更新的集合算子与 `create_selection`，在单元素增删改或单选切换时，下游逐项映射/派生闭包的执行次数必须与变更规模 $O(|\Delta|)$ 成正比，严禁以全量重算 $O(N)$ 冒充增量实现；每类算子必须有显式的执行计数断言测试。
3. **三后端一等公民全绿**：全部源码与测试必须在 MoonBit `--target native`、`--target js`、`--target wasm-gc` 三个后端下编译零警告且测试 100% 通过。
4. **演进阶段态度**：本项目处于全新构建期，无历史兼容负担；优先保证 API 正交性、类型安全性与代码精简度，不保留废弃别名或绕路垫片。

## 4. 代码职责

为支持多模块并行演进且避免 MoonBit 包级 `moon.pkg` 与 `pkg.generated.mbti` 合并冲突，仓库按单向分层子包组织：

- `moon.mod`：模块元数据（模块名 `fluxionlab/delta`）。
- `src/core/`（`fluxionlab/delta/core`）：Arena 槽位表、`OwnerScope`、`Atom`、`Computed`、`Effect`（`autorun`/`once`/`on_change`）、`batch` 会话、`Scheduler` 接口与 `RetainedDiagnostics`。最底层包，不依赖仓库内任何其它子包。
- `src/patch/`（`fluxionlab/delta/patch`）：`ListPatch`、`MapPatch`、`SetPatch`、`ReorderInfo` 代数数据类型与 `PatchableComputed` 协议底座；仅依赖 `src/core`。
- `src/list/`（`fluxionlab/delta/list`）：`RxList[T]` 容器本体、全部就地变更方法、按索引依赖追踪与基础读取方法；仅依赖 `src/core`、`src/patch`。
- `src/list_ops/`（`fluxionlab/delta/list_ops`）：`RxList` 单集合增量算子（`map`、`filter`、`to_sorted`、`slice`、`concat`、`reduce_to_atom`、`find`、`find_index`、`every`、`some`）；仅依赖 `src/core`、`src/patch`、`src/list`。
- `src/map/`（`fluxionlab/delta/map`）与 `src/set/`（`fluxionlab/delta/set`）：`RxMap[K, V]`、`RxSet[T]` 本体及集合代数算子；仅依赖 `src/core`、`src/patch`、`src/list`。
- `src/time/`（`fluxionlab/delta/time`）：`Clock` Trait、确定性 `VirtualClock` 与 `RxTime` 线性时间解析引擎；仅依赖 `src/core`。
- `src/relational/` 与 `src/selection/`：跨集合关系算子（`group_by`、`index_by`、`to_map`、`to_set`）及选区管理（`create_selection`、`create_index_key_selection`）；依赖 `core`、`patch`、`list`、`map`、`set`。
- `src/`（根包 `fluxionlab/delta`）：轻量统一门面（Facade），重导出子包核心公开类型与构造器，不放置底层状态算法实现。
- `scripts/ci.sh`：统一本地门禁入口。
- `docs/`：项目画像及各任务设计、评审、验收与运行记录；`prompt/`：队列文档、runner 脚本与会话启动器。

**禁止事项**：严禁跨层反向依赖（例如在 `src/core/` 中引用 `src/list/`），严禁并行分支越界修改非本任务归属子包目录下的源码或 `.mbti` 文件。

## 5. 编码与修改原则

1. **根因修复原则**：遇到脏传播顺序错误、重复计算、索引错位或销毁残留时，必须在 Arena 状态机与 Patch 索引映射算法层面定位根因，不得通过“兜底触发全量重算”或吞掉边界条件绕过。
2. **生成文件纪律**：各包下的 `pkg.generated.mbti` 是由 `moon info` 生成的包公开接口契约文件，纳入 Git 跟踪但严禁手工编辑。任何源码修改后必须执行 `moon info && moon fmt`，保证工作区无格式或接口摘要漂移。
3. **MoonBit 类型与内存铁律**：公开函数与顶层绑定必须写明完整类型签名；内部句柄（如 `SignalId`、`ScopeId`、`EdgeId`）优先使用 `#valtype` 包装整型；由于 MoonBit 无无标签联合类型，原 TS 中的多态参数（如 `RxTime` 接收常量、`Atom` 或另一个 `RxTime`）应通过清晰的枚举变体、Trait 约束或语义明确的具名构造/方法表达。
4. **外部参考只读纪律**：原版 `/Users/camus/Work/axii/data0` 仅作为行为语义与边界用例的只读对照源，绝对不得修改该目录下的任何文件，也不得照搬其依赖 JS `Proxy`、`WeakMap` 或双向对象引用的内部实现。

## 6. 调研入口

- **本仓库权威规范**：`docs/agent-project-profile.md`（架构分层、内存约束与门禁标准）。
- **原版 `data0` 行为参考源码（严格只读）**：`/Users/camus/Work/axii/data0/src/`
  - `atom.ts`、`computed.ts`、`reactiveEffect.ts`、`notify.ts`、`common.ts`、`manualCleanup.ts`、`retainedDiagnostics.ts`：核对原子读写、相等短路、自动追踪、Patch 双阶段重算、Effect 会话合并及诊断计数语义。
  - `RxList.ts`：核对 `splice`/`reorder`/`reposition`/`swap`/`sortSelf` 的移动区间计算，以及 `map`/`filter`/`toSorted`/`findIndex`/`groupBy`/`indexBy`/`createSelection` 的增量 Patch 处理逻辑。
  - `RxMap.ts`、`RxSet.ts`、`RxTime.ts`：核对键值派生视图生命周期、集合代数增量规则与线性时间不等式求解边界（含浮点阈值偏移处理）。
- **原版 `data0` 行为规格测试集（严格只读）**：`/Users/camus/Work/axii/data0/__tests__/`（重点对照 `atom.spec.ts`、`computed.spec.ts`、`rxList.spec.ts`、`rxMap.spec.ts`、`rxSet.spec.ts`、`createSelection.spec.ts`、`rxTime.spec.ts`、`coverage.spec.ts`）。
- **本仓库源码与测试**：`src/**` 下各子包及对应的 `*_test.mbt`（黑盒契约与 `inspect` 快照测试）和 `*_wbtest.mbt`（包内白盒不变量测试）。

## 7. 测试与运行环境

- **工具链环境要求**：执行任何构建或测试命令前，确保 `PATH` 包含 MoonBit 工具链与 Node.js 26：
  ```bash
  export PATH="$HOME/.moon/bin:/Users/camus/.nvm/versions/node/v26.11.1/bin:$PATH"
  ```
- **项目标准门禁命令（可作为 A 类验收契约）**：
  ```bash
  bash scripts/ci.sh
  ```
  `scripts/ci.sh` 依次强制检查：
  1. `moon fmt --check`（代码格式零偏差）；
  2. `moon info` 后 `git diff --exit-code -- '*.mbti'`（包公开接口摘要零未提交漂移）；
  3. `moon check --deny-warn`（静态类型与穷尽匹配检查零警告）；
  4. `moon test --target native`（Native 后端全量测试通过，含 Perceus 作用域销毁零残留断言）；
  5. `moon test --target js`（JavaScript 后端全量测试通过）；
  6. `moon test --target wasm-gc`（WasmGC 后端全量测试通过）。
- **测试层级划分**：
  - 包内白盒测试（`*_wbtest.mbt`）：直接检验 Arena 槽位回收、依赖邻接表清理与内部状态转换。
  - 公开契约测试（`*_test.mbt`）：验证对外 API 行为、增量算子的重算计数不变量（证明 $O(|\Delta|)$ 增量性）及多算子链式组合一致性。
- **外部资源与并发说明**：全部测试均为纯内存确定性计算（`RxTime` 使用注入式 `VirtualClock` 推进时间），无需网络、数据库、浏览器进程或机器级端口锁，支持多个 Git worktree 完全并行独立运行 `bash scripts/ci.sh`。
- **既有失败处置**：新任务或新步骤启动时先运行 `bash scripts/ci.sh` 建立基线；若基线存在失败，先核实是否由 `origin/main` 引入并在运行记录登记证据，严禁注释测试、放宽 `--deny-warn` 或绕过三后端任一目标的测试门禁。
