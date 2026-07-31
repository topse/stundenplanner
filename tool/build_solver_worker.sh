#!/usr/bin/env bash
# Build the solver Web Worker (CLAUDE.md §"Automatic plan generation").
#
# The worker is a SEPARATE program from the Flutter bundle: `flutter build web`
# does not produce it. Run this before deploying the web build, or the app
# silently falls back to the single-threaded cooperative solve (correct, just
# slower — see solver_worker_host_web.dart).
#
# Emits into web/ (which `flutter build web` copies into build/web/):
#   solver_worker.js               dart2js  — classic-worker fallback
#   solver_worker.wasm + .mjs      dart2wasm — preferred, loaded by
#                                  solver_worker_wasm.js (checked in)
#
# Both are built because a wasm app can still fall back to its JS build on a
# browser without WasmGC; the host probes wasm first and degrades to JS.
set -euo pipefail

cd "$(dirname "$0")/.."

SRC="tool/solver_worker.dart"
OUT="web"

echo "==> dart2js  -> $OUT/solver_worker.js"
dart compile js "$SRC" -o "$OUT/solver_worker.js" -O2

# dart2js also emits a .deps and a source map we don't ship.
rm -f "$OUT/solver_worker.js.deps"

echo "==> dart2wasm -> $OUT/solver_worker.wasm"
if dart compile wasm "$SRC" -o "$OUT/solver_worker.wasm" -O2; then
  echo "    wasm build ok"
else
  echo "    !! wasm build failed — the app will use the dart2js worker." >&2
fi

echo
echo "Built worker artifacts:"
ls -lh "$OUT"/solver_worker.* 2>/dev/null || true
