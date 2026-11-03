#!/usr/bin/env python3
"""Compile, simulate and lint the ALU at both supported widths."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "alu"
SEED = 324508639
RANDOM_CASES = 10000
SOURCES = ("rtl/core/alu.v", "rtl/core/rv_defs.vh", "sim/tb/tb_alu.v")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    # A failed invocation must not leave a previous run's summary looking current.
    (OUT / "results.json").unlink(missing_ok=True)
    prefix = []
    if os.name == "nt":
        try:
            path = subprocess.run(
                ["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)],
                capture_output=True, text=True, timeout=30, check=True,
            ).stdout.strip()
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: Ubuntu WSL is unavailable: {error}", file=sys.stderr)
            return 1
        prefix = ["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec"]

    def run(name, argv):
        try:
            result = subprocess.run(prefix + argv, cwd=ROOT, capture_output=True,
                                    text=True, timeout=60)
            output = result.stdout + result.stderr
            code = result.returncode
        except (OSError, subprocess.SubprocessError) as error:
            output, code = str(error), 1
        (OUT / (name + ".log")).write_text(output, encoding="utf-8")
        return code, output

    versions = {}
    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version")):
        code, output = run(tool + "-version", [tool, flag])
        if code or not output.strip():
            print(f"FAIL: cannot run {tool}; see {OUT / (tool + '-version.log')}")
            return 1
        versions[tool] = output.splitlines()[0]

    # Newer Verilator versions print success statistics; warnings stay fatal.
    _, help_output = run("verilator-help", ["verilator", "--help"])
    lint_options = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_output, re.MULTILINE) else []

    results = []
    for width in (32, 64):
        entry = {"xlen": width, "status": "FAIL"}
        image = f"build/alu/tb_alu{width}.vvp"
        code, output = run(f"xlen{width}-compile", [
            "iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", "tb_alu",
            f"-Ptb_alu.XLEN={width}", "-o", image, "rtl/core/alu.v", "sim/tb/tb_alu.v",
        ])
        if code:
            print(f"FAIL XLEN={width}: compilation\n{output}")
            entry["error"] = "compile"
            results.append(entry)
            continue

        code, output = run(f"xlen{width}-simulation", ["vvp", image])
        matches = re.findall(
            r"^ALU_RESULT XLEN=(\d+) DIRECTED=(\d+) RANDOM=(\d+) PASS=(\d+) FAIL=(\d+) SEED=(\d+)$",
            output, re.MULTILINE,
        )
        if len(matches) == 1:
            xlen, directed, random, passed, failed, seed = map(int, matches[0])
            entry.update(directed=directed, random=random, passed=passed, failed=failed, seed=seed)
            # Also reject skipped/truncated sections, not just explicit mismatches.
            expected_directed = {32: 1009, 64: 1098}[width]
            valid = (xlen == width and directed == expected_directed and random == RANDOM_CASES
                     and failed == 0 and passed == directed + random and seed == SEED)
        else:
            valid = False
        if code or not valid or re.search(r"^FAIL\b", output, re.MULTILINE):
            print(f"FAIL XLEN={width}: simulation or incomplete result\n{output}")
            entry["error"] = "simulation"
            results.append(entry)
            continue

        code, output = run(f"xlen{width}-lint", [
            "verilator", *lint_options, "--lint-only", "--language", "1364-2005", "-Wall",
            "--top-module", "alu", f"-GXLEN={width}", "-Irtl/core", "rtl/core/alu.v",
        ])
        if code or output.strip():
            print(f"FAIL XLEN={width}: lint\n{output}")
            entry["error"] = "lint"
        else:
            entry["status"] = "PASS"
            print(f"PASS XLEN={width}: {directed} directed + {random} random, "
                  f"{passed} checks, lint clean")
        results.append(entry)

    summary = {
        "seed": SEED, "tools": versions, "results": results,
        "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                   for name in (*SOURCES, "scripts/test_alu.py")},
    }
    (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print("Logs and results: build/alu/")
    return 0 if all(item["status"] == "PASS" for item in results) else 1


if __name__ == "__main__":
    sys.exit(main())
