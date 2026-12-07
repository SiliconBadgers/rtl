# HBM subsystem regression

Run the controller, F2 wrapper, and complete HBM/SRAM transfer path with
Synopsys VCS `Y-2026.03_Full64`. The end-to-end test instantiates the actual
`platform_hbm_wrapper`, `hbm_controller`, `memory_unit`, `sram_arbiter`, and
`sram_banked` RTL with the pinned AWS `cl_hbm` simulation model and AMD clock
primitives. It writes and reads HBM through the TLC client and checks memory-unit
loads and stores against independent byte arrays. The SRAM arbiter is the
existing MM/Matrix/four-lane Vector design. This path uses its ordinary row
accesses and leaves the Vector client idle.

## Prepare and run

From the repository root, follow [SETUP.md](../../../SETUP.md) for Python, uv,
and VCS. The controller suite runs without vendor IP. For the wrapper and
end-to-end transfer suites, prepare the sources once using the
[F2 HBM instructions](../f2_hbm/README.md#prepare-the-local-checkout):

```sh
make prepare-f2-hbm F2_HBM_ARGS="--vivado /path/to/Xilinx/Vivado/2024.2"
make test-hbm-path-cae HBM_PATH_ARGS="--host YOUR_NETID@best-linux.cae.wisc.edu"
```

The CAE runner opens one SSH ControlMaster connection, stages the checkout into
a new scratch directory, and loads `synopsys/vcs-mx/2026.03`. The shared
`scripts/vcs.py` helper launches compilation and simulation through
`synopsys-run`. The runner retrieves summaries and logs even
when a regression fails, and returns the regression's failure exit status.
Results go under `build/hbm_path/cae/<scratch-name>/`; `remote.json` records the
retained scratch directory and retrieval status. If the master connection is
lost, subsequent operations fail instead of connecting to another machine.

A licensed local installation can run the same suite directly:

```sh
make test-hbm-path
make test-hbm-path HBM_PATH_ARGS="--suite controller --seeds 1 7 19"
make test-hbm-path HBM_PATH_ARGS="--suite controller --widths 512 --max-reads 128"
make test-hbm-path HBM_PATH_ARGS="--suite path --widths 512 --seeds 7"
make test-hbm-path HBM_PATH_ARGS="--suite wrapper"
```

For CAE, put runner options after `--`, for example:

```sh
make test-hbm-path-cae \
  HBM_PATH_ARGS="--host YOUR_NETID@best-linux.cae.wisc.edu -- --suite path --widths 512"
```

The default client widths are 256, 512, and 1024 bits, using 1, 4, and 32 ingress
ports respectively. `--ports N` overrides the ingress count. The controller
fixture defaults to eight read slots; `--max-reads N` checks another capacity
from 1 through 128. The path fixture uses eight slots. The lifecycle fixture uses
four slots and a 512-bit client. Seeds default to one. Use `--seeds` to select
deterministic test patterns and controller stalls. The wrapper lifecycle test
uses a fixed directed sequence.
`--timeout` bounds each compilation and simulation, defaulting to 1,200 seconds.

## What is checked

The controller fixture drives independent AXI channels, models word storage, and
checks client data, error responses, ordering, queue backpressure, transaction
faults, and reset cancellation. Its AXI model is independent of the vendor model
so protocol failures and stalls can be injected deliberately.

The full path tests the first and final 4 KiB of the 16 GiB HBM address space,
using distinct patterns and a 4 KiB SRAM fixture. It performs aligned and
unaligned loads and stores crossing word and row boundaries, compares every
fixture byte, and rereads low HBM after high-address writes to detect aliasing.
It requires eight successful transfers and sixteen scoreboard milestones,
stalls TLC read responses and the first SRAM request of each transfer, checks
wrapper configuration, and cancels a buffered response with software reset.
The result records accepted Memory Unit reads and writes on both HBM and SRAM,
along with the observed SRAM stall cycles. The pinned monitor-enabled IP uses
the shell monitor resets for internal APB reset, so the test requires the wrapper
to report reload-required and remain blocked. It then models an AFI reload by
asserting platform and shell monitor resets, waits for native HBM initialization,
and checks a new write/read transaction.

The lifecycle test instantiates the real wrapper and injects initialization,
clock-lock, and protocol-fault signals through simulation forces. It checks
independent stack readiness, a stack that never initializes, stale initialization
samples, configuration acknowledgments, short initialization loss, stopped-clock
reset assertion, canceled stalled work, unused-port tie-offs, and monitor-reset
interlock. These forces test wrapper control behavior; they do not establish the
vendor IP's response to those faults. The full-path test supplies separate
vendor-backed startup and traffic evidence.

Negative checks deliberately corrupt expected data or omit the required active
reset or response-stall scenario. Each must fail with its expected diagnostic.
The timeout check must return exit 124. `--skip-negative-checks` omits these checks.
They test failure detection and do not count as successful transactions.

## Evidence and limits

Local outputs default to `build/hbm_path/`; `--out DIR` selects another directory.
`summary.md` links logs. `summary.json` records source hashes, dependency pins,
commands, configurations, seeds, expected diagnostics, observed counts, elapsed
time, and subprocess statuses. Planned checks and simulations actually started
are counted separately. A compile failure does not count as a started simulation.
Raw logs are retained alongside readable logs; the existing F2 runner's narrowly
identified vendor timing warnings are filtered only from the readable copy.

A checked transfer is a memory-unit command; byte checks count individual byte
comparisons. Controller read/write counts are completed client operations,
including separately counted error responses. Stall/reset/fault counters refer
to observed prerequisites checked by each fixture. These directed tests check functional behavior. Coverage measurement,
throughput benchmarking, formal verification,
FPGA synthesis and timing closure, CDC/reset analysis, and AWS shell/AFI execution
remain separate validation work.
