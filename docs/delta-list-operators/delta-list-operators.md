```text
status: 已完成
design-round: 1/3
cycle: 4/6
current-milestone: M-04
milestones: 4/4
risks: 6/6
progress: M-04 清单项剩余数(down): 4, 3 || 3, 0 || 2, 0 || 4, 0
reentries: 0
next-step: 无（全部里程碑已完成）
```

# 设计文档：`delta-list-operators`（RxList 增量高阶与标量派生算子 `src/list_ops`）

## 1. 背景与基线

- **任务来源**：队列 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md` 的 Q-03，依赖已合入 `main` 的 Q-01（`src/core/`）与 Q-02（`src/patch/`、`src/list/`），与 Q-04（`src/map/`、`src/set/`）、Q-05（`src/time/`）在各自独立 worktree 上并行开发。
- **只读行为参考**：`/Users/camus/Work/axii/data0/src/RxList.ts` 与 `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts`（严格只读，零写操作）。
- **任务开始基线**（证据：`docs/delta-list-operators/evidence/d0/baseline_ci.txt`）：
  - 工作目录：`/Users/camus/Work/fluxionlab/delta-list-operators`（分支 `delta-list-operators`，切出自 `main` `b53a8fd9872140b7474ad44f1156bde6967bd1a4`，工作区除新建任务目录外干净）。
  - 基线门禁 `bash scripts/ci.sh` 六段全绿：`moon fmt --check`、`.mbti` 零漂移、`moon check --deny-warn` 三后端零警告、`moon test` 三后端（`native`、`js`、`wasm-gc`）均 `189/189 passed`。
  - 既有上游公开契约确认：`src/core/` 中 `Atom[T]`、`Computed[T]` 与 `src/list/` 中 `RxList[T]` 均不实现 `Eq`，且全库索引统一为 `Int32`；`RxList::derived` 与 `RxListWriter[T]` 已完整暴露 `splice`/`set`/`clear`/`replace_data`/`reorder`/`reorder_with_info`/`peek_*`/`is_alive`。
- **立项期验证实验**（证据：`docs/delta-list-operators/evidence/d0/d0_experiments.txt`、`docs/delta-list-operators/evidence/d1/d1_find_glitch_probe.txt`）：
  - 在 `b53a8fd` 干净临时克隆 `/tmp/delta_q03_probe` 上对 `src/list_ops/` 全部 14 项规划公开符号执行 `moon check --deny-warn`（`native`/`js`/`wasm-gc`），零警告通过（退休 `R-01`）；
  - 在真实 `src/core` + `src/patch` + `src/list` 上验证 `find_index` 候选监听深度分层合批机制（候选 `autorun` 挂靠 `eval_scope` 深度 `d+3`，严格浅于 `PatchableComputed` 主 Effect `driver_inner` 深度 `d+4`）：单批并发 `list.push(99)` 与 `selected.set(2)` 时所有 3 个候选监听先于 `apply_patch` 触发，`apply_patch` 仅运行 1 次并按索引升序短路停止在 `1`、销毁索引 `2` 不重算，`root.dispose()` 后 `RetainedDiagnostics::is_clean() == true`，三后端均 `1/1 passed`（退休 `R-02`）；
  - 在 `d1` 干净临时克隆 `/tmp/delta_q03_d1_probe` 上验证统一 `find_engine[T, R]` 驱动 `find`/`some`/`every` 的单波无闪烁更新：`set(found_idx, non_matching)`、`set(found_idx, matching_new)`、`unshift(non_matching)` 与 `splice(found_idx, 1)` 下观察者均零闪烁、零多余通知且 `RetainedDiagnostics::is_clean() == true`，三后端 `--deny-warn` 编译与测试均 `1/1 passed`；
  - 负向对照（注入 `assert_eq(1, 2)`）被 `moon test` 拒绝（`NEG_CONTROL_REJECTED_OK`）。

## 2. 目标与完成定义

| Task 目标 / 编号要求 | 承重 | 确立方式 |
|---|---|---|
| **核心目标 1**（`src/list_ops/` 列表到列表增量算子：`map`/`map_with_index`/`filter`/`to_sorted`/`slice`/`concat`） | 核心 | 验收契约 `C-01`（`bash scripts/ci.sh` 三后端全绿 + 各算子 5 类 `ListPatch` 增量语义、100 项 $O(|\Delta|)$ / $O(\log N)$ 调用计数与 `RetainedDiagnostics::is_clean()` 断言） |
| **核心目标 2**（`src/list_ops/` 列表到标量 `Atom` 增量算子：`reduce_to_atom`/`find`/`find_index`/`every`/`some`） | 核心 | 验收契约 `C-02`（`bash scripts/ci.sh` 三后端全绿 + 追加快路径/回退重算、命中后 0 调用、局部重搜、候选短路与零残留断言） |
| **核心目标 3**（强隔离边界、规格对照测试与 PR 合入 `main` 干净克隆核验） | 核心 | 验收契约 `C-03`（`git diff --name-only` 边界检查 + `rxList.spec.ts` 同步用例对照 + `gh pr merge --merge` + `origin/main` 干净克隆运行 `bash scripts/ci.sh` 全绿） |
| **R-01**（`map` 与 `map_with_index`） | 核心目标 1 | `M-01`：每项独立 `OwnerScope`、`MapContext::on_cleanup`、`on_cleanup`、`skip_item_effect`、外部/元素内部响应式依赖、`ReorderInfo` 透传与仅更新受移动区间 `Atom[Int32]`、100 项 `push` 1 项调用计数 +1 |
| **R-02**（`filter`） | 核心目标 1 | `M-01`：纯谓词与动态响应式谓词、按源序精确维护、5 类 `ListPatch` 增量处理（`Reorder` 0 谓词调用）、无需 `T : Eq`、100 项 `push` 1 项调用计数 +1 |
| **R-03**（`to_sorted`） | 核心目标 1 | `M-02`：二分查找 $O(\log N)$ 增量插入/删除/替换、5 类 `ListPatch`（含 `Reorder` 同步源索引与相等键稳定性）、无需 `T : Eq`、100 项 `push` 1 项比较次数 $\le 8$ |
| **R-04**（`slice` 与 `concat`/`concat_all`） | 核心目标 1 | `M-02`：`slice` 正负/省略/越界索引与 5 类 `ListPatch`（窗口外 0 写、窗口内重排透传）；`concat`/`concat_all` 多源与同源重复偏移追踪与 5 类 `ListPatch`、无需 `T : Eq` |
| **R-05**（`reduce_to_atom` / `reduce_to_atom_with_eq`） | 核心目标 2 | `M-03`：尾部纯粹追加（含单批多次追加）$O(|\Delta|)$ 增量折叠与精确索引传入（100 项追加 +1 调用）；删除/非尾插/`SetAt`/`Reorder`/`ReplaceAll` 回退 `FallbackFullRecompute`；`Clear` 归位 `initial` |
| **R-06**（`find_index`、`find`/`find_with_eq`、`some`、`every`） | 核心目标 2 | `M-03`：前缀候选监听与深度分层合批、命中后变更 0 调用、命中前移销毁后缀监听、同批多候选按升序短路、5 类 `ListPatch` 局部重搜、无需 `T : Eq` |
| **R-07**（`rxList.spec.ts` 规格对齐、全算子调用计数与零残留） | 核心目标 1、2、3 | `M-01`–`M-04`：11 个算子全覆盖 $O(|\Delta|)$ 调用计数与 `RetainedDiagnostics::is_clean()`，`M-04` 补齐 `rxList.spec.ts` 同步用例与 ≥100 项级联流水线压测 |
| **R-08**（并行 worktree 强隔离边界与合入 `main`） | 核心目标 3 | 每圈核查 `src/` 改动仅限 `src/list_ops/`、`/Users/camus/Work/axii/data0` 零修改；`M-04` 合并 `origin/main`、`bash scripts/ci.sh` 全绿、PR 合入 `main` 并在 `origin/main` 干净克隆独立核验 |

**完成定义**：核心目标 1、2、3 的验收契约 `C-01`、`C-02`、`C-03` 全部通过，编号要求 `R-01`–`R-08` 全部成立，风险清单 `R-01`–`R-06` 全部退休，里程碑 `M-01`–`M-04` 全部为 `已完成`。

## 3. 决定登记

### D-01：包边界、公开函数命名与零 `T : Eq` 约束
- **结论**：新建独立子包 `src/list_ops/`（`moon.pkg` 仅导入 `fluxionlab/delta/core`、`fluxionlab/delta/patch`、`fluxionlab/delta/list`），提供无 `T : Eq` / `U : Eq` 要求的顶层算子函数与 `MapContext` 句柄：
  - 列表到列表：`map`、`map_with_index`、`filter`、`to_sorted`、`slice`、`concat`、`concat_all`（全部返回只读派生 `@list.RxList[...]`，接受可选 `scheduler? : &@core.Scheduler`）；
  - 列表到标量：`reduce_to_atom`（`U : Eq`）、`reduce_to_atom_with_eq`、`find_index`、`find`、`find_with_eq`、`some`、`every`（全部返回 `@core.Atom[...]`，接受可选 `scheduler? : &@core.Scheduler`）。
  - 所有索引参数与返回值统一为 `Int32`，与 `src/list/`、`src/patch/` 完全一致。
- **理由**：MoonBit 中 `Atom`/`Computed`/`RxList` 均不实现 `Eq`，而 `rxList.spec.ts` 大量用例以含 `Atom` 字段的记录或嵌套 `RxList` 作为列表元素；将 `map`/`map_with_index`、`concat`/`concat_all`、`reduce_to_atom`/`reduce_to_atom_with_eq`、`find`/`find_with_eq` 拆分为具名函数符合 Task 降级分支约定，既保留强静态类型又不丢失 `data0` 任意能力。
- **证据位置**：`docs/delta-list-operators/evidence/d0/d0_experiments.txt`、`src/core/pkg.generated.mbti`、`src/list/pkg.generated.mbti`。
- **被否替代方案**：1）要求 `T : Eq` 并以 `indexOf` 定位元素（无法承载含 `Atom` 字段元素且在重复值时出错）；2）修改 `src/list/` 为 `RxList` 直接挂方法（违反 Q-03 并行 worktree 强隔离边界）。
- **错误返工后果**：影响整个 `src/list_ops/` 公开 `.mbti` 签名及下游 Q-07 门面重导出；已在 d0 编译探针冻结验证。

### D-02：`map` 与 `map_with_index` 的逐项作用域、`skip_item_effect` 与移动区间索引更新
- **结论**：
  - `map` 与 `map_with_index` 基于 `@list.RxList::derived` 构建，并在 `eval_scope` 下维护与列表等长的 `slots : Array[MapSlot[T, U]]`；每项拥有独立子 `item_scope : @core.OwnerScope`（自动归属 `eval_scope`），保存当前索引 `mut idx : Int32`、源元素 `item : T`、`mut alive : Bool` 及（仅 `map_with_index`）挂靠 `item_scope` 的 `index_atom : @core.Atom[Int32]`。
  - `map` 默认 `skip_item_effect = false`：在 `item_scope` 内用 `@core.autorun` 运行 `map_fn(item)`，首次记录初始值，后续外部/元素内部依赖变化时（若 `slot.alive && writer.is_alive()`）重新求值并调用 `writer.set(slot.idx, next)`（同时若提供 `on_cleanup : (U) -> Unit`，对被替换的旧输出调用一次）；当 `skip_item_effect = true` 时跳过 `autorun` 直接在 `rt.untrack` + `item_scope.with_scope` 下求值，零逐项 Effect 槽位开销但仍保留 `item_scope` 清理能力。`map_with_index` 在类型签名上不接受 `skip_item_effect`，在编译期杜绝与响应式索引混用。
  - `MapContext` 暴露 `on_cleanup(cb)` 与 `scope()`；`map_with_index` 在项重算前由 `autorun` 的内部评估作用域自动触发上次运行的 `on_cleanup`，项被移除或列表销毁时由 `item_scope.dispose()` 彻底清理全部 `on_cleanup`、子 `Computed` 与 `index_atom`，并对被移除输出调用 `on_cleanup : (U) -> Unit`（如有）。
  - 5 类 `ListPatch` 处理：`Splice` 先标记并销毁被删项 `item_scope`、仅对 `inserted` 创建新项、`writer.splice(...)`、再仅更新 `[start + inserted.length() ..< new_len)` 偏移项的 `slot.idx` 与 `index_atom.set(i)`；`SetAt` 销毁旧项 `item_scope`、创建新项并 `writer.set(index, u)`；`Reorder(info)` 复用既有 `slots` 与映射结果、调用 `writer.reorder_with_info(info)` 级联透传 `ReorderInfo` 元数据，并仅对 `info.moves` 中 `old_i != new_i` 的项更新 `slot.idx` 与 `index_atom.set(new_i)`（不重跑未读取 `index_atom` 的 `map_fn`）；`Clear` 销毁全项并 `writer.clear()`；`ReplaceAll` 销毁旧项后重建并 `writer.replace_data(...)`。若提供 `before_patch`，在每个 Patch 分发前回调。
- **理由**：严格满足 Q-03 对 `map`/`map_with_index` 的 `OwnerScope` 回收、`atomIndexes` 局部更新、`skipItemEffect` 零 Effect 快路径、重排复用与 `ReorderInfo` 透传要求，且完全基于无环句柄。
- **证据位置**：`/Users/camus/Work/axii/data0/src/RxList.ts`（第 425–624 行）、`__tests__/rxList.spec.ts`（第 18–312、1152–1252 行）。
- **被否替代方案**：在 `RxList` 自身上维护共享 `atomIndexes` 数组（需要修改 `src/list/`，违反强隔离边界，且会在多消费者间引入共享可变状态耦合）。
- **错误返工后果**：影响 `map` 项生命周期与重排语义，局限于 `M-01`。

### D-03：`filter` 的按源序增量槽位表与动态谓词响应
- **结论**：
  - `filter` 基于 `@list.RxList::derived` 与双向关联的源槽位数组 `slots : Array[FilterSlot[T]]` 实现，每个槽位保存 `mut src_idx : Int32`、`item : T`、`mut matched : Bool`、`mut alive : Bool` 与独立 `item_scope : @core.OwnerScope`（内含监听谓词动态依赖的 `autorun`）。
  - 保持**严格源序不变量**（输出列表始终等于 `source` 中所有 `matched == true` 元素按源索引升序排列），任意槽位 `i` 对应的输出位置为 `count_matched_before(i)`；完全不依赖 `T : Eq`，天然支持重复值、非 `Eq` 记录与 `Reorder`。
  - 5 类 `ListPatch` 与动态谓词翻转处理：
    - `Splice`：先定位 `[start, start + deleted.length())` 在输出中的连续范围 `[out_start, out_start + del_matched)`，销毁被删槽位 `item_scope`，仅对 `inserted` 逐个建槽并求值 `pred`（100 项 `push` 1 项仅调用 `pred` 1 次），一次 `writer.splice(out_start, del_matched, inserted=new_matched)` 并更新后缀 `src_idx`；
    - `SetAt`：销毁旧槽位，建新槽位求值 `pred` 1 次，按 `(old_matched, new_matched)` 四种转移执行 `writer.set` / `writer.splice(out_idx, 1)` / `writer.splice(out_idx, 0, inserted=[new_v])` / 无操作；
    - `Reorder(info)`：不调用 `pred`（0 次调用），按 `info.moves` 置换 `slots` 并更新 `src_idx`，若已匹配元素的相对输出位置发生变化则计算诱导置换并调用 `writer.reorder(filtered_moves)`；
    - `Clear`：销毁全槽位并 `writer.clear()`（0 次调用）；`ReplaceAll`：销毁旧槽位后重建并 `writer.replace_data(...)`；
    - 某槽位动态谓词依赖变化时，仅该槽位 `autorun` 重跑：若 `false -> true` 则在 `count_matched_before(slot.src_idx)` 处 `writer.splice(pos, 0, inserted=[slot.item])`；若 `true -> false` 则 `writer.splice(pos, 1)`；未翻转则无操作。
- **理由**：比 `data0` 原版 `if (item === data[0]) unshift else push` + `indexOf` 根因更健壮——消除重复值错删、中间插入乱序及忽略 `Reorder` 的缺陷，同时兼容 `rxList.spec.ts` 的 `unshift` 保序与动态谓词用例且零 `T : Eq` 要求。
- **证据位置**：`/Users/camus/Work/axii/data0/src/RxList.ts`（第 865–900 行）、`__tests__/rxList.spec.ts`（第 503–610 行）。
- **被否替代方案**：照搬 `data0` 在 `map` 之上用 `indexOf` + `unshift/push`（要求 `T : Eq`、破坏重复元素、无法处理 `Reorder`）。
- **错误返工后果**：仅影响 `filter.mbt`，在 `M-01` 验收发现并闭合。

### D-04：`to_sorted` 的双索引句柄表与二分查找增量维护
- **结论**：
  - `to_sorted(source, compare)` 维护两个等长视图：`by_source : Array[SortEntry[T]]`（按源索引排列）与 `by_sorted : Array[SortEntry[T]]`（按排序后索引排列），每个 `SortEntry[T]` 保存 `mut src_idx : Int32`、`mut sorted_idx : Int32`、`value : T`。全序比较采用稳定决胜规则：`let c = compare(a.value, b.value); if c != 0 { c } else { a.src_idx - b.src_idx }`（保证三后端确定性稳定排序）。
  - 5 类 `ListPatch` 处理：
    - `Splice`：直接从 `by_source[start ..< start + del]` 读取被删项精确 `sorted_idx`（无需 `T : Eq` 与线性扫描），按 `sorted_idx` 降序从 `by_sorted` 移除并 `writer.splice(s_idx, 1)`，同步后缀 `src_idx`；对每个 `inserted` 项执行二分查找（最多 $\lceil \log_2(N+1) \rceil$ 次 `compare` 调用）插入 `by_sorted` 并 `writer.splice(pos, 0, inserted=[item])`；
    - `SetAt`：按 `by_source[index].sorted_idx` 精确定位旧项，若新值二分定位后仍在原位直接 `writer.set(pos, new_value)`，否则移除旧位并二分插入新位；
    - `Reorder(info)`：按 `info.moves` 置换 `by_source` 并更新 `entry.src_idx`；检查所有移动项在 `by_sorted` 中的相邻相等键区间（`compare == 0`），仅当存在相等键相对 `src_idx` 反转时局部重排该相等键段并发射 `writer.reorder`，唯一键列表零 `writer` 写入；
    - `Clear`：清空两表并 `writer.clear()`（0 次 `compare`）；`ReplaceAll`：重建两表稳定排序并 `writer.replace_data(...)`。
- **理由**：同时实现 $O(\log N)$ 二分查找插入、精确移除、无 `T : Eq` 限制以及 `Reorder` 后 `by_source` 一致性与相等键稳定顺序。
- **证据位置**：`/Users/camus/Work/axii/data0/src/RxList.ts`（第 298–368 行）、`__tests__/rxList.spec.ts`（第 1317–1350 行）。
- **被否替代方案**：沿用 `data0` 的 `data.indexOf(item)` 线性删除（要求 `T : Eq`、退化为 $O(N)$ 且重排后无法维持相等键稳定性）。
- **错误返工后果**：局限于 `to_sorted.mbt`（`M-02`）。

### D-05：`slice`（双段存活区间增量修补）与 `concat`（槽位长度偏移追踪）
- **结论**：
  - `slice(source, start=0, end?)` 维护轻量浅镜像 `mirror : Array[T]` 以严格顺序重放同批多个 `ListPatch`（根除 `data0` 批内多 Patch 读取终态 `source.data.length` 的错位缺陷），边界索引规范化采用防 `Int32` 溢出的 `Int64` 算术实现与 JS `Array.prototype.slice` 完全一致的正负/省略/越界语义。
    - `Splice`：计算旧窗口 `[old_s, old_e)` 经本次 `Splice` 后存活的至多两段连续区间（前缀段 `H`、后缀段 `T`）与新窗口 `[new_s, new_e)` 的交集；完全不重叠或有效元素零变化（如窗口后 `push`、负索引窗口前 `unshift`）执行 **0 次 `writer` 写入**；部分变化仅对增删/移入边界发出最小 `writer.splice`；
    - `SetAt`：仅当 `old_s <= index < old_e` 时调用 `writer.set(index - old_s, new_value)`，窗口外 0 写；
    - `Reorder(info)`：若 `affected_range` 完全在窗口外 0 写；若全部移动元素严格落在 `[s, e)` 内则平移索引 `-s` 调用 `writer.reorder` 透传重排；若跨越窗口边界则仅对窗口内实际发生变化的槽位调用 `writer.set`；
    - `Clear` / `ReplaceAll`：同步 `mirror` 并调用 `writer.clear()` / `writer.replace_data(...)`。
  - `concat(first, others)` 与 `concat_all(rt, lists)` 使用内部包装枚举 `ConcatPatch[T] { SourcePatch(Int32, @patch.ListPatch[T]) }` 订阅每个源 `i` 的 `patch_channel()`，并维护逐源实时长度数组 `lengths : Array[Int32]`：每处理一条 `SourcePatch(k, p)`，先求 `offset = sum(lengths[0 ..< k])`，再将 `Splice`/`SetAt`/`Reorder`/`Clear`/`ReplaceAll` 直接平移 `offset` 写入 `writer` 并立即更新 `lengths[k]`；天然支持多源同批变更与同一列表在参数中重复出现（如 `concat(a, [a])`），不依赖 `T : Eq`。
- **理由**：彻底消除 `data0` `slice` 的 `debugger`/多 Patch 错位缺陷与 `concat` 的 `indexOf` 错位缺陷，同时完整覆盖全部 5 类 `ListPatch` 与零 `T : Eq` 约束。
- **证据位置**：`/Users/camus/Work/axii/data0/src/RxList.ts`（第 1171–1350 行）、`__tests__/rxList.spec.ts`（第 1352–1561 行）。
- **被否替代方案**：在 `concat` 中直接读取 `sources[i].peek_length()`（同批多 Patch 或同源重复时偏移错位）。
- **错误返工后果**：局限于 `slice.mbt` / `concat.mbt`（`M-02`）。

### D-06：标量 `Atom` 算子生命周期、`reduce_to_atom` 快路径与 `find_index` 深度分层候选合批
- **结论**：
  - 所有列表到标量算子（`reduce_to_atom`/`reduce_to_atom_with_eq`、`find_index`、`find`/`find_with_eq`、`some`、`every`）在调用方活跃 `OwnerScope` 下创建统一 `op_scope = rt.create_scope()`，并在 `op_scope` 内创建输出 `@core.Atom[...]` 与驱动 `@patch.PatchableComputed`，销毁调用方 `OwnerScope` 时一次性确定性释放全部节点与边（`RetainedDiagnostics::is_clean() == true`）。同时在 `apply_patch`/`compute` 入口防御性检查 `!out.is_alive()`，若输出 `Atom` 被单独提前销毁则自清理 `op_scope`。
  - `reduce_to_atom` 维护 `cur_len : Ref[Int32]`：当本批 `patches` 全部为连续尾部纯追加（`Splice` 且 `delete_count == 0 && deleted.is_empty() && start == running_len`）时，走 $O(|\Delta|)$ 快路径依次调用 `reduce_fn(acc, item, running_len + i)` 并递增 `running_len`（支持单批多次 `push` 与精确索引）；若收到单纯 `Clear` 则置 `cur_len = 0` 并直接回写 `initial`（0 次 `reduce_fn` 调用）；若包含任何删除、非尾部插入、`SetAt`、`Reorder`、`ReplaceAll` 则返回 `PatchOutcome::FallbackFullRecompute` 触发协议全量重算。
  - `find_index`、`find`、`find_with_eq`、`some`、`every` 统一由共享内部增量引擎 `find_engine[T, R]`（参数含 `pred : (T) -> Bool`、结果投影 `project : (Int32, T?) -> R`、判等 `eq : (R, R) -> Bool` 与 `same_item_short_circuit : Bool`）在单个 `PatchableComputed` 内直接原子回写唯一输出 `@core.Atom[R]`，**绝不**在 `find_index` 之上再叠加读取 `source.at(idx)` 的次级 `Computed`/`autorun`（彻底消除跨 Phase 2 `index_sigs` 与 Phase 3 `driver_inner` 的多信号闪烁，也不污染 `source.index_sigs` 快路径）：
    - `find_engine` 维护浅镜像 `mirror : Array[T]`、前缀候选槽位 `slots : Array[CandSlot]`（长度等于 `matched + 1` 或无命中时等于 `mirror.length()`）以及内部 `cand_ch : PatchChannel[FindPatch[T]]`；
    - 每个候选槽位 `k` 的监听 `autorun` 直接创建在 `PatchableComputed` 的 `eval_scope`（深度 `d+3`）内（不额外包裹子 `OwnerScope`），严格浅于主驱动 Effect `driver_inner`（深度 `d+4`）；首次执行记录 `pred(mirror[k])` 并自动追踪所有外部或元素内部响应式信号，后续依赖变更仅向 `cand_ch` 发射 `CandDirty(slot)` 不立即重算 `pred`；
    - `apply_patch` 在单轮内结合 `ListPatch[T]`（同步更新 `mirror`、调整/移动/销毁受影响 `slots` 并记录是否保留同一命中项槽位 `same_item_preserved`）与仍存活的 `CandDirty(slot)` 按索引升序去重重算，一旦在更小索引 `k` 命中即立即销毁 `k+1..` 全部后缀候选并短路终止，原命中失效则仅从 `old_found + 1` 往后扫描；
    - 结束时直接从 `mirror[found]` 取出终态命中元素并单次原子调用 `out.set(project(found, item))`：
      - `find_index`：`project = fn(idx, _) { idx }`、`eq = (==)`；
      - `find`：`project = fn(_, item) { item }`、`(None, None) => true`，且当 `same_item_preserved == true`（例如在命中前 `unshift` 非命中项仅平移索引而命中项本身未变）时跳过 `out.set`，在不要求 `T : Eq` 下仍零多余通知；`SetAt` 替换同索引命中项时 `same_item_preserved = false` 精准更新；
      - `find_with_eq`：同 `find` 并用自定义 `eq` 比较 `(Some(a), Some(b))`；
      - `some`：`project = fn(idx, _) { idx != -1 }`、`eq = (==)`；
      - `every`：`find_engine(source, fn(x) { !pred(x) }, project=fn(idx, _) { idx == -1 }, eq=(==))`。
- **理由**：d0 实验验证 `depth(eval_scope) < depth(driver_inner)` 保证候选先合批再升序短路，d1 实验验证共享 `find_engine[T, R]` 在 `set(found_idx, non_matching)`、`set(found_idx, matching_new)`、`unshift` 与 `splice(found_idx, 1)` 下对 `find`/`some`/`every` 观察者完全无闪烁、无多余通知且零残留，并省去多余中间 `Atom`/`Computed` 槽位。
- **证据位置**：`docs/delta-list-operators/evidence/d0/d0_experiments.txt`、`docs/delta-list-operators/evidence/d1/d1_find_glitch_probe.txt`、`src/core/runtime.mbt`（第 1638–1682 行）、`/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts`（第 335–501、665–777 行）。
- **被否替代方案**：1）在 `find_index` 之上用 `Computed`/`autorun` 组合 `source.at(idx)` 实现 `find`（已被 `B-01` 证伪：在 `set(found_idx, non_matching)`、`unshift`、`splice(found_idx, 1)` 时跨 Phase 2/Phase 3 必然产生不满足谓词的闪烁值）；2）在候选 `autorun` 内直接重跑 `pred`（无法在共享外部 `Atom` 变更时按升序短路跳过后缀候选）；3）为每个候选额外套一层 `OwnerScope`（会抬升深度与 `main_effect` 同层，破坏同批合批顺序）。
- **错误返工后果**：影响 `find_index`/`find`/`some`/`every` 核心引擎；关键深度分层合批与单波无闪烁不变量均已在 d0/d1 通过三后端实测验证。

## 4. 风险清单

| 编号 | 不确定的量 | 依赖它的决定 | 消除方式与分支 | 状态 |
|---|---|---|---|---|
| **R-01** | MoonBit 1.0 下 `src/list_ops/` 全部 14 项规划公开符号与参数标签在三后端 `moon check --deny-warn` 是否存在保留字或告警冲突 | D-01 | **立项期义务**：在干净临时克隆运行全符号三后端 `--deny-warn` 编译探针（已证实 0 warnings / 0 errors，证据：`evidence/d0/d0_experiments.txt`） | `已退休` |
| **R-02** | `find_index` 候选 `autorun` 直接挂靠 `eval_scope`（深度 `d+3`）能否在同步写入及同批 `list.push + atom.set` 并发写入下保证全部候选先于 `main_effect`（深度 `d+4`）触发并按升序短路、销毁零残留 | D-06 | **立项期义务**：在真实 `src/core` + `src/patch` + `src/list` 三后端运行合批短路探针（已证实 `runs == 6`、`apply_calls == 2`、`is_clean() == true`；若失败的分支为在 `eval_scope` 之上引入独立调度缓冲层；证据：`evidence/d0/d0_experiments.txt`） | `已退休` |
| **R-03** | `map`/`map_with_index` 与 `filter` 在单批复合 `Splice`+`Reorder`+外部/元素内部 `Atom` 并发更新、`pause_collect_child` 脱离、`QueueScheduler` 及销毁时，是否存在项重算索引错位、重复 `on_cleanup` 或 Arena 残留 | D-02, D-03 | **M-01 消除**：在 `src/list_ops/` 建立覆盖 5 类 `ListPatch`、同批复合变更、100 项 `push` 计数 +1、`skip_item_effect` 零 Effect 白盒断言、`ReorderInfo` 级联透传、动态谓词翻转及 `RetainedDiagnostics::is_clean()` 的白盒与黑盒对抗测试（`c=1` 干净克隆三后端全绿与 6 项独立对抗测试验证退休，证据：`evidence/cycle-1/accept_c1.txt`） | `已退休` |
| **R-04** | `to_sorted`/`slice`/`concat` 在 `Int32` 极端起止索引（`Int32::min`/`Int32::max`）、负索引滑窗、相等键 `Reorder`、多源同批变更及同源重复拼接 `concat(a, [a])` 下是否存在索引回绕、错位或伪全量重建 | D-04, D-05 | **M-02 消除**：在 `src/list_ops/` 建立覆盖全部极端索引、100 项 `to_sorted` 二分查找比较次数 $\le 8$、`slice` 窗口外 0 写与窗口内重排透传、`concat(a, [a])` 与销毁零残留的契约测试（`c=2` 干净克隆三后端全绿与 6 项独立对抗/模糊测试验证退休，证据：`evidence/cycle-2/accept_c2.txt`） | `已退休` |
| **R-05** | `reduce_to_atom` 与 `find_index`/`find`/`some`/`every` 在单批混合 `Splice`+`SetAt`+`Reorder`+候选脏信号、`SetAt` 替换同索引命中项、`Clear` 后再追加及提前销毁输出 `Atom` 下是否存在错位或候选 Effect 泄漏 | D-06 | **M-03 消除**：在 `src/list_ops/` 建立覆盖全部 5 类 `ListPatch` 与候选并发组合、100 项 `reduce_to_atom` 追加 +1 调用、`find_index` 逐条调用次数对齐及销毁零残留的白盒与黑盒测试（`c=3` 干净克隆三后端全绿与 5 项独立对抗/随机差分测试验证退休，证据：`evidence/cycle-3/accept_c3.txt`） | `已退休` |
| **R-06** | 并行分支合入最新 `origin/main` 时是否存在潜在冲突、全算子级联 ≥100 项动态流水线压测是否零残留以及 `origin/main` 干净克隆全量门禁是否一次全绿 | D-01..D-06 | **M-04 消除**：完成 `rxList.spec.ts` 逐条对照（46/46）与 120 项 11 算子级联压测，零冲突合并 `origin/main` 并经 PR #3 合入 `origin/main`（`ea8b563`），`c=4` 验收者在 `origin/main` 干净克隆独立运行 `bash scripts/ci.sh` 三后端 `387/387 passed` 且 4 项跨算子对抗测试三后端 `66/66 passed` 零残留（证据：`evidence/cycle-4/accept_c4.txt`） | `已退休` |

## 5. 验收契约

### C-01（对应核心目标 1：`src/list_ops/` 列表到列表增量派生算子）
- **类别**：A 类（确定性测试套件 + 仓库门禁）。
- **人口的权威来源**：`src/list_ops/` 包全部源文件（`map.mbt`、`filter.mbt`、`to_sorted.mbt`、`slice.mbt`、`concat.mbt` 等）、白盒测试（`*_wbtest.mbt`）、黑盒契约测试（`*_test.mbt`）与 `src/list_ops/pkg.generated.mbti`（以及 `scripts/ci.sh` 覆盖的全仓包集合）。
- **信任基**：MoonBit 1.0 编译器与三后端测试运行器（`native`/`js`/`wasm-gc`）、已验收并合入 `main` 的 `src/core/`（含 `RetainedDiagnostics`）、`src/patch/`、`src/list/`、仓库既有门禁 `scripts/ci.sh`。
- **未知即失败**：任一后端编译警告（`--deny-warn`）、测试失败、`.mbti` 漂移、调用次数超出 $O(|\Delta|)$ / $O(\log N)$ 上界，或 `RetainedDiagnostics::is_clean() == false` 均直接失败。
- **残余容忍**（抄录自 Task 价值判断）：伪增量全量重算容忍 `0`；元素移除与 `OwnerScope::dispose` 后存活节点与依赖边残留容忍 `0`；三后端编译警告、测试失败与 `.mbti` 漂移容忍 `0`。
- **资格化方式**：正向运行 `bash scripts/ci.sh` 与 `moon test -p fluxionlab/delta/list_ops --target native/js/wasm-gc`；负向对照已在 d0 验证断言失败时 `moon test` 返回非零退出码（`evidence/d0/d0_experiments.txt`），各实现步交付前另做真实代码变异自查。
- **立项真实切片运行**：
  - 基线全仓切片（`evidence/d0/baseline_ci.txt`）：三后端 `189/189 passed`，0 failed，0 unknown，0 warnings；
  - `src/list_ops` 14 符号三后端 `--deny-warn` 编译切片（`evidence/d0/d0_experiments.txt`）：0 warnings，0 errors；负向对照 1/2 failed（`NEG_CONTROL_REJECTED_OK`）。

### C-02（对应核心目标 2：`src/list_ops/` 列表到标量 `Atom` 增量算子）
- **类别**：A 类（确定性测试套件 + 仓库门禁）。
- **人口的权威来源**：`src/list_ops/` 中 `reduce_to_atom`/`reduce_to_atom_with_eq`、`find_index`、`find`/`find_with_eq`、`some`、`every` 实现与全部白盒/黑盒契约测试及 `src/list_ops/pkg.generated.mbti`。
- **信任基**：同 `C-01`。
- **未知即失败**：同 `C-01`；额外要求 100 项 `RxList` 追加 1 项时 `reduce_to_atom` 仅新增调用 1 次、`find_index`/`find`/`some`/`every` 在命中位置之后变更新增调用 0 次、同批多候选按升序短路，任一违反直接失败。
- **残余容忍**（抄录自 Task 价值判断）：伪增量全量重算容忍 `0`；销毁残留容忍 `0`；三后端编译警告与测试失败容忍 `0`。
- **资格化方式**：同 `C-01`。
- **立项真实切片运行**：d0 `R-02` 真实深度分层候选合批探针切片（`evidence/d0/d0_experiments.txt`：三后端均 `1/1 passed`，`runs == 6`、`apply_calls == 2`、`RetainedDiagnostics::is_clean() == true`）与 d1 `B-01` 统一 `find_engine` 单波无闪烁探针切片（`evidence/d1/d1_find_glitch_probe.txt`：三后端均 `1/1 passed`，`set`/`unshift`/`splice` 观察者零闪烁零多余通知且 `RetainedDiagnostics::is_clean() == true`），0 warnings。

### C-03（对应核心目标 3：并行 worktree 强隔离边界、规格对齐与 PR 合入 `main`）
- **类别**：A 类（Git 边界检查 + PR 合入 + `origin/main` 干净克隆全量门禁）。
- **人口的权威来源**：本分支全部变更文件集合（`git diff --name-only origin/main...HEAD`）、`/Users/camus/Work/axii/data0` 只读工作树状态、`origin/main` 合并后提交树及其 `bash scripts/ci.sh` 全仓门禁。
- **信任基**：Git、`gh` CLI、仓库门禁 `scripts/ci.sh` 与 MoonBit 三后端工具链。
- **未知即失败**：`src/` 下出现 `src/list_ops/` 以外任何文件改动、根共享文件或 `/Users/camus/Work/axii/data0` 出现任何改动、PR 未合入 `origin/main`、或 `origin/main` 干净克隆运行 `bash scripts/ci.sh` 任一阶段失败，均直接失败。
- **残余容忍**（抄录自 Task 价值判断）：非归属目录越界改动容忍 `0`；合并后三后端编译警告、测试失败与 `.mbti` 漂移容忍 `0`。
- **资格化方式**：`git diff --name-only origin/main...HEAD -- src/` 核查、`(cd /Users/camus/Work/axii/data0 && git status --porcelain)` 核查、`gh pr view` / `git merge-base --is-ancestor` 核查，以及 `origin/main` 干净克隆运行 `bash scripts/ci.sh`。
- **立项真实切片运行**：当前分支 `b53a8fd` 与 `main` 对齐，基线 `bash scripts/ci.sh` 三后端 `189/189 passed`（`evidence/d0/baseline_ci.txt`）。

## 6. 圈计划

| 里程碑 | 状态 | 前置 | 覆盖要求 | 退休风险 | 进度量 | 估算圈数 |
|---|---|---|---|---|---|---|
| **M-01**（竖切：`src/list_ops/` 包建立 + `map`、`map_with_index`、`filter`） | `已完成` | 无 | R-01, R-02, R-07(部分), R-08(边界) | R-03 | `未完成里程碑数(down)`（初值 4） | 1–2 圈 |
| **M-02**（`to_sorted`、`slice`、`concat`、`concat_all`） | `已完成` | M-01 | R-03, R-04, R-07(部分), R-08(边界) | R-04 | `M-02 算子剩余数(down)`（初值 3） | 1–2 圈 |
| **M-03**（标量 `Atom` 算子：`reduce_to_atom`、`find_index`、`find`、`some`、`every`） | `已完成` | M-02 | R-05, R-06, R-07(部分), R-08(边界) | R-05 | `M-03 算子族剩余数(down)`（初值 2） | 1–2 圈 |
| **M-04**（`rxList.spec.ts` 全量对齐、≥100 项级联压测与 PR 合入 `main` 核验） | `已完成` | M-03 | R-07(全量), R-08(合入 `main`) | R-06 | `M-04 清单项剩余数(down)`（初值 4） | 1 圈 |

### 里程碑细则与初始步划分

- **M-01（竖切：`src/list_ops/` 建立 + `map`、`map_with_index`、`filter`）**
  - **可观察结果**：新建 `src/list_ops/`（`moon.pkg` 仅依赖 `core`/`patch`/`list`），完整实现 `MapContext`、`map`、`map_with_index`、`filter` 及其白盒/黑盒测试并生成 `src/list_ops/pkg.generated.mbti`，三后端 `bash scripts/ci.sh` 零警告全绿，检查点推送至 `origin delta-list-operators`。
  - **验收命令**：`bash scripts/ci.sh`；`git diff --name-only origin/main...HEAD -- src/` 仅含 `src/list_ops/`。
  - **量反映不了的完成条件**：1）`map`/`map_with_index` 覆盖 5 类 `ListPatch`、每项独立 `OwnerScope`、`MapContext::on_cleanup` 与 `on_cleanup` 回调、`skip_item_effect=true` 零逐项 Effect 白盒断言、外部与元素内部响应式依赖重算、`ReorderInfo` 级联透传且重排仅更新受移动区间 `Atom[Int32]`；2）`filter` 覆盖纯谓词与外部/元素内部动态谓词、5 类 `ListPatch`（含 `Reorder` 0 谓词调用）与按源序输出；3）100 项 `RxList` 上 `push` 1 项时 `map` 与 `filter` 闭包均仅新增调用 1 次；4）元素移除与 `OwnerScope::dispose` 后 `RetainedDiagnostics::is_clean() == true`。
  - **初始步划分**：
    - `M-01-S1`：创建 `src/list_ops/moon.pkg`、`map.mbt`、`filter.mbt` 及对应白盒与黑盒契约测试，运行 `moon info && moon fmt && bash scripts/ci.sh` 并完成真实代码变异自查，推送检查点至 `origin delta-list-operators` 后标 `M-01` `待审`。

- **M-02（`to_sorted`、`slice`、`concat`、`concat_all`）**
  - **可观察结果**：在 `src/list_ops/` 完成 `to_sorted`、`slice`、`concat`、`concat_all` 及白盒/黑盒测试，更新 `src/list_ops/pkg.generated.mbti`，三后端 `bash scripts/ci.sh` 零警告全绿，检查点推送至 `origin delta-list-operators`。
  - **验收命令**：`bash scripts/ci.sh`；`git diff --name-only origin/main...HEAD -- src/` 仅含 `src/list_ops/`。
  - **量反映不了的完成条件**：1）`to_sorted` 覆盖 5 类 `ListPatch`（含相等键 `Reorder` 稳定性与自定义 `compare`），无需 `T : Eq`，100 项列表 `push` 1 项二分查找比较次数 $\le 8$；2）`slice` 覆盖正负/省略/越界/`Int32` 极值起止索引、5 类 `ListPatch`（窗口外 `push`/`set`/`unshift`/`reorder` 0 次下游写，窗口内 `Reorder` 透传，单批多 Patch 一致）；3）`concat`/`concat_all` 覆盖多源、空源、同源重复 `concat(a, [a])` 与全部 5 类 `ListPatch`，无需 `T : Eq`；4）所有场景销毁后 `RetainedDiagnostics::is_clean() == true`。
  - **初始步划分**：
    - `M-02-S1`：实现 `to_sorted.mbt`、`slice.mbt`、`concat.mbt` 及对应白盒/黑盒契约测试，运行 `moon info && moon fmt && bash scripts/ci.sh` 与变异自查，推送检查点至 `origin delta-list-operators` 后标 `M-02` `待审`。

- **M-03（列表到标量 `Atom` 算子：`reduce_to_atom`、`find_index`、`find`、`some`、`every`）**
  - **可观察结果**：在 `src/list_ops/` 完成 `reduce_to_atom`、`reduce_to_atom_with_eq`、`find_index`、`find`、`find_with_eq`、`some`、`every` 及白盒/黑盒测试，更新 `src/list_ops/pkg.generated.mbti`，三后端 `bash scripts/ci.sh` 零警告全绿，检查点推送至 `origin delta-list-operators`。
  - **验收命令**：`bash scripts/ci.sh`；`git diff --name-only origin/main...HEAD -- src/` 仅含 `src/list_ops/`。
  - **量反映不了的完成条件**：1）`reduce_to_atom` 100 项追加 1 项仅新增调用 1 次，支持单批多次追加与精确索引，删除/非尾插/`SetAt`/`Reorder`/`ReplaceAll` 均触发 `FallbackFullRecompute`，`Clear` 正确归位 `initial`；2）`find_index`/`find`/`some`/`every` 统一由 `find_engine` 单波原子更新，覆盖 5 类 `ListPatch` 与外部/元素内部响应式条件，命中后变更 0 次谓词调用，前移命中立即销毁多余后缀候选监听，同批多候选按升序短路，`set(found_idx, non_matching)`/`set(found_idx, matching_new)`/`unshift`/`splice(found_idx, 1)` 下观察者零闪烁零多余通知，无需 `T : Eq`；3）所有场景 `OwnerScope::dispose` 后 `RetainedDiagnostics::is_clean() == true`（且提前 `out.dispose()` 不崩溃、后续变更自清理）。
  - **初始步划分**：
    - `M-03-S1`：实现 `reduce.mbt`、`find.mbt` 及对应白盒/黑盒契约测试，运行 `moon info && moon fmt && bash scripts/ci.sh` 与变异自查，推送检查点至 `origin delta-list-operators` 后标 `M-03` `待审`。

- **M-04（规格对照、≥100 项级联压测与 PR 合入 `main` 核验）**
  - **可观察结果**：完成 4 项收口与合入清单：1）逐项核对 `/Users/camus/Work/axii/data0/__tests__/rxList.spec.ts` 中全部对应算子同步用例并产出对照表、补齐缺口；2）建立 ≥100 项多算子级联流水线（`RxList -> filter -> map_with_index -> to_sorted -> slice -> concat -> reduce_to_atom / find / find_index / some / every`）确定性高强度变更与 `OwnerScope::dispose` 零残留压测；3）核查强隔离目录边界（`src/` 仅含 `src/list_ops/`、`/Users/camus/Work/axii/data0` 零改动）与 `.mbti` 整洁无私有类型泄漏；4）**合入 `main`**：在分支合并最新 `origin/main`（`git merge origin/main`，不用 rebase），本地 `bash scripts/ci.sh` 全绿后推送 `origin delta-list-operators`，执行 `gh pr create --fill` 并 `gh pr merge --merge` 将代码合入 `main`。
  - **验收命令**：验收者在 `origin/main` 的干净克隆上运行 `bash scripts/ci.sh` 全绿，核实 PR 已合入 `origin/main` 且 `src/` 仅新增 `src/list_ops/`。
  - **初始步划分**：
    - `M-04-S1`：完成规格对照、压测补齐与边界核查，执行 `git merge origin/main`、本地全量 `bash scripts/ci.sh`、推送 `origin delta-list-operators`、`gh pr create --fill` 与 `gh pr merge --merge`，确认合入成功并记录 PR 号与合入 commit 后标 `M-04` `待审`。

## 7. 估算与硬预算

- **预计总圈数 `C = 6`**（4 个计划实现步 + 2 圈对抗缺陷修复/收敛缓冲）。
- **单位成本与依据**（直接引用本项目前序任务 `docs/delta-patch-and-list/retro.md` 终态总结实测值）：
  - 工作者功能实现步均值 `9.5 分钟/步`，缺陷修复步均值 `2.5 分钟/步`；
  - 验收者均值 `5.5 分钟/圈`；独立评审 `4.0 分钟/次`；运行期复评率实测 `0%`；
  - 本任务已在 `d0` 完成全符号 `--deny-warn` 编译探针与候选深度分层合批探针，预计总活动墙钟约 `70–95 分钟`。
- **下一次核对点**：`M-01` 验收完成时（预计 `c = 1` 或 `c = 2`），对照实测每步耗时与缺陷数复核 `C = 6`。
- **用户硬预算**（独立于估算，不得上调）：
  - 付费验证上限：`0 美元`（来源：Task 价值判断与 `prompt/delta.md` 共同约定）；当前已用量：`0 美元` / `0 次` 外部付费调用。
