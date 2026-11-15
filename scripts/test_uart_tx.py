#!/usr/bin/env python3
"""Compile, simulate and strictly lint the UART transmitter at several clock/baud ratios."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "uart_tx"
SOURCES = ("rtl/soc/uart_tx.v", "sim/tb/tb_uart_tx.v", "scripts/test_uart_tx.py")
# (CLK_FREQ, BAUD) -> expected cycles per bit, CHECKS and BYTES for the fixed random seed.
SIM_CONFIGS = {
    (1, 1): (1, 6865, 588),
    (2, 1): (2, 9456, 435),
    (3, 1): (3, 12045, 379),
    (80, 10): (8, 24973, 302),
    (50_000_000, 115_200): (434, 1129345, 259),
}
LINT_ONLY_CONFIGS = ((100_000_000, 115_200),)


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
                 "python3", "-B", "scripts/test_uart_tx.py"], timeout=240)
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

    def lint(name, clk_freq, baud):
        output = run(name + "-lint", [
            "verilator", *lint_options, "--lint-only", "--language", "1364-2005", "-Wall",
            "--top-module", "uart_tx", f"-GCLK_FREQ={clk_freq}", f"-GBAUD={baud}",
            "rtl/soc/uart_tx.v",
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
        for (clk_freq, baud), (cycles, checks, count) in SIM_CONFIGS.items():
            name = f"clk{clk_freq}-baud{baud}"
            image = f"build/uart_tx/tb_uart_tx_{clk_freq}_{baud}.vvp"
            run(name + "-compile", [
                "iverilog", "-g2005", "-Wall", "-s", "tb_uart_tx",
                f"-Ptb_uart_tx.CLK_FREQ={clk_freq}", f"-Ptb_uart_tx.BAUD={baud}",
                "-o", image, "rtl/soc/uart_tx.v", "sim/tb/tb_uart_tx.v",
            ])
            output = run(name + "-simulation", ["vvp", image])
            matches = re.findall(
                r"^UART_TX_RESULT CYCLES_PER_BIT=(\d+) CHECKS=(\d+) PASS=(\d+) FAIL=(\d+) "
                r"BYTES=(\d+) ABORTED=(\d+) IGNORED=(\d+) BACK_TO_BACK=(\d+)$",
                output, re.MULTILINE)
            if (len(matches) != 1
                    or tuple(map(int, matches[0][:5])) != (cycles, checks, checks, 0, count)
                    or re.search(r"^FAIL\b", output, re.MULTILINE)):
                raise RuntimeError(f"{name}: failed or incomplete simulation\n{output}")
            lint(name, clk_freq, baud)
            results.append({"clk_freq": clk_freq, "baud": baud, "cycles_per_bit": cycles,
                            "passed": checks, "failed": 0, "bytes": count, "lint": "PASS"})
            print(f"PASS uart_tx CLK_FREQ={clk_freq} BAUD={baud}: {cycles} cycles/bit, "
                  f"{checks} checks, {count} bytes decoded, lint clean", flush=True)

        for clk_freq, baud in LINT_ONLY_CONFIGS:
            lint(f"clk{clk_freq}-baud{baud}", clk_freq, baud)
            results.append({"clk_freq": clk_freq, "baud": baud, "lint": "PASS"})
            print(f"PASS uart_tx CLK_FREQ={clk_freq} BAUD={baud}: lint clean", flush=True)

        summary = {
            "tools": versions, "results": results,
            "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                       for name in SOURCES},
        }
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print("Logs and results: build/uart_tx/")
        return 0
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
