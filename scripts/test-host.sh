#!/bin/zsh
# Runs the home host's service tests with the Python the app carries (falls back to python3).
set -euo pipefail
ROOT=${0:A:h:h}
PY="$ROOT/build/host-tools/out/python/bin/python3"
[[ -x $PY ]] || PY=$(command -v python3)
cd "$ROOT"
exec "$PY" -I -B -m unittest discover -s Host/tests -t . "$@"
