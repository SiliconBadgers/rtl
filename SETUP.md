# RTL setup

## Python tooling with uv

Install [uv](https://docs.astral.sh/uv/getting-started/installation/) 0.12.23
or newer (CI uses exactly 0.12.23), then run from this checkout:

```sh
make setup
make test-tooling
make style
```

Python 3.11+ is required. `uv.lock` is committed; Make and the documented Python
commands use `uv run --locked`, so a stale lockfile fails instead of changing
versions silently. The project is tooling-only and is not installed as a package.
The default environment needs no third-party packages. Style/format select the
`dev` group, which pins Ruff 0.16.6; Verible remains a separately installed tool.
No virtual-environment activation or global Ruff installation is required.
Use `UV=/path/to/uv` and `PYTHON=/path/to/python` to override executable paths;
use `UV_PYTHON=3.11` to choose the interpreter uv provisions for `.venv`.
After an intentional dependency edit, run `uv lock`, review and commit the
lockfile, and rerun the relevant checks. Do not edit `uv.lock` by hand.

Synopsys VCS is the required simulator. The pinned version is
`Y-2026.03_Full64`, available on UW–Madison CAE Linux through:

```sh
module load synopsys/vcs-mx/2026.03
make doctor
make test-matrix-unit
```

Use Bash 3.2+, Python 3.11+, Git and Make. Run Python and Make on the CAE host;
`scripts/vcs.py` invokes the compiler and simulator through `synopsys-run`.
On another licensed Linux installation it invokes `vcs` and `simv` directly.
`VCS_LAUNCHER` can select a site launcher; an explicitly empty value selects
native execution. Launcher arguments are parsed without a shell. No licenses,
license-server addresses or licensed tools belong in Git.

The helper rejects missing tools and compiler versions other than the pin.
It compiles with `-sverilog -timescale=1ns/1ps -assert svaext` and runs with
`-exitstatus`, so `$fatal` returns a failure to the regression. Compilation and
simulation both have timeouts. Tool upgrades require a validated pin change.

VCS is required for RTL simulation results. Verilator may be used for lint;
Icarus and Verilator are not alternate simulation backends. The GitHub source
style job checks formatting, lint and Python tooling; it does not run licensed
simulation or establish that a VCS regression passed. Include CAE run evidence
in the PR as described in [CONTRIBUTING.md](CONTRIBUTING.md).

## Matrix-unit regression

```sh
make test-matrix-unit
make test-matrix-unit MATRIX_UNIT_ARGS="--only array_8x8_acc32 --seeds 7"
make test-tooling
```

The default suite runs 17 configuration/seed pairs. Logs and the result table
are written under `build/matrix_unit/vcs/`. See
[the test instructions](tb/compute/Matrix_Unit/README.md) for failure injection,
reset prerequisites, configuration selection and result counts.

## Memory regressions

```sh
make test-memory-unit
make test-memory-unit MEMORY_UNIT_ARGS="--widths 512 --seeds 7 --mode positive"
```

See the [memory-unit regression guide](tb/memory/README.md) for fixture coverage,
configuration selection, and results under `build/memory_unit/vcs/`.

The [HBM subsystem regression](tb/memory/hbm_path/README.md) checks the HBM
controller, F2 wrapper, and the transfer path from the vendor HBM model through
the memory unit and SRAM arbiter. The wrapper and transfer tests use the pinned
vendor bundle prepared by `make prepare-f2-hbm`.

## Default test entry point

`make test` runs the same current Matrix Unit regression as
`make test-matrix-unit`, including `MATRIX_UNIT_ARGS` selection. It no longer
requires the Software vector generator, the standalone MAC contract or the
retired independent MAC runner in Verification. The obsolete MAC DUT and its
legacy coverage are removed, not relocated or silently skipped. The Matrix
Unit tests cover the current array/PE interface, not the retired accumulator
interface or full-accelerator integration. Existing dated reports remain
historical evidence for their recorded revisions.

## Source style

For AWS F2 HBM simulation and copying local Vivado dependencies to CAE,
see [the HBM test instructions](tb/memory/f2_hbm/README.md).

Install Verible v0.0-3946-g851d3ff4 and put its executables on PATH.
Ruff 0.16.6 is supplied by the locked uv dev group. CI pins these versions
and checks only tracked project sources.

```sh
make style
make format
```

Verible formats and lints SystemVerilog. Ruff formats and lints Python tooling.
Generated build products, external dependencies and licensed collateral do not
belong in Git.

`style.json` requires UpperCamelCase parameters and ALL_CAPS localparams,
matching the published coding standard. Run `make style` after removing obsolete naming
waivers; do not relax the rule to allow both styles.
