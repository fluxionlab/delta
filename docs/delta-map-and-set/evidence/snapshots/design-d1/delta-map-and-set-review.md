# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| B-01 | d0 | blocking | D-05 | D-05 指定以 rt.without_owner 创建托管 PatchableComputed[Bool, DualSetPatch[T]]，导致其 driver_inner 深度固定为 2，严格低于同一 OwnerScope 下任何派生 RxSet（如 u = a.union(b)，driver_inner 深度 >= 3）。独立干净克隆三后端实测证实在同批修改双方共有元素（rt.batch 中同时删除 a 与 c 的共有元素 3，数学上 u.is_subset_of(c) 恒为 true）时，inner_pc 先于 u 执行引发深度倒置闪烁，下游观察到 [true, false, true]（3 次运行而非 1 次），违反项目画像「无闪烁拓扑脏传播」原则及 M-02「未翻转零重算」与链式/菱形派生契约；若带入实现期将导致修改冻结方案 D-05（同类检查范围：is_subset_of、is_superset_of、is_disjoint_from 全部三个布尔关系断言）。 | open | |
| N-01 | d0 | note | D-01/D-02/D-03 | RxMap::replace 与 RxSet::replace 宜采用就地差异更新（保留未删旧键/元素的原相对顺序、删除已删项、末尾追加新增项，与 RxMap.ts 一致），避免清空重建 self.data 导致 to_array() 与仅依 MapPatch::Replace / SetPatch::Replace 载荷维护的 entries()/keys()/values()/to_list() 出现顺序漂移；同时 RxSet::has(v)/size()/to_list() 宜与 D-02 一致，检查缓存句柄 is_alive() 并在被外部显式 dispose 后按需重建。 | note | |
| N-02 | d0 | note | D-02/D-03 | Perceus 零环引用防护：RxMap/RxSet 的 own_scope.on_cleanup 应显式清空全部缓存视图与回调引用（keys_view/values_view/entries_view/size_atom/list_view/item_atoms/key_sigs/force_recompute_fn），派生视图闭包宜只捕获 data 与 patch_channel 而非容器本体；已销毁容器返回立即销毁的快照 RxList 时，宜包裹于 rt.untrack + rt.without_owner 以避免污染调用方追踪帧或父作用域。 | note | |
| N-03 | d0 | note | C-01/C-02 | evidence/d0/d0_experiments.txt 仅记录了 Total tests: 4 汇总行，未留存测试名（-v）或负向对照独立失败输出；建议 d1 补充实验及后续里程碑在 evidence/ 中保留可追溯的测试用例名或独立负向红灯输出（本轮评审已通过独立干净克隆三后端探针亲自复核 R-01/R-02 全部 4 项语义）。 | note | |


---

## d0 首次立项评审结论：**需要修订**

- **核验范围**：任务正文 `docs/delta-map-and-set/delta-map-and-set-task.md`、设计文档 `docs/delta-map-and-set/delta-map-and-set.md`（七部分全量）、立项证据 `evidence/d0/baseline_ci.txt` 与 `evidence/d0/d0_experiments.txt`、仓库既有子包接口与实现（`src/core/runtime.mbt`、`src/core/computed.mbt`、`src/core/atom.mbt`、`src/core/scope.mbt`、`src/patch/channel.mbt`、`src/patch/computed.mbt`、`src/list/list.mbt`、`src/list/derived.mbt`）、前序单位成本出处 `docs/delta-patch-and-list/retro.md`（第 456–459 行）、只读行为参考 `/Users/camus/Work/axii/data0/src/RxMap.ts` / `RxSet.ts` 及 `__tests__/rxMap.spec.ts` / `rxSet.spec.ts`。
- **独立复跑验证**：
  1. 在当前基线 `9bad4b5db14ac61926de91850463fb48cc3ee0ce` 亲自运行 `bash scripts/ci.sh`，六段门禁全绿（`native` / `js` / `wasm-gc` 均 `189/189 passed`，0 warnings，`.mbti` 零漂移），`/Users/camus/Work/axii/data0` `git diff --stat` 为空。
  2. 在独立干净克隆 `/tmp/delta_review_q04_probe` 上自建 5 项三后端（`native` / `js` / `wasm-gc`）`--deny-warn` 探针，亲自复核 `exp1`（`Map` 插入顺序与 `Int32`）、`exp2a`（`own_scope` 惰性派生视图跨 `autorun` 重跑/销毁存活的正负对照）、`exp2b`（`Computed::new_with_options` + `ctx.on_cleanup` 释放托管 `PatchableComputed` 的正负对照）、`exp2c`（已销毁快照 `RxList` 零活跃槽位），并新增 `exp_d05_chained_derived_set_diamond_depth_check`（同 `OwnerScope` 派生集合菱形批处理探针），三后端均 `5/5 passed`——实证 `D-05` 采用 `rt.without_owner` 时 `inner_pc` 深度 `2 <` 派生上游 `u` 深度 `3`，导致同批删除双方共有元素时出现 `[true, false, true]`（3 次运行）深度倒置闪烁（验证后已删除临时克隆）。
- **四项评审条件核对**：
  1. **无未反驳的阻塞问题（概念 6）**：**未满足**。存在 1 项阻塞问题 `B-01`（攻击 `D-05` 使用 `rt.without_owner` 创建托管 `PatchableComputed` 导致同作用域链式派生菱形批处理深度倒置闪烁，违反无闪烁传播规则与 `M-02` 未翻转零重算契约，若留至实现期须改变冻结方案 `D-05`）。其余决定 `D-01`–`D-04`、`D-06` 整体扎实清晰；另记 3 条非阻塞注意事项（`N-01`、`N-02`、`N-03`）。
  2. **验收契约字段齐全且与价值判断一致**：**满足**。`C-01`、`C-02`、`C-03` 覆盖全部三条核心目标，字段齐全，残余容忍与 Task 价值判断一致；阻塞性全称要求 `R-06`、`R-07` 均写明确立方式。
  3. **真实切片运行、单位成本与估算/硬预算分离**：**满足**。基线与立项切片探针均在三后端实测核实；估算 `C = 5` 引用经核实的 `delta-patch-and-list/retro.md` 实测单位成本并标明假设与核对点，硬预算（付费上限 `0 美元`）独立列明。
  4. **风险消除方式完备、立项期义务已退休且首个里程碑竖切**：**满足**。`R-01`、`R-02` 已验证；`R-03`–`R-05` 均有消除里程碑与分支；`M-01` 为 `src/map/` 端到端可运行可验收竖切片。
- **状态更新**：`status` 维持 `立项中`，`design-round` 由 `0/3` 推进至 `1/3`，`next-step` 置为「再设计：修订 D-05 闭合阻塞项 B-01 并补充最小验证实验后重审」。待主 agent 存 `design-d1` 快照、修订 `D-05`（覆盖 `is_subset_of`/`is_superset_of`/`is_disjoint_from` 全同类）并在三后端以最小验证实验证实零闪烁与四类生命周期（`OwnerScope` 提前 `dispose`、`OwnerScope::dispose`、`without_owner`、`pause_collect_child`）零残留后，交 `d1` 独立评审复核。
