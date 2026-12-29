#!/usr/bin/env bash
# Regenerate the protocol reference end to end.
# Usage: run_all.sh [docs_out_dir]   (default: ../../../docs/community/protocol relative to this script)
# Env (all optional): WS_RE_DIR, WS_CLIENT_EXE, NF_DIR, BEZGELOR_DIR, WS_PROTO_BUILD, PYTHON.
# PYTHON must have unicorn, pefile and capstone (the wildstar-re Ghidra venv does).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export WS_RE_DIR="${WS_RE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/bezgelor/re/ghidra}"
export WS_PROTO_BUILD="${WS_PROTO_BUILD:-$HERE/build}"
PYTHON="${PYTHON:-$WS_RE_DIR/venv/bin/python}"
OUT="${1:-$HERE/../../../docs/community/protocol}"
"$HERE/decomp_tree.sh"
"$PYTHON" -I "$HERE/build_layouts.py"
"$PYTHON" -I "$HERE/hints.py"
"$PYTHON" -I "$HERE/crosscheck_flat.py"
"$PYTHON" -I "$HERE/gen_docs.py" --out "$OUT"
"$PYTHON" -I "$HERE/check_links.py" "$OUT" ../../../tools/community/protocol/
