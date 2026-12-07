# Vector kernel branch regression

Tested commit `c29f8343ebf7097fa5c82e5ef5ef6c44fc6ba5cd` on UW–Madison CAE
Linux with VCS `Y-2026.03_Full64`, Python 3.13.5, and uv 0.12.23.
`scripts/vcs.py` used `synopsys-run` for both compilation and simulation.
The runner kept assertions enabled and used `simv -exitstatus`.

From the repository root:

```sh
module load synopsys/vcs-mx/2026.03
export VCS_LAUNCHER=synopsys-run

make --keep-going test
SIMD_ISA_SEED=7 SIMD_ISA_OUT=build/vector_isa_4_seed7 make test-vector-isa
SIMD_ISA_LANES=8 SIMD_ISA_SEED=7 SIMD_ISA_OUT=build/vector_isa_8_seed7 make test-vector-isa

bash tb/compute/Vector_Unit/run_tests.sh --inject-failure
SIMD_ISA_OUT=build/vector_isa_negative \
  bash tb/compute/Vector_Unit/run_isa_tests.sh --inject-failure
SIMD_ISA_OUT=build/vector_isa_missing_reset \
  bash tb/compute/Vector_Unit/run_isa_tests.sh --inject-missing-reset
```

`make test` exited 0. The Matrix suite passed 17 of 17 runs with none skipped. It
ran two PE configurations with seed 1 and five array configurations with
seeds 1, 2, and 3. The 17 simulations took 42.901 seconds in total.

An ISA command is one generated instruction case. A check is one assertion of an
expected state, including operand setup and separate checks for each output lane.
Compile and simulation times below are wall-clock seconds from the runner.

| Vector run | Lanes | Seed | Commands | Checks | Compile (s) | Simulation (s) | Exit |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Directed core | 4 | — | — | 139 | 4.491 | 1.693 | 0 |
| ISA catalogue | 4 | — | 1,081 | 21,308 | 4.552 | 2.002 | 0 |
| ISA differential | 4 | 7 | 3,331 | 112,259 | 7.396 | 5.896 | 0 |
| ISA differential | 8 | 7 | 3,331 | 155,716 | 7.345 | 7.103 | 0 |

All four Vector runs passed with zero failed comparisons.

```text
RESULT vec_simd_tb lanes=4 checks=139 expected=139 failed=0 status=PASS
RESULT vec_isa_tb status=PASS commands=1081 checks=21308 failures=0
RESULT vec_isa_tb status=PASS commands=3331 checks=112259 failures=0
RESULT vec_isa_tb status=PASS commands=3331 checks=155716 failures=0
```

The three negative runs each returned exit 3. The checker reported the injected
expected-value mismatch in the core, the ISA destination mismatch, and the
missing ISA reset prerequisite, respectively:

```text
FAIL IOTA (injected error)        V0[3] = 0000000000000003 expected 0000000000000004
RESULT vec_simd_tb lanes=4 checks=139 expected=139 failed=1 status=FAIL
FAIL CONTROL.SETVL V4[0]=a5a5a5a5a5a5a5a5 expected a5a5a5a5a5a5a5a4
RESULT vec_isa_tb status=FAIL commands=1081 checks=21308 failures=1
FAIL CONTROL.PNOT reset prerequisites
RESULT vec_isa_tb status=FAIL commands=1081 checks=21308 failures=1
```

The runners write summaries and tool logs under `build/matrix_unit/vcs`,
`build/vector_unit`, and `build/vector_isa*`. The SRAM command engine suite runs separately on the
integration checkout with the SRAM arbiter, banked SRAM, and Vector transpose
ports. See the [Vector test guide](../../tb/compute/Vector_Unit/README.md).
