#!/usr/bin/env python3
"""Compile, simulate and strictly lint the register forwarding selectors."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "forward_unit"
SOURCES = ("rtl/core/forward_unit.v", "rtl/core/rv_defs.vh",
           "sim/tb/tb_forward_unit.v", "scripts/test_forward_unit.py")
EXPECTED_CHECKS = 2097164


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    if os.name == "nt":
        try:
            path = subprocess.check_output(
                ["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)],
                text=True, timeout=30).strip()
            return subprocess.call(
                ["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec",
                 "python3", "-B", "scripts/test_forward_unit.py"], timeout=300)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv):
        result = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=120)
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    try:
        versions = {tool: run(tool + "-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        image = "build/forward_unit/tb_forward_unit.vvp"
        run("compile", ["iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", "tb_forward_unit",
                        "-o", image, "rtl/core/forward_unit.v", "sim/tb/tb_forward_unit.v"])
        output = run("simulation", ["vvp", image])
        matches = re.findall(r"^FORWARD_RESULT CHECKS=(\d+) PASS=(\d+) FAIL=(\d+)$", output, re.MULTILINE)
        if (len(matches) != 1 or tuple(map(int, matches[0])) != (EXPECTED_CHECKS, EXPECTED_CHECKS, 0)
                or re.search(r"(?:^|\n)(?:FAIL\b|WARNING:|ERROR:|FATAL:)", output)):
            raise RuntimeError(f"failed or incomplete simulation\n{output}")
        help_result = subprocess.run(["verilator", "--help"], cwd=ROOT,
                                     capture_output=True, text=True, timeout=60)
        lint_options = ["--quiet-stats"] if re.search(
            r"^\s+--quiet-stats\b", help_result.stdout + help_result.stderr, re.MULTILINE) else []
        lint = run("lint", ["verilator", *lint_options, "--lint-only", "--language", "1364-2005",
                            "-Wall", "-Irtl/core", "--top-module", "forward_unit", "rtl/core/forward_unit.v"])
        if lint.strip():
            raise RuntimeError(f"unexpected lint output\n{lint}")
        summary = {"tools": versions, "checks": EXPECTED_CHECKS, "failed": 0, "lint": "PASS",
                   "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in SOURCES}}
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print(f"PASS forward_unit: {EXPECTED_CHECKS} selector-pair checks, lint clean")
        print("Logs and results: build/forward_unit/")
        return 0
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
