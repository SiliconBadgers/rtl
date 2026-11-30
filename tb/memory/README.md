# Memory and SRAM regressions

The self-checking [testbench](memory_unit_tb.sv) exercises
[`memory_unit`](../../rtl/memory/memory_unit.sv) against independent byte-array
HBM and SRAM models. The suite also tests the memory unit through the SRAM arbiter and
banked SRAM, and exercises the banked endpoint directly. Commands arrive as
complete raw records on `cmd_i`. The block testbench packs them independently
of the DUT. Direction zero loads HBM into
SRAM; direction one stores SRAM into HBM. The contract is the
[memory-unit specification](../../docs/memory/memory_unit_spec.md).

From the repository root, install the tools in [SETUP.md](../../SETUP.md), then run:

```sh
module load synopsys/vcs-mx/2026.03  # UW–Madison CAE
make test-memory-unit
```

The runner requires Python 3.11+ and Synopsys VCS `Y-2026.03_Full64`. It uses
[`scripts/vcs.py`](../../scripts/vcs.py) for version checks, compilation with
assertions enabled, and execution with `-exitstatus`. There are no external RTL
dependencies. It bounds each build and simulation to 900 seconds by default and
returns nonzero for missing tools, compilation errors, failed checks, missing
required scenarios, or timeouts. Use `--timeout SECONDS` to change that limit.

The default suite compiles HBM widths 256, 512, and 1024 and runs seeds 1, 7,
and 19 for each width. A fourth build limits 512-bit HBM capacity to 32 KiB
and runs the first selected seed (one by default). A fifth build uses an 8-bit
scoreboard header and a 256-bit command record at HBM width 512 with that seed;
the other builds use 3-bit counters and 128-bit command records. This gives
11 positive block simulations. The default suite also runs the SRAM integration
and direct banked SRAM fixtures for each selected seed. The block suite checks
wrong-data detection, missing reset and stall prerequisites, and wall-clock
timeout propagation on the first selected configuration. Each negative check must fail with its expected diagnostic.

Rerun a selected configuration or expose a deliberate failure to an outer caller:

```sh
uv run --locked python scripts/memory_unit.py --widths 512 --seeds 7
uv run --locked python scripts/memory_unit.py --widths 512 --seeds 7 --mode positive
uv run --locked python scripts/memory_unit.py --seeds 7 --mode integration
uv run --locked python scripts/memory_unit.py --seeds 7 --mode banked
uv run --locked python scripts/memory_unit.py --widths 512 --seeds 1 --mode positive \
  --counter-width 8 --command-width 256
uv run --locked python scripts/memory_unit.py --widths 512 --seeds 1 --mode positive \
  --hbm-capacity-bytes 32768
uv run --locked python scripts/memory_unit.py --widths 512 --seeds 7 --mode wrong-data
uv run --locked python scripts/memory_unit.py --widths 512 --seeds 7 --mode missing-reset
uv run --locked python scripts/memory_unit.py --widths 512 --seeds 7 --mode missing-stall
uv run --locked python scripts/memory_unit.py --widths 512 --seeds 7 --mode timeout
```

Standalone negative modes return the failing subprocess exit status. Suite mode
passes a negative check only after observing its required failure. Timeout mode
uses a 1 ms subprocess limit and requires exit 124. `--skip-negative-checks`
omits those four checks from suite mode.

## Memory unit block fixture

Each 3-bit-counter simulation runs 50 successful commands and 24 fault cases.
The 8-bit-counter configuration adds 84 one-byte transfers so the external
counter wraps before the first fault reset. The limited-capacity configuration
adds two successful transfers ending exactly at both the HBM capacity and the
8 MiB SRAM endpoint, plus three rejected HBM ranges at or beyond capacity. Every
successful command compares all 32 KiB of HBM and
32.5 KiB of SRAM fixture storage against a byte reference, including source bytes
and unchanged destination surroundings. The final physical SRAM row has separate
storage and cannot alias the fixture's low rows.
Transfers cover aligned rows, lengths around HBM-word and SRAM-row boundaries,
differing offsets, short transfers across two SRAM rows, randomized ranges, and
a store with SRAM offset zero, HBM offset one, and length 1025 bytes.

HBM read and write acceptance and SRAM acceptance stall independently. HBM
responses cover both same-edge acceptance/completion and randomized delays.
SRAM captures read data or commits a write exactly one rising edge after
acceptance; read data becomes unknown outside that return window. Assertions
require every stalled request to retain
its valid and payload, including after a fault. Aligned 512-byte requests must
bypass destination preservation reads and use the specified request counts.

The milestone checker derives eligibility from completed model operations. It
rejects early or repeated progress and the reserved increment encoding, checks
exactly two milestones per successful command, and requires increment two when
both milestones become eligible together. The external counter exercises
wrapping at each tested counter width. Short transfers across rows must finish
their entire SRAM portion before the first milestone.

Raw-record tests use nonzero dependency targets, which TLC has already resolved.
A fixed hexadecimal store record checks the layout independently of the packing
helper, with separate literal vectors for 3-bit and 8-bit counter headers. The
testbench changes every input record bit after acceptance to check capture.
It rejects all three non-`TRANSFER` kinds and padding bits at both the first
unused position and the record's most significant bit, without traffic or
progress. A malformed record with `cmd_valid_i` low must leave idle state intact.
The observed counts for these scenarios are required for a passing result.

Fault cases cover zero length, invalid SRAM capacity and address arithmetic,
HBM address overflow, HBM read/write errors, destination preservation-read errors,
errors after the first load and store milestones, and unexpected responses. Five
cases fault while an HBM read, HBM write, or SRAM request is stalled, then release
acceptance and require the active request to drain. These include same-channel
responses arriving before a stalled HBM request is accepted. A fault on the
scheduled SRAM source-return edge must still capture the row while withholding
new progress and writes. Five active resets observe two stalled requests, an
accepted HBM request awaiting response, and accepted SRAM read and write requests
awaiting their fixed completion edges. Every reset is followed by a successful
recovery transfer. Missing-condition checks fail before accepting an unobserved
reset or stall as test evidence.

The fixture covers the full command address widths and stores low-address
32 KiB regions plus the final 512-byte SRAM row. Positive transfers use that
storage; invalid high addresses must fault before traffic. The default HBM
capacity is the full 34-bit address space; the extra capacity build passes
`HbmAccessibleBytes=32768` through to the DUT's `HbmCapacityBytes` parameter.
It models delayed HBM responses and fixed SRAM completion, without an HBM
controller, arbiter implementation, or cross-clock integration.

## SRAM integration and endpoint fixtures

The [integration test](memory_unit_arbiter_tb.sv) checks six transfers,
twelve scoreboard milestones, and forced stalls on the Memory Manager (MM)
port. It instantiates the memory unit, SRAM arbiter, and banked
SRAM, with an independent HBM model. The fixture checks MM, Matrix, and all four
Vector lanes under contention, verifies tagged completions and ordinary writes
(including Matrix prefix writes), and reads back all 64 initialized SRAM rows.
These tests drive ordinary row accesses through the arbiter.

The [banked SRAM test](sram_banked_tb.sv) checks all 32 logical row rotations,
byte enables, same-row forwarding, address and tag faults, and reset
cancellation. It also checks 8-, 16-, and 32-bit transpose reads over aligned
32-row tiles. Each transpose request selects a 16-byte panel in the tile's
first row and sets the endpoint's `element_width_i` to 1, 2, or 3. The
arbiter's Vector interface carries a transpose request bit. The fixture
supplies the element width directly to the SRAM endpoint.

## Results

Outputs default to `build/memory_unit/vcs/`; `--out DIR` selects another directory.
`summary.md` links logs and reports planned tests separately from simulations
actually started. `summary.json` records the Git revision, dirty state, source
hashes, exact commands, build results, HBM/counter/record widths, capacity,
configuration/seed pairs, observed transaction/scenario counts, exit codes, and
elapsed time. `tool-version.log`,
`build/CONFIGURATION/compile.log`, and `logs/` retain the detailed tool output.

A command count is a successful transfer checked against both byte memories.
Byte checks count individual HBM and SRAM byte comparisons after those transfers.
HBM/SRAM request counts include faulted and canceled commands. Reset counters
count observed active stalled requests or accepted pending work at reset.
Negative tests count as checks of failure detection, not successful transfers.
Compile failures fail their planned tests and do not increment the simulation
count. Passing simulation does not measure formal, synthesis, timing, CDC/reset,
or structural coverage.

The [F2 HBM regression](f2_hbm/README.md) checks the native vendor model
directly.

For the implemented controller, F2 wrapper, and end-to-end vendor HBM/SRAM path,
see the [HBM subsystem regression](hbm_path/README.md). Run `make test-hbm-path`
or `make test-hbm-path-cae`.
