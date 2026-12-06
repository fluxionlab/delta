# 设计评审账本

跨轮追加，不覆盖。类别：blocking（阻塞）、note（注意事项）、out-of-scope（范围外）。状态：open、closed、rebutted、note。

| id | 轮次 | 类别 | 攻击对象 | 后果或内容 | 状态 | 处置说明 |
|---|---|---|---|---|---|---|
| B-01 | d0 | blocking | D-05 | D-05（第 101 行）及同类 D-06（第 115、118 行）在 auto_reset==true 下存在并发 batch 状态永久漂移缺陷：source 的 ListPatch 经 PatchChannel::emit 同步入 pending（src/patch/channel.mbt:104），而 Single(atom) 经 track_atom_with 在 flush Phase 3（深度 d+2）才入 pending（src/patch/computed.mbt:125-135），故同一 batch 内执行 selected.set(Some(b)); source.splice(1, 1)（D-06 为 selected.set(Some(2)); source.splice(2, 1) 或 replace_data）时 SourcePatch 先于 SingleChanged 到达 apply_patch；此时 auto_reset 检查 atom.peek() 命中后若无条件将 applied_single 覆写为 None 并调用 atom.set(None)，会丢失尚未结算的旧 applied_single（Some(a) / Some(0)），紧随其后的 SingleChanged 见 None==None 短路，导致旧选中项指标永久滞留 true（直接证伪 D-05 并发 batch 一致性主张，且因 D-05/D-06 为冻结决定将引发 M-02 实现期方案返工；同类检查范围：D-05 与 D-06 中 Splice/SetAt/Clear/ReplaceAll 全部 Single+auto_reset 路径）。 | closed | d1: 已修订 D-05 与 D-06 全部 Splice/SetAt/Clear/ReplaceAll 的 Single+auto_reset 路径，统一经由唯一写者 reconcile_single(None) 复位旧 applied_single 指标并保持 Multi 走 SetPatch::Delete 同步；三后端正负对照见 evidence/d1/d1_experiments.txt（d1_exp1/d1_exp2/B-01-neg） |
| B-02 | d0 | blocking | D-06 | D-06（第 114 行）Splice 位移更新逻辑缺少上界检查 s < old_len（等价于 shifted < new_len）：当 auto_reset==false 且选中了越界索引 s >= old_len（如 old_len=2、selected=Some(2)）后执行使列表增长或变化的 Splice（如 push、unshift 或 splice(0, 1)），按现有规则对所有 s >= start + del_len 计算 shifted = s - del_len + ins_len 并访问 indicators[shifted].set(false) 时，因 shifted >= new_len 会直接触发数组越界 panic（违背核心目标 2 与 R-05 越界索引安全语义，且因 D-06 为冻结决定将引发 M-02 方案返工）。 | closed | d1: 已修订 D-06 Splice 位移循环，为清理旧偏移槽位补齐 s >= start + del_len && s < old_len 上界守卫（保证 shifted < new_len）；三后端正负对照见 evidence/d1/d1_experiments.txt（d1_exp3/B-02-neg） |
| N-01 | d0 | note | D-02 | 第 1 节（第 23 行）与 D-02（第 62 行）表述 item_scope 内 autorun 深度为 d+4 > main_effect 深度 d+3，与源码细节略有出入：src/core/runtime.mbt:1442-1463 按 effect.owner 深度排序，item_scope 深度为 d+3，其内 autorun 的 owner 即 item_scope（深度同样为 d+3，d+4 是 autorun 内部 eval_scope）；main_effect 仍严格先于 item_autorun 执行是依赖同深度下 creation_seq ASC 决胜（main_effect 建于 run_full(true) 之前）。不构成功能缺陷，记为注意事项。 | note | |
| N-02 | d0 | note | D-05 | 实现提醒（不阻塞）：(1) D-05 源列表含重复元素时（item_to_indicators[x].length() > 1），Splice/SetAt 删除槽位应按槽位引用（如平行 slot_indicators + physical_equal）精确定位并移除被删槽位对应的 Atom[Bool] 后再 dispose，避免误删同值其余存活槽位指标；(2) D-02 SetAt 在 old_key==new_key 原位更新桶元素时，仍须销毁旧槽位 item_scope 并为 new_value 重建 item_scope/autorun，防止旧值动态键订阅泄漏。 | note | |

## d0 首次立项评审结论：需要修订

- **四项评审条件核验**：
  1. **无未反驳的阻塞问题（概念 6）**：**未通过**——存在 2 条开放阻塞问题：`B-01`（`D-05` 及同类 `D-06` 的 `Single + auto_reset` 并发 `batch` 覆写 `applied_single` 致旧指标永久滞留 `true`）与 `B-02`（`D-06` `Splice` 位移循环缺少 `shifted < new_len` / `s < old_len` 上界校验致越界索引增长/缩容 panic）。另有 2 条注意事项（`N-01`、`N-02`），不阻塞通过。
  2. **核心目标验收契约与全称编号要求确立方式**：**通过**——`C-01`、`C-02` 字段齐全且残余容忍与 Task「价值判断」逐字一致；`R-06`/`R-07`/`R-08` 确立方式明确。
  3. **真实切片运行、单位成本、估算与硬预算**：**通过**——`d0_experiments.txt` 已在三后端完成正向与负向对照（拒绝空桶泄漏与 `200 != 102` 伪增量），独立复跑 `bash scripts/ci.sh` 三后端 `387/387 passed` 零警告且 `data0` 零修改；`C = 5` 引用 `docs/delta-list-operators/retro.md` 实测值（核实一致），硬预算（`0 美元`、`d <= 3`）独立列出。
  4. **风险清单与首个竖切片**：**通过**——`R-01`–`R-03` 立项期义务已退休，`R-04`–`R-06` 消除方式与里程碑清晰，`M-01` 为真实竖切片。
- **要求修订**：主 agent 进入「再设计」（先 `snapshot design-d0`），修订 `D-05` 与 `D-06` 闭合 `B-01`（全量检查 `Splice`/`SetAt`/`Clear`/`ReplaceAll` 中 `Single + auto_reset` 路径，确保 `auto_reset` 绝不丢失尚未结算的旧 `applied_single` 指标复位）与 `B-02`（补齐 `D-06` `Splice` 位移上界守卫），并用三后端最小验证实验证实上述两个边界场景无状态漂移、无 panic 且零残留后重新提审。

---

## d1 · 独立评审结论：通过

- **上一轮 `open` 项复核（基于 `diff design-d1` 与源码/实验独立核验）**：
  - **`B-01`（`closed`，核验成立）**：`D-05` 与 `D-06` 已对 `Splice`/`SetAt`/`Clear`/`ReplaceAll` 全部 `Single + auto_reset` 路径统一确立唯一写者 `reconcile_single(None)`，并发 `batch` 下先复位旧 `applied_single` 指标再置 `None`；`Multi` 走 `set.delete` 后由因果有序的 `SetPatch::Delete` 同步 `applied_multi`。对照 `src/patch/computed.mbt:110-137,339-378`、`src/patch/channel.mbt:96-108` 与 `evidence/d1/d1_experiments.txt`（`d1_exp1`、`d1_exp2` 三后端全绿，`B-01-neg` 精准复现 `[true, false] != [false, false]`），闭包完整、无新增缺陷。
  - **`B-02`（`closed`，核验成立）**：`D-06` `Splice` 清理偏移旧槽位循环已补齐 `s >= start + del_len && s < old_len` 上界守卫（保证 `start + ins_len <= shifted < new_len`，且自然排除负索引），点亮新偏移槽位守卫 `s >= start + ins_len && s < new_len`，在 $O(|\text{selected}| + |\text{deleted}| + |\text{inserted}|)$ 内严格覆盖全部 `0 <= j < new_len` 槽位。`evidence/d1/d1_experiments.txt`（`d1_exp3` 三后端全绿，`B-02-neg` 精准复现 `Array::at` 越界 panic）核验通过。
  - **`N-01`、`N-02`（`note`）**：按协议保留在账本，未写入设计，不阻塞通过。
- **四项评审条件核验**：
  1. **无未反驳的阻塞问题（概念 6）**：**通过**——`B-01`、`B-02` 均已闭合且无新阻塞项。
  2. **核心目标验收契约与全称编号要求确立方式**：**通过**——`C-01`、`C-02` 字段齐全且残余容忍与 Task「价值判断」一致；`R-06`/`R-07`/`R-08` 确立方式明确。
  3. **真实切片运行、单位成本、估算与硬预算**：**通过**——`d0` 与 `d1` 均在三后端完成正负对照切片运行并记录单位成本；独立复跑 `bash scripts/ci.sh` 三后端 `387/387 passed` 零警告，`git rev-parse HEAD == e5e7a8ea1aff4cd6931f7f44defcc8c399d1249c`，`data0` 零修改；`C = 5` 引用前序实测值并标明假设与核对点，硬预算（`0 美元`、`d <= 3`）独立列出。
  4. **风险清单与首个竖切片**：**通过**——立项期义务 `R-01`–`R-03` 均已退休，`R-04`–`R-06` 消除方式明确，`M-01` 为真实竖切片。
- **准入结论**：**通过**，将状态头推进至 `status: 实现中`、`next-step: M-01-S1`，并在 `delta-relational-selection-acceptance.md` 写入 `M-01-S1` 的完成条件、预期与预计投入。
