# SiliconBadgers RTL

Compute datapaths, execution control and memory blocks for the SiliconBadgers
accelerator live in this repository. The [SoC repository](https://github.com/SiliconBadgers/soc)
owns CPU and host interfaces, platform adaptation and system composition.

## Current work

The [32-bit SIMD ISA](docs/simd-isa.md) defines the command layout, operand
roles, and execution rules for all 135 signatures. Its source is the
[SIMD Commands Google Sheet](https://docs.google.com/spreadsheets/d/1XtrQoqvEHGf_vmuHE5VzVlQ5l0E2RK3TIvoId99a1Kk/edit).

| Area | Source | Design material | Assignment |
|---|---|---|---|
| Compute | `rtl/compute/` | [Compute guide](docs/compute/START-HERE.md), `research/compute1/`, `research/compute2/` | [Compute research #2](https://github.com/SiliconBadgers/rtl/issues/2) |
| Control | `rtl/control/` | [Control guide](docs/control/START-HERE.md), `docs/control/controller/` | [Controller design #6](https://github.com/SiliconBadgers/rtl/issues/6) |
| Memory | `rtl/memory/` | [Memory guide](docs/memory/START-HERE.md), `docs/memory/controller/` | [Memory design #7](https://github.com/SiliconBadgers/rtl/issues/7) |

Compute1 and Compute2 each produce a complete independent compute proposal.
The repository consolidation does not divide their operation coverage or select
an engine count. Team charters and objectives remain under `docs/<area>/`.

## Existing implementation

The Matrix Unit (an output-stationary systolic array with its SRAM-arbiter
wrapper, INT4 weights and block scaling) lives in
[rtl/compute/Matrix_Unit/](rtl/compute/Matrix_Unit/), with its block regression
under [tb/compute/Matrix_Unit/](tb/compute/Matrix_Unit/) and its interface in
[docs/compute/matrix_unit_io_scheme.md](docs/compute/matrix_unit_io_scheme.md).
Run `make test` or `make test-matrix-unit`. This checks the Matrix Unit's blocks
and their integration with a model of the SRAM arbiter; it does not establish
full-accelerator correctness, throughput or physical feasibility.
The obsolete standalone MAC example and its dependent test flow are retired.

The [memory unit](docs/memory/memory_unit_spec.md) executes raw-byte HBM/SRAM
transfers, preserves untouched bytes on partial writes, and reports Memory
queue milestones. Run `make test-memory-unit` for its block and SRAM integration
checks. The HBM controller and F2 wrapper connect the memory unit to native
AXI3 HBM. See the [HBM subsystem regression](tb/memory/hbm_path/README.md) for
controller, wrapper, and vendor-backed transfer checks.

Control design work remains provisional. A
[single-command routing pilot](docs/control/command-router.md) and its shared
command package are available; the SoC harness exercises them with
error-returning engine fixtures.

## Build and contribute

Read [SETUP.md](SETUP.md) for tools and tests and [CONTRIBUTING.md](CONTRIBUTING.md)
for the review workflow. Synopsys VCS Y-2026.03_Full64 is required for RTL
simulation; Verilator is reserved for lint. Follow the [SystemVerilog coding standard](docs/systemverilog-style.md)
for project RTL and testbenches. Shared block packages live in `rtl/common/`.
Block tests belong under `tb/<area>/`; independent verification
remains in the [Verification repository](https://github.com/SiliconBadgers/verification).

[Shared architecture](https://github.com/SiliconBadgers/architecture/blob/main/docs/accelerator-diagram.md)
provides system context. This repository preserves the histories of the former
compute, control and memory repositories; existing source notices remain intact.

[Preserved development history](docs/history/README.md) contains the original
control and memory reviews, branch mappings and authorship records.

Python tooling uses uv 0.12.23+ and the committed `uv.lock`. Start with
`make setup`; see [SETUP.md](SETUP.md) for locked commands and tool versions.
