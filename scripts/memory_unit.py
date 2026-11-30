#!/usr/bin/env python3
"""Run the memory unit and banked SRAM regressions with the pinned VCS helper."""

import argparse
import hashlib
import json
import math
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VCS = ROOT / "scripts/vcs.py"
MEMORY_UNIT_SOURCES = [ROOT / "rtl/memory/memory_unit.sv", ROOT / "tb/memory/memory_unit_tb.sv"]
ARBITER = ROOT / "rtl/memory/sram_arbiter"
ARBITER_PACKAGE = ARBITER / "sram_arbiter_pkg.sv"
BANKED = ROOT / "rtl/memory/sram_banked.sv"
STANDALONE_BENCHES = {
    "integration": (
        "memory_unit_arbiter_tb",
        [
            ARBITER_PACKAGE,
            *sorted(path for path in ARBITER.glob("*.sv") if path != ARBITER_PACKAGE),
            BANKED,
            ROOT / "rtl/memory/memory_unit.sv",
            ROOT / "tb/memory/memory_unit_arbiter_tb.sv",
        ],
    ),
    "banked": (
        "sram_banked_tb",
        [ARBITER_PACKAGE, BANKED, ROOT / "tb/memory/sram_banked_tb.sv"],
    ),
}
MODES = {
    "positive": (None, None),
    "wrong-data": ("inject_wrong_data", "BYTE_MISMATCH"),
    "missing-reset": ("missing_reset", "MISSING_RESET"),
    "missing-stall": ("missing_stall", "MISSING_STALL"),
    "timeout": ("inject_timeout", "Timed out after"),
}


def invoke(command, directory, log):
    """Capture an argv-based command and preserve its process exit code."""
    started = time.monotonic()
    with log.open("w") as output:
        result = subprocess.run(command, cwd=directory, stdout=output, stderr=subprocess.STDOUT)
    return result.returncode, time.monotonic() - started


def git_output(*arguments):
    return subprocess.check_output(["git", *arguments], cwd=ROOT, text=True).strip()


def read_counts(log):
    lines = re.findall(r"^RESULT (.+)$", log.read_text(), flags=re.MULTILINE)
    if len(lines) != 1:
        raise ValueError(f"expected one RESULT line, found {len(lines)}")
    values = dict(field.split("=", 1) for field in lines[0].split())
    if values.pop("status", None) != "PASS":
        raise ValueError("RESULT did not report status=PASS")
    return {key: int(value) for key, value in values.items()}


def parse_result(log, width, seed, capacity, counter_width, command_width):
    counts = read_counts(log)
    expected_commands = 50 + max(0, 2 ** (counter_width - 1) + 1 - 45)
    if capacity == 32768:
        expected_commands += 2
    required = {
        "width": width,
        "counter_width": counter_width,
        "command_width": command_width,
        "literal_records": 1,
        "malformed_records": 5,
        "idle_malformed": 1,
        "seed": seed,
        "capacity": capacity,
        "commands": expected_commands,
        "byte_checks": expected_commands * (2 * 32768 + 512),
        "fault_cases": 27 if capacity == 32768 else 24,
        "reset_stalled": 2,
        "reset_hbm_pending": 1,
        "reset_sram_pending": 2,
        "reset_sram_read": 1,
        "reset_sram_write": 1,
        "fault_sram_return": 1,
        "fault_stalled": 5,
    }
    for key, expected in required.items():
        if counts.get(key) != expected:
            raise ValueError(f"{key}: expected {expected}, observed {counts.get(key)}")
    for key in (
        "nonzero_wait_commands",
        "hbm_reads",
        "hbm_writes",
        "sram_reads",
        "sram_writes",
        "read_stalls",
        "write_stalls",
        "sram_stalls",
        "increments_one",
        "increments_two",
        "counter_wraps",
        "immediate_reads",
        "immediate_writes",
        "cycles",
    ):
        if counts.get(key, 0) <= 0:
            raise ValueError(f"required observed count is absent: {key}")
    return counts


def parse_standalone_result(log, mode, seed):
    counts = read_counts(log)
    required = {"seed": seed}
    positive = ("byte_checks",)
    if mode == "integration":
        required.update(
            commands=6,
            milestones=12,
            fixture_init_rows=64,
            fixture_readback_rows=64,
            vector_lanes_checked=4,
        )
        positive += (
            "cycles",
            "hbm_reads",
            "hbm_writes",
            "mm_reads",
            "mm_writes",
            "matrix_grants",
            "vector_grants",
            "sram_stalls",
            "mm_stalls",
            "mm_contention",
            "matrix_prefix_writes",
        )
    else:
        required.update(
            row_rotations=32, reset_transpose_first=1, reset_transpose_second=1, reset_write=1
        )
        positive += (
            "accepted",
            "reads",
            "writes",
            "transpose8",
            "transpose16",
            "transpose32",
            "boundary_reads",
            "busy_stalls",
            "complete_accept",
            "forwarding",
        )
    for key, expected in required.items():
        if counts.get(key) != expected:
            raise ValueError(f"{key}: expected {expected}, observed {counts.get(key)}")
    for key in positive:
        if counts.get(key, 0) <= 0:
            raise ValueError(f"required observed count is absent: {key}")
    return counts


def write_reports(output, report):
    report["tests_planned"] = len(report["tests"])
    report["simulations_started"] = sum(row["started"] for row in report["tests"])
    report["tests_passed"] = sum(row["status"] == "PASS" for row in report["tests"])
    report["tests_failed"] = sum(row["status"] == "FAIL" for row in report["tests"])
    report["tests_skipped"] = sum(row["status"] == "SKIP" for row in report["tests"])
    report["checked_commands"] = sum(
        row.get("counts", {}).get("commands", 0) for row in report["tests"]
    )
    report["checked_bytes"] = sum(
        row.get("counts", {}).get("byte_checks", 0) for row in report["tests"]
    )
    (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    lines = [
        "# Memory-unit regression",
        "",
        f"Revision: `{report['commit']}`; working tree changes: `{report['dirty']}`.",
        f"Simulator: {report.get('tool_version', 'unavailable')}.",
        f"Elapsed: {report['elapsed_seconds']:.3f} seconds.",
        "",
        f"Planned {report['tests_planned']}; simulations started {report['simulations_started']}; "
        f"passed {report['tests_passed']}; failed {report['tests_failed']}; "
        f"skipped {report['tests_skipped']}.",
        f"Checked successful commands: {report['checked_commands']}; "
        f"byte comparisons: {report['checked_bytes']} across all positive benches.",
        "Negative tests pass only when the expected failure and diagnostic occur.",
        "Coverage, formal, synthesis, timing, and CDC/reset analysis: not measured.",
        "",
        "| Configuration | Seed | Test | Started | Result | Exit | Seconds | Log |",
        "| --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for row in report["tests"]:
        log = Path(row["log"]).relative_to(output)
        lines.append(
            f"| {row['configuration']} | {row['seed']} | {row['mode']} | {row['started']} | "
            f"{row['status']} | {row.get('exit_code', '—')} | "
            f"{row.get('elapsed_seconds', 0):.3f} | [{log}]({log}) |"
        )
    if report.get("error"):
        lines.extend(["", f"Failure: {report['error']}"])
    lines.extend(
        ["", "See `summary.json` for commands, source hashes, and per-run observed counts."]
    )
    (output / "summary.md").write_text("\n".join(lines) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--widths", nargs="+", type=int, choices=[256, 512, 1024], default=[256, 512, 1024]
    )
    parser.add_argument("--seeds", nargs="+", type=int, default=[1, 7, 19])
    parser.add_argument(
        "--timeout", type=float, default=900, help="seconds per build or simulation"
    )
    parser.add_argument("--out", type=Path, default=ROOT / "build/memory_unit/vcs")
    parser.add_argument("--mode", choices=["suite", *MODES, *STANDALONE_BENCHES], default="suite")
    parser.add_argument("--skip-negative-checks", action="store_true")
    parser.add_argument("--counter-width", type=int, choices=[3, 8], default=3)
    parser.add_argument("--command-width", type=int, choices=[128, 256], default=128)
    parser.add_argument(
        "--hbm-capacity-bytes",
        type=int,
        choices=[32768, 2**34],
        help="select a capacity explicitly; suite otherwise adds one 32 KiB case",
    )
    args = parser.parse_args()
    if not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--timeout must be positive and finite")
    if any(seed < 0 or seed > 2**31 - 1 for seed in args.seeds):
        parser.error("seeds must be between zero and 2147483647")
    if len(set(args.widths)) != len(args.widths) or len(set(args.seeds)) != len(args.seeds):
        parser.error("widths and seeds must not contain duplicates")
    output = args.out.resolve()
    output.mkdir(parents=True, exist_ok=True)
    (output / "logs").mkdir(exist_ok=True)
    started = time.monotonic()
    configurations = [
        {
            "name": f"w{width}"
            if (args.counter_width, args.command_width) == (3, 128)
            else f"w{width}_counter{args.counter_width}_command{args.command_width}",
            "width": width,
            "counter_width": args.counter_width,
            "command_width": args.command_width,
            "capacity": args.hbm_capacity_bytes or 2**34,
            "seeds": args.seeds,
        }
        for width in args.widths
    ]
    if args.mode == "suite" and args.hbm_capacity_bytes is None and 512 in args.widths:
        configurations.append(
            {
                "name": "w512_capacity32768",
                "width": 512,
                "counter_width": args.counter_width,
                "command_width": args.command_width,
                "capacity": 32768,
                "seeds": [args.seeds[0]],
            }
        )
    if (
        args.mode == "suite"
        and 512 in args.widths
        and (args.counter_width, args.command_width) == (3, 128)
    ):
        configurations.append(
            {
                "name": "w512_counter8_command256",
                "width": 512,
                "counter_width": 8,
                "command_width": 256,
                "capacity": args.hbm_capacity_bytes or 2**34,
                "seeds": [args.seeds[0]],
            }
        )
    if args.mode in STANDALONE_BENCHES:
        configurations = []
    for mode in STANDALONE_BENCHES:
        if args.mode in ("suite", mode):
            configurations.append({"name": mode, "seeds": args.seeds})
    report = {
        "commit": git_output("rev-parse", "HEAD"),
        "dirty": bool(git_output("status", "--porcelain")),
        "source_sha256": {},
        "configurations_planned": configurations,
        "seeds": args.seeds,
        "commands": [],
        "builds": [],
        "tests": [],
        "dependency_revisions": "No external RTL dependencies",
    }

    def plan_test(configuration, seed, mode):
        name = configuration["name"]
        report["tests"].append(
            {
                "configuration": name,
                "width": configuration.get("width"),
                "capacity": configuration.get("capacity"),
                "counter_width": configuration.get("counter_width"),
                "command_width": configuration.get("command_width"),
                "seed": seed,
                "mode": mode,
                "started": False,
                "status": "SKIP",
                "log": str(output / "logs" / f"{name}_seed{seed}_{mode}.log"),
            }
        )

    for configuration in configurations:
        mode = configuration["name"]
        if mode not in STANDALONE_BENCHES:
            mode = "positive" if args.mode == "suite" else args.mode
        for seed in configuration["seeds"]:
            plan_test(configuration, seed, mode)
    if args.mode == "suite" and not args.skip_negative_checks:
        for mode in MODES:
            if mode != "positive":
                plan_test(configurations[0], args.seeds[0], mode)
    active_benches = [
        STANDALONE_BENCHES[config["name"]]
        for config in configurations
        if config["name"] in STANDALONE_BENCHES
    ]
    sources = set(MEMORY_UNIT_SOURCES if configurations[0].get("width") else [])
    for _, bench_sources in active_benches:
        sources.update(bench_sources)
    failure_code = 0
    try:
        report["source_sha256"] = {
            str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in [
                *sorted(sources),
                Path(__file__).resolve(),
                VCS,
                ROOT / "scripts/run_with_timeout.py",
            ]
        }
        check = [sys.executable, str(VCS), "check"]
        report["commands"].append(check)
        code, _ = invoke(check, ROOT, output / "tool-version.log")
        if code:
            failure_code = code
            raise RuntimeError(f"VCS prerequisite check failed (exit {code}); see tool-version.log")
        report["tool_version"] = (output / "tool-version.log").read_text().strip()
        for configuration in configurations:
            width = configuration.get("width")
            capacity = configuration.get("capacity")
            counter_width = configuration.get("counter_width")
            command_width = configuration.get("command_width")
            directory = output / "build" / configuration["name"]
            directory.mkdir(parents=True, exist_ok=True)
            binary = directory / "simv"
            name = configuration["name"]
            if name in STANDALONE_BENCHES:
                top, bench_sources = STANDALONE_BENCHES[name]
                parameters = []
            else:
                top, bench_sources = "memory_unit_tb", MEMORY_UNIT_SOURCES
                parameters = [
                    f"-pvalue+{top}.HbmWidth={width}",
                    f"-pvalue+{top}.CounterWidth={counter_width}",
                    f"-pvalue+{top}.CommandWidth={command_width}",
                ]
                if capacity != 2**34:
                    parameters.append(f"-pvalue+{top}.HbmAccessibleBytes={capacity}")
            command = [
                sys.executable,
                str(VCS),
                "--timeout",
                str(args.timeout),
                "compile",
                "-top",
                top,
                *parameters,
                *map(str, bench_sources),
                f"-Mdir={directory / 'csrc'}",
                "-o",
                str(binary),
            ]
            report["commands"].append(command)
            code, elapsed = invoke(command, directory, directory / "compile.log")
            failure_code = failure_code or code
            report["builds"].append(
                {
                    "configuration": configuration["name"],
                    "width": width,
                    "capacity": capacity,
                    "counter_width": counter_width,
                    "command_width": command_width,
                    "exit_code": code,
                    "elapsed_seconds": elapsed,
                    "log": str(directory / "compile.log"),
                }
            )
            for row in report["tests"]:
                if row["configuration"] != configuration["name"]:
                    continue
                if code:
                    row.update(
                        status="FAIL",
                        exit_code=code,
                        reason="compilation failed",
                        log=str(directory / "compile.log"),
                    )
                    continue
                mode = row["mode"]
                plusarg, expected_diagnostic = MODES.get(mode, (None, None))
                timeout = 0.001 if mode == "timeout" else args.timeout
                command = [
                    sys.executable,
                    str(VCS),
                    "--timeout",
                    str(timeout),
                    "run",
                    str(binary),
                    f"+seed={row['seed']}",
                ]
                if plusarg:
                    command.append(f"+{plusarg}=1")
                report["commands"].append(command)
                row["started"] = True
                returncode, elapsed = invoke(command, directory, Path(row["log"]))
                row.update(exit_code=returncode, elapsed_seconds=elapsed)
                try:
                    if mode in STANDALONE_BENCHES:
                        if returncode:
                            raise ValueError(f"simulator exited {returncode}")
                        row["counts"] = parse_standalone_result(Path(row["log"]), mode, row["seed"])
                    elif mode == "positive":
                        if returncode:
                            raise ValueError(f"simulator exited {returncode}")
                        row["counts"] = parse_result(
                            Path(row["log"]),
                            width,
                            row["seed"],
                            capacity,
                            counter_width,
                            command_width,
                        )
                    else:
                        text = Path(row["log"]).read_text()
                        if (
                            returncode == 0
                            or expected_diagnostic not in text
                            or "RESULT status=PASS" in text
                        ):
                            raise ValueError(
                                "negative test did not fail with its required diagnostic"
                            )
                        if mode == "timeout" and returncode != 124:
                            raise ValueError(f"timeout returned {returncode}, expected 124")
                    row["status"] = "PASS"
                except (KeyError, ValueError) as error:
                    failure_code = failure_code or returncode or 1
                    row.update(status="FAIL", reason=str(error))
                print(
                    f"{row['status']} config={name} seed={row['seed']} mode={mode} log={row['log']}",
                    flush=True,
                )
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        report["error"] = str(error)
        print(error, file=sys.stderr)
    finally:
        report["elapsed_seconds"] = time.monotonic() - started
        write_reports(output, report)
    print(f"Summary: {output / 'summary.md'}")
    # Standalone failure-injection modes expose their failure to callers; suite mode validates rejection.
    if args.mode in MODES and args.mode != "positive":
        return next((row.get("exit_code", 1) for row in report["tests"] if row.get("exit_code")), 1)
    return failure_code or int(
        bool(report.get("error")) or any(row["status"] != "PASS" for row in report["tests"])
    )


if __name__ == "__main__":
    raise SystemExit(main())
