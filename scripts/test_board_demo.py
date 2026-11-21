#!/usr/bin/env python3
"""Build the combined RV64IM demo and check two reset-only runs with board UART timing."""
import hashlib
from pathlib import Path
import subprocess
import sys

from run_sim import RTL
from sw_common import ROOT, dispatch_wsl, run_tool, write_json

OUT = ROOT / "build/fpga/board-rv64"
PROGRAM = ("sw/examples/board_demo.c", "sw/examples/board_checks.S")
EXPECTED = b"RV64IM demo\nMemory OK\nHazards OK\nBranches OK\nRV64 OK\nM OK\nIO OK\nALL PASS\n"
SOURCES = (*PROGRAM, *RTL, "rtl/core/rv_defs.vh", "sim/tb/tb_soc.v",
           "scripts/test_board_demo.py", "scripts/run_sim.py", "scripts/build_sw.py",
           "scripts/sw_common.py", "scripts/elf2hex.py", "scripts/compare_traces.py",
           "sw/common/crt0.S", "sw/common/link.ld", "sw/common/print.c",
           "sw/common/print.h", "sw/common/mmio.h")


def hashes():
    return {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in SOURCES}


def main():
    result = dispatch_wsl(Path(__file__).resolve())
    if result is not None:
        return result
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "board-check.json").unlink(missing_ok=True)
    expected = OUT / "expected-uart.txt"
    expected.write_bytes(EXPECTED)
    before = hashes()
    try:
        output = run_tool([sys.executable, "-B", ROOT / "scripts/run_sim.py",
            *(ROOT / source for source in PROGRAM), "--xlen", "64", "--isa", "im",
            "--phase", "5", "--core", "pipe", "--runs", "2", "--uart-clks", "434",
            "--switches", "10", "--expect-uart", expected, "--out-dir", OUT],
            OUT / "demo-console.log", timeout=240)
        print(output, end="")
        if hashes() != before:
            raise ValueError("demo inputs changed during the check")
        write_json(OUT / "board-check.json", {"result": "PASS", "xlen": 64, "isa": "im",
            "core": "pipe", "runs": 2, "uart_clks": 434, "expected_uart": EXPECTED.decode(),
            "sha256": before})
        print("PASS combined demo: two reset-only runs; exact UART output at 434 clocks/bit")
        return 0
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
