```text
status: 已完成
design-round: 0/3
cycle: 2/4
current-milestone: M-02
milestones: 2/2
risks: 4/4
progress: M-02 清单项剩余数(down): 2, 1 || 4, 0
reentries: 0
next-step: 无（任务已完成）
```

# 设计文档：`delta-rx-time`（Q-05）

## 1. 背景与基线

- **任务来源**：队列 `/Users/camus/Work/fluxionlab/delta/prompt/delta.md` 的 Q-05（`delta-rx-time`），在独立并行 worktree `/Users/camus/Work/fluxionlab/delta-rx-time`（分支 `delta-rx-time`）上实现子包 `src/time/`（`fluxionlab/delta/time`，仅依赖 `fluxionlab/delta/core`）。
- **基线快照**（证据：`docs/delta-rx-time/evidence/d0/baseline_ci.txt`）：
  - Git revision：`9d32af9e0ca061407b66b4fa1e22abcd169e5f7f`（分支 `delta-rx-time`，切自 `main`）。
  - 工作树状态：干净（仅新增未跟踪任务目录 `docs/delta-rx-time/`）。
  - 前置工具与远端权限：`moon`、`node`（v26.11.1）、`gh`（已登录 `github.com` 账号 `sskyy`，具备 `repo` 权限）均就绪；远端 `origin` 指向 `https://github.com/fluxionlab/delta.git`。
  - 基线全量门禁：`bash scripts/ci.sh` 六段全绿，`native` / `js` / `wasm-gc` 三后端均为 `189/189 passed`、`0 warnings`、`.mbti` 零漂移（首次冷跑约 `4.50s`，热缓存约 `0.27s`）。
- **上游依赖与只读参考事实**：
  - `src/core/pkg.generated.mbti` 已提供 `Runtime`、`OwnerScope`（含 `create_scope`、`with_scope`、`on_cleanup`、`dispose`、`is_alive`）、`Atom[T]`（含 `new`、`fixed`、`get`、`peek`、`set`、`dispose`）、`autorun_with_options`（含 `TrackContext::on_cleanup`、`pause_collect_child`、`resume_collect_child`）、`Runtime::without_owner` 及 `RetainedDiagnostics::is_clean()`。
  - 原版只读参考 `/Users/camus/Work/axii/data0/src/RxTime.ts`（156 行）与 `__tests__/rxTime.spec.ts`（54 行）已完整核对，严禁写操作。

## 2. 目标与完成定义

| Task 条目 | 对应设计决定与交付物 | 确立方式 |
|---|---|---|
| 核心目标 1（`Clock` Trait 与 `VirtualClock`） | `D-01`、`D-02`；`src/time/clock.mbt`、`src/time/virtual_clock.mbt` | 契约 `C-01`：`bash scripts/ci.sh` + `src/time/` 三后端白盒/黑盒测试（排序、取消、周期、边界、外部自定义 `Clock` 实现、`pending_count() == 0`） |
| 核心目标 2（`RxTime` 线性时间引擎与零泄漏生命周期） | `D-03`、`D-04`、`D-05`；`src/time/rx_time.mbt` | 契约 `C-02`：`bash scripts/ci.sh` + `src/time/` 三后端测试（线性化简、正负斜率翻转、动态 `Atom` 重排、`eq` 语义、`subscribe`、已解析拒绝追加、`OwnerScope::dispose` 零残留）+ `origin/main` 干净克隆核验 |
| `R-01`（承重：目标 1）`TimerId` 与 `Clock` Trait | `D-01` | `src/time/pkg.generated.mbti` 契约检查 + 跨包自定义 `Clock` 实现测试（三后端零警告） |
| `R-02`（承重：目标 1）`VirtualClock` 确定性调度 | `D-02` | `VirtualClock` 单元测试（`advance_by`/`advance_to`、同刻 FIFO、周期重排、回调重入注册/取消、非法参数 `panic`、`pending_count() == 0`） |
| `R-03`（承重：目标 2）`RxTime` 线性组合、`simplify()` 与解析锁 | `D-03`、`D-04`、`D-05` | `simplify()` 线性化简与递归 `Atom` 追踪测试、自加 `t.add_time(t)` 测试、已解析后调用 `add*`/`sub*`/`mul*`/`div*` 触发 `panic` 测试 |
| `R-04`（承重：目标 2）`resolve`/`gt`/`lt`/`eq` 边界定时与重排 | `D-04` | 正负斜率翻转、`t_flip == now`、`t_flip < now`（0 定时器）、$c = 0$/除零/非有限数（0 定时器）、动态 `Atom` 偏移/系数修改重排或取消定时器、正向 `+2.0` ms 微偏移保护与 `eq` 精确命中/退出测试 |
| `R-05`（承重：目标 2）`subscribe` 与 `OwnerScope` 零泄漏无环 | `D-05` | `subscribe(interval)` 周期推送测试、`OwnerScope::dispose()` / `RxTime::destroy()` / `RxTime::dispose()` / `pause_collect_child()` / 回调内重入销毁后 `pending_count() == 0` 且 `RetainedDiagnostics::is_clean() == true` |
| `R-06`（承重：目标 1、2）规格对照与三后端零警告全绿 | `M-01`、`M-02` | 对照 `rxTime.spec.ts` 全部 4 组用例 + 扩展边界/≥100 节点压测，`bash scripts/ci.sh` 三后端零警告、`.mbti` 零漂移 |
| `R-07`（边界约束与合入 `main`） | `D-06`、`M-02` | `git diff --name-only origin/main -- src/` 仅含 `src/time/`、`src/time/moon.pkg` 仅导入 `fluxionlab/delta/core`、`/Users/camus/Work/axii/data0` 零修改；PR 合入 `main` 后验收者在 `origin/main` 干净克隆运行 `bash scripts/ci.sh` 全绿 |

**完成定义**：契约 `C-01` 与 `C-02` 全部通过，风险 `R-01`–`R-04` 全部 `已退休`，里程碑 `M-01` 与 `M-02` 均为 `已完成`（含 PR 合入 `main` 并在 `origin/main` 干净克隆核验全绿）。

## 3. 决定登记

### D-01：`TimerId`（`#valtype`）与 `pub(open) trait Clock` 接口
- **结论**：
  - 定义 `#valtype #derive(Eq, Hash, Debug) pub struct TimerId { priv raw : Int64 }`，公开 `TimerId::new(Int64) -> TimerId` 与 `TimerId::raw(Self) -> Int64`，允许下游包自定义 `Clock` 实现构造与还原底层定时器 ID。
  - 定义 `pub(open) trait Clock`：
    - `fn now_ms(Self) -> Double`
    - `fn set_timeout(Self, Double, () -> Unit) -> TimerId`
    - `fn set_interval(Self, Double, () -> Unit) -> TimerId`
    - `fn cancel_timer(Self, TimerId) -> Unit`
- **理由**：`Double` 毫秒时间戳与 `RxTime` 线性运算 $c \cdot t + k$ 和 $t_{\text{flip}} = -k / c$ 完全同型，避免 `Int64 <-> Double` 截断漂移，且 IEEE 754 `Double` 在 `native`/`js`/`wasm-gc` 语义完全一致；`TimerId::new`/`raw` 是外部包实现 `pub(open) trait Clock` 的必需入口。
- **证据位置**：`docs/delta-rx-time/evidence/d0/d0_experiments.txt`（实验 1 验证外部 `impl @time.Clock for CustomClock` 与 `&Clock` 在三后端 `--deny-warn` 全绿）。
- **被否替代方案**：
  - 方案 B1：使用 `Int64` 毫秒时间戳——需在每次 `simplify`/`resolve` 做浮点与整型往返转换且丢失亚毫秒除法精度（如 `div(3.0)`）。
  - 方案 B2：私有 `TimerId` 构造器——会导致包外无法实现 `pub(open) trait Clock`。
- **若错的返工后果**：修改 `Clock` Trait 签名将破坏全部 `VirtualClock`、`RxTime` 及其测试与下游门面 Q-07，属于跨里程碑接口返工（故已在 d0 实验验证）。

### D-02：`VirtualClock` 纯内存确定性调度器设计
- **结论**：
  - 提供 `VirtualClock::new(initial_ms? : Double = 0.0) -> VirtualClock`（拒绝 `NaN`/`Inf`）、`VirtualClock::now_ms`、`VirtualClock::advance_by(delta_ms : Double)`、`VirtualClock::advance_to(target_ms : Double)`、`VirtualClock::pending_count() -> Int32`、`VirtualClock::next_due_ms() -> Double?`，并 `pub impl Clock for VirtualClock`。
  - 内部为每个活动定时器分配严格单调递增 `id : Int64`（从 `1L` 起永不复用，确保过期/重复 `cancel_timer` 恒幂等安全）与排程序号 `seq : Int64`。
  - 调度规则：
    - `set_timeout(delay_ms, cb)`：拒绝 `NaN`/`Inf`（`abort`）；有限负值钳位至 `0.0`，`due_ms = now + eff_delay`。
    - `set_interval(interval_ms, cb)`：拒绝 `NaN`/`Inf` 或 `<= 0.0`（`abort`），防止推进时同刻死循环；`due_ms = now + interval_ms`。
    - `advance_by(delta_ms)` / `advance_to(target_ms)`：拒绝 `NaN`/`Inf`、负步长/回退时间以及回调内重入调用 `advance_*`（`abort`）。循环选取 `due_ms <= target_ms` 中 `(due_ms, seq)` 最小的活动项：将 `now` 推进至 `entry.due_ms`；若为单次定时则先从表中移除再执行回调（释放闭包并使回调内 `pending_count()` 准确）；若为周期定时则先推进 `entry.due_ms += step`（验证 `next_due > old_due` 防止极大浮点精度停滞死循环）并赋予新 `seq` 再执行回调（若回调内调用 `cancel_timer` 则立即移除且不再触发）。全部到期项执行完后设 `now = target_ms`。
    - `advance_by(0.0)` 会触发所有 `due_ms <= now`（即 `0.0` 延迟）的单次定时器。
- **理由**：确定性升序 + 同刻 FIFO + 触发前状态落地 + 回调内重入注册/取消安全，可无抖动复现全部时间不等式翻转与边界场景。
- **证据位置**：`docs/delta-rx-time/evidence/d0/d0_experiments.txt`（实验 1 验证推进与取消零残留）。
- **被否替代方案**：
  - 方案 B1：先执行全部到期回调快照再统一更新 `now`——会导致早到期回调看到的 `now_ms()` 偏大、且早到期回调取消晚到期定时器时失效。
- **若错的返工后果**：影响 `RxTime` 翻转时序断言与 `pending_count()` 判定，将在 `M-01` 验收中被直接捕获。

### D-03：`RxTime` 链式 API 与无环操作树快照
- **结论**：
  - 构造器：`RxTime::new(rt : @core.Runtime, clock : &Clock) -> RxTime`。
  - 线性算子采用零装箱具名链式方法（返回 `Self` 以保持与 TS 一致的流畅写法）：
    - `add(Double)`、`add_atom(@core.Atom[Double])`、`add_time(RxTime)`
    - `sub(Double)`、`sub_atom(@core.Atom[Double])`、`sub_time(RxTime)`
    - `mul(Double)`、`mul_atom(@core.Atom[Double])`
    - `div(Double)`、`div_atom(@core.Atom[Double])`
  - 比较与解析方法：
    - `simplify(Self) -> (Double, Double)`（返回 `(coefficient, constant)`）
    - `resolve(Self, (Double) -> Bool) -> @core.Atom[Bool]`
    - `gt(Double)`、`gt_atom(@core.Atom[Double])`、`gt_time(RxTime)`
    - `lt(Double)`、`lt_atom(@core.Atom[Double])`、`lt_time(RxTime)`
    - `eq(Double)`、`eq_atom(@core.Atom[Double])`、`eq_time(RxTime)`
    - `subscribe(Self, Double) -> @core.Atom[Double]`
    - `dispose(Self) -> Unit`、`destroy(Self) -> Unit`、`is_resolved(Self) -> Bool`、`is_alive(Self) -> Bool`
  - `add_time(other)` / `sub_time(other)` 在追加时**值拷贝快照** `other.operations`（构成不可变嵌套 `Array[TimeOp]`，保留其中全部活 `@core.Atom[Double]` 句柄），不持有对 `other : RxTime` 的对象引用。
- **理由**：MoonBit 无无标签联合类型，具名方法符合项目画像第 3.4/5.3 节与 Task 降级分支，写法与原版 `time.sub(created_at).gt_atom(limit)` 几乎一致且无多余枚举包装；值拷贝 `other.operations` 从物理结构上杜绝 `RxTime <-> RxTime` 引用环，并使 `t.add_time(t)` 正确化简为 $2 \cdot (c t + k)$ 而不会栈溢出。
- **证据位置**：`/Users/camus/Work/axii/data0/src/RxTime.ts`（第 12–155 行）与 `__tests__/rxTime.spec.ts`（第 12–53 行）。
- **被否替代方案**：
  - 方案 B1：仅提供 `TimeValue` 枚举包装（`time.sub(Const(x)).gt(Signal(y))`）——每次调用均需显式枚举包装，在高频表达式中冗长。
  - 方案 B2：在 `operations` 中直接保存 `RxTime` 引用——在 `t.add_time(t)` 或互相追加时会引入无限递归与 Perceus 引用环风险。
- **若错的返工后果**：修改公开方法签名会影响 Q-07 门面与 `src/time/` 全部黑盒测试。

### D-04：线性化简、边界翻转时刻求解与 `+2.0` ms 正向微偏移保护
- **结论**：
  - `simplify()` 从 `(c = 1.0, k = 0.0)` 开始按顺序归约全部操作，读取 `Atom[Double]` 时调用 `.get()` 以自动在当前追踪上下文（含 `autorun` 与外层 `Computed`）注册依赖。
  - 翻转时刻求解：计算 `t_flip = -k / c`。有效翻转前提：`c != 0.0` 且 `c`、`k`、`t_flip` 均为有限数（`!is_nan() && !is_inf()`）。否则不注册任何定时器（包括 $c = 0$、除零产生 `Inf`/`NaN`）。
  - **`resolve(compare)`、`gt*`、`lt*` 定时策略**：
    - 立即计算 `result.set(compare(now * c + k))`。
    - 仅当有效翻转且 `t_flip >= now` 时，注册**单次**边界定时器，延迟 `delay = (t_flip - now) + 2.0`（保留原版 `RxTime.ts:108` 的 `+2.0` ms 正向微偏移保护，杜绝浮点边界抖动；同时采用 `>=` 而非严格 `>` 修复原版 `time.gt(now)` 在 `t_flip == now` 时初始为 `false` 却永不注册定时器而永久卡死的边界漏洞）。若 `t_flip < now`（翻转点已在过去），不注册定时器。
    - 回调触发时仅执行 `result.set(compare(clock.now_ms() * c + k))`，零轮询。
  - **`eq*` 精确命中与退出策略**：
    - 立即计算 `v = now * c + k`、`result.set(v == 0.0)`。
    - 若有效翻转且 `t_flip > now`：注册单次定时器于精确时刻 `delay = t_flip - now`；触发时计算 `hit = (clock.now_ms() * c + k == 0.0)` 并 `result.set(hit)`；若 `hit` 为真且此时仍存活（检查 `alive_flag` 防止 `result.set` 下游重入销毁泄漏）且无新 `autorun` 覆盖，再注册单次退出定时器于 `+2.0` ms 以在越过精确点后将 `eq` 翻回 `false`。
    - 若有效翻转且 `t_flip == now`（初始已命中 `true`）：注册单次退出定时器于 `+2.0` ms。
    - 任意时刻每个 `RxTime` 至多存在 `1` 个挂起定时器，全程零轮询。
- **理由**：既严格保留原版 `+2.0` ms 正向微偏移保护与零轮询单次定时特性，又使 `gt(now)` 边界与 `VirtualClock` 下的 `eq(future_ms)` 拥有完备可验证的确定性语义。
- **证据位置**：`/Users/camus/Work/axii/data0/src/RxTime.ts:90-134` 及 `docs/delta-rx-time/evidence/d0/d0_experiments.txt`。
- **被否替代方案**：
  - 方案 B1：严格沿用 `t_flip > now` 且 `eq` 也直接加 `+2.0` ms——在 `VirtualClock` 下会导致 `time.gt(now)` 永久为 `false` 且 `time.eq(now + 100.0)` 永远观测不到 `true`。
- **若错的返工后果**：影响不等式/等式翻转行为测试，可在 `M-01` 内局部调整不波及外部包接口。

### D-05：解析状态锁与单源 `own_scope` 无环零泄漏生命周期
- **结论**：
  - `RxTime` 内部状态为 `Unresolved | Resolved(@core.OwnerScope, Ref[Bool], Ref[TimerId?])`：
    - `add*`/`sub*`/`mul*`/`div*` 仅在 `Unresolved` 下允许，否则 `abort("RxTime can not be modified after resolved")`。
    - `resolve`/`gt*`/`lt*`/`eq*`/`subscribe` 仅在 `Unresolved` 下允许，二次调用 `abort("RxTime has already been resolved")`。
    - 参数校验（如 `subscribe` 的 `interval_ms` 必须有限且 `> 0.0`）必须在创建 `own_scope` 与变更状态之前执行，确保非法调用不泄漏任何 Arena 槽位。
  - **单源 `own_scope` 归属（防 Q-02 `DEF-01` 复现）**：
    - 解析时调用 `let own_scope = self.rt.create_scope()`（遵循 `active_owner_scope()`，自动接入当前活动 `OwnerScope`，且在 `pause_collect_child()` / `without_owner()` 下干净脱离）。
    - 结果 `Atom` 与内部 `autorun_with_options` 均在 `own_scope.with_scope(...)` 内创建。
    - 定时器状态存放在独立轻量盒子 `(alive_flag : Ref[Bool], timer_ref : Ref[TimerId?])` 中，**绝不持有对 `RxTime` 或 `@core.Runtime` 的引用**；`own_scope.on_cleanup` 与 `autorun` 内部的 `ctx.on_cleanup` 仅捕获 `(clock, alive_flag, timer_ref)` 执行幂等取消，彻底杜绝 Perceus 引用环。
    - 定时回调内通过 `expected_id` 令牌与 `alive_flag.val` 双重校验，并在调用 `result.set(...)` **之前**清除 `timer_ref.val = None`，保证即使下游监听者在 `result.set` 内同步调用 `dispose()` 也零泄漏、零过期写入。
    - `RxTime::dispose()`（及兼容别名 `RxTime::destroy()`）幂等调用 `own_scope.dispose()`（未解析时直接标记为已销毁且不分配任何 Arena 槽位）。
- **理由**：单源 `own_scope` 一次解决父作用域销毁、长寿父作用域提前 `dispose`、`autorun` 重跑取消旧定时器以及 `pause_collect_child()` 脱离四类生命周期问题，同时保证零 Perceus 强引用环。
- **证据位置**：`src/core/runtime.mbt:341-354`、`docs/delta-patch-and-list/retro.md`（`DEF-01` 复盘）及 `docs/delta-rx-time/evidence/d0/d0_experiments.txt`（实验 1 & 2 验证正常销毁、`pause_collect_child` 脱离与负向对照泄漏捕获）。
- **被否替代方案**：
  - 方案 B1：直接在调用方当前作用域分别调用 `Atom::new`、`autorun`、`rt.on_cleanup`——在 `pause_collect_child()` 下会复现 Q-02 `DEF-01` 的归属漂移缺陷，且显式 `destroy()` 时会在长寿父作用域残留无用清理闭包。
- **若错的返工后果**：引入挂起定时器泄漏或 Arena 槽位残留，直接违反核心目标 2（残余容忍为 `0`）。

### D-06：并行 worktree 强隔离与 PR 合入 `main` 闭环
- **结论**：
  - 全程只在 `/Users/camus/Work/fluxionlab/delta-rx-time`（分支 `delta-rx-time`）的 `src/time/` 与 `docs/delta-rx-time/` 新增/修改文件，`src/time/moon.pkg` 仅导入 `"fluxionlab/delta/core"`。
  - 每个工作步检查点提交均推送至 `origin delta-rx-time`（不直接推送 `main`）。
  - 最后一个里程碑（`M-02`）完成全部边界/压测并通过本机门禁后，工作者执行 `git fetch origin && git merge origin/main`（不用 rebase）、再次运行 `bash scripts/ci.sh` 全绿并推送 `origin delta-rx-time`，执行 `gh pr create --fill` 与 `gh pr merge --merge` 合入 `main`；验收者在 `origin/main` 的干净克隆上运行 `bash scripts/ci.sh` 独立核验。
- **理由**：遵循队列并发 worktree 强隔离要求，确保与并行运行的 Q-03（`src/list_ops/`）、Q-04（`src/map/`、`src/set/`）合并零冲突。
- **证据位置**：`docs/delta-rx-time/delta-rx-time-task.md`（「任务特定说明」与 `R-07`）及 `docs/delta-rx-time/evidence/d0/baseline_ci.txt`（`gh auth status` 已就绪）。
- **被否替代方案**：无（任务明文约束）。
- **若错的返工后果**：修改共享文件将与并行分支冲突，绕过 PR 或跳过 `origin/main` 干净克隆核验将违反队列收尾条件。

## 4. 风险清单

| 编号 | 不确定的量 | 依赖它的决定 | 状态 | 消除方式与分支 |
|---|---|---|---|---|
| `R-01` | MoonBit 1.0 下 `#valtype` `TimerId`、`pub(open) trait Clock` 跨包外部实现、`&Clock` 对象、`Double::is_nan`/`is_inf` 与 `own_scope` + `pause_collect_child()` 清理机制在三后端 `--deny-warn` 是否零警告成立 | `D-01`、`D-05` | **已退休**（d0） | 立项期义务：已在隔离克隆 `/tmp/delta_d0_rx_time_probe` 编译并三后端运行探针（`d0_experiments.txt` 实验 1），`native`/`js`/`wasm-gc` 零警告 `1/1 passed`；外部 `CustomClock` 与 `pause_collect_child()` 脱离均验证成立。 |
| `R-02` | `VirtualClock::pending_count() == 0` + `RetainedDiagnostics::is_clean()` 验收契约是否具备真实负向判别力，以及隔离 worktree / `gh` CLI 权限是否就绪 | `D-02`、`D-05`、`D-06` | **已退休**（d0） | 立项期义务：`d0_experiments.txt` 实验 2（故意省略 cleanup 注册）立即红灯失败 `FAILED: 1 != 0`（退出码 2）；`baseline_ci.txt` 验证基线 `189/189` 全绿且 `gh auth status` 有效。 |
| `R-03` | 完整 `RxTime`（含嵌套 `RxTime`、`Atom` 系数/偏移动态更新、正负斜率、`t_flip == now`、`eq` 命中与退出、`subscribe` 周期订阅、回调内重入销毁）在三后端下是否存在浮点边界抖动、重复通知或定时器/Arena 泄漏 | `D-02`、`D-03`、`D-04`、`D-05` | **已退休**（c=1） | 在 `M-01` 竖切片通过完整白盒/黑盒测试（40 项）、3 项变异自查与验收者 5 项对抗探针（三后端 `native`/`js`/`wasm-gc` 全绿，证据：`evidence/cycle-1/acceptance_c1.txt`）消除；预登记的浮点残差分支已在 `resolve_eq` 落地（`hit_now == flip_ms || hit_now == expected_hit_ms` 及 `initial_hit` 的 `flip_ms == now`）并三后端实测通过。 |
| `R-04` | 分支 `delta-rx-time` 合并同期已入主干的 `origin/main`（如 Q-03/Q-04 PR）时是否出现意外构建/接口冲突，以及合并后 `origin/main` 干净克隆上全量门禁与外部包 `.mbti` 消费是否全绿 | `D-06` | **已退休**（c=2） | 已在 `M-02` 实测 `git fetch origin && git merge origin/main` 零冲突、PR `#1`（`12d6c699a23202253d2980f375937c3a324ddbaf`）`MERGED` 合入 `origin/main`，并由 `c=2` 验收者在从 `origin/main` 克隆的干净副本上独立运行 `bash scripts/ci.sh`（三后端 `268/268 passed`、`0 warnings`、`.mbti` 零漂移）及 4 项跨包独立消费与对抗探针（三后端 `4/4 passed`）全部通过（证据：`evidence/cycle-2/acceptance_c2.txt`）。 |

## 5. 验收契约

### C-01（核心目标 1：`Clock` Trait 与 `VirtualClock`）
- **类别**：A 类（外部可执行判定器）。
- **人口的权威来源**：仓库 `src/time/` 全部源文件与测试（由 `moon.mod` + `src/time/moon.pkg` 自动发现，不手写文件清单），经 `bash scripts/ci.sh` 覆盖 `native`、`js`、`wasm-gc` 三个编译目标。
- **信任基**：MoonBit 1.0 工具链（`moon fmt`、`moon info`、`moon check --deny-warn`、`moon test`）、IEEE 754 `Double` 算术语义、仓库既有 `scripts/ci.sh` 门禁与已验收的 `src/core/` `RetainedDiagnostics`。
- **未知即失败**：任何测试失败、任何编译警告（`--deny-warn`）、任何 `.mbti` 未提交漂移、或 `pending_count() != 0` 均直接导致命令非零退出失败。
- **残余容忍**：销毁或全部取消后 `VirtualClock` 挂起定时器泄漏容忍为 `0`；三后端编译警告与测试失败容忍为 `0`（逐字摘自 Task「价值判断」）。
- **资格化方式**：正向对照（完整注册并取消/推进后全绿）+ 负向对照（变异删除取消/清理逻辑或破坏排序后断言必须红灯失败，还原后转绿）。
- **d0 真实切片运行记录**（证据：`docs/delta-rx-time/evidence/d0/d0_experiments.txt`、`baseline_ci.txt`）：
  - 基线全仓门禁：通过 `189` / 失败 `0` / 未知 `0`（`native`/`js`/`wasm-gc` 三后端一致），冷跑 `4.50s`、热跑 `0.27s`。
  - `src/time/` 探针切片（含 `VirtualClock` + 外部 `CustomClock` 实现）：通过 `1` / 失败 `0` / 未知 `0`，单位成本 `native 0.64s`、`js 0.16s`、`wasm-gc 0.14s`；负向对照（省略 cleanup）失败 `1` / 通过 `0`（退出码 `2`，精确捕获 `1 != 0` 定时器泄漏）。

### C-02（核心目标 2：`RxTime` 线性时间响应式引擎、`OwnerScope` 零泄漏与合入 `main`）
- **类别**：A 类（外部可执行判定器）。
- **人口的权威来源**：仓库 `src/time/` 全部白盒/黑盒测试与原版只读参考 `/Users/camus/Work/axii/data0/__tests__/rxTime.spec.ts` 全部同步用例集合（4 组核心用例 + 扩展边界与压测），经 `bash scripts/ci.sh`（三后端）及 `git diff --name-only origin/main -- src/` 目录边界检查判定；终态以 `origin/main` 干净克隆上的 `bash scripts/ci.sh` 为准。
- **信任基**：同 `C-01`，加 Git 合并基线检查（`git merge-base --is-ancestor`）与 `src/core/` `OwnerScope`/`RetainedDiagnostics`。
- **未知即失败**：任一断言失败、`pending_count() != 0`、`RetainedDiagnostics::is_clean() == false`、目录越界改动非 `src/time/` 源码、或 `origin/main` 干净克隆 `bash scripts/ci.sh` 非零退出均直接失败。
- **残余容忍**：`OwnerScope::dispose` 或显式销毁后 `VirtualClock` 挂起定时器泄漏容忍为 `0`；`RetainedDiagnostics` 存活节点与边残留容忍为 `0`；三后端编译警告与测试失败容忍为 `0`（逐字摘自 Task「价值判断」）。
- **资格化方式**：正向对照 + 负向对照（变异去掉 `on_cleanup` 定时取消、去掉已解析写锁或放宽翻转条件，确认测试红灯失败并还原转绿）。
- **d0 真实切片运行记录**（证据：`docs/delta-rx-time/evidence/d0/d0_experiments.txt`）：
  - 切片运行（`probe_resolve_gt` 覆盖初始求值、动态改 `Atom` 取消/重排定时器、`VirtualClock::advance_to` 翻转、`root.dispose()` 零挂起定时器与 `RetainedDiagnostics::is_clean() == true`、`pause_collect_child()` 脱离）：通过 `1` / 失败 `0` / 未知 `0`（三后端单位成本 `0.14s–0.64s`）；负向对照成功拒绝（`FAILED: 1 != 0`，退出码 `2`）。

## 6. 圈计划

### M-01（竖切片：`Clock` Trait、`VirtualClock` 与 `RxTime` 核心引擎端到端跑通）
- **状态**：`已完成`
- **前置里程碑**：无
- **可观察结果**：在 `src/time/` 交付 `moon.pkg`、`clock.mbt`、`virtual_clock.mbt`、`rx_time.mbt`、`pkg.generated.mbti` 及核心白盒/黑盒测试，端到端跑通 `Clock` Trait、`VirtualClock`、`RxTime` 线性化简、`resolve`/`gt`/`lt`/`eq`（正负斜率 + 动态 `Atom` 重排 + 正向微偏移保护 + `eq` 精确命中与退出）、`subscribe` 周期订阅、已解析拒绝追加、`OwnerScope::dispose` / `destroy` / `dispose` 后 `pending_count() == 0` 且 `RetainedDiagnostics::is_clean() == true`；检查点推送到 `origin delta-rx-time`。
- **覆盖 Task 要求**：`R-01`、`R-02`、`R-03`、`R-04`、`R-05`、`R-06`（核心契约部分）、`R-07`（目录隔离与推送分支部分）。
- **退休风险**：`R-03`。
- **验收命令**：
  - `bash scripts/ci.sh`
  - `git diff --name-only origin/main -- src/`（输出仅含 `src/time/`）
  - `git -C /Users/camus/Work/axii/data0 status --porcelain`（无任何改动）
- **进度量**：`未完成里程碑数(down)`（初值 `2`；`M-01` 完成后按需切换或继续推进至 `M-02 清单项剩余数(down)`）。
- **量反映不了的完成条件**：
  1. `rxTime.spec.ts` 全部 4 组用例（`basic`、`basic operations`、`operations with RxTime as operation value`、`operation with atom value`）均有对应的纯内存 `VirtualClock` 确定性测试通过。
  2. 正斜率与负斜率不等式翻转、`t_flip == now`、$c = 0$/过去时刻不注册定时器、`eq` 精确点命中与越界退出均被验证。
  3. 已解析后调用 `add*`/`sub*`/`mul*`/`div*` 及重复调用 `resolve`/`subscribe` 均在 `js`/`wasm-gc` 下通过 `panic` 测试验证被拒绝。
  4. `OwnerScope::dispose()`、`RxTime::destroy()`/`dispose()` 与 `pause_collect_child()` 脱离路径后 `VirtualClock::pending_count() == 0` 且 `RetainedDiagnostics::is_clean() == true`。
  5. 检查点已推送到 `origin delta-rx-time`。
- **初始步划分**：
  - **`M-01-S1`**：实现 `src/time/` 全部核心模块（`moon.pkg`、`clock.mbt`、`virtual_clock.mbt`、`rx_time.mbt`）及核心白盒/黑盒契约测试，执行 `moon info && moon fmt`、3 项真实变异自查、`bash scripts/ci.sh` 全绿，提交检查点并推送 `origin delta-rx-time`，标 `M-01` 为 `待审`。
- **估算圈数及依据**：`1–2 圈`（参考 Q-02 实测单步实现约 `9.5m` + 验收 `5.5m`，若 0 缺陷 1 圈完成，若对抗审查发现 1 项缺陷 2 圈收敛）。

### M-02（边界对抗压测、外部 `.mbti` 核查与 PR 合入 `main` 终态核验）
- **状态**：`已完成`
- **前置里程碑**：`M-01`
- **可观察结果**：补齐全面边界/对抗/压测测试（`VirtualClock` 重入注册与取消、同刻 FIFO、极大时间步长防护、非法参数 `panic`；`RxTime` 嵌套 `RxTime` 含动态 `Atom`、自加 `t.add_time(t)`、除零/`NaN`/`Inf`、回调内同步 `dispose` 自身/父作用域、`batch` 内修改多 `Atom` 仅触发一次重算与单次定时重排、≥100 节点动态作用域与 `RxTime` 批量创建销毁零泄漏压测）；完成外部消费 `.mbti` 审计；将最新 `origin/main` 合并进 `delta-rx-time`（`git merge origin/main`，不用 rebase），本地 `bash scripts/ci.sh` 全绿后推送并执行 `gh pr create --fill` 与 `gh pr merge --merge` 合入 `main`；验收者在 `origin/main` 干净克隆上独立运行 `bash scripts/ci.sh` 与跨包探针全部通过。
- **覆盖 Task 要求**：`R-06`（全量规格对照与压测收口）、`R-07`（合入 `main` 与 `origin/main` 干净克隆独立核验）。
- **退休风险**：`R-04`。
- **验收命令**：
  - 在 `origin/main` 干净克隆上运行 `bash scripts/ci.sh`（六段全绿、`native`/`js`/`wasm-gc` 零警告、`.mbti` 零漂移）
  - 核验 PR 已 `MERGED` 且 `git merge-base --is-ancestor <产品检查点提交> origin/main` 退出 `0`
  - 核验 `src/` 相对任务基线在分支上仅新增 `src/time/`，且 `/Users/camus/Work/axii/data0` 无任何修改
- **进度量**：进入 `M-02` 时切换为 `M-02 清单项剩余数(down)`（初值 `4`：1 边界与压测补齐、2 `.mbti` 与只读规格核查、3 `merge origin/main` + 全绿推送、4 PR 合入 `main` 与 `origin/main` 干净克隆核验）。
- **量反映不了的完成条件**：
  1. ≥100 个动态 `RxTime`（混合 `gt`/`lt`/`eq`/`subscribe` 与嵌套作用域）在随机推进与分批销毁后 `VirtualClock::pending_count() == 0` 且 `RetainedDiagnostics::is_clean() == true`。
  2. `src/time/pkg.generated.mbti` 公开接口清晰、零内部私有类型泄漏，外部包可仅导入 `fluxionlab/delta/time` 实现自定义 `Clock` 并驱动 `RxTime`。
  3. 分支已通过 `git merge origin/main` 同步最新主干并通过本机 `bash scripts/ci.sh` 全绿，`gh pr merge --merge` 已将产品代码合入 `origin/main`。
  4. 验收者在 `origin/main` 干净克隆上独立运行 `bash scripts/ci.sh` 与外部包探针全绿。
- **初始步划分**：
  - **`M-02-S1`**：补齐全部边界/对抗/≥100 节点压测测试与规格/`.mbti` 核查证据，自查并通过本机 `bash scripts/ci.sh`，随后执行 `git fetch origin && git merge origin/main`、再次验证 `bash scripts/ci.sh` 全绿并提交推送 `origin delta-rx-time`，执行 `gh pr create --fill` 并 `gh pr merge --merge` 合入 `main`，标 `M-02` 为 `待审`。
- **估算圈数及依据**：`1–2 圈`（参考 Q-02 `M-03` 收口步实测 `9m` 工作者 + `5m` 验收者 1 圈收敛；预留 1 圈处理潜在边界修复）。

## 7. 估算与硬预算

- **单位成本来源**（实测自前序同仓库任务 `docs/delta-patch-and-list/retro.md` 终态总结）：
  - 工作者功能实现步均值：`9.5 分钟/步`；缺陷修复步均值：`2.5 分钟/步`。
  - 验收者均值：`5.5 分钟/圈`。
  - 独立评审：`4.0 分钟/次`；运行期复评率：`0 / 6 = 0%`。
  - `bash scripts/ci.sh` 实测单次耗时：冷跑 `4.5s`，热跑 `0.27s`；`src/time/` 切片测试三后端合计 `< 1s`。
- **总圈数估算**：`C = 4`（`M-01` 估算 `1–2` 圈，`M-02` 估算 `1–2` 圈；假设 `src/time/` 代码量较 `src/patch/+src/list/` 更精炼，每里程碑最多 1 次对抗缺陷返工）。
- **下一次估算核对点**：`M-01` 验收完成进入 `M-02` 时对照实测圈数与耗时复核。
- **硬预算**：
  - 付费验证上限：`0 美元`（来源：Task「价值判断」；当前已用量：`0 美元`）。
  - 其它时间/圈数硬限额：无（任务未设固定圈数上限；超过 `C` 不自动终止）。
