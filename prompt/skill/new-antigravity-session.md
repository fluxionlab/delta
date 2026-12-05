# 启动新的 Antigravity 独立会话

仓库内脚本：`prompt/skill/new_antigravity_session.sh`

## 做什么

通过 Antigravity 官方本地 `ConversationService/CreateConversation` HTTP+JSON 接口（或外部终端下的 `agy` CLI 无头模式回退），创建一个上下文完全隔离的**新顶层 Antigravity 会话（独立主会话）**，自动绑定指定工作目录 `-w <dir>`、指定推理模型（默认 `gemini-4-neon-high`，即 **Gemini 4 Neon High**）并立即提交初始 prompt 执行。

> **职责边界**：
> - 跨队列项派发（启动某一行 `Q-xx` 的独立主会话）以及任务终态接力回队列文档（`Please execute ...`），**必须**通过本脚本创建新的顶层独立会话，严禁用当前会话内的 `invoke_subagent` 冒充跨任务独立主会话。
> - 单个 `编排`（`orchestrated-task`）任务内部的主 agent 派发子角色（`独立评审`、`工作者`、`验收者`）时，直接使用 Antigravity 原生 `invoke_subagent`（`TypeName: "self"`, `Model: "inherit"`）与 `send_message` 工具即可继承当前主会话的 `Gemini 4 Neon (High)` 模型执行，不要调用本脚本起顶层会话。

## 用法

```bash
bash prompt/skill/new_antigravity_session.sh \
  -w "/Users/camus/Work/fluxionlab/delta" \
  --model gemini-4-neon-high \
  "Please execute /Users/camus/Work/fluxionlab/delta/prompt/delta.md"
```

支持的选项：

| 选项 | 说明 |
|---|---|
| `-w <dir>` | **必填**。新会话的工作目录（主仓库根或对应任务的隔离 worktree 目录）。脚本会将规范化绝对路径锚定写入初始提示词开头，确保新会话严格在该目录读写与执行命令。 |
| `--model <id>` | 模型标识，默认 `gemini-4-neon-high`（对应 Antigravity 中的 **Gemini 4 Neon · High**）。 |
| `--project <id>` | 可选的 Antigravity `projectId`。未指定且当前位于 Antigravity 项目内时自动沿用 `$ANTIGRAVITY_PROJECT_ID`。 |
| `--title <title>` | 可选的会话显示标题；省略时自动根据目录名与 prompt 首行生成。 |
| `--self-test` | 零 Token 连通性自检：创建空空闲会话并立即调用 `DeleteConversation` 删除，验证服务与模型标识合法。 |

## 回读校验与退出码

脚本在调用 `CreateConversation` 后会立即调用 `GetConversation` 校验新会话已落盘，并在标准输出打印：

```text
launched antigravity session: conversationId=<uuid> model=gemini-4-neon-high workspace=<abs_dir> runState=<state>
```

- `0`：新会话已成功创建并回读确认；调用方无需轮询等待新会话运行结束，可直接进行下一步或结束本轮。
- `64`：参数错误。
- `2`：当前环境既不在 Antigravity App 会话内（无 `ANTIGRAVITY_LS_ADDRESS`），也未安装 `agy` CLI。
- `3`：`-w` 目录不存在。
- `7`：创建或回读校验失败。
