#!/usr/bin/env python3
"""Check UART receive, protected uploads and reset-retained execution of loaded programs."""
import hashlib
from pathlib import Path
import re
import subprocess
import sys

from run_sim import RTL
from sw_common import ROOT, dispatch_wsl, run_tool, write_json
from uart_protocol import CAPABILITIES, Frame, HEADER, MAGIC
from test_cpu import Program, ins_i
from test_core_pipe import ins_r
from test_soc import send

OUT = ROOT / "build/uart-loader"
NEW_RTL = ("rtl/soc/uart_rx.v", "rtl/soc/uart_loader.v")
SOURCES = (*RTL, *NEW_RTL, "rtl/core/rv_defs.vh", "sim/tb/tb_uart_rx.v", "sim/tb/tb_uart_loader.v",
           "scripts/uart_protocol.py", "scripts/uart_load.py", "scripts/test_uart_loader.py",
           "scripts/elf2hex.py", "scripts/sw_common.py", "scripts/test_cpu.py", "scripts/test_core_pipe.py",
           "scripts/test_soc.py", "sim/tb/test_uart_load.py", "sim/tb/test_sw_tools.py")


def application(width, m_ext, ibase, dbase, seed, step, character):
    p = Program(width, ibase, dbase, 0x10000000, seed)
    p.constant(1, dbase)
    p.constant(20, p.mbase)
    p.load(0, 1, 2, 2, seed)
    p.emit(ins_i(step, 2, 0, 2), rd=2, value=seed+step)
    p.store(0, 1, 2, 2, dbase, seed+step)
    if m_ext:
        p.constant(3, 27)
        p.constant(4, 3)
        p.emit(ins_r(1, 4, 3, 4, 7), rd=7, value=9)
    else:
        p.constant(7, 9)
    p.store(8, 1, 7, 2, dbase+8, 9)
    p.store(8, 20, 2, 2, p.mbase+8, seed+step)
    send(p, character)
    p.finish()
    if len(p.words) > 128:
        raise ValueError("loader fixture does not fit")
    instruction = b"".join(word.to_bytes(4, "little") for word in p.words)
    instruction += b"\x13\x00\x00\x00"*((512-len(instruction))//4)
    data = seed.to_bytes(4, "little") + bytes((i*19+step) & 255 for i in range(4, 64))
    return instruction, data


def fixture(width, m_ext, ibase, dbase, directory):
    actions, replies = [], bytearray()
    writes = 0
    def act(op, value=0, count=0):
        actions.append(f"{op:x} {value:016x} {count:x}\n")
    def raw(data):
        for byte in data:
            act(0, byte)
    def exchange(request, error=None, info=False, flags=1, encoded=None):
        raw(request.encode() if encoded is None else encoded)
        data = CAPABILITIES.pack(1, width, m_ext, flags, 256, ibase, 512, dbase, 64) if info else (
            bytes([error]) if error else bytes([request.opcode]))
        replies.extend(Frame(ord("I") if info else ord("E") if error else ord("K"),
                             request.sequence, data=data).encode())
        act(3, count=len(replies))
    def partial_error(seq, error):
        raw(Frame(ord("I"), seq).encode()[:5])
        act(9) if error == 8 else act(1, count=10020)
        replies.extend(Frame(ord("E"), seq, data=bytes([error])).encode())
        act(3, count=len(replies))
    def complete_upload(instruction, data, repeat=False):
        nonlocal writes
        exchange(Frame(ord("B"), 0))
        seq = 1
        for base, image, sizes in ((ibase, instruction, (1, 7, 248, 256)),
                                   (dbase, data, (3, 5, 56))):
            offset = 0
            for size in sizes:
                request = Frame(ord("L"), seq, base+offset, image[offset:offset+size])
                exchange(request)
                writes += size
                act(4, count=writes)
                if repeat and seq == 1:
                    exchange(request)
                    act(4, count=writes)
                offset += size
                seq += 1
        for base, image in ((ibase, instruction), (dbase, data)):
            for offset, byte in enumerate(image):
                act(8, base+offset, byte)
        act(5, 1)
        request = Frame(ord("G"), seq)
        exchange(request)
        if repeat:
            exchange(request)
        exchange(Frame(ord("I"), 23), info=True, flags=3)
        act(2, 0)
        act(5, 0)

    act(2, 1)
    act(5, 1)
    raw(b"noise\x55\x12")
    exchange(Frame(ord("I"), 0), info=True)
    exchange(Frame(ord("G"), 1), error=6)
    exchange(Frame(ord("Z"), 2), error=2)
    exchange(Frame(ord("I"), 3, 1), error=3)
    exchange(Frame(ord("B"), 1), error=5)
    exchange(Frame(ord("B"), 0))
    exchange(Frame(ord("L"), 1, ibase+1, b"abc"), error=4)
    exchange(Frame(ord("L"), 1, ibase), error=3)
    exchange(Frame(ord("L"), 2, ibase, b"abc"), error=5)
    request = Frame(ord("L"), 1, ibase, b"abc")
    bad = bytearray(request.encode()); bad[-1] ^= 1
    exchange(request, error=1, encoded=bad)
    exchange(Frame(ord("L"), 1, ibase ^ (1 << 32), b"abc"), error=4)
    #Reject length 257 directly from the header, without waiting for a payload.
    raw(MAGIC + HEADER.pack(ord("L"), 1, ibase, 257))
    replies.extend(Frame(ord("E"), 1, data=b"\x03").encode()); act(3, count=len(replies))
    partial_error(9, 9)
    partial_error(10, 8)
    act(4, count=0)
    request = Frame(ord("L"), 1, ibase, bytes(range(17)))
    exchange(request); writes += 17
    exchange(request); act(4, count=writes)
    exchange(Frame(ord("G"), 2), error=7)
    act(2, 0); act(5, 1)
    act(2, 1)
    exchange(Frame(ord("B"), 0))
    act(10, 1)
    exchange(Frame(ord("L"), 1, ibase, b"x"), error=10)
    act(10, 0); act(4, count=writes)
    #A reset during a partial frame cannot leave a stale runnable image or packet.
    raw(Frame(ord("L"), 1, ibase, b"hello").encode()[:18])
    act(11); act(5, 1)
    exchange(Frame(ord("I"), 0), info=True)
    instruction, data = application(width, m_ext, ibase, dbase, 5, 1, ord("A"))
    complete_upload(instruction, data, repeat=True)
    act(6, (ord("A") << 8) | 6)
    act(8, dbase, 6); act(8, dbase+8, 9); act(8, dbase+12, data[12])
    act(7)
    act(6, (ord("A") << 8) | 7)
    act(8, dbase, 7)
    act(2, 1); act(5, 1)
    instruction, data = application(width, m_ext, ibase, dbase, 20, 3, ord("B"))
    complete_upload(instruction, data)
    act(6, (ord("B") << 8) | 7)
    act(8, dbase, 23); act(8, dbase+8, 9); act(8, dbase+12, data[12])
    act(4, count=writes)
    directory.mkdir(exist_ok=True)
    commands, expected = directory/"commands.txt", directory/"replies.mem"
    commands.write_text("".join(actions), encoding="ascii")
    expected.write_text("".join(f"{byte:02x}\n" for byte in replies), encoding="ascii")
    return commands, expected, len(replies), writes


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT/"results.json").unlink(missing_ok=True)
    before = {name: hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in SOURCES}
    def run(name, args, timeout=180):
        return run_tool(args, OUT/(name+".log"), timeout=timeout)
    try:
        versions = {tool: run(tool+"-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        help_result = subprocess.run(["verilator", "--help"], capture_output=True, text=True, timeout=30)
        quiet = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_result.stdout+help_result.stderr, re.M) else []
        lint = ["verilator", *quiet, "--lint-only", "--language", "1364-2005", "-Wall", "-Irtl/core"]
        host = run("host-tests", [sys.executable, "-m", "unittest", "discover", "-s", "sim/tb", "-p", "test_uart_load.py", "-v"])
        if not re.search(r"Ran 12 tests", host) or not re.search(r"^OK$", host, re.M):
            raise ValueError("host checks incomplete")
        results = []
        for clock, baud in ((1843200, 115200), (50000000, 115200)):
            stem = f"rx-{clock}"
            image = OUT/(stem+".vvp")
            run(stem+"-compile", ["iverilog", "-g2005", "-Wall", "-s", "tb_uart_rx", f"-Ptb_uart_rx.CLOCK_RATE={clock}",
                f"-Ptb_uart_rx.BAUD={baud}", "-o", image, NEW_RTL[0], "sim/tb/tb_uart_rx.v"])
            output = run(stem, ["vvp", image])
            match = re.search(r"^UART_RX_PASS CLOCKS=(\d+) BYTES=(\d+) ERRORS=1 CHECKS=(\d+)$", output, re.M)
            if not match or "FAIL" in output:
                raise ValueError("RX simulation incomplete")
            if run(stem+"-lint", [*lint, "--top-module", "uart_rx", f"-GCLK_FREQ={clock}", f"-GBAUD={baud}", NEW_RTL[0]]).strip():
                raise ValueError("RX lint emitted warnings")
            results.append(dict(kind="rx", clocks=int(match[1]), bytes=int(match[2]), checks=int(match[3])))
        configs = [(w, m, 0, 0x10000) for w in (32, 64) for m in (0, 1)]
        configs += [(64, m, 0x100000000, 0x200010000) for m in (0, 1)]
        for width, m_ext, ibase, dbase in configs:
            stem = f"load-{width}-m{m_ext}-{'high' if ibase else 'default'}"
            commands, expected, count, writes = fixture(width, m_ext, ibase, dbase, OUT/stem)
            image = OUT/(stem+".vvp")
            run(stem+"-compile", ["iverilog", "-g2005", "-Wall", "-Irtl/core", "-s", "tb_uart_loader",
                f"-Ptb_uart_loader.XLEN={width}", f"-Ptb_uart_loader.M_EXT={m_ext}",
                f"-Ptb_uart_loader.IMEM_BASE={width}'h{ibase:x}", f"-Ptb_uart_loader.DMEM_BASE={width}'h{dbase:x}",
                "-o", image, *RTL, *NEW_RTL, "sim/tb/tb_uart_loader.v"])
            output = run(stem, ["vvp", image, f"+COMMANDS={commands}", f"+EXPECTED={expected}", f"+REPLIES={count}"])
            match = re.search(r"^UART_LOADER_PASS XLEN=(\d+) M=(\d+) CHECKS=(\d+) WRITES=(\d+) REPLIES=(\d+) RUNS=3$", output, re.M)
            if not match or "FAIL" in output or tuple(map(int, (match[1], match[2], match[4], match[5]))) != (width, m_ext, writes, count):
                raise ValueError("upload/application checks incomplete")
            if run(stem+"-lint", [*lint, "--top-module", "uart_loader", f"-GXLEN={width}", f"-GM_EXT={m_ext}", NEW_RTL[1]]).strip():
                raise ValueError("loader lint emitted warnings")
            results.append(dict(kind="upload", xlen=width, m_ext=m_ext, high=bool(ibase), checks=int(match[3]),
                                writes=writes, replies=count, runs=3))
        after = {name: hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in SOURCES}
        if before != after:
            raise ValueError("test inputs changed during execution")
        write_json(OUT/"results.json", {"versions": versions, "source_sha256": after, "host_tests": 12, "results": results})
        print(f"UART loader checks passed: {len(results)} configurations, 12 host tests", flush=True)
        return 0
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
