.PHONY: setup doctor test
UV ?= uv
PYTHON ?= python3
RUN_PYTHON = "$(UV)" run --locked "$(PYTHON)"
export UV PYTHON
setup:
	"$(UV)" sync --locked
RTL_ROOT ?= .
doctor: setup
	$(RUN_PYTHON) scripts/vcs.py check
test: test-matrix-unit

.PHONY: style format
style:
	"$(UV)" run --locked --group dev "$(PYTHON)" scripts/check_style.py

format:
	"$(UV)" run --locked --group dev "$(PYTHON)" scripts/check_style.py --fix

# Matrix-unit systolic array regression (tb/compute/Matrix_Unit/run_tests.sh).
# Pass runner options through MATRIX_UNIT_ARGS, e.g. MATRIX_UNIT_ARGS="--seeds 7".
.PHONY: test-matrix-unit
MATRIX_UNIT_ARGS ?=
test-matrix-unit:
	bash tb/compute/Matrix_Unit/run_tests.sh $(MATRIX_UNIT_ARGS)

.PHONY: test-tooling
test-tooling:
	$(RUN_PYTHON) -m unittest discover -s scripts -p 'test_*.py'

.PHONY: prepare-f2-hbm test-f2-hbm test-f2-hbm-cae test-f2-hbm-latency test-f2-hbm-latency-cae
F2_HBM_ARGS ?=
prepare-f2-hbm:
	$(RUN_PYTHON) scripts/f2_hbm.py prepare $(F2_HBM_ARGS)

test-f2-hbm:
	$(RUN_PYTHON) scripts/f2_hbm.py simulate $(F2_HBM_ARGS)

test-f2-hbm-cae:
	$(RUN_PYTHON) scripts/f2_hbm.py remote $(F2_HBM_ARGS)

test-f2-hbm-latency:
	$(RUN_PYTHON) scripts/f2_hbm.py simulate --bench latency $(F2_HBM_ARGS)

test-f2-hbm-latency-cae:
	$(RUN_PYTHON) scripts/f2_hbm.py remote --bench latency $(F2_HBM_ARGS)

.PHONY: test-memory-unit
MEMORY_UNIT_ARGS ?=
test-memory-unit:
	$(RUN_PYTHON) scripts/memory_unit.py $(MEMORY_UNIT_ARGS)

.PHONY: test-hbm-path test-hbm-path-cae
HBM_PATH_ARGS ?=
test-hbm-path:
	$(RUN_PYTHON) scripts/hbm_path.py $(HBM_PATH_ARGS)

test-hbm-path-cae:
	$(RUN_PYTHON) scripts/hbm_path_remote.py $(HBM_PATH_ARGS)

.PHONY: test-command-queues
COMMAND_QUEUES_ARGS ?=
test-command-queues:
	$(RUN_PYTHON) scripts/command_queues.py $(COMMAND_QUEUES_ARGS)

.PHONY: test-sram-arbiter
SRAM_ARBITER_ARGS ?=
test-sram-arbiter:
	$(RUN_PYTHON) scripts/sram_arbiter.py $(SRAM_ARBITER_ARGS)
