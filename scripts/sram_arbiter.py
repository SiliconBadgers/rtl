#!/usr/bin/env python3
"""Run the standalone SRAM arbiter regression with the pinned VCS helper."""

import argparse
import json
import math
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VCS = ROOT / "scripts/vcs.py"
RTL = ROOT / "rtl/memory/sram_arbiter"
TB = ROOT / "tb/memory/sram_arbiter"
TOP = "sram_arbiter_tb"
SOURCES = [
    RTL / "sram_arbiter_pkg.sv",
    *sorted(path for path in RTL.glob("*.sv") if path.name != "sram_arbiter_pkg.sv"),
    TB / "sram_model.sv",
    TB / f"{TOP}.sv",
]
NEGATIVES = {
    "wrong-data": ("inject_bad_read", "read data mismatch"),
    "missing-reset": ("skip_reset_work", "reset prerequisite missing"),
    "missing-bank-stall": ("skip_bank_stalls", "bank-conflict prerequisite missing"),
    "bench-timeout": ("force_timeout", "FAIL: timeout"),
    "wall-timeout": ("force_timeout", "Timed out after"),
}


def execute(args, timeout, directory, log):
    command = [sys.executable, str(VCS), "--timeout", str(timeout), *map(str, args)]
    started = time.monotonic()
    with log.open("w") as output:
        result = subprocess.run(command, cwd=directory, stdout=output, stderr=subprocess.STDOUT)
    return {
        "argv": command,
        "log": str(log),
        "exit_code": result.returncode,
        "elapsed_seconds": round(time.monotonic() - started, 3),
    }


def read_counts(output, busy, latency, seed, invalid):
    lines = re.findall(r"^PASS: sram_arbiter_tb (.+)$", output, flags=re.MULTILINE)
    if len(lines) != 1:
        raise ValueError(f"expected one arbiter PASS line, found {len(lines)}")
    counts = {field: int(value) for field, value in re.findall(r"(\w+)=(\d+)", lines[0])}
    expected = {"seed": seed, "bank_busy": busy, "sram_latency": latency, "invalid": int(invalid)}
    for field, value in expected.items():
        if counts.get(field) != value:
            raise ValueError(f"{field}: expected {value}, observed {counts.get(field)}")
    required = ["accepted"]
    if not invalid:
        required += ["reads", "writes", "reset_reads", "reset_writes", "backpressure", "transpose"]
        if busy:
            required.append("bank_stalls")
    for field in required:
        if counts.get(field, 0) <= 0:
            raise ValueError(f"required scenario count is absent: {field}")
    return counts


def plan(args):
    if args.mode != "suite":
        busy, latency = args.config or (0, 3)
        return [(busy, latency, args.mode == "invalid", [(args.mode, seed) for seed in args.seeds])]

    return [
        (0, 3, False, [("normal", seed) for seed in args.seeds]),
        (
            2,
            4,
            False,
            [("normal", seed) for seed in args.seeds]
            + [(mode, args.seeds[0]) for mode in NEGATIVES],
        ),
        (0, 3, True, [("invalid", args.seeds[0])]),
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mode", choices=["suite", "normal", "invalid", *NEGATIVES], default="suite"
    )
    parser.add_argument("--config", nargs=2, type=int, metavar=("BANK_BUSY", "SRAM_LATENCY"))
    parser.add_argument("--seeds", type=int, nargs="+")
    parser.add_argument("--compile-timeout", type=float, default=900)
    parser.add_argument("--timeout", type=float, default=120, help="seconds per simulation")
    parser.add_argument("--out", type=Path, default=ROOT / "build/sram_arbiter/vcs")
    args = parser.parse_args()
    args.seeds = args.seeds or ([1, 7, 19] if args.mode == "suite" else [1])
    if any(
        not math.isfinite(limit) or limit <= 0 for limit in (args.compile_timeout, args.timeout)
    ):
        parser.error("timeouts must be positive and finite")
    if len(set(args.seeds)) != len(args.seeds) or any(not 1 <= seed < 2**31 for seed in args.seeds):
        parser.error("seeds must be unique integers between 1 and 2147483647")
    if args.config is not None:
        if args.mode == "suite" or args.config[0] < 0 or args.config[1] < 1:
            parser.error("--config requires a single mode, nonnegative bank busy, and latency >= 1")
    if args.mode == "missing-bank-stall" and not (args.config and args.config[0]):
        parser.error("missing-bank-stall requires --config with nonzero bank busy")

    output = args.out.resolve()
    output.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()
    report = {
        "commit": subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True
        ).strip(),
        "dirty": bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT)),
        "configurations": [],
        "tests": [],
    }
    failure = 0
    for busy, latency, invalid, cases in plan(args):
        name = f"busy{busy}-latency{latency}" + ("-invalid" if invalid else "")
        directory = output / name
        directory.mkdir(exist_ok=True)
        binary = directory / "simv"
        parameters = {"BankBusyCycles": busy, "SramLatency": latency, "TestInvalid": int(invalid)}
        compile_args = ["compile", "-top", TOP, "-o", binary]
        compile_args += [f"-pvalue+{TOP}.{key}={value}" for key, value in parameters.items()]
        if invalid:
            compile_args.append("+define+SRAM_ARB_NO_INPUT_ASSERTS")
        build = execute(
            [*compile_args, *SOURCES], args.compile_timeout, directory, directory / "compile.log"
        )
        build.update(configuration=name, parameters=parameters)
        report["configurations"].append(build)
        compiler_output = Path(build["log"]).read_text()
        version = re.search(r"^VCS (\S+)$", compiler_output, flags=re.MULTILINE)
        if version:
            report["tool_version"] = version[1]
        if build["exit_code"]:
            failure = failure or build["exit_code"]
            print(
                f"FAIL {name} compilation (exit {build['exit_code']}): {build['log']}", flush=True
            )
        for mode, seed in cases:
            test = {"configuration": name, "seed": seed, "mode": mode, "started": False}
            report["tests"].append(test)
            if build["exit_code"]:
                test["status"] = "SKIP"
                continue

            run_args = ["run", binary, f"+ntb_random_seed={seed}", f"+seed={seed}"]
            injected, expected = NEGATIVES.get(mode, (None, None))
            if injected:
                run_args.append(f"+{injected}=1")
            timeout = 0.001 if mode == "wall-timeout" else args.timeout
            test.update(execute(run_args, timeout, directory, directory / f"{mode}-seed{seed}.log"))
            log = Path(test["log"]).read_text()
            test["started"] = "Chronologic VCS simulator" in log
            code = test["exit_code"]
            try:
                if expected:
                    code_matches = code == 124 if mode == "wall-timeout" else code not in (0, 124)
                    if not code_matches or expected not in log:
                        raise ValueError(f"expected nonzero exit with diagnostic {expected!r}")
                    test["expected_failure"] = expected
                    if args.mode != "suite":
                        failure = failure or code
                else:
                    if code:
                        raise ValueError(f"unexpected simulator exit {code}")
                    test["counts"] = read_counts(log, busy, latency, seed, invalid)
                test["status"] = "PASS"
            except ValueError as error:
                test.update(status="FAIL", error=str(error))
                print(f"  {error}", flush=True)
                failure = failure or code or 1
            print(
                f"{test['status']} {name}/{mode} seed {seed} (exit {code}): {test['log']}",
                flush=True,
            )

    report.update(
        elapsed_seconds=round(time.monotonic() - started, 3),
        tests_planned=len(report["tests"]),
        simulations_started=sum(test["started"] for test in report["tests"]),
        tests_passed=sum(test["status"] == "PASS" for test in report["tests"]),
        tests_failed=sum(test["status"] == "FAIL" for test in report["tests"]),
        tests_skipped=sum(test["status"] == "SKIP" for test in report["tests"]),
    )
    summary = output / "summary.json"
    summary.write_text(json.dumps(report, indent=2) + "\n")
    print(f"Summary: {summary}", flush=True)
    return failure


if __name__ == "__main__":
    raise SystemExit(main())
