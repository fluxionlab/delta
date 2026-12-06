# M-02 `.mbti` 公开接口审计与 `rxTime.spec.ts` 规格对照

## 1. `src/time/pkg.generated.mbti` 公开接口审计

- **包名**：`fluxionlab/delta/time`
- **`src/time/moon.pkg` 依赖**：仅导入 `"fluxionlab/delta/core"`（无其它仓库内部包依赖，无任何宿主平台 API 依赖）。
- **公开导出符号清点（零私有类型泄漏）**：
  - `pub(open) trait Clock`：`now_ms(Self) -> Double`、`set_timeout(Self, Double, () -> Unit) -> TimerId`、`set_interval(Self, Double, () -> Unit) -> TimerId`、`cancel_timer(Self, TimerId) -> Unit`。
  - `pub struct TimerId`（`#valtype #derive(Eq, Hash, @debug.Debug)`，私有字段）：`TimerId::new(Int64) -> Self`、`TimerId::raw(Self) -> Int64`。
  - `pub struct VirtualClock`（私有字段，`pub impl Clock for VirtualClock`）：`new(initial_ms? : Double)`、`now_ms`、`pending_count`、`next_due_ms`、`set_timeout`、`set_interval`、`cancel_timer`、`advance_by`、`advance_to`。
  - `pub struct RxTime`（私有字段）：`new(@core.Runtime, &Clock)`、`add`/`add_atom`/`add_time`、`sub`/`sub_atom`/`sub_time`、`mul`/`mul_atom`、`div`/`div_atom`、`simplify`、`resolve`、`gt`/`gt_atom`/`gt_time`、`lt`/`lt_atom`/`lt_time`、`eq`/`eq_atom`/`eq_time`、`subscribe`、`dispose`/`destroy`、`is_resolved`、`is_alive`。
- **内部私有实现类型核查**：`TimerEntry`、`TimeOp`、`TimerStateBox`、`RxTimeState`、`FLIP_OFFSET_MS`、`is_finite_double`、`cancel_box_timer`、`simplify_ops`、`compute_flip_time` 均未出现在 `src/time/pkg.generated.mbti` 中，零私有类型泄漏。
- **外部包消费探针验证**：见 `ext_mbti_probe.txt`（独立临时包仅导入 `fluxionlab/delta/core` 与 `fluxionlab/delta/time`，实现外部 `Clock` 并驱动 `RxTime` 的 `gt_atom`/`eq`/`subscribe`/`dispose` 及 `RetainedDiagnostics::is_clean()`，三后端 `moon check --deny-warn` 与 `moon test` 零警告全绿）。

## 2. 只读参考 `/Users/camus/Work/axii/data0/__tests__/rxTime.spec.ts` 4 组用例对照

| 原版 `rxTime.spec.ts` 用例 | 对应 `src/time/time_test.mbt` 确定性测试 | 语义核对 |
|---|---|---|
| #1 `basic` (`L12-L19`)：`time.gt(now + 100)`，初始 `false`，等待 `105ms` 后 `true` | `rx_time spec parity: basic (data0 rxTime.spec.ts #1)` (`L262-L282`) | 一致，并额外断言 `+2.0ms` 微偏移保护（`+101ms` 仍为 `false`，`+105ms` 翻为 `true`）、`pending_count() == 0` 及 `RetainedDiagnostics::is_clean()` |
| #2 `basic operations` (`L21-L28`)：`time.sub(createdAt).gt(100)` | `rx_time spec parity: basic operations (data0 rxTime.spec.ts #2)` (`L285-L300`) | 一致，断言初始 `false`、`+105ms` 为 `true`、`pending_count() == 0`、`is_clean()` |
| #3 `operations with RxTime as operation value` (`L30-L38`)：`time.mul(3).sub(new RxTime()).lt((new RxTime()).add(100).add(now))` | `rx_time spec parity: operations with RxTime as operation value (data0 rxTime.spec.ts #3)` (`L303-L322`) | 一致，断言初始 `true`、`+105ms` 为 `false`、`pending_count() == 0`、`is_clean()` |
| #4 `operation with atom value` (`L40-L53`)：`time.sub(createdAt).gt(limit)`，`limit(-1)` 立即 `true`、`limit(100)` 立即 `false`、`+105ms` 为 `true` | `rx_time spec parity: operation with atom value (data0 rxTime.spec.ts #4)` (`L325-L351`) | 一致，并额外断言切到过去时旧定时器立即取消（`pending_count() == 0`）、切回未来时重排单次定时（`pending_count() == 1`）、触发后 `0` 残留 |

## 3. `M-02` 新增边界、对抗与压测清单（`src/time/stress_test.mbt`，39 项测试）

- `VirtualClock`：0 延迟回调链式注册 0 延迟定时 FIFO、周期重排与同刻取消 FIFO、负初始时间跨 `0.0` 重入注册/取消、周期定时 2^53 精度停滞与溢出 `panic`、全套 `new`/`set_timeout`/`set_interval`/`advance_by`/`advance_to` 非法参数及重入 `advance_to` `panic`。
- `RxTime`：3 层嵌套 `RxTime` 含活 `Atom` 与快照隔离、自加/自减/自比较 `gt_time`/`lt_time`/`eq_time`、`NaN`/`±Inf`/除零/溢出延迟零泄漏与动态恢复、负初始时间跨 `0.0`、外层 `autorun` 重跑自动销毁内层定时器、`gt`/`lt`/`eq`/`subscribe` 回调内同步自销毁/父作用域销毁、`eq` 动态命中 `t_flip == now` 下游重入修改 `Atom`、`batch` 更新多 `Atom` 显式计数断言（仅 1 次 `compare`、1 次 `cancel`、1 次 `set_timeout`）、全部 `*_atom`/`*_time` 已解析写锁 `panic` 与 `subscribe` 非法参数 `panic`。
- **≥100 节点零泄漏压测**：120 个动态 `RxTime`（10 组两层嵌套作用域 × 10 节点混合 `gt`/`lt`/`eq`/`subscribe` + 10 个 `pause_collect_child` + 10 个 `without_owner`，含中途 `batch` 变更、分批销毁与值正确性断言）+ 100 轮快速创建-解析-变更-销毁循环压测，严格断言 `VirtualClock::pending_count() == 0` 且 `RetainedDiagnostics::is_clean() == true`。
