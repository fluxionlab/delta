# AGENTS.md — `fluxionlab/delta`

Authoritative project profile, architectural invariants, package boundaries, and test gates live in [`docs/agent-project-profile.md`](docs/agent-project-profile.md). Read it first before making design or code changes.

## MoonBit 1.0 Conventions

- `moon.mod` sets `source = "src"`:
  - `src/` is the root facade package (`fluxionlab/delta`).
  - `src/<subpkg>/` defines sub-packages (`fluxionlab/delta/<subpkg>`), each containing its own `moon.pkg`, source `.mbt` files, blackbox tests (`*_test.mbt`), whitebox tests (`*_wbtest.mbt`), and generated interface `pkg.generated.mbti`.
- Separate top-level items with `///|` block markers.
- Never hand-edit `*.mbti` files; run `moon info && moon fmt` after code changes and verify `pkg.generated.mbti` diffs.
- Before finishing any step or milestone, run `bash scripts/ci.sh` (must pass across `native`, `js`, and `wasm-gc` with zero warnings).
- `/Users/camus/Work/axii/data0` is a **strictly read-only** behavioral reference; never modify files outside this repository.
