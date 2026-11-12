#!/usr/bin/env python3
"""Run directed single-cycle programs, state/retirement checks and strict RTL lint."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "core_single"
RTL = ("rtl/core/core_single.v", "rtl/core/decoder.v", "rtl/core/alu.v",
       "rtl/core/imm_gen.v", "rtl/core/branch_unit.v", "rtl/core/regfile.v",
       "rtl/core/lsu_align.v")
MEMORY = ("rtl/mem/imem.v", "rtl/mem/dmem.v")
SOURCES = (*RTL, *MEMORY, "rtl/core/rv_defs.vh", "sim/tb/tb_core_single.v",
           "scripts/test_core_single.py")
# Name, XLEN, reset PC, TOHOST address, retired instructions, checks.
CONFIGS = (
    ("rv32", 32, 0, 0x10000010, 159, 1725),
    ("rv64", 64, 0, 0x10000010, 201, 1825),
    ("rv32-relocated", 32, 0x80000000, 0x10000014, 159, 1725),
    ("rv64-relocated", 64, 0x100000000, 0x210000014, 222, 1867),
)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    # Windows uses the same Ubuntu WSL tool path as the existing unit runners.
    if os.name == "nt":
        try:
            path = subprocess.check_output(
                ["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)],
                text=True, timeout=30).strip()
            return subprocess.call(
                ["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec",
                 "python3", "-B", "scripts/test_core_single.py"], timeout=240)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv):
        try:
            result = subprocess.run(argv, cwd=ROOT, capture_output=True,
                                    text=True, timeout=60)
        except (OSError, subprocess.SubprocessError) as error:
            (OUT / (stage + ".log")).write_text(str(error), encoding="utf-8")
            raise RuntimeError(f"{stage}: {error}") from error
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    try:
        versions = {}
        for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version")):
            versions[tool] = run(tool + "-version", [tool, flag]).splitlines()[0]
        help_result = subprocess.run(["verilator", "--help"], cwd=ROOT,
                                     capture_output=True, text=True, timeout=60)
        help_output = help_result.stdout + help_result.stderr
        lint_options = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_output, re.MULTILINE) else []

        results = []
        for name, width, reset_pc, tohost, retired, checks in CONFIGS:
            image = f"build/core_single/{name}.vvp"
            run(name + "-compile", [
                "iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", "tb_core_single",
                f"-Ptb_core_single.XLEN={width}",
                f"-Ptb_core_single.RESET_PC={width}'h{reset_pc:x}",
                f"-Ptb_core_single.TOHOST_ADDR={width}'h{tohost:x}",
                "-o", image, *RTL, *MEMORY, "sim/tb/tb_core_single.v",
            ])
            output = run(name + "-simulation", ["vvp", image])
            matches = re.findall(
                r"^CORE_RESULT XLEN=(\d+) RUNS=(\d+) RETIRED=(\d+) CHECKS=(\d+) PASS=(\d+) FAIL=(\d+)$",
                output, re.MULTILINE)
            runs = re.findall(r"^CORE_RUN .+ RETIRED=(\d+) FAIL=(\d+)$", output, re.MULTILINE)
            if (len(matches) != 1
                    or tuple(map(int, matches[0])) != (width, 16, retired, checks, checks, 0)
                    or len(runs) != 16 or sum(int(row[0]) for row in runs) != retired
                    or any(int(row[1]) for row in runs)
                    or re.search(r"^(?:FAIL\b|ERROR:|WARNING:)", output, re.MULTILINE)):
                raise RuntimeError(f"{name}: failed or incomplete simulation\n{output}")
            lint = run(name + "-lint", [
                "verilator", *lint_options, "--lint-only", "--language", "1364-2005", "-Wall",
                "--top-module", "core_single", f"-GXLEN={width}",
                f"-GRESET_PC={width}'h{reset_pc:x}", f"-GTOHOST_ADDR={width}'h{tohost:x}",
                "-Irtl/core", *RTL,
            ])
            if lint.strip():
                raise RuntimeError(f"{name}: unexpected lint output\n{lint}")
            results.append({"name": name, "xlen": width, "reset_pc": hex(reset_pc),
                            "tohost": hex(tohost), "runs": 16, "retired": retired,
                            "passed": checks, "failed": 0, "lint": "PASS"})
            print(f"PASS core_single {name}: 16 runs, {retired} retired, {checks} checks, lint clean", flush=True)

        summary = {
            "tools": versions, "results": results,
            "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                       for name in SOURCES},
        }
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print("Logs and results: build/core_single/")
        return 0
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
