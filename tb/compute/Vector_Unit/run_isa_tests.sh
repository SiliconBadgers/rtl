#!/usr/bin/env bash
# Run from the checkout with VCS Y-2026.03_Full64 and Python 3.11+ on PATH.
# On CAE, load synopsys/vcs-mx/2026.03 and run this script. vcs.py invokes synopsys-run.
# Outputs: build/vector_isa/{build.log,run.log,summary.md,vectors.txt}.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
out="${SIMD_ISA_OUT:-$root/build/vector_isa}"
timeout="${SIMD_ISA_TIMEOUT:-600}"
python="${PYTHON:-python3}"
lanes="${SIMD_ISA_LANES:-4}"
seed="${SIMD_ISA_SEED:-}"
cd "$root"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
top=vec_isa_tb
case "${1:-}" in
  "") plusargs=() ;;
  --inject-failure) plusargs=(+inject_failure=1) ;;
  --inject-missing-reset) plusargs=(+skip_reset=1) ;;
  *) echo "Usage: $0 [--inject-failure | --inject-missing-reset]" >&2; exit 2 ;;
esac

generator_args=(--lanes "$lanes")
[[ -z "$seed" ]] || generator_args+=(--seed "$seed")
"$python" tb/compute/Vector_Unit/isa_vectors.py "${generator_args[@]}" > "$out/vectors.txt"
cases="$(wc -l < "$out/vectors.txt")"
expected_faults="$(awk '$4 == 1 { count++ } END { print count+0 }' "$out/vectors.txt")"
version="$("$python" scripts/vcs.py check)"
sources=()
while read -r source; do
  source="${source%%//*}"
  [[ -z "$source" ]] || sources+=("$root/$source")
done < rtl/compute/Vector_Unit/vec_simd.f
sources+=("$root/tb/compute/Vector_Unit/$top.sv")
commit="${SIMD_ISA_COMMIT:-$(git rev-parse HEAD 2>/dev/null || echo unknown)}"
dirty="$(git status --porcelain -- rtl/compute/Vector_Unit tb/compute/Vector_Unit docs/simd-isa-signatures.md 2>/dev/null || echo staged)"
rm -f "$out/build.elapsed" "$out/run.elapsed" "$out/run.log"
set +e
(
  cd "$out"
  "$python" "$root/scripts/vcs.py" --timeout "$timeout" --elapsed-file build.elapsed \
    compile -top "$top" "-pvalue+$top.NumLanes=$lanes" "${sources[@]}" -Mdir=csrc -o simv
) > "$out/build.log" 2>&1
build_rc=$?
run_rc=0
result="Build did not complete"
if (( build_rc == 0 )); then
  (
    cd "$out"
    "$python" "$root/scripts/vcs.py" --timeout "$timeout" --elapsed-file run.elapsed \
      run ./simv "+vectors=$out/vectors.txt" "+cases=$cases" "${plusargs[@]}"
  ) > "$out/run.log" 2>&1
  run_rc=$?
  result="$(grep '^RESULT ' "$out/run.log" || true)"
  if (( run_rc == 0 )) && [[ ! "$result" =~ ^RESULT\ vec_isa_tb\ status=PASS\ commands=$cases\ checks=[0-9]+\ failures=0$ ]]; then
    run_rc=1
  fi
fi
set -e
{
  printf '# SIMD ISA catalogue regression\n\n'
  printf -- '- Commit: `%s`\n' "$commit"
  [[ -z "$dirty" ]] || printf -- '- Source changes present\n'
  printf -- '- Simulator: %s\n' "$version"
  printf -- '- Configuration: %s lanes, seed %s, %s planned\n' "$lanes" "${seed:-none}" "$cases"
  printf -- '- Expected completions: %s commits, %s faults\n' "$((cases - expected_faults))" "$expected_faults"
  if (( ${#plusargs[@]} != 0 )); then printf -- '- Mode: %s\n' "$1"; fi
  printf -- '- Build exit: %s, elapsed seconds: %s\n' "$build_rc" "$(cat "$out/build.elapsed" 2>/dev/null || echo unavailable)"
  if (( build_rc == 0 )); then
    printf -- '- Run exit: %s, elapsed seconds: %s\n' "$run_rc" "$(cat "$out/run.elapsed" 2>/dev/null || echo unavailable)"
  fi
  printf -- '- Result: %s\n' "${result:-No result line}"
  printf -- '- Logs: [compile](build.log), [simulation](run.log), [cases](vectors.txt)\n'
} > "$out/summary.md"
cat "$out/summary.md"
if (( build_rc != 0 )); then exit "$build_rc"; fi
exit "$run_rc"
