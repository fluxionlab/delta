#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF' >&2
Usage:
  bash prompt/skill/new_antigravity_session.sh -w <workspace_dir> [--model <model>] [--project <project_id>] [--title <title>] --stdin <<'PROMPT_EOF'
  ...
  PROMPT_EOF
  bash prompt/skill/new_antigravity_session.sh -w <workspace_dir> [--model <model>] [--prompt-file <path>]
  bash prompt/skill/new_antigravity_session.sh -w <workspace_dir> [--model <model>] "<prompt>"
  bash prompt/skill/new_antigravity_session.sh --self-test [-w <workspace_dir>] [--model <model>]

Options:
  -w <dir>            Required (unless --self-test). Target working directory for the new session.
  --model <id>        Antigravity model identifier (default: gemini-4-neon-high).
  --project <id>      Explicit Antigravity projectId ("none" or "" clears projectId).
                      Defaults to $DELTA_ANTIGRAVITY_PROJECT_ID (bound to delta projectId by default).
  --title <title>     Optional conversation title.
  --stdin             Read prompt verbatim from standard input (recommended for multi-line templates containing backticks).
  --prompt-file <f>   Read prompt verbatim from file <f>.
  --self-test         Probe CreateConversation + DeleteConversation with an empty idle session (0 tokens) and exit.
  -h, --help          Show this help text.
EOF
}

WORKSPACE=""
MODEL="gemini-4-neon-high"
PROJECT_ID="${DELTA_ANTIGRAVITY_PROJECT_ID:-bc21dcb1-b043-4f65-9b22-dce3af286f0c}"
TITLE=""
READ_STDIN=0
PROMPT_FILE=""
SELF_TEST=0
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -w)
      [[ $# -ge 2 ]] || { echo "error: -w requires an argument" >&2; exit 64; }
      WORKSPACE="$2"
      shift 2
      ;;
    --model|-m)
      [[ $# -ge 2 ]] || { echo "error: $1 requires an argument" >&2; exit 64; }
      MODEL="$2"
      shift 2
      ;;
    --project)
      [[ $# -ge 2 ]] || { echo "error: --project requires an argument" >&2; exit 64; }
      PROJECT_ID="$2"
      shift 2
      ;;
    --title)
      [[ $# -ge 2 ]] || { echo "error: --title requires an argument" >&2; exit 64; }
      TITLE="$2"
      shift 2
      ;;
    --stdin)
      READ_STDIN=1
      shift
      ;;
    --prompt-file)
      [[ $# -ge 2 ]] || { echo "error: --prompt-file requires an argument" >&2; exit 64; }
      PROMPT_FILE="$2"
      shift 2
      ;;
    --self-test)
      SELF_TEST=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      while [[ $# -gt 0 ]]; do
        POSITIONAL+=("$1")
        shift
      done
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      usage
      exit 64
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

if [[ "$PROJECT_ID" == "outside-of-project" || "$PROJECT_ID" == "none" ]]; then
  PROJECT_ID=""
fi

if [[ "$SELF_TEST" -eq 1 ]]; then
  if [[ -z "${ANTIGRAVITY_LS_ADDRESS:-}" || -z "${ANTIGRAVITY_CSRF_TOKEN:-}" ]]; then
    echo "error: ANTIGRAVITY_LS_ADDRESS / ANTIGRAVITY_CSRF_TOKEN not set in current environment" >&2
    exit 2
  fi
  PAYLOAD=$(python3 -c '
import json, sys
model, proj = sys.argv[1], sys.argv[2]
body = {"title": "__antigravity_session_self_test__", "model": model}
if proj:
    body["projectId"] = proj
print(json.dumps(body))
' "$MODEL" "$PROJECT_ID")
  RESP=$(curl -sS --fail --max-time 10 -X POST \
    "http://${ANTIGRAVITY_LS_ADDRESS}/product.v1.ConversationService/CreateConversation" \
    -H "Content-Type: application/json" \
    -H "Connect-Protocol-Version: 1" \
    -H "x-antigravity-csrf-token: ${ANTIGRAVITY_CSRF_TOKEN}" \
    -d "$PAYLOAD")
  CID=$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d.get("conversation",{}).get("id","") or d.get("id",""))' "$RESP")
  [[ -n "$CID" ]] || { echo "error: CreateConversation returned no id: $RESP" >&2; exit 7; }
  curl -sS --fail --max-time 10 -X POST \
    "http://${ANTIGRAVITY_LS_ADDRESS}/product.v1.ConversationService/DeleteConversation" \
    -H "Content-Type: application/json" \
    -H "Connect-Protocol-Version: 1" \
    -H "x-antigravity-csrf-token: ${ANTIGRAVITY_CSRF_TOKEN}" \
    -d "{\"conversationId\": \"${CID}\"}" >/dev/null
  echo "self-test ok: model=${MODEL} projectId=${PROJECT_ID:-<none>} verified_and_deleted=${CID}"
  exit 0
fi

[[ -n "$WORKSPACE" ]] || { echo "error: -w <workspace_dir> is required" >&2; usage; exit 64; }
[[ -d "$WORKSPACE" ]] || { echo "error: workspace directory does not exist: $WORKSPACE" >&2; exit 3; }
ABS_DIR=$(cd "$WORKSPACE" && pwd -P)

RAW_PROMPT=""
if [[ "$READ_STDIN" -eq 1 ]]; then
  [[ -z "$PROMPT_FILE" && ${#POSITIONAL[@]} -eq 0 ]] || {
    echo "error: --stdin cannot be combined with --prompt-file or positional prompt arguments" >&2
    exit 64
  }
  RAW_PROMPT="$(cat)"
elif [[ -n "$PROMPT_FILE" ]]; then
  [[ ${#POSITIONAL[@]} -eq 0 ]] || {
    echo "error: --prompt-file cannot be combined with positional prompt arguments" >&2
    exit 64
  }
  [[ -f "$PROMPT_FILE" ]] || { echo "error: prompt file does not exist: $PROMPT_FILE" >&2; exit 64; }
  RAW_PROMPT="$(cat "$PROMPT_FILE")"
else
  [[ ${#POSITIONAL[@]} -ge 1 ]] || { echo "error: prompt is required (pass --stdin, --prompt-file, or positional argument)" >&2; usage; exit 64; }
  RAW_PROMPT="${POSITIONAL[*]}"
fi
[[ -n "$RAW_PROMPT" ]] || { echo "error: prompt must not be empty" >&2; exit 64; }

ANCHORED_PROMPT=$(printf '工作目录：`%s`（本会话中所有相对路径读写及 shell 命令均以 `%s` 为工作目录；每次执行 `run_command` 时第一行必须先 `cd "%s"`；请以 `%s/AGENTS.md` 与 `%s/docs/agent-project-profile.md` 为最高优先级项目规范，切勿修改 `%s` 以外的上游仓库文件）。\n\n%s' \
  "$ABS_DIR" "$ABS_DIR" "$ABS_DIR" "$ABS_DIR" "$ABS_DIR" "$ABS_DIR" "$RAW_PROMPT")

if [[ -z "$TITLE" ]]; then
  FIRST_LINE=$(printf '%s' "$RAW_PROMPT" | tr '\n' ' ' | sed -E 's/[[:space:]]+/ /g' | cut -c1-60)
  BASE_NAME=$(basename "$ABS_DIR")
  TITLE="[${BASE_NAME}] ${FIRST_LINE}"
fi

if [[ -n "${ANTIGRAVITY_LS_ADDRESS:-}" && -n "${ANTIGRAVITY_CSRF_TOKEN:-}" ]]; then
  PAYLOAD=$(python3 -c '
import json, sys
title, model, proj, prompt = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
body = {
    "title": title,
    "model": model,
    "tags": ["loop-supervisor", "delta-scoped-rc"],
    "prompt": [{"text": prompt}],
}
if proj:
    body["projectId"] = proj
print(json.dumps(body, ensure_ascii=False))
' "$TITLE" "$MODEL" "$PROJECT_ID" "$ANCHORED_PROMPT")

  RESP=$(curl -sS --fail --max-time 15 -X POST \
    "http://${ANTIGRAVITY_LS_ADDRESS}/product.v1.ConversationService/CreateConversation" \
    -H "Content-Type: application/json" \
    -H "Connect-Protocol-Version: 1" \
    -H "x-antigravity-csrf-token: ${ANTIGRAVITY_CSRF_TOKEN}" \
    -d "$PAYLOAD")

  CID=$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d.get("conversation",{}).get("id","") or d.get("id",""))' "$RESP")
  [[ -n "$CID" ]] || { echo "error: failed to parse conversationId from response: $RESP" >&2; exit 7; }

  VERIFY=$(curl -sS --fail --max-time 10 -X POST \
    "http://${ANTIGRAVITY_LS_ADDRESS}/product.v1.ConversationService/GetConversation" \
    -H "Content-Type: application/json" \
    -H "Connect-Protocol-Version: 1" \
    -H "x-antigravity-csrf-token: ${ANTIGRAVITY_CSRF_TOKEN}" \
    -d "{\"conversationId\": \"${CID}\"}")

  RUN_STATE=$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d.get("state",{}).get("runState","UNKNOWN"))' "$VERIFY")
  echo "launched antigravity session: conversationId=${CID} model=${MODEL} projectId=${PROJECT_ID:-<none>} workspace=${ABS_DIR} runState=${RUN_STATE}"
  exit 0
fi

if command -v agy >/dev/null 2>&1; then
  LOG_FILE="${TMPDIR:-/tmp}/antigravity-session-$(date +%Y%m%d-%H%M%S)-$$.log"
  (
    cd "$ABS_DIR"
    nohup agy -p "$ANCHORED_PROMPT" --model "$MODEL" --mode auto >"$LOG_FILE" 2>&1 &
    echo $! >"${LOG_FILE}.pid"
  )
  PID=$(cat "${LOG_FILE}.pid")
  echo "launched agy cli headless session: pid=${PID} model=${MODEL} workspace=${ABS_DIR} log=${LOG_FILE}"
  exit 0
fi

echo "error: neither ANTIGRAVITY_LS_ADDRESS (Antigravity App runtime) nor agy CLI is available to launch a new session" >&2
exit 2
