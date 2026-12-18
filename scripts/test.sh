#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export PYTHONPATH="$ROOT/src${PYTHONPATH:+:$PYTHONPATH}"

# This builds a separate app in menubar/build. It does not replace an installed app.
bash menubar/src/build.sh
python3 tests/test_menubar.py
python3 tests/test_pipeline.py
python3 tests/test_tools.py
python3 scripts/verify_repo.py
