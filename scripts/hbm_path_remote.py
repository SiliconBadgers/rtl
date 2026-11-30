#!/usr/bin/env python3
"""Stage the HBM path regression on one CAE host and retrieve its evidence."""

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def checked(command, **kwargs):
    print("$ " + shlex.join(map(str, command)), flush=True)
    return subprocess.run(list(map(str, command)), check=True, **kwargs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default=os.environ.get("RTL_CAE_HOST"))
    parser.add_argument("--output", type=Path, default=ROOT / "build/hbm_path/cae")
    parser.add_argument("arguments", nargs=argparse.REMAINDER, help="Runner options after --")
    args = parser.parse_args()
    if not args.host:
        parser.error("supply --host NETID@best-linux.cae.wisc.edu or set RTL_CAE_HOST")
    arguments = args.arguments
    if arguments[:1] == ["--"]:
        arguments = arguments[1:]
    if any(value == "--out" or value.startswith("--out=") for value in arguments):
        parser.error("the remote runner owns --out; use --output for local evidence")
    revision = checked(["git", "rev-parse", "HEAD"], cwd=ROOT, capture_output=True, text=True)
    status = checked(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True, text=True)
    with tempfile.TemporaryDirectory(prefix="hbm-path-ssh-") as temporary:
        ssh = [
            "ssh",
            "-S",
            str(Path(temporary) / "control"),
            "-o",
            "BatchMode=yes",
            "-o",
            "ConnectTimeout=30",
            "-o",
            "ServerAliveInterval=30",
            "-o",
            "ServerAliveCountMax=3",
        ]
        checked([*ssh, "-M", "-f", "-N", args.host])
        ssh += ["-o", "ControlMaster=no", "-o", "ProxyCommand=false"]
        try:
            result = checked(
                [*ssh, args.host, "mktemp -d /tmp/sibadgers-hbm-path.XXXXXXXX"],
                capture_output=True,
                text=True,
            )
            scratch = result.stdout.strip()
            if not re.fullmatch(r"/tmp/sibadgers-hbm-path\.[A-Za-z0-9]+", scratch):
                raise ValueError(f"Unexpected remote directory: {scratch!r}")
            checked(
                [
                    "rsync",
                    "-az",
                    "--exclude=.git",
                    "--exclude=.venv",
                    "--exclude=build",
                    "--exclude=__pycache__",
                    "--exclude=.ruff_cache",
                    "-e",
                    shlex.join(ssh),
                    str(ROOT) + "/",
                    f"{args.host}:{scratch}/",
                ]
            )
            command = ["python3", "scripts/hbm_path.py", *arguments, "--out", "build/hbm_path/run"]
            body = "\n".join(
                [
                    "set -eo pipefail",
                    "export LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-}",
                    "export LIBRARY_PATH=${LIBRARY_PATH:-}",
                    "if [ -f /etc/profile.d/modules.sh ]; then . /etc/profile.d/modules.sh; fi",
                    "module load synopsys/vcs-mx/2026.03",
                    "export VCS_LAUNCHER=synopsys-run",
                    "export RTL_TESTED_COMMIT=" + shlex.quote(revision.stdout.strip()),
                    "export RTL_TESTED_DIRTY=" + ("true" if status.stdout.strip() else "false"),
                    "cd " + shlex.quote(scratch),
                    shlex.join(command),
                ]
            )
            result = subprocess.run([*ssh, args.host, "bash -lc " + shlex.quote(body)], check=False)
            destination = args.output.resolve() / Path(scratch).name
            destination.mkdir(parents=True, exist_ok=True)
            retrieval = subprocess.run(
                [
                    "rsync",
                    "-az",
                    "--exclude=csrc/",
                    "--exclude=*.daidir/",
                    "--include=*/",
                    "--include=*.log",
                    "--include=*.json",
                    "--include=*.md",
                    "--exclude=*",
                    "-e",
                    shlex.join(ssh),
                    f"{args.host}:{scratch}/build/hbm_path/run/",
                    str(destination) + "/",
                ],
                check=False,
            )
            (destination / "remote.json").write_text(
                json.dumps(
                    {
                        "host": args.host,
                        "scratch": scratch,
                        "exit_code": result.returncode,
                        "retrieval_exit_code": retrieval.returncode,
                        "command": command,
                        "git_revision": revision.stdout.strip(),
                        "dirty": bool(status.stdout.strip()),
                    },
                    indent=2,
                )
                + "\n"
            )
            print(f"Local evidence: {destination}", flush=True)
            return result.returncode or retrieval.returncode
        finally:
            subprocess.run([*ssh, "-O", "exit", args.host], check=False)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except subprocess.CalledProcessError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        raise SystemExit(error.returncode)
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        raise SystemExit(1)
