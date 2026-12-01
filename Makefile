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
test: test-matrix-unit test-vector-unit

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

# SIMD vector-unit regression (tb/compute/Vector_Unit/run_tests.sh).
# Pass options through VECTOR_UNIT_ARGS, such as VECTOR_UNIT_ARGS="--timeout 240".
.PHONY: test-vector-unit test-vector-sram test-vector-isa
VECTOR_UNIT_ARGS ?=
test-vector-unit:
	bash tb/compute/Vector_Unit/run_tests.sh $(VECTOR_UNIT_ARGS)

test: test-vector-sram test-vector-isa

test-vector-isa:
	bash tb/compute/Vector_Unit/run_isa_tests.sh

test-vector-sram:
	bash tb/compute/Vector_Unit/run_tests.sh --integration $(VECTOR_UNIT_ARGS)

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
