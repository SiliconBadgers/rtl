# Memory Control: current work

Design the memory controller and explain data movement, outstanding requests, buffer ownership and safe reuse.

## Assignment

- [Memory-controller diagram and data-flow walkthrough](https://github.com/SiliconBadgers/rtl/issues/7)

1. Use the central diagram and Software evidence to map weights/scales, activations, partial sums, KV data and recurrent/convolution state.
2. Define request handling, addressing, arbitration, banking/ports, buffering, transfer sequencing and responses. Explain backpressure, outstanding transactions, ownership/reuse and error/reset behavior.
3. Check in a Mermaid or editable draw.io diagram and a representative load -> compute -> store walkthrough with interface explanations.
4. Keep first-chip SRAM assumptions distinct from external-memory/platform studies. State uncertain sizes, bandwidths and latencies so the work proceeds with Control and each Compute team in parallel.

## Starting evidence

- [Central diagram](https://github.com/SiliconBadgers/architecture/blob/main/docs/accelerator-diagram.md)
- [Recorded Software profiling package](https://github.com/SiliconBadgers/software/tree/main/experiments/llama-cpp/2026-09-22)

## Artifact locations

| Location | What belongs here |
|---|---|
| [docs/memory/controller/](controller/README.md) | Memory-controller diagram, block/interface descriptions, load-compute-store traces and open assumptions for rtl#7. Include editable source and a preview for draw.io. |

## What runs today

The [memory unit](memory_unit_spec.md) executes raw HBM/SRAM `TRANSFER`
commands. The [block and SRAM integration tests](../../tb/memory/README.md)
check byte preservation, stalls, resets, and command milestones. The [HBM
controller](hbm_controller_spec.md) and [F2 wrapper](hbm_wrapper_spec.md)
connect the memory unit to native AXI3 HBM. The [HBM subsystem regression
guide](../../tb/memory/hbm_path/README.md) covers the controller, wrapper,
and vendor-backed transfer path.

These folders organize the work; they do not complete the issues. Use the
existing evidence now and publish useful intermediate results. Arrange a team
meeting this week to divide the work and agree on next steps.

Follow [CONTRIBUTING.md](CONTRIBUTING.md) before editing or committing.
