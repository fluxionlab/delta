#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.moon/bin:$PATH"
if ! command -v node >/dev/null 2>&1 && [[ -d "$HOME/.nvm/versions/node" ]]; then
  LATEST_NODE_DIR="$(find "$HOME/.nvm/versions/node" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1)"
  if [[ -n "$LATEST_NODE_DIR" ]]; then
    export PATH="$LATEST_NODE_DIR/bin:$PATH"
  fi
fi

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"

echo "==> [1/6] Checking formatting (moon fmt --check)..."
moon fmt --check

echo "==> [2/6] Updating & verifying package interfaces (.mbti)..."
moon info
UNTRACKED_MBTI="$(git ls-files --others --exclude-standard -- '*.mbti' '**/*.mbti')"
if ! git diff --exit-code -- '*.mbti' '**/*.mbti' || [[ -n "$UNTRACKED_MBTI" ]]; then
  echo "error: .mbti interface files are out of date or untracked. Run 'moon info && moon fmt' and commit the updated .mbti files." >&2
  if [[ -n "$UNTRACKED_MBTI" ]]; then
    echo "untracked .mbti files:" >&2
    echo "$UNTRACKED_MBTI" >&2
  fi
  exit 1
fi

echo "==> [3/6] Typechecking across targets (moon check --deny-warn)..."
moon check --deny-warn --target native
moon check --deny-warn --target js
moon check --deny-warn --target wasm-gc

echo "==> [4/6] Running test suite on native backend..."
moon test --target native

echo "==> [5/6] Running test suite on js backend..."
moon test --target js

echo "==> [6/6] Running test suite on wasm-gc backend..."
moon test --target wasm-gc

echo "==> All delta CI gates passed."
