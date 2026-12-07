# Vector transpose verification

Tested RTL and benches at `6e0df5c1e0ff253951913d58bc4b4a5e0e6b16cf` on CAE
with VCS `Y-2026.03_Full64`. The arbiter, memory integration, and banked SRAM
regressions use repository sources and have no external RTL dependencies.

From the repository root on CAE, run:

```sh
module load synopsys/vcs-mx/2026.03
export VCS_LAUNCHER=synopsys-run
make setup
make test-sram-arbiter
make test-memory-unit MEMORY_UNIT_ARGS="--mode integration"
make test-memory-unit MEMORY_UNIT_ARGS="--mode banked --out build/banked"
```

The runners write summaries and logs under `build/sram_arbiter/vcs/`,
`build/memory_unit/vcs/`, and `build/banked/`, respectively.

## SRAM arbiter

All 12 planned checks passed in 35.5 seconds, with zero failures or skips.
Eleven simulations started. The wall-timeout check stopped the runner
before a simulation started. Each normal simulation required an accepted
transpose read for each element width.

| Bank busy cycles | SRAM latency | Seed | Accepted requests | Transpose reads | Bank stalls |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 3 | 1 | 18,784 | 308 | 0 |
| 0 | 3 | 7 | 18,752 | 308 | 0 |
| 0 | 3 | 19 | 18,831 | 304 | 0 |
| 2 | 4 | 1 | 7,153 | 111 | 11,776 |
| 2 | 4 | 7 | 7,178 | 111 | 11,769 |
| 2 | 4 | 19 | 7,149 | 111 | 11,709 |

The seed-1 invalid-input case used the 0/3 configuration and accepted 2,416
requests. The checker verified the transpose address, width encoding, bank
group conflicts, and tagged response. The behavioral SRAM model returns
placeholder data for transpose reads.

The seed-1 failure injections used the 2/4 configuration. These excerpts
show the diagnostic that the runner required for each exit status.

| Injection | Exit | Checker excerpt |
| --- | ---: | --- |
| Wrong expected data | 3 | `read data mismatch, source 0` |
| Missing reset with accepted work | 3 | `reset prerequisite missing: outstanding reads=0 writes=0` |
| Missing bank stall | 3 | `bank-conflict prerequisite missing` |
| Simulation watchdog | 3 | `FAIL: timeout` |
| Wall timeout | 124 | `Timed out after 0.001 seconds` |

## Memory integration

All three seed runs passed in 14.7 seconds, with zero failures or skips.
The bench ran 18 memory commands, accepted 356 ordinary Vector grants across
the four lanes, and compared 1,261,308 bytes across its data checks.

| Seed | Memory commands | Vector grants | Byte checks |
| ---: | ---: | ---: | ---: |
| 1 | 6 | 120 | 420,948 |
| 7 | 6 | 116 | 419,924 |
| 19 | 6 | 120 | 420,436 |

## Banked SRAM

All three runs passed in 8.3 seconds, with zero failures or skips. Each
of seeds 1, 7, and 19 completed 96 8-bit, 97 16-bit, and 97 32-bit transpose
reads against the banked SRAM endpoint and compared 413,184 bytes across
its data checks. The Vector-to-arbiter SRAM integration suite runs on the
separate Vector branch.

## HBM path

All seven planned checks passed in 477.3 seconds, with zero failures or skips.
Six simulations started. The timeout control exited before simulation started.
The path uses ordinary SRAM requests through the real arbiter and banked SRAM.

Prepare the pinned Vivado 2024.2 sources as described in the
[HBM regression guide](../../tb/memory/hbm_path/README.md), then run from the
repository root on CAE:

```sh
make test-hbm-path HBM_PATH_ARGS="--suite path"
```

The runner writes `build/hbm_path/summary.json` and logs. It verified the
[recorded AWS revisions](../../tb/memory/f2_hbm/dependencies.json) and staged
asset manifest `ee013b1c46cd7be175d471fd577e7ed6c50f3eb76624af09092e8dae561a0659`.

| Client width | Ingress ports | Seed | Transfers | Milestones | Bytes checked | SRAM stall cycles |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 256 | 1 | 1 | 8 | 16 | 20,512 | 24 |
| 512 | 4 | 1 | 8 | 16 | 20,544 | 24 |
| 1024 | 32 | 1 | 8 | 16 | 20,608 | 24 |

The 256-bit failure injections returned exit 3 for `DATA_MISMATCH`,
`RESET_REQUIRED`, and `BACKPRESSURE_REQUIRED`. The wall timeout returned
exit 124 with `Timed out after 0.001 seconds`.
