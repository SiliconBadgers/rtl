# Vector-unit tests

Tests for the SIMD vector unit in `rtl/compute/Vector_Unit` (top `vec_simd`; source list
`vec_simd.f`). The unit implements the 135 signatures of the
[32-bit SIMD ISA](../../../docs/simd-isa.md).

| Testbench | What it checks |
| --- | --- |
| `vector_unit_tb.sv` | Vector command decode, real SRAM, 8-/16-/32-bit transpose addressing and lane slices, ADD.I32, raw SUB.I32 and FMA.F32, write milestones, Memory/Vector request contention, reset with a read in flight, and kernel actions through the same SRAM interface. |
| `vec_isa_tb.sv` | Executes a directed case for every catalogue signature, faults every reserved encoding, and compares seeded arithmetic results and faults with a Python reference at four or eight lanes. |
| `vec_simd_tb.sv` | 139 directed checks at `NumLanes = 4`. Builds every value from zero registers through commands, then checks SETVL, scalar and vector ADD/SUB, IOTA, PERMUTE, EQ/LT with a masked ADD, PAND, PNOT (lanes at or above VL kept), vector and scalar SELECT, CAST I32↔F32, FMA.F32, DIV.F32 (multi-cycle), vector and scalar DIVMOD, RSQRT, EXP, REDUCE SUM/MAX, floating SUM signed zero at full and reduced VL (SUM.F32_F32, SUM.F16_F32), the ADD_SAT saturation count, an illegal command, the sticky fault, reset recovery, divide by zero writing nothing and SETVL above `NumLanes`. |

A check is one comparison of a register, flag or counter with its expected value; a
vector register compare counts once per lane. The run fails if any check fails or if
fewer than 139 checks run.

## Run

From the repository root, with Synopsys VCS `Y-2026.03_Full64` and Python 3.11+ (on CAE, run
`module load synopsys/vcs-mx/2026.03` first; see [the setup guide](../../../SETUP.md)):

```sh
make test-vector-unit
```

The standalone negative check makes the testbench expect one wrong value. The
run reports `status=FAIL` and preserves the simulator's nonzero exit status.

```sh
bash tb/compute/Vector_Unit/run_tests.sh --inject-failure
```

The default results are in `build/vector_unit/vcs/summary.md`. The injected
run writes to `build/vector_unit/inject_error/vcs/`. Each directory also
contains the compiler log and the simulator log under `logs/`.

Run the [Vector command engine](../../../docs/compute/vector_unit_io_scheme.md)
from the repository root after integrating the SRAM arbiter, banked SRAM,
and Vector transpose port changes. This suite uses Python 3.11+ and the same
pinned VCS compiler and runtime. Run it explicitly with `make test-vector-sram`.

```sh
make test-vector-sram
bash tb/compute/Vector_Unit/run_tests.sh --integration --missing-stall
bash tb/compute/Vector_Unit/run_tests.sh --integration --missing-reset
```

The normal run compares 384 row-operation output words and 384 transpose bytes.
It also checks that a kernel load/store copies one 64-bit value per lane and
preserves the other 60 words in the row. A 64-bit SIMD sum checks scalar
readback, and four invalid actions check sticky faults and reset recovery.
The negative
runs must return nonzero and report `MISSING_STALL` and `MISSING_RESET`
respectively. Results are in `build/vector_sram/vcs/summary.md`, with separate
`build/vector_sram/missing_stall/vcs/` and `build/vector_sram/missing_reset/vcs/`
result directories for the negative runs. Each directory also contains the
compiler log and the simulator log under `logs/`.

## ISA catalogue regression

With Python 3.11+ and the same pinned VCS version, run from the repository root:

```sh
bash tb/compute/Vector_Unit/run_isa_tests.sh
```

The runner derives the encodings and operand roles from the [signature
catalogue](../../../docs/simd-isa-signatures.md). It saves the generated cases,
compile and simulation logs, and summary under `build/vector_isa`. The
`commands` count covers only tested instructions. The `checks` count includes
result lane, predicate, scalar, status, saturation, and setup comparisons.

Set `SIMD_ISA_SEED` to add 18 operand patterns per arithmetic signature.
Patterns include small values, near-limit values, and full-width bit patterns.
The reference uses exact integer and rational arithmetic, with direct IEEE
F16/F32 rounding. The EXP and RSQRT cases use Decimal results checked at two
precisions before comparison. To run with eight physical lanes and use all eight
in the seeded patterns:

```sh
SIMD_ISA_LANES=8 SIMD_ISA_SEED=7 SIMD_ISA_OUT=build/vector_isa_8_seed7 \
  bash tb/compute/Vector_Unit/run_isa_tests.sh
```

Run failure-path checks in separate output directories. Both an intentional
destination mismatch and a skipped reset must produce `status=FAIL` and a
nonzero exit.

```sh
SIMD_ISA_OUT=build/vector_isa_negative bash tb/compute/Vector_Unit/run_isa_tests.sh --inject-failure
SIMD_ISA_OUT=build/vector_isa_missing_reset \
  bash tb/compute/Vector_Unit/run_isa_tests.sh --inject-missing-reset
```

## Known limitations

- The suite samples numeric operands and reports command and comparison counts.
  It does not measure RTL coverage.
- The SIMD block test checks registers through `u_dut.u_register_file`. The
  Vector command engine uses the register memory interface for its row buffers.
