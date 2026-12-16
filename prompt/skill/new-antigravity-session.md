# 启动新的 Antigravity 独立会话（`delta` 项目）

仓库内脚本：`prompt/skill/new_antigravity_session.sh`（默认绑定 Antigravity `delta` 项目 ID `bc21dcb1-b043-4f65-9b22-dce3af286f0c`，模型 `gemini-4-neon-high`）。

## 用法

```bash
bash /Users/draco/Work/fluxionlab/delta-scoped-rc/prompt/skill/new_antigravity_session.sh \
  -w "/Users/draco/Work/fluxionlab/delta-scoped-rc" \
  --model gemini-4-neon-high \
  --stdin <<'PROMPT_EOF'
<任务提示词>
PROMPT_EOF
```
