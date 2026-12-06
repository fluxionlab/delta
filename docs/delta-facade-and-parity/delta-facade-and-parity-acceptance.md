# 验收记录：`delta-facade-and-parity`

## 未闭合缺陷

无（首次立项评审 `d1` 已通过，尚未进入实现圈验收）。

## 根因与范围

无（基线 `7f851cc88ca5f54df816929cd3bb1eb5ad39ee6a` 经 `bash scripts/ci.sh` 核验三后端 `455/455 passed` 零警告，`/Users/camus/Work/axii/data0` `git diff --stat` 为空）。

## 下一步要达成的结果

- **目标里程碑与步**：`M-01`（竖切片）· `M-01-S1`（根包统一对外门面、双轨链式扩展与 `README.mbt.md` 可执行文档）。
- **要成立的不变量与覆盖范围**：
  1. **全 9 子包门面自足（`R-01`、`D-01`）**：根包 `src/` 完整重导出 `core`、`patch`、`list`、`list_ops`、`map`、`set`、`time`、`relational`、`selection` 九大子包的全部公开类型、错误、Trait 与自由函数（对照 9 份 `src/*/pkg.generated.mbti` 全集无遗漏），并提供 `D-01` 所列精简便捷构造器；其中 `rx_list_computed` 满足 `D-04` 不变量（单次 `Atom::set` 单次求值、`batch` 合并、动态分支裁剪、`scheduler?` 透传、活作用域内独立 `list.dispose()` 与外层 `scope.dispose()` 均零残留）。
  2. **双轨集合链式扩展与增量复杂度保真（`R-02`、`D-02`）**：支持原生 `|>` 管道与 `#valtype pub struct ListChain[T]` 链式调用（含 `D-02` 所列全部转换与终端方法），在 `N = 100` 元素列表上经显式闭包执行计数断言证明单元素变更保持 $O(|\Delta|)$ 不退化为全量重算。
  3. **`.mbti` 契约整洁与分层边界（`R-03`、`R-08`）**：`src/pkg.generated.mbti` 清晰稳定、无私有字段或内部实现类型泄漏，执行 `moon info && moon fmt` 后 `git diff --exit-code -- '*.mbti'` 零漂移；不引入反向依赖，不破坏既有 455 条测试，`/Users/camus/Work/axii/data0` 零修改。
  4. **可执行文档真实运行（`R-04`、`D-03`）**：根目录 `README.mbt.md` 补齐仅导入 `@delta` 的可执行文档示例（覆盖信号/作用域、集合增量流水线 `|>` 与 `chain`、关系分组与选区、`RxTime` 线性时间及 `RetainedDiagnostics` 销毁检查），通过 Git 跟踪的相对符号链接 `src/README.mbt.md -> ../README.mbt.md` 纳入 `moon test`，并在 `moon test -p fluxionlab/delta --target native -v` 输出中显式可见执行并通过。
  5. **黑盒契约测试与自查证据**：`src/delta_test.mbt` 仅导入 `@delta` 覆盖上述 9 子包符号、枚举/错误匹配、自定义 `Clock`/`Scheduler` 实现、双轨链式流水线与 `rx_list_computed` 全部边界；在 `docs/delta-facade-and-parity/evidence/cycle-1/` 留存完整门禁输出及 ≥3 组真实代码变异正负对照自查证据（应失败时失败，还原后通过）。
- **完成条件**：上述全部不变量成立、全部门禁命令零警告通过、工作树干净（含检查点提交）并在验收记录末尾写明「工作者提案」，在设计文档中将 `M-01` 标为 `待审`（不标 `已完成`）。
- **下一圈可二元判定的预期（供 `cycle 1` 验收者核对）**：
  1. `bash scripts/ci.sh` 与 `moon test --target all --release` 在独立干净克隆上零警告全绿，`moon test -p fluxionlab/delta --target native -v` 显式列出并执行 `README.mbt.md` doctest，且所有测试销毁后 `RetainedDiagnostics::is_clean() == true`。
  2. 对照全部 9 个子包 `src/*/pkg.generated.mbti`，`src/pkg.generated.mbti` 100% 导出其公开类型、错误、Trait 与自由函数且无内部类型泄漏；`src/delta_test.mbt` 仅依赖 `@delta` 且验证 `ListChain` 100 项增量计数不退化及 `rx_list_computed` 单次求值/`QueueScheduler`/独立与外层销毁零残留。
  3. `docs/delta-facade-and-parity/evidence/cycle-1/` 留存 ≥3 组真实代码变异正负对照记录，且 `/Users/camus/Work/axii/data0` `git diff --stat` 为空。
- **预计投入**：`1 步`（工作者约 `10–15 分钟` + 验收者约 `5 分钟`，费用 `0 美元`）。

## 门禁

- **完成应绿**：
  - `bash scripts/ci.sh`
  - `moon test -p fluxionlab/delta --target native -v`（输出须显式包含 `README.mbt.md` 测试项）
  - `moon test --target all --release`
- **不得退化**：
  - 既有 9 个子包全部 `455` 条测试（`native`、`js`、`wasm-gc`、`wasm --release`）零失败、零警告
  - `git diff --exit-code -- '*.mbti'` 为零漂移
  - `git -C /Users/camus/Work/axii/data0 diff --stat` 为空

## 工作者提案

- **步编号与代码检查点提交**：`M-01-S1` · 代码检查点提交 `6fe1334cdb6318392ddbab911567202fa8c996e6`（`feat(delta): implement unified root facade, ListChain, and README doctests (M-01-S1)`）。
- **本步做了什么**：
  1. 在 `src/moon.pkg` 导入全部 9 个子包（`core`、`patch`、`list`、`list_ops`、`map`、`set`、`time`、`relational`、`selection`），无反向依赖；
  2. 在 `src/facade.mbt` 通过 `pub using` 100% 重导出 9 大子包全部公开符号（`34` 个自由函数、`36` 个类型与 `CoreError`、`2` 个 Trait `Scheduler`/`Clock`），并实现 `D-01` 全部 `14` 个便捷构造器及严格遵循 `D-04` 的 `rx_list_computed`（`without_owner` 唯一 `Computed` + `track_computed_with` + `apply_patch` 单次求值 + `scheduler?` 透传 + `list.scope().on_cleanup(comp.dispose)`）；
  3. 在 `src/chain.mbt` 实现零堆分配 `#valtype pub struct ListChain[T]`、`chain(list)` 及 `D-02` 所列全部 `31` 个转换/终端透传方法（`filter`、`map`、`map_with_index`、`to_sorted`、`slice`、`concat`、`list`、`to_array`、`peek_array`、`length`、`at`、`reduce_to_atom`、`reduce_to_atom_with_eq`、`find`、`find_with_eq`、`find_index`、`every`、`some`、`group_by`、`index_by`、`index_by_with_eq`、`to_map`、`to_map_with_eq`、`to_set`、`create_selection`、`create_single_selection`、`create_multi_selection`、`create_selections`、`create_index_key_selection`、`create_single_index_key_selection`、`create_multi_index_key_selection`）；
  4. 补齐根目录 `README.mbt.md` 四组仅导入 `@delta` 的 `mbt check` 可执行文档示例（信号/作用域/清理、`|>` 与 `ListChain` 增量管道、关系分组与 `O(1)` 选区、`RxTime` 线性不等式与定时清理），并创建 Git 跟踪相对软链 `src/README.mbt.md -> ../README.mbt.md` 纳入 `moon test`；
  5. 在 `src/delta_test.mbt` 编写仅导入 `@delta` 的 6 组黑盒契约测试，覆盖全部 9 子包符号、`CoreError::CyclicDependency` 捕获、自定义 `Scheduler`/`Clock` Trait 实现、`rx_list_computed` 全边界（单次求值、`batch` 合并、动态分支裁剪、`QueueScheduler`、`force_recompute`、活作用域内独立 `dispose`、外层 `scope.dispose` 及无父作用域独立 `dispose`）、双轨管道与全部 31 个 `ListChain` 方法，以及 `N = 100` 列表下 `filter`/`map`/`map_with_index` $O(|\Delta|)$ 增量计数与 `O(1)` 选区切换断言；
  6. 执行 `moon info && moon fmt` 刷新 `src/pkg.generated.mbti`（`0` 内部类型泄漏、`0` 遗漏符号），全量通过 `bash scripts/ci.sh`（三后端 `464/464 passed` 零警告）、`moon test -p fluxionlab/delta --target native -v`（`10/10 passed`，显式运行 `README.mbt.md` 全部 4 个 doctest）、`moon test --target all --release`（`wasm`/`wasm-gc`/`js`/`native` 全部 `464/464 passed`），并完成 4 组真实代码变异正负对照自查（全部应失败时非零退出、还原后全绿）。
- **实际投入**：约 `11 分钟`（预计 `10–15 分钟`，费用 `0 美元`）。
- **对照预期的完成情况**：
  1. 预期 1（全量门禁零警告全绿、`README.mbt.md` doctest 显式执行、`is_clean() == true`）：已在本机提交 `6fe1334` 上运行全量门禁通过（`evidence/cycle-1/gates.txt`），待独立验收者在干净克隆复验。
  2. 预期 2（9 子包 `.mbti` 100% 覆盖无内部泄漏、仅 `@delta` 的 `N = 100` 增量计数与 `rx_list_computed` 全边界测试）：已通过 `.mbti` 符号全集审计（`evidence/cycle-1/mbti_audit.txt`，`34/34` 值、`36/36` 类型/错误、`2/2` Trait、`0` 遗漏）与 `src/delta_test.mbt` 全量测试。
  3. 预期 3（`evidence/cycle-1/` 留存 ≥3 组真实代码变异正负对照且 `data0` 零修改）：已留存 4 组正负对照（`evidence/cycle-1/mutations.txt`，覆盖 `README.mbt.md` doctest、`rx_list_computed` 清理防泄漏、`CoreError` 重导出、`ListChain::map` 增量性退化），`git -C /Users/camus/Work/axii/data0 diff --stat` 为空。
- **进度量的本步值及来源**：`M-01` 已按流程标为 `待审`，若独立验收通过则 `未完成里程碑数(down)` 将由 `2` 降至 `1`（由验收者在干净克隆复验后正式记录）。
- **下一步提案及理由**：建议独立验收者对 `M-01` 做完整里程碑验收；验收通过后推进至 `M-02-S1`（对照 `coverage.spec.ts` / `miscellaneous.spec.ts` 产出 `parity_audit.md` 并在 `src/parity_stress_test.mbt` 建设全栈同步回归、9 子包端到端复合流水线与 ≥2,000 轮 Perceus 零泄漏压测，以退休 `R-05`）。
- **复评或换量提案**：无复评提案；`M-01` 通过切换至 `M-02` 时，验收者可按设计文档第 6 节约定将进度量换量为 `M-02 交付清单剩余项(down)`（初值 `4`）。
- **向主 agent 提过的问题及得到的回答**：无（设计 `D-01`–`D-04` 与验收记录不变量均清晰完备，未遇到未决歧义）。
- **证据位置**：
  - 全量门禁与 `data0` 只读核验：`docs/delta-facade-and-parity/evidence/cycle-1/gates.txt`
  - 9 子包 `.mbti` 符号全覆盖审计：`docs/delta-facade-and-parity/evidence/cycle-1/mbti_audit.txt`
  - 4 组真实代码变异正负对照自查：`docs/delta-facade-and-parity/evidence/cycle-1/mutations.txt`
