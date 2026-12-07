#!/usr/bin/env bash
# Run the directed SIMD test or the SRAM-connected Vector test on pinned VCS.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TB_DIR="$ROOT/tb/compute/Vector_Unit"
RTL_DIR="$ROOT/rtl/compute/Vector_Unit"
PYTHON_BIN="${PYTHON:-python3}"

run_timeout=600
integration=0
negative=""
out=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --integration) integration=1; shift ;;
    --timeout) run_timeout="${2:?--timeout requires seconds}"; shift 2 ;;
    --out) out="${2:?--out requires a directory}"; shift 2 ;;
    --inject-failure) negative="inject_error"; shift ;;
    --missing-reset) negative="missing_reset"; shift ;;
    --missing-stall) negative="missing_stall"; shift ;;
    -h | --help)
      cat <<'HELP'
Usage: run_tests.sh [--integration] [--timeout SECONDS] [--out DIR]

--integration     Run the Vector engine and banked SRAM instead of standalone SIMD.
--timeout SECONDS Limit compilation and simulation separately (default 600).
--out DIR         Set the base result directory.
--inject-failure  Check standalone SIMD detects an incorrect expected result.
--missing-reset   Check the integration suite requires an in-flight reset.
--missing-stall   Check the integration suite requires Memory/Vector contention.
HELP
      exit 0
      ;;
    *) echo "run_tests.sh: unknown option $1" >&2; exit 2 ;;
  esac
done

if [[ "$integration" == 1 ]]; then
  if [[ "$negative" == inject_error ]]; then
    echo "--inject-failure applies to the standalone SIMD test" >&2
    exit 2
  fi
  top="vector_unit_tb"
  out="${out:-build/vector_sram}"
else
  if [[ "$negative" == missing_* ]]; then
    echo "--missing-reset and --missing-stall apply to --integration" >&2
    exit 2
  fi
  top="vec_simd_tb"
  out="${out:-build/vector_unit}"
fi

cd "$ROOT"
"$PYTHON_BIN" -c 'import sys; assert sys.version_info >= (3, 11), "Python 3.11+ required"'
work="$("$PYTHON_BIN" -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).resolve())' \
    "$out${negative:+/$negative}/vcs")"
mkdir -p "$work/logs"
build_dir="$(mktemp -d "$work/build.XXXXXX")"
log="$work/logs/$top.log"

# The VCS compiler executes in its own directory and needs absolute paths.
sources=()
if [[ "$integration" == 1 ]]; then
  arbiter="$ROOT/rtl/memory/sram_arbiter"
  sources+=("$arbiter/sram_arbiter_pkg.sv")
  for file in "$arbiter"/*.sv; do
    [[ "$file" == "$arbiter/sram_arbiter_pkg.sv" ]] || sources+=("$file")
  done
  sources+=("$ROOT/rtl/memory/sram_banked.sv")
fi
while IFS= read -r line; do
  line="${line%%//*}"
  line="${line//[[:space:]]/}"
  [[ -n "$line" ]] && sources+=("$ROOT/$line")
done < "$RTL_DIR/vec_simd.f"
if [[ "$integration" == 1 ]]; then
  sources+=("$RTL_DIR/vector_kernel_engine.sv" "$RTL_DIR/vector_unit.sv")
fi
sources+=("$TB_DIR/$top.sv")

plusargs=()
[[ -n "$negative" ]] && plusargs+=("+$negative=1")
commit="$(git rev-parse HEAD)"
dirty=""
if [[ -n "$(git status --porcelain -- rtl/compute/Vector_Unit rtl/memory "$TB_DIR" Makefile)" ]]; then
  dirty=" (with uncommitted changes to the tested sources)"
fi

compile_rc=0
sim_rc=0
(
  cd "$build_dir"
  "$PYTHON_BIN" "$ROOT/scripts/vcs.py" --timeout "$run_timeout" \
    --elapsed-file "$build_dir/build.elapsed" compile -top "$top" \
    "${sources[@]}" -Mdir="$build_dir/csrc" -o "$build_dir/simv"
) > "$work/build.log" 2>&1 || compile_rc=$?

counts=""
sim_elapsed="-"
ran=0
if [[ "$compile_rc" == 0 ]]; then
  ran=1
  (
    cd "$build_dir"
    "$PYTHON_BIN" "$ROOT/scripts/vcs.py" --timeout "$run_timeout" \
      --elapsed-file "$build_dir/run.elapsed" run "$build_dir/simv" ${plusargs[@]+"${plusargs[@]}"}
  ) > "$log" 2>&1 || sim_rc=$?
  sim_elapsed="$(cat "$build_dir/run.elapsed" 2>/dev/null || echo '-')"
  results="$(grep -c '^RESULT ' "$log" || true)"
  result="$(grep -m 1 '^RESULT ' "$log" || true)"
  counts="${result#RESULT }"
fi

compile_elapsed="$(cat "$build_dir/build.elapsed" 2>/dev/null || echo '-')"
version="$(grep -m 1 '^VCS ' "$work/build.log" || true)"
if [[ "$compile_rc" != 0 ]]; then
  verdict="FAIL (compile exit $compile_rc)"
  exit_code="$compile_rc"
elif [[ "$sim_rc" != 0 ]]; then
  verdict="FAIL (simulation exit $sim_rc)"
  exit_code="$sim_rc"
elif [[ "$results" != 1 || " $result " != *" status=PASS "* ]] || grep -q '^Fatal:' "$log"; then
  verdict="FAIL (missing or unsuccessful RESULT)"
  exit_code=1
else
  verdict="PASS"
  exit_code=0
fi

{
  echo "# $top regression"
  echo
  echo "- Commit: \`$commit\`$dirty"
  echo "- Simulator: ${version:-unavailable}"
  echo "- Mode: ${negative:-normal}"
  echo "- Planned: 1, run: $ran, passed: $((exit_code == 0)), failed: $((ran && exit_code != 0)), skipped: $((1-ran))"
  echo
  echo "| Configuration | Result | Compile (s) | Simulation (s) | Counts |"
  echo "| --- | --- | --- | --- | --- |"
  echo "| $top NumLanes=4 | $verdict | $compile_elapsed | $sim_elapsed | ${counts:-no RESULT line} |"
} > "$work/summary.md"

printf '%s  %s lanes=4 %ss %s\nSummary: %s\n' "$verdict" "$top" "$sim_elapsed" "$counts" "$work/summary.md"
exit "$exit_code"
