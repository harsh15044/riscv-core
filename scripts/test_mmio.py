#!/usr/bin/env python3
"""Compile, simulate and strictly lint the MMIO block at both widths and several UART bit lengths."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "mmio"
SOURCES = ("rtl/soc/mmio.v", "rtl/soc/uart_tx.v", "sim/tb/tb_mmio.v", "scripts/test_mmio.py")
# (XLEN, CLK_FREQ) with BAUD=1 -> expected CHECKS and BYTES for the fixed random seed.
SIM_CONFIGS = {
    (32, 1): (27760, 789),
    (64, 1): (27753, 770),
    (32, 3): (38058, 721),
    (64, 3): (38033, 717),
    (32, 4): (43173, 700),
    (64, 4): (43190, 688),
}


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
                 "python3", "-B", "scripts/test_mmio.py"], timeout=240)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv):
        try:
            result = subprocess.run(argv, cwd=ROOT, capture_output=True,
                                    text=True, timeout=120)
        except (OSError, subprocess.SubprocessError) as error:
            (OUT / (stage + ".log")).write_text(str(error), encoding="utf-8")
            raise RuntimeError(f"{stage}: {error}") from error
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    def lint(name, width, clk_freq):
        output = run(name + "-lint", [
            "verilator", *lint_options, "--lint-only", "--language", "1364-2005", "-Wall",
            "--top-module", "mmio", f"-GXLEN={width}", f"-GCLK_FREQ={clk_freq}",
            "rtl/soc/mmio.v", "rtl/soc/uart_tx.v",
        ])
        if output.strip():
            raise RuntimeError(f"{name}: unexpected lint output\n{output}")

    try:
        versions = {}
        for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version")):
            versions[tool] = run(tool + "-version", [tool, flag]).splitlines()[0]
        # Help may report missing optional Perl docs; only detect the supported flag.
        help_result = subprocess.run(["verilator", "--help"], cwd=ROOT,
                                     capture_output=True, text=True, timeout=60)
        help_output = help_result.stdout + help_result.stderr
        lint_options = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_output, re.MULTILINE) else []

        results = []
        for (width, clk_freq), (checks, count) in SIM_CONFIGS.items():
            name = f"xlen{width}-cycles{clk_freq}"
            image = f"build/mmio/tb_mmio{width}_{clk_freq}.vvp"
            run(name + "-compile", [
                "iverilog", "-g2005", "-Wall", "-s", "tb_mmio",
                f"-Ptb_mmio.XLEN={width}", f"-Ptb_mmio.CLK_FREQ={clk_freq}", "-Ptb_mmio.BAUD=1",
                "-o", image, "rtl/soc/uart_tx.v", "rtl/soc/mmio.v", "sim/tb/tb_mmio.v",
            ])
            output = run(name + "-simulation", ["vvp", image])
            matches = re.findall(
                r"^MMIO_RESULT XLEN=(\d+) CYCLES_PER_BIT=(\d+) CHECKS=(\d+) PASS=(\d+) FAIL=(\d+) "
                r"BYTES=(\d+)$", output, re.MULTILINE)
            if (len(matches) != 1
                    or tuple(map(int, matches[0])) != (width, clk_freq, checks, checks, 0, count)
                    or re.search(r"^FAIL\b", output, re.MULTILINE)):
                raise RuntimeError(f"{name}: failed or incomplete simulation\n{output}")
            results.append({"xlen": width, "cycles_per_bit": clk_freq, "passed": checks,
                            "failed": 0, "bytes": count})
            print(f"PASS mmio XLEN={width} cycles/bit={clk_freq}: {checks} checks, "
                  f"{count} UART bytes decoded", flush=True)

        for width in (32, 64):
            lint(f"xlen{width}", width, 50_000_000)
            results.append({"xlen": width, "clk_freq": 50_000_000, "lint": "PASS"})
            print(f"PASS mmio XLEN={width}: lint clean at 50 MHz / 115200", flush=True)

        summary = {
            "tools": versions, "results": results,
            "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                       for name in SOURCES},
        }
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print("Logs and results: build/mmio/")
        return 0
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
