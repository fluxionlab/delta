# 任务

status: 进行中

会话后端：Antigravity（独立顶层会话；编排任务内部子角色使用 Antigravity 原生 `invoke_subagent` 隔离执行）
会话启动：`/Users/camus/Work/fluxionlab/delta/prompt/skill/new-antigravity-session.md`（执行 `bash /Users/camus/Work/fluxionlab/delta/prompt/skill/new_antigravity_session.sh -w <执行目录> --model gemini-4-neon-high "<prompt>"`）
会话启动参数：`-w /Users/camus/Work/fluxionlab/delta --model gemini-4-neon-high`
主仓库根：`/Users/camus/Work/fluxionlab/delta`
hub：`/Users/camus/Work/fluxionlab`（主仓库根的上一级；隔离 worktree 建在 `<hub>/<任务名>`）
并发上限：3（同时处于`修复中`的行数上限）
模型放置（编排项）：主 agent Gemini 4 Neon / High；独立评审 Gemini 4 Neon / High；工作者 Gemini 4 Neon / High；验收者 Gemini 4 Neon / High

我们在全局有生成任务的 skill，它们能自动启动新 session，用主从编排或循环的方式解决问题。每个任务一次只处理一个问题；本文按`依赖`列与`并发上限`同时运行多个互不依赖的任务，`隔离`=`worktree` 的任务各在自己的 worktree 与分支上运行，完成时由任务自己合入 main。队列项分三类：`编排`项派发一个主从编排任务（新 session 生成任务文件并作为主 agent 运行到终态，终态后接力回本文）；`循环`项派发单个循环任务；`并列`项派发一个并行批次（由新 session 建立并行监督，汇合完成后接力回本文）。

你的任务是：检查一次本文「队列」表，并按下面的分支执行。处理完即结束，不要向用户提问。

你只做队列调度、改本文「队列」表中的状态、按「建立 worktree」与「收尾 worktree」执行 git 命令、在完成时提交并推送改动、按模板启动新 session。不要自己调用任务生成 skill，不要自己当主 agent，不要自己建立并行监督或执行汇合，不要自己执行 Task 1，不要自己修复代码。不要修改来源文档。不要改写队列项的范围或正文。

## 分支

0. 在主仓库根执行 `git pull --ff-only`，然后读本文「队列」表。本文的每次改动在标记后立即提交并推送；推送被拒绝时 `git pull --ff-only`，从第 0 步重新执行一次。

1. 如果本文开头 status 为`已解除`或`已完成`，直接结束，不启动新 session。

2. 如果全部任务都已经结束（没有`未修复`也没有`修复中`）：将本文开头 status 改为`已完成`，直接结束。

3. 对每一个`修复中`的任务，按该行`类型`检查进度：`编排`项与`循环`项读任务方案文档 `<执行目录>/docs/${任务名}/${任务名}.md`，按 3.1–3.3 执行；`并列`项读并列文档 `prompt/${任务名}.md`，按 3.4–3.6 执行。`执行目录`由该行`隔离`列决定：`main` 为主仓库根，`worktree` 为 `/Users/camus/Work/fluxionlab/${任务名}`。

   3.1. 如果 status 为`已完成`：`隔离`=`worktree` 时先按「收尾 worktree」执行；收尾成立后（或`隔离`=`main`）将该行状态改为`已修复`，提交并推送。收尾不成立时该行保持`修复中`，在结束前报告。

   3.2. 如果 status 为`停止尝试`、`不可实现`或`协议失败`：将该行状态改为`已终止`，提交并推送。worktree 与分支保留给用户，本文不处理。

   3.3. 如果没有该文件，或 status 为`立项中`或`实现中`：该行不动。

   3.4. 如果 status 为`已完成`：将该行状态改为`已修复`，提交并推送。

   3.5. 如果 status 为`部分完成`或`已解除`：将该行状态改为`已终止`，提交并推送。汇合残留的 worktree 与分支保留给用户，本文不处理。

   3.6. 如果没有该文件，或 status 为`进行中`或`汇合中`：该行不动。

4. 当`修复中`的行数少于`并发上限`时派发：按优先级（相同则取表中更靠前的一行）选取一个`未修复`、且`依赖`列中每个 id 的状态都为`已修复`（`依赖`为`无`视为满足）的任务；`隔离`=`main` 的行只在没有其它`隔离`=`main` 的`修复中`行时可派发；先把该行状态改为`修复中`并提交推送；`隔离`=`worktree` 时按「建立 worktree」执行；再按该行`类型`选模板作为 prompt：`编排`用「编排派发模板」，`循环`用「循环派发模板」，`并列`用「并列派发模板」。把模板中的`${任务名}`换成该行的任务名、`${范围}`换成该行范围的原文、`${执行目录}`换成该行的执行目录；`隔离`=`worktree` 的`编排`项保留模板第 6 条，其它情况删去第 6 条。用「会话启动」中的方法启动新 session（必须执行 `new_antigravity_session.sh` 创建独立顶层会话，不得用当前会话的 `invoke_subagent` 代替），启动参数为「会话启动参数」中的参数并把 `-w` 改为该行的执行目录，prompt 为填好的模板。重复本步直到`修复中`的行数达到`并发上限`或没有可派发的任务。`依赖`中含`已终止`任务的行不可派发，在结束前报告。

5. 结束前报告：本轮改动的行、启动的 session、因依赖未满足或收尾不成立而未处理的行。本轮没有任何改动时只报告一句。

## 建立 worktree

在主仓库根执行；`git status --porcelain` 非空时先 `git add -A && git commit -m "queue: 派发前提交"` 并推送。

```bash
git worktree add -b ${任务名} /Users/camus/Work/fluxionlab/${任务名} main
```

## 收尾 worktree

在主仓库根执行。成立条件：`git fetch origin && git merge-base --is-ancestor ${任务名} origin/main` 退出 0（任务的分支已合入 main）。成立时：

```bash
git worktree remove /Users/camus/Work/fluxionlab/${任务名}
git branch -d ${任务名}
git push origin --delete ${任务名}
```

不成立时不执行任何删除，该行保持`修复中`。

## 编排派发模板

```
生成主从编排任务并执行：
使用全局 skill orchestrated-task 生成任务文件，然后在本 session 里作为主 agent 执行它。需求：${范围}，以其中描述的事项为任务需求。

注意：
1. 一定使用 ${任务名} 作为任务 slug（任务文件 docs/${任务名}/${任务名}-task.md）。范围中的「本文」指队列文档 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md`。
2. 模型放置：主 agent Gemini 4 Neon / High；独立评审 Gemini 4 Neon / High；工作者 Gemini 4 Neon / High；验收者 Gemini 4 Neon / High。在 Antigravity 内派发子角色时使用 `invoke_subagent`（`TypeName: "self"`, `Model: "inherit"`）继承主会话模型，并用 `send_message` 实现同一步续用与双工问答。
3. 本任务属于队列 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md`。生成任务文件时，在「任务」一节的「任务特定说明」里写入下面这段接力条款（原文），并在 retro.md 的运行标题之后重复一次：「本任务属于队列 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md`。主 agent 在任何终止出口（状态头 status 为 已完成、停止尝试、不可实现 或 协议失败）向用户报告之后，使用 `/Users/camus/Work/fluxionlab/delta/prompt/skill/new-antigravity-session.md` 中的方法启动一个新的 chat（执行 `bash /Users/camus/Work/fluxionlab/delta/prompt/skill/new_antigravity_session.sh -w /Users/camus/Work/fluxionlab/delta --model gemini-4-neon-high "Please execute /Users/camus/Work/fluxionlab/delta/prompt/delta.md"`），只要启动并确认输出 conversationId 就可以结束，不要自己执行队列文档。主会话中断后恢复的主 agent 到终态时同样执行本条。」
4. 生成后不要停下等待用户：立即按任务文件「主 agent」段的「首次进入」开始立项，并全程作为主 agent 运行到终态，终态后按第 3 条接力。若 docs/${任务名}/${任务名}-task.md 已经存在（上一个主会话中断），不要重新生成，按「主会话中断后的恢复」继续。
5. 生成阶段无法完成（准入分类或价值判断写不出、前置资源不满足等需要用户决定的情况）时不要向用户提问：把原因写进 docs/${任务名}/retro.md（目录不存在则创建；不要写任务文件和方案文档），到队列文档 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md`「队列」表中把任务名为 ${任务名} 的一行状态改为`已终止`，提交并推送改动，然后用第 3 条的方法启动 `Please execute /Users/camus/Work/fluxionlab/delta/prompt/delta.md`，启动即结束。重新派发时沿用同一 slug 与目录（只留下 retro.md、没有任务文件的目录不算已有任务），不改用 -v2 等新 slug。
6. 本任务在隔离 worktree `${执行目录}`（分支 `${任务名}`，从 main 切出）上执行，不直接推送 main：检查点提交推送到 `origin ${任务名}`。生成任务文件时把本条写进「任务特定说明」，并把「合入 main」作为最后一个里程碑的完成条件：工作者把最新 `origin/main` 合并进分支（`git merge origin/main`，不用 rebase；冲突按仓库规则解决），本地全量门禁 `bash scripts/ci.sh` 通过后推送分支，执行 `gh pr create --fill` 并 `gh pr merge --merge`（本地研发阶段合入条件以本机 `bash scripts/ci.sh` 全绿为准，不阻塞等待远程云端 runner）；验收者在 `origin/main` 的干净克隆上运行 `bash scripts/ci.sh` 独立核验该里程碑。终态之后、接力之前，主 agent 把终态的记录提交同步到 main：`git fetch origin && git merge --no-edit origin/main && git push origin HEAD:main`（须确认产品代码已由 PR 合入，分支领先 main 的只有 `docs/${任务名}/` 记录提交）。队列文档本身只在主仓库根 `/Users/camus/Work/fluxionlab/delta` 改动，不在本 worktree 改动。
```

## 循环派发模板

```
生成循环任务：
${范围}，深度求证其中指出的所有问题，如果问题存在就进行修复。

注意：
1. 一定使用 ${任务名} 作为任务名.
2. 启动新 session 的部分使用 `/Users/camus/Work/fluxionlab/delta/prompt/skill/new-antigravity-session.md` 的版本（参数 `-w <目录> --model gemini-4-neon-high`）.
3. 如果正常生成任务，完成后应该直接启动新 session 执行 Task 1.
4. 本循环任务属于队列 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md`。生成任务文件时必须把该路径写入任务文件头部 `queue:` 字段，并把所有终止出口写成启动 `Please execute /Users/camus/Work/fluxionlab/delta/prompt/delta.md`（不要写成「终止，不启动新的 chat」）。
```

## 并列派发模板

```
建立并行监督（队列内嵌模式）：
使用全局 skill parallel-supervisor 的队列内嵌模式建立并行监督。${范围}，按该正文小节中的子项表建立，不要重新拆分、不要合并子项，也不要重新判定改动面。

注意：
1. 一定使用 ${任务名} 作为监督名，并列文档为 prompt/${任务名}.md。范围中的「本文」指队列文档 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md`。
2. 本批次属于队列 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md`：建立时必须把 `queue: /Users/camus/Work/fluxionlab/delta/prompt/delta.md` 写入并列文档头部，汇合终止句写成启动 `Please execute /Users/camus/Work/fluxionlab/delta/prompt/delta.md`；队列接力使用 `/Users/camus/Work/fluxionlab/delta/prompt/skill/new-antigravity-session.md`，启动参数 `-w /Users/camus/Work/fluxionlab/delta --model gemini-4-neon-high`。
3. 全部扇出即完成，不要等待，不要自己执行 Task 1，也不要自己执行「分支」或「汇合」一节。
```

## 队列

来源：对照本机原版 TypeScript 响应式库 `/Users/camus/Work/axii/data0/src/` 与 `/Users/camus/Work/axii/data0/__tests__/`（只读语义参考），按 `docs/agent-project-profile.md` 架构规范在 MoonBit 1.0 下重写 `fluxionlab/delta` 同步全集（Arena + `OwnerScope` 无环内核、`Atom`/`Computed`/`Effect`/`batch`、`RxList` 全套就地原语与高阶增量算子、`RxMap`/`RxSet` 及集合代数、跨集合关系算子与 `create_selection`、可注入时钟 `RxTime` 及统一顶层门面）。异步 `Promise` 版 `Computed` 与 `AsyncRxSlice` 不在首期队列内。

| id | 优先级 | 状态 | 类型 | 任务名 | 依赖 | 隔离 | 范围 |
|---|---|---|---|---|---|---|---|
| Q-01 | P0 | 已修复 | 编排 | delta-core-kernel | 无 | main | 阅读本文 Q-01 正文 |
| Q-02 | P0 | 已修复 | 编排 | delta-patch-and-list | Q-01 | main | 阅读本文 Q-02 正文 |
| Q-03 | P0 | 已修复 | 编排 | delta-list-operators | Q-02 | worktree | 阅读本文 Q-03 正文 |
| Q-04 | P0 | 已修复 | 编排 | delta-map-and-set | Q-02 | worktree | 阅读本文 Q-04 正文 |
| Q-05 | P0 | 已修复 | 编排 | delta-rx-time | Q-02 | worktree | 阅读本文 Q-05 正文 |
| Q-06 | P0 | 未修复 | 编排 | delta-relational-selection | Q-03, Q-04 | main | 阅读本文 Q-06 正文 |
| Q-07 | P0 | 未修复 | 编排 | delta-facade-and-parity | Q-05, Q-06 | main | 阅读本文 Q-07 正文 |

### 各项共同约定

每一项正文均以本节为共同前提与默认价值判断；各项正文只补充该项特有的目标、包边界与验收约束。

- **权威画像与环境**：`docs/agent-project-profile.md` 已在仓库就绪（生成编排任务时直接嵌入，无需停下等待人工确认画像）。执行任何 shell 命令前设置 `export PATH="$HOME/.moon/bin:/Users/camus/.nvm/versions/node/v26.11.1/bin:$PATH"`；前置资源 `moon`（v1.0.0-rc1）、`node`（v26）、`gh` 均已就绪。
- **只读外部参考**：`/Users/camus/Work/axii/data0/src/` 与 `/Users/camus/Work/axii/data0/__tests__/` 仅作行为语义与边界用例只读参考，严禁对其任何文件做写操作，严禁照搬依赖 JS `WeakMap` / `Proxy` / 对象双向强引用的内部实现。
- **统一门禁（A 类可执行契约基础）**：每个工作步检查点与里程碑验收均须通过 `bash scripts/ci.sh`（覆盖 `moon fmt --check`、`.mbti` 接口零未提交漂移、`moon check --deny-warn` 以及 `native` / `js` / `wasm-gc` 三后端测试全绿）。
- **准入分类与价值判断通用口径**：
  - 核心目标均通过仓库内确定性测试套件与 `bash scripts/ci.sh` 判定（A 类）；对于涉及“无循环引用残留”或“增量复杂度 $O(|\Delta|)$”的要求，统一通过 `RetainedDiagnostics` 精确存活计数断言与算子闭包执行次数计数器在三后端实测验证，残余容忍为 `0`（不允许销毁后残留任何未回收节点或依赖边）。
  - 付费验证上限：`0 美元`（纯本地内存确定性计算，不调用任何付费外部服务）。
  - 范围判定：本任务指定子包目录以外的发现或后续模块需求登记在任务设计或 `retro.md` 风险项，不越界修改非归属子包文件（防止并行 worktree 产生 `.mbti` 或源码合并冲突）。
  - 降级分支：核心目标与三后端零警告门禁无降级分支；个别受静态类型限制无法保留 TS 原版重载签名的辅助糖函数，允许拆分为语义明确的具名构造器或方法（如区分静态值与 `Atom` 入参）并在设计决定中登记理由。

### Q-01 正文

目标：
1. 在 `src/core/`（包路径 `fluxionlab/delta/core`）建成基于 Arena / SlotMap 整型句柄（`#valtype` 封装 `ScopeId`、`SignalId`、`EffectId`，彻底杜绝双向对象强引用闭环）的响应式内核：包含 `Runtime`、父子层级 `OwnerScope`（支持 `with_scope`、`on_cleanup`、幂等递归 `dispose`）以及 `RetainedDiagnostics`（实时统计当前存活的 Scope、Atom、Computed、Effect 与依赖边数量）。
2. 在 `src/core/` 完整实现原子与派生响应式原语，行为对齐 `/Users/camus/Work/axii/data0/src/atom.ts`、`computed.ts`、`reactiveEffect.ts`、`notify.ts`、`common.ts` 的同步核心：
   - `Atom[T]`：`new`、`get`（自动追踪）、`peek`/`raw`（无追踪读取）、`set`（基于 `Eq` 或自定义判等的相等性短路）、`fixed`、`lazy`。
   - `Computed[T]`：自动依赖收集、动态条件分支下的过期依赖自动裁剪、读取自身自环检测报错、菱形依赖下的无闪烁（Glitch-free）拓扑脏传播，以及重算前触发 `on_cleanup`。
   - 副作用与会话控制：`autorun`、`once`、`on_change`、`untrack`、支持任意嵌套层级的 `batch`（合并同轮多次写入，会话退出时统一消化 Effect）及可注入的 `Scheduler` 钩子。
3. 对照 `/Users/camus/Work/axii/data0/__tests__/atom.spec.ts`、`computed.spec.ts`、`common.spec.ts` 建立覆盖菱形依赖、嵌套 `autorun` 子作用域自动重建与销毁、动态依赖切换、嵌套 `batch` 及销毁零残留（`dispose` 后 `RetainedDiagnostics` 全项归零）的白盒与黑盒测试，三后端 `bash scripts/ci.sh` 全绿。
边界：只在 `src/core/` 新增与修改代码（不动根包 `src/delta.mbt`）；不包含集合类型（Q-02）与时间模块（Q-05）。
验收约束：`bash scripts/ci.sh` 在 `native`、`js`、`wasm-gc` 全绿；构造含不少于 100 个动态嵌套 `Computed`/`autorun` 的依赖图并在根 `OwnerScope::dispose` 后断言存活节点数与存活边数均为 `0`。
价值判断：A 类确定性契约；销毁残留容忍 `0`；付费上限 `0 美元`。

### Q-02 正文

目标：
1. 在 `src/patch/`（包路径 `fluxionlab/delta/patch`）定义全库统一的强类型代数数据类型 Patch 协议与双阶段增量派生底座：
   - `ListPatch[T]`（完整覆盖 `Splice`、`SetAt`、`ReplaceAll`、`Clear` 以及携带受影响最小/最大索引区间的 `Reorder` / `Reposition` / `Swap`）、`MapPatch[K, V]`（`Add`、`Update`、`Delete`、`Replace`、`Clear`）、`SetPatch[T]`（`Add`、`Delete`、`Replace`）。
   - `PatchableComputed` 增量计算协议：对齐原 `data0` 的全量建图阶段（`FULL_RECOMPUTE_PHASE`）与增量修补阶段（`PATCH_PHASE`）——上游发射结构化 Patch 列表时优先调用下游 `apply_patch`；当 `apply_patch` 返回需回退标志或显式强制重算时，自动切换回全量重算并重建依赖。
2. 在 `src/list/`（包路径 `fluxionlab/delta/list`）实现 `RxList[T]` 容器本体与全部就地变更及细粒度读取原语（对照 `/Users/camus/Work/axii/data0/src/RxList.ts` 前半部）：
   - 构造器（由初始数组创建可变源列表，或由 `PatchableComputed` 驱动创建只读派生列表，派生视图内部状态挂靠所属 `OwnerScope`）。
   - 就地变更方法：`push`、`pop`、`shift`、`unshift`、`splice`、`set`、`replace_data`、`clear`、`reorder`、`reposition`、`swap`、`sort_self`，每次变更精确产出对应的 `ListPatch[T]` 并纳入 `batch` 会话。
   - 细粒度追踪读取：`at(index)`（按具体索引槽位追踪而非全表追踪）、响应式 `length() -> Atom[Int]`、无显式索引监听时的追加/清空快路径优化、`each`、`to_array`、`on_change` Patch 监听。
边界：只新增和修改 `src/patch/` 与 `src/list/`；不实现 `map`/`filter` 等高阶派生算子（留归 Q-03），不修改 `src/core/`（若发现 `src/core/` 缺少必要内部钩子，仅允许在不破坏既有接口与测试的前提下最小补充并在决策中登记）。
验收约束：`bash scripts/ci.sh` 三后端全绿；覆盖 `splice`/`reorder`/`reposition`/`swap`/`sort_self` 全部边界索引、按索引精准触发（修改索引 3 不触发仅读取索引 0 的 `Computed`）及 `OwnerScope` 销毁零残留测试。
价值判断：A 类确定性契约；销毁残留容忍 `0`；付费上限 `0 美元`。

### Q-03 正文

目标：
1. 在独立子包 `src/list_ops/`（包路径 `fluxionlab/delta/list_ops`）实现 `RxList[T]` 的列表到列表增量派生算子，严格基于 `ListPatch[T]` 增量更新（禁止退化为全表重建）：
   - `map` 与 `map_with_index`：为每个列表元素维护独立的子 `OwnerScope` 与 `on_cleanup` 回收钩子；当源列表发生 `splice` 插入/删除时仅对新增元素执行映射闭包并精确销毁被删元素的子作用域；发生 `reorder`/`reposition`/`swap` 时复用既有映射结果并仅更新受移动区间影响的响应式索引 `Atom[Int]`（对齐 `data0` `RxList.map` 的 `atomIndexes` 与 `skipItemEffect` 语义）。
   - `filter`、`to_sorted`（二分查找增量插入/移除/重排）、`slice`、`concat`：完整处理上游 `Splice`、`SetAt`、`Reorder`、`Clear`、`ReplaceAll` 各类 Patch。
2. 在 `src/list_ops/` 实现列表到标量 `Atom` 的增量聚合与查找算子：`reduce_to_atom`（追加快路径增量折叠，删除或乱序时按协议回退重算）、`find`、`find_index`（维护命中位置与候选监听，按变更位置局部重搜）、`every`、`some`。
3. 对照 `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts` 中对应算子用例建立完整测试，并对每个算子断言映射/谓词闭包的真实调用次数（例如在 100 项 `RxList` 上 `push` 1 项，`map` 与 `filter` 闭包仅新增调用 1 次）。
边界（并行 worktree 强隔离）：**只允许新建与修改 `src/list_ops/` 及 `docs/delta-list-operators/`**；严禁修改 `src/core/`、`src/patch/`、`src/list/`、`src/moon.pkg` 或仓库根级共享文件，确保与并行运行的 Q-04、Q-05 合并时零冲突。`group_by`、`index_by`、`to_map`、`to_set`、`create_selection` 留归 Q-06。
验收约束：`bash scripts/ci.sh` 三后端全绿；所有算子具备 $O(|\Delta|)$ 调用次数断言与元素移除后子 `OwnerScope` 零残留断言；完成 PR 合入 `main` 并在干净克隆核验通过。
价值判断：A 类确定性契约；伪增量全量重算容忍 `0`、销毁残留容忍 `0`；付费上限 `0 美元`。

### Q-04 正文

目标：
1. 在独立子包 `src/map/`（包路径 `fluxionlab/delta/map`）实现 `RxMap[K, V]`（对齐 `/Users/camus/Work/axii/data0/src/RxMap.ts`）：
   - 支持 `new`、派生构造、`set`（相等值短路，区分新增键 `Add` 与已有键更新 `Update`）、`delete`、`clear`、`replace`、细粒度单键追踪 `get(key)`、全表迭代追踪 `each` / `to_array`。
   - 增量派生元数据视图：`keys() -> RxList[K]`、`values() -> RxList[V]`、`entries() -> RxList[(K, V)]`、`size() -> Atom[Int]`。**根因改进**：将这些固有派生视图绑定在 `RxMap` 自身的 `OwnerScope` 上按需惰性初始化，彻底解决原 TS `data0` 中在临时 `autorun` 内首次读取它们会导致随 `autorun` 重跑被误销毁的历史缺陷，并写专门回归测试证明。
2. 在独立子包 `src/set/`（包路径 `fluxionlab/delta/set`）实现 `RxSet[T]` 及全套增量集合代数（对齐 `/Users/camus/Work/axii/data0/src/RxSet.ts`）：
   - 基础操作：`new`、`add`、`delete`、`clear`、`replace`、`has(v) -> Atom[Bool]`、`size() -> Atom[Int]`、`to_list() -> RxList[T]`、`to_array`、`each`。
   - 增量集合代数算子（全部走 `SetPatch` 局部增删，不重新遍历全集）：`union`、`intersection`、`difference`、`symmetric_difference`，以及响应式布尔关系断言 `is_subset_of`、`is_superset_of`、`is_disjoint_from`。
边界（并行 worktree 强隔离）：**只允许新建与修改 `src/map/`、`src/set/` 及 `docs/delta-map-and-set/`**；严禁修改 `src/core/`、`src/patch/`、`src/list/`、`src/moon.pkg` 或其它子包，确保与并行运行的 Q-03、Q-05 合并零冲突。
验收约束：对照 `rxMap.spec.ts` 与 `rxSet.spec.ts` 建立契约测试，`bash scripts/ci.sh` 三后端全绿；验证单键 `set` 仅唤醒监听该键的 `Computed`、集合代数单元素增删仅增量触发对应变更、销毁 `OwnerScope` 零残留；完成 PR 合入 `main` 并在干净克隆核验通过。
价值判断：A 类确定性契约；销毁残留容忍 `0`；付费上限 `0 美元`。

### Q-05 正文

目标：
1. 在独立子包 `src/time/`（包路径 `fluxionlab/delta/time`）定义平台无关的 `Clock` Trait（提供 `now_ms() -> Double` 或 `Int64`、单次定时注册/取消与周期定时注册/取消接口）及纯内存确定性 `VirtualClock` 实现（支持 `advance_by`、`advance_to`、精确按到期时间戳排序触发回调，无需真实线程休眠）。
2. 对照 `/Users/camus/Work/axii/data0/src/RxTime.ts` 与 `__tests__/rxTime.spec.ts`，在 `src/time/` 实现 `RxTime` 线性时间响应式引擎：
   - 支持对常量、`Atom` 响应式数值或嵌套 `RxTime` 进行 `add`、`sub`、`mul`、`div` 组合，并通过 `simplify()` 化简为标准线性形式 $c \cdot t + k$（同时自动追踪表达式中引用的全部 `Atom`）。
   - 实现 `resolve`、`gt`、`lt`、`eq` 返回 `Atom[Bool]`：当上游 `Atom` 参数变化时立即重算当前布尔值、取消旧定时器并精确计算唯一翻转阈值时刻 $t_{\text{flip}} = -k / c$，仅在未来存在翻转点时注册单次边界定时器（保留原版阈值正向微偏移保护，杜绝临界时刻抖动），全程零轮询。
   - 实现周期订阅 `subscribe(interval)`，并将所有定时器取消钩子自动注册到当前 `OwnerScope` 的 `on_cleanup` 中，保证作用域销毁时自动清理全部挂起定时器。
边界（并行 worktree 强隔离）：**只允许新建与修改 `src/time/` 及 `docs/delta-rx-time/`**；仅依赖 `src/core/`，严禁修改仓库内任何其它子包或根文件，确保与 Q-03、Q-04 零合并冲突。不绑定宿主 `setTimeout` 或系统真实时钟作为硬依赖。
验收约束：`bash scripts/ci.sh` 三后端全绿；通过 `VirtualClock` 完整验证正负斜率不等式翻转、运行期动态修改 `Atom` 偏移量重排定时器、已解析后禁止继续追加算子断言，以及 `OwnerScope::dispose` 后 `VirtualClock` 挂起定时器数为 `0`；完成 PR 合入 `main` 并在干净克隆核验通过。
价值判断：A 类确定性契约；挂起定时器泄漏容忍 `0`；付费上限 `0 美元`。

### Q-06 正文

目标：
1. 在 `src/relational/`（包路径 `fluxionlab/delta/relational`）实现连接 `RxList`、`RxMap`、`RxSet` 的增量关系转换算子（对照 `RxList.ts` 后半部）：
   - `group_by`（`RxList[T] -> RxMap[K, RxList[T]]`）：支持静态分组键函数与读取响应式 `Atom` 的动态分组键函数；当源列表增删元素或单个元素的分组键 `Atom` 变化时，仅增量将该元素从旧分组桶迁移至新分组桶，空桶自动从 `RxMap` 移除并销毁其子作用域。
   - `index_by` / `to_map`（`RxList[T] -> RxMap[K, T]`）与 `to_set`（`RxList[T] -> RxSet[T]`）：全程基于 `ListPatch` 增量维护目标键值映射与集合计数。
2. 在 `src/selection/`（包路径 `fluxionlab/delta/selection`）实现高性能选区管理原语（严格对照 `/Users/camus/Work/axii/data0/__tests__/createSelection.spec.ts`）：
   - 支持单选（基于 `Atom[T?]`）与多选（基于 `RxSet[T]`）的 `create_selection`（含 `auto_reset : Bool` 策略）及按索引/键选区 `create_index_key_selection`。
   - **核心性能不变量**：切换选中项时，仅旧选中项与新选中项对应的布尔状态 `Atom[Bool]` 发生翻转（`O(1)` 局部通知，列表其余 $N - 2$ 项的下游 `Computed` 执行次数必须严格为 `0`）；当源 `RxList` 删除已选中元素且 `auto_reset == true` 时，自动同步清空单选 `Atom` 或从多选 `RxSet` 中移除被删项。
边界：只在 `src/relational/` 与 `src/selection/` 新增和修改代码；不改根门面包 `src/delta.mbt`（留归 Q-07）。
验收约束：`bash scripts/ci.sh` 三后端全绿；逐条移植并通过 `createSelection.spec.ts` 与 `rxList.spec.ts`（`groupBy`/`indexBy`/`toMap`/`toSet` 部分）的精确重算次数断言与作用域销毁零残留断言。
价值判断：A 类确定性契约；非相关项误触发容忍 `0`、销毁残留容忍 `0`；付费上限 `0 美元`。

### Q-07 正文

目标：
1. 在根包 `src/`（`fluxionlab/delta`）构建人体工学极佳的统一对外门面（Facade）：聚合重导出 `core`、`patch`、`list`、`list_ops`、`map`、`set`、`time`、`relational`、`selection` 的公开类型、构造器与链式扩展方法，使下游 `axiom`、`facet`、`locus` 仅需导入 `fluxionlab/delta`（`@delta`）即可顺畅完成信号声明、集合流水线组合与作用域管理，并补齐 `README.mbt.md` 可执行文档示例（doctest 纳入 `moon test`）。
2. 建立全栈综合回归与 Perceus 原生内存压力门禁（`src/parity_stress_test.mbt`）：
   - 对照 `/Users/camus/Work/axii/data0/__tests__/coverage.spec.ts` 与 `miscellaneous.spec.ts` 查漏补缺，构建串联 `Atom -> RxList -> filter -> map -> group_by -> RxMap -> create_selection -> RxTime` 的多层复合响应式流水线端到端测试。
   - **Perceus 零泄漏压力验证**：循环执行不少于 2,000 轮动态作用域创建、集合随机增删重排、跨集合分组选区联动与 `OwnerScope::dispose`，在 `native`、`js`、`wasm-gc` 三后端以及 `--release` 优化模式下断言最终 `RetainedDiagnostics` 所有存活计数严格为 `0`。
边界：允许修改根包 `src/`、`README.mbt.md` 及各子包必要的可见性/重导出微调；不引入原 `data0` 范围外的异步网络特性。
验收约束：`bash scripts/ci.sh` 与 `moon test --target all --release` 全部零警告通过，`.mbti` 顶层公开接口清晰稳定、无内部实现类型泄漏。
价值判断：A 类确定性契约；存活残留与编译警告容忍均为 `0`；付费上限 `0 美元`。
