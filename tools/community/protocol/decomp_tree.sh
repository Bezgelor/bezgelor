#!/usr/bin/env bash
# Stage 1: decompile every message (de)serializer and the functions they call.
# Usage: decomp_tree.sh [outdir] [maxDepth]
# Env: WS_RE_DIR (Ghidra workspace with env.sh, project/ and message_table.csv; default
#      $XDG_DATA_HOME/bezgelor/re/ghidra), WS_PROTO_BUILD (default <this dir>/build).
# The Ghidra project is copied into the build directory first, so the workspace is never modified.
# Output is decompiled client code: it stays in the (git-ignored) build directory.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WS_RE_DIR="${WS_RE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/bezgelor/re/ghidra}"
BUILD="${WS_PROTO_BUILD:-$HERE/build}"
OUT="${1:-$BUILD/tree}"
. "$WS_RE_DIR/env.sh"
export GHIDRA_HEADLESS_MAXMEM=${GHIDRA_HEADLESS_MAXMEM:-16G}
mkdir -p "$BUILD/ghproj" "$OUT"
if [ ! -f "$BUILD/ghproj/WildStar.gpr" ]; then
  cp -r "$WS_RE_DIR/project/." "$BUILD/ghproj/"
fi
"$GHIDRA_HOME/support/analyzeHeadless" "$BUILD/ghproj" WildStar -process WildStar64.exe -noanalysis -readOnly \
  -scriptPath "$HERE" -postScript DecompMessageTree.java "$WS_RE_DIR/message_table.csv" "$OUT" "${2:-8}" \
  -log "$OUT/ghidra.log" 2>&1 | grep -E 'DecompMessageTree|ERROR|Exception' || true
