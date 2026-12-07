# Standalone SRAM arbiter regression

From the repository root on CAE, load the pinned VCS module and run the suite.

```sh
module load synopsys/vcs-mx/2026.03
export VCS_LAUNCHER=synopsys-run
make setup
make test-sram-arbiter
```

The suite runs seeds 1, 7 and 19 with bank-busy/latency settings of 0/3 and
2/4. It checks priority, byte enables, read and write routing, scoreboard
completions, SRAM backpressure and reset with accepted work outstanding. The
2/4 configuration requires an observed bank stall. The invalid-input run
uses seed 1 and disables only the input-legality assertions so it can check
the arbiter's handling of those inputs. The transpose cases require an
accepted read at each of the 8-, 16-, and 32-bit widths. The bench checks the
panel address, encoded width, all four bank groups, and the response tag.
The SRAM model returns zero data for transpose reads.

The suite also checks that corrupted expected data, missing reset work,
a missing bank stall and the simulation watchdog produce a nonzero exit
with the expected diagnostic. A separate wall-clock timeout check requires
exit 124. The suite returns zero only when the positive cases pass and the
failure injections return the expected errors.

To reproduce a single run, pass the bank-busy cycles, SRAM model latency,
mode and seed to the block's entry point.

```sh
tb/memory/sram_arbiter/run_sim.sh 2 4 normal --seeds 7
tb/memory/sram_arbiter/run_sim.sh 2 4 wrong-data --seeds 1
```

A standalone negative invocation preserves the failure exit status. Compiler
and simulation logs and a `summary.json` with commands, exit codes and observed
counts appear under `build/sram_arbiter/vcs/`. Use `--out` to keep a rerun in a
different directory.
