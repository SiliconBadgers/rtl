#!/usr/bin/env bash
# Run one standalone arbiter configuration. Use make test-sram-arbiter for the suite.
set -euo pipefail
TB_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$TB_DIR/../../.." && pwd)"
exec "${PYTHON:-python3}" "$ROOT/scripts/sram_arbiter.py" \
  --config "${1:-0}" "${2:-3}" --mode "${3:-normal}" "${@:4}"
