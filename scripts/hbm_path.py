#!/usr/bin/env python3
"""Validate the HBM controller, wrapper, and SRAM path with pinned VCS models."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

import f2_hbm

ROOT = Path(__file__).resolve().parents[1]
VCS = ROOT / "scripts/vcs.py"
RTL = ROOT / "rtl/memory"
ARBITER = RTL / "sram_arbiter"
INTERFACES = f2_hbm.AWS / "hdk/common/lib/interfaces.sv"
NEGATIVES = {
    "wrong-data": ("+CORRUPT_EXPECTED=1", "DATA_MISMATCH"),
    "missing-reset": ("+SKIP_RESET=1", "RESET_REQUIRED"),
    "missing-stall": ("+SKIP_BACKPRESSURE=1", "BACKPRESSURE_REQUIRED"),
    "timeout": ("+INJECT_TIMEOUT=1", "Timed out after"),
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def git_value(variable, *arguments):
    if variable in os.environ:
        return os.environ[variable]
    result = subprocess.run(
        ["git", *arguments], cwd=ROOT, capture_output=True, text=True, check=False
    )
    return result.stdout.strip() if result.returncode == 0 else "unavailable"


def invoke(command, directory, log):
    start = time.monotonic()
    with log.open("w") as stream:
        result = subprocess.run(
            list(map(str, command)),
            cwd=directory,
            stdout=stream,
            stderr=subprocess.STDOUT,
            check=False,
        )
    return result.returncode, time.monotonic() - start


def source_list(suite):
    controller = RTL / "hbm_controller.sv"
    if suite == "controller":
        return [controller, ROOT / "tb/memory/hbm_controller_tb.sv"]
    common = [
        INTERFACES,
        RTL / "platform_hbm_clock.sv",
        *f2_hbm.sources()[:-1],
        controller,
        RTL / "platform_hbm_wrapper.sv",
    ]
    if suite == "wrapper":
        return [*common, ROOT / "tb/memory/hbm_path/hbm_wrapper_tb.sv"]
    return [
        *common,
        ARBITER / "sram_arbiter_pkg.sv",
        *sorted(ARBITER.glob("sram_arb_*.sv")),
        RTL / "memory_unit.sv",
        ARBITER / "sram_arbiter.sv",
        RTL / "sram_banked.sv",
        ROOT / "tb/memory/hbm_path_tb.sv",
    ]


def vendor_flags():
    return [
        "-timescale=1ps/1ps",
        "+define+VCS",
        "+libext+.v",
        "-y",
        str(f2_hbm.VIVADO / "data/verilog/src/unisims"),
        "+librescan",
        "+incdir+" + str(f2_hbm.VIVADO / "data/xilinx_vip/include"),
        "+incdir+" + str(f2_hbm.HBM / "hdl/rtl"),
        "+incdir+" + str(f2_hbm.STATIC / "verif/model"),
        "-top",
        "glbl",
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "build/hbm_path")
    parser.add_argument("--timeout", type=float, default=1200)
    parser.add_argument("--seeds", type=int, nargs="+", default=[1])
    parser.add_argument(
        "--widths", type=int, nargs="+", choices=[256, 512, 1024], default=[256, 512, 1024]
    )
    parser.add_argument("--ports", type=int, choices=range(1, 33))
    parser.add_argument("--max-reads", type=int, choices=range(1, 129), default=8)
    parser.add_argument("--suite", choices=["all", "controller", "path", "wrapper"], default="all")
    parser.add_argument("--skip-negative-checks", action="store_true")
    args = parser.parse_args()
    if args.timeout <= 0:
        parser.error("--timeout must be positive")
    if any(not 0 <= seed < 2**32 for seed in args.seeds):
        parser.error("--seeds must fit unsigned 32-bit values")
    if len(set(args.seeds)) != len(args.seeds) or len(set(args.widths)) != len(args.widths):
        parser.error("--seeds and --widths must not contain duplicate values")
    output = args.out.resolve()
    output.mkdir(parents=True, exist_ok=True)
    suites = ["controller", "path", "wrapper"] if args.suite == "all" else [args.suite]
    summary = {
        "commit": git_value("RTL_TESTED_COMMIT", "rev-parse", "HEAD"),
        "dirty": git_value("RTL_TESTED_DIRTY", "status", "--porcelain"),
        "host": os.uname().nodename,
        "vcs_baseline": "Y-2026.03_Full64",
        "dependencies": f2_hbm.PINS,
        "source_sha256": {},
        "builds": [],
        "tests": [],
        "planned": 0,
        "coverage": "Not measured",
        "physical_validation": "Not measured",
    }
    for suite in suites:
        config_count = 1 if suite == "wrapper" else len(args.widths)
        summary["planned"] += config_count * len(args.seeds)
        if not args.skip_negative_checks and suite in ("path", "controller"):
            summary["planned"] += len(NEGATIVES)
    start = time.monotonic()
    failure = 0
    try:
        if any(s != "controller" for s in suites):
            f2_hbm.verify_assets()
            summary["asset_manifest_sha256"] = digest(f2_hbm.VIVADO / "manifest.json")
        for suite in suites:
            for path in source_list(suite):
                summary["source_sha256"][str(path.relative_to(ROOT))] = digest(path)
        for path in [
            Path(__file__),
            VCS,
            ROOT / "scripts/f2_hbm.py",
            ROOT / "scripts/run_with_timeout.py",
        ]:
            summary["source_sha256"][str(path.relative_to(ROOT))] = digest(path)
        check = [sys.executable, str(VCS), "check"]
        code, _ = invoke(check, output, output / "tool-version.log")
        if code:
            failure = code
            summary["error"] = "VCS version check failed; see tool-version.log"
            return failure
        for suite in suites:
            widths = args.widths if suite != "wrapper" else [512]
            for width in widths:
                ports = args.ports or {256: 1, 512: 4, 1024: 32}[width]
                name = f"{suite}-w{width}-p{ports}"
                if suite == "controller":
                    name += f"-r{args.max_reads}"
                build = output / name
                build.mkdir(exist_ok=True)
                top = {
                    "controller": "hbm_controller_tb",
                    "path": "hbm_path_tb",
                    "wrapper": "hbm_wrapper_tb",
                }[suite]
                modes = [(seed, "positive") for seed in args.seeds]
                if (
                    not args.skip_negative_checks
                    and suite in ("path", "controller")
                    and width == widths[0]
                ):
                    modes += [(args.seeds[0], mode) for mode in NEGATIVES]
                command = [
                    sys.executable,
                    str(VCS),
                    "--timeout",
                    str(args.timeout),
                    "compile",
                    "-debug_access+all",
                    "-top",
                    top,
                    "-o",
                    str(build / "simv"),
                ]
                if suite != "controller":
                    command += vendor_flags()
                command += [
                    f"-pvalue+{top}.WidthInterface={width}",
                    f"-pvalue+{top}.NumHbmPorts={ports}",
                ]
                if suite == "controller":
                    command += [f"-pvalue+{top}.MaxReadsInFlight={args.max_reads}"]
                command += list(map(str, source_list(suite)))
                code, elapsed = invoke(command, build, build / "compile.log")
                summary["builds"].append(
                    {
                        "name": name,
                        "exit_code": code,
                        "elapsed_seconds": elapsed,
                        "command": command,
                    }
                )
                if code:
                    failure = failure or code
                    print(f"FAIL compile {name}: {build / 'compile.log'}", flush=True)
                    continue
                for seed, mode in modes:
                    directory = build / f"seed{seed}-{mode}"
                    directory.mkdir(exist_ok=True)
                    if suite != "controller":
                        for path in (f2_hbm.HBM / "hdl/rtl").glob("*.mem"):
                            shutil.copy2(path, directory / path.name)
                    flags, expected = ([], None)
                    if mode in NEGATIVES:
                        flag, expected = NEGATIVES[mode]
                        flags = [flag]
                    timeout = 0.001 if mode == "timeout" else args.timeout
                    command = [
                        sys.executable,
                        str(VCS),
                        "--timeout",
                        str(timeout),
                        "run",
                        str(build / "simv"),
                        f"+SEED={seed}",
                        *flags,
                    ]
                    code, elapsed = invoke(command, directory, directory / "run.raw.log")
                    content = (directory / "run.raw.log").read_text(errors="replace")
                    filtered, warnings = f2_hbm.filter_timing_warnings(content)
                    (directory / "run.log").write_text(filtered)
                    marker = {
                        "controller": "HBM_CONTROLLER_PASS",
                        "path": "HBM_PATH_PASS",
                        "wrapper": "HBM_WRAPPER_PASS",
                    }[suite]
                    counts = re.search(rf"{marker} (.*)", content)
                    if expected:
                        passed = code != 0 and expected in content
                        if mode == "timeout":
                            passed = passed and code == 124
                        else:
                            passed = passed and code != 124
                    else:
                        passed = (
                            code == 0
                            and counts is not None
                            and not re.search(
                                r"\b(?:error|fatal)(?:-\[[^]]+\])?\s*:", content, re.IGNORECASE
                            )
                        )
                    record = {
                        "configuration": name,
                        "seed": seed,
                        "mode": mode,
                        "passed": passed,
                        "exit_code": code,
                        "command": command,
                        "elapsed_seconds": elapsed,
                        "expected_diagnostic": expected,
                        "simulation_started": "Chronologic VCS simulator" in content,
                        "observed": counts[1] if counts else None,
                        "filtered_vendor_timing_warnings": warnings,
                        "log": str((directory / "run.log").relative_to(output)),
                    }
                    summary["tests"].append(record)
                    print(json.dumps(record), flush=True)
                    if not passed:
                        failure = failure or code or 1
    except (OSError, ValueError) as error:
        summary["error"] = str(error)
        print(f"ERROR: {error}", file=sys.stderr)
        failure = failure or 1
    finally:
        summary["elapsed_seconds"] = time.monotonic() - start
        summary["passed"] = sum(t["passed"] for t in summary["tests"])
        summary["failed"] = len(summary["tests"]) - summary["passed"]
        summary["skipped"] = summary["planned"] - len(summary["tests"])
        summary["failed_builds"] = sum(b["exit_code"] != 0 for b in summary["builds"])
        summary["simulations_started"] = sum(t["simulation_started"] for t in summary["tests"])
        (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
        lines = [
            "# HBM subsystem regression",
            "",
            f"VCS: {summary['vcs_baseline']}",
            "",
            f"Planned {summary['planned']}; started {summary['simulations_started']}; "
            f"passed {summary['passed']}; failed {summary['failed']}; "
            f"skipped {summary['skipped']}. Failed builds {summary['failed_builds']}.",
            "",
            "Counts and exact commands are in `summary.json`. Expected-failure tests pass "
            "only when the required failure occurs. Coverage, formal, synthesis, timing, "
            "and CDC/reset analysis were not measured.",
            "",
        ]
        for test in summary["tests"]:
            lines.append(
                f"- {test['configuration']} seed {test['seed']} {test['mode']}: "
                f"{'PASS' if test['passed'] else 'FAIL'} ([log]({test['log']})). "
                f"{test['observed'] or ''}"
            )
        if "error" in summary:
            lines += ["", summary["error"]]
        (output / "summary.md").write_text("\n".join(lines) + "\n")
    return failure


if __name__ == "__main__":
    raise SystemExit(main())
