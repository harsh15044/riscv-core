#!/usr/bin/env python3
"""Exercise the actual Arty RX/TX wiring and serially replace complete firmware images."""
import hashlib
from pathlib import Path
import re
import subprocess
import sys

from sw_common import ROOT, dispatch_wsl, run_tool, write_json
from run_sim import RTL
from test_arty import BOARD, LOADER_RTL, MODELS, check_pins
from test_uart_loader import application
from uart_protocol import CAPABILITIES, Frame

OUT = ROOT/"build/uart-loader-board"
SOURCES = (*RTL, *BOARD, *LOADER_RTL, MODELS, "rtl/core/rv_defs.vh", "fpga/arty_a7_100t/arty_a7_100t.xdc",
           "sim/tb/tb_uart_loader_board.v", "scripts/test_uart_loader_board.py", "scripts/test_uart_loader.py",
           "scripts/test_arty.py", "scripts/test_cpu.py", "scripts/test_core_pipe.py", "scripts/test_soc.py",
           "scripts/uart_protocol.py", "scripts/run_sim.py", "scripts/sw_common.py")


def fixture(width, m_ext, fast, directory):
    actions, replies = [], bytearray()
    writes = 0
    def act(op, value=0, count=0):
        actions.append(f"{op:x} {value:016x} {count:x}\n")
    def exchange(request, error=None, info=False, flags=1, encoded=None):
        for byte in request.encode() if encoded is None else encoded:
            act(0, byte)
        payload = CAPABILITIES.pack(1, width, m_ext, flags, 256, 0, 16384, 0x10000, 16384) if info else (
            bytes([error]) if error else bytes([request.opcode]))
        replies.extend(Frame(ord("I") if info else ord("E") if error else ord("K"), request.sequence, data=payload).encode())
        act(3, count=len(replies))
    act(2, 1); act(5, 1)
    exchange(Frame(ord("I"), 0), info=True)
    bad = bytearray(Frame(ord("B"), 0).encode()); bad[-1] ^= 1
    exchange(Frame(ord("B"), 0), error=1, encoded=bad)
    act(4, count=0)
    if not fast:
        exchange(Frame(ord("B"), 0))
        exchange(Frame(ord("L"), 1, 0, b"\x13\x00\x00\x00"))
        act(4, count=4)
        exchange(Frame(ord("G"), 2), error=7)
        act(2, 0); act(5, 1)
        runs = 0
    else:
        def full_image(seed, step, char):
            nonlocal writes
            instruction, data = application(width, m_ext, 0, 0x10000, seed, step, char)
            instruction += b"\x13\x00\x00\x00"*((16384-len(instruction))//4)
            data += bytes(16384-len(data))
            exchange(Frame(ord("B"), 0))
            seq = 1
            for base, image in ((0, instruction), (0x10000, data)):
                for offset in range(0, len(image), 256):
                    request = Frame(ord("L"), seq, base+offset, image[offset:offset+256])
                    exchange(request)
                    writes += 256
                    if seq == 1:
                        exchange(request)
                        act(4, count=writes)
                    seq += 1
            act(4, count=writes)
            #Check boundary/lane contents; the smaller SoC test checks every uploaded byte.
            for base, image in ((0, instruction), (0x10000, data)):
                for offset in (0, 1, 2, 3, 4, 7, 8, 255, 256, 16383):
                    act(8, base+offset, image[offset])
            exchange(Frame(ord("G"), seq))
            act(2, 0)
            act(6, (seed+step) & 15)
            replies.append(char)
            act(3, count=len(replies))
        full_image(5, 1, ord("A"))
        act(7)
        act(6, 7)
        replies.append(ord("A")); act(3, count=len(replies))
        act(8, 0x10000, 7)
        act(2, 1); act(5, 1)
        full_image(20, 3, ord("B"))
        act(8, 0x10000, 23)
        runs = 3
    directory.mkdir(exist_ok=True)
    commands, expected = directory/"commands.txt", directory/"replies.mem"
    commands.write_text("".join(actions), encoding="ascii")
    expected.write_text("".join(f"{byte:02x}\n" for byte in replies), encoding="ascii")
    return commands, expected, len(replies), writes if fast else 4, runs


def main():
    result = dispatch_wsl(Path(__file__).resolve())
    if result is not None:
        return result
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT/"results.json").unlink(missing_ok=True)
    before = {p: hashlib.sha256((ROOT/p).read_bytes()).hexdigest() for p in SOURCES}
    def run(name, args, timeout=180):
        return run_tool(args, OUT/(name+".log"), timeout=timeout)
    try:
        check_pins()
        help_result = subprocess.run(["verilator", "--help"], capture_output=True, text=True, timeout=30)
        quiet = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_result.stdout+help_result.stderr, re.M) else []
        results = []
        for width, m_ext, fast in ((32, 0, 0), (64, 1, 0), (64, 1, 1)):
            name = f"board-rv{width}-m{m_ext}-fast{fast}"
            commands, expected, count, writes, runs = fixture(width, m_ext, fast, OUT/name)
            image = OUT/(name+".vvp")
            run(name+"-compile", ["iverilog", "-g2005", "-Wall", "-Irtl/core", "-s", "tb_uart_loader_board",
                f"-Ptb_uart_loader_board.XLEN={width}", f"-Ptb_uart_loader_board.M_EXT={m_ext}",
                f"-Ptb_uart_loader_board.FAST={fast}", "-o", image, *RTL, *LOADER_RTL, *BOARD, MODELS,
                "sim/tb/tb_uart_loader_board.v"])
            output = run(name, ["vvp", image, f"+COMMANDS={commands}", f"+EXPECTED={expected}",
                                f"+REPLIES={count}", f"+RUNS={runs}"], timeout=900)
            match = re.search(r"^UART_BOARD_PASS XLEN=(\d+) M=(\d+) FAST=(\d+) CHECKS=(\d+) WRITES=(\d+) BYTES=(\d+) RUNS=(\d+)$", output, re.M)
            if not match or "FAIL" in output or tuple(map(int, (match[1], match[2], match[3], match[5], match[6], match[7]))) != (width, m_ext, fast, writes, count, runs):
                raise ValueError("physical-port simulation incomplete")
            results.append(dict(xlen=width, m_ext=m_ext, accelerated_serial=bool(fast), checks=int(match[4]),
                                writes=writes, bytes=count, application_runs=runs))
        for width in (32, 64):
            output = run(f"enabled{width}-lint", ["verilator", *quiet, "--lint-only", "--language", "1364-2005",
                "-Wall", "-Irtl/core", "--top-module", "top_arty", f"-GXLEN={width}", "-GLOADER_EN=1",
                *RTL, *LOADER_RTL, *BOARD, MODELS])
            if output.strip():
                raise ValueError("enabled board lint emitted warnings")
        after = {p: hashlib.sha256((ROOT/p).read_bytes()).hexdigest() for p in SOURCES}
        if before != after:
            raise ValueError("board inputs changed during verification")
        write_json(OUT/"results.json", {"source_sha256": after, "results": results})
        print("UART board checks passed: 115200 probes at both widths; two full RV64 uploads and a BTN0 rerun", flush=True)
        return 0
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
