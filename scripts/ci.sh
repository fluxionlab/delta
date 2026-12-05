#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.moon/bin:/Users/camus/.nvm/versions/node/v26.11.1/bin:$PATH"

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"

echo "==> [1/6] Checking formatting (moon fmt --check)..."
moon fmt --check

echo "==> [2/6] Updating & verifying package interfaces (.mbti)..."
moon info
if ! git diff --exit-code -- '*.mbti'; then
  echo "error: .mbti interface files are out of date. Run 'moon info && moon fmt' and commit the updated .mbti files." >&2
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
