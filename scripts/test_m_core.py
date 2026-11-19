#!/usr/bin/env python3
"""Run M arithmetic and mixed hazards on both cores against supplied Python expectations."""
import hashlib
import json
import os
from pathlib import Path
import random
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from test_cpu import CONFIGS, Program, check_output, ins_i, ins_s, ins_b, RTL as SINGLE_RTL
from test_core_pipe import PIPE_RTL, ins_r, NOP, ECALL, EBREAK, ILLEGAL
from test_muldiv import expected
from compare_traces import compare_traces

OUT = ROOT / "build/m_core"
SOURCES = tuple(dict.fromkeys((*SINGLE_RTL, *PIPE_RTL, "rtl/core/rv_defs.vh", "sim/tb/tb_cpu.v",
    "sim/tb/tb_core_pipe.v", "scripts/test_m_core.py", "scripts/test_cpu.py", "scripts/test_core_pipe.py",
    "scripts/test_muldiv.py", "scripts/compare_traces.py")))


class MProgram(Program):
    def __init__(self, *args):
        super().__init__(*args)
        self.md_starts = self.md_stalls = self.md_cancelled = self.load_stalls = 0
        self.reset_on_m_busy = 0

    def m(self, operation, rs1, rs2, rd, word=0):
        value, latency = expected(self.width, operation, word, self.regs[rs1], self.regs[rs2])
        self.emit(ins_r(1, rs2, rs1, operation, rd, 0x3b if word else 0x33), rd=rd, value=value)
        self.md_starts += 1
        self.md_stalls += latency + 1  # accepted start, arithmetic latency, then normal EX transfer
        return value


def fixtures(width, ibase, dbase, mbase):
    cases = []
    mask = (1 << width) - 1
    for word in ((0, 1) if width == 64 else (0,)):
        for op in range(8):
            if word and op in (1, 2, 3):
                continue
            p = MProgram(width, ibase, dbase, mbase)
            rng = random.Random(0x52495343 + width + op + 100 * word)
            pairs = [(0, 0), (mask, 0), (mask, 2), (1 << (width-1), mask),
                     (1 << (width-1), 1), ((1 << (width-1))-1, 3),
                     (0x87654321 if width == 32 else 0xFEDCBA9887654321,
                      0xffffffff if width == 32 else 0x12345678ffffffff),
                     (0x80000000 if width == 32 else 0x1234567880000000, mask)]
            pairs.extend((rng.getrandbits(width), rng.getrandbits(width)) for _ in range(12))
            for left, right in pairs:
                p.constant(5, left)
                p.constant(6, right)
                value = p.m(op, 5, 6, 7, word)
                p.emit(ins_i(1, 7, 0, 8), rd=8, value=value + 1)
                p.m(op, 7, 6, 7, word)                 # destination also a forwarded source
            p.m(op, 5, 6, 0, word)
            p.m(op, 0, 0, 10, word)
            p.emit(ins_i(1, 0, 0, 9), rd=9, value=1)
            p.finish()
            cases.append((f"arithmetic-{op}-w{word}", p))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(5, 7)
    p.constant(6, 9)
    p.m(0, 5, 6, 7)                                    # capture WB and EX/MEM operands
    p.m(4, 7, 6, 8)                                    # back-to-back M -> M dependency
    p.m(6, 7, 8, 9)
    p.emit(ins_i(1, 9, 0, 10), rd=10, value=1)
    p.finish()
    cases.append(("back-to-back", p))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(20, mbase)
    p.constant(5, 65)
    p.constant(6, 3)
    p.store(0, 20, 5, 0, mbase, 65)                     # older UART must drain once during DIV
    p.m(4, 5, 6, 7)
    p.store(0, 1, 7, 2, dbase, 21)
    p.load(0, 1, 8, 2, 21)
    p.m(0, 8, 6, 9)
    p.load_stalls = 1
    p.store(4, 1, 9, 2, dbase + 4, 63)
    p.constant(5, dbase + 32)
    p.constant(6, 1)
    p.m(0, 5, 6, 7)
    p.store(0, 7, 9, 2, dbase + 32, 63)
    p.constant(5, 13)
    p.constant(6, 5)
    p.m(0, 5, 6, 7)
    p.store(0, 20, 7, 0, mbase, 65)
    p.store(8, 20, 7, 2, mbase + 8, 65)
    p.finish()
    cases.append(("load-store-uart", p))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(5, 3)
    p.constant(6, 9)
    p.m(0, 5, 5, 7)
    branch = len(p.words)
    p.emit(ins_b(12, 6, 7, 0), target=branch + 3)
    p.words.extend((ECALL, ILLEGAL))
    p.constant(6, 1)
    pos = len(p.words)
    target = pos + 6
    p.emit((8 << 7) | 0x17, rd=8, value=ibase + 4 * pos)
    p.emit(ins_i(4 * (target-pos) + 1, 8, 0, 8), rd=8, value=ibase + 4 * target + 1)
    p.m(0, 8, 6, 8)
    jump = len(p.words)
    p.emit(ins_i(0, 8, 0, 8, 0x67), rd=8, value=ibase + 4 * (jump+1), target=target)
    p.words.extend((EBREAK, ILLEGAL))
    p.emit(ins_i(0, 8, 0, 9), rd=9, value=ibase + 4 * (jump+1))
    p.finish()
    cases.append(("branch-jalr", p))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(5, mask - 16)
    p.constant(6, 3)
    branch = len(p.words)
    p.emit(ins_b(12, 0, 0, 0), target=branch + 3)
    p.words.extend((ins_r(1, 6, 5, 4, 7), ins_r(1, 6, 5, 0, 8, 0x3b)))
    p.finish()
    cases.append(("wrong-path-m", p))

    for op in (0, 4, 6):
        p = MProgram(width, ibase, dbase, mbase)
        p.constant(20, mbase)
        p.constant(5, mask - 16)
        p.constant(6, 3)
        p.constant(28, 1)
        p.emit(ins_i(55, 0, 0, 7), rd=7, value=55)
        p.store(16, 20, 28, 2, mbase + 16, 1, reason=1)
        p.words.extend((ins_r(1, 6, 5, op, 7), ins_i(99, 0, 0, 8), ECALL, ILLEGAL))
        p.md_cancelled = 1
        cases.append((f"completion-kills-{op}", p))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(5, mask - 16)
    p.constant(6, 3)
    p.m(4, 5, 6, 7)
    p.finish(2, 0)
    cases.append(("div-then-halt", p))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(5, 12345)
    p.constant(6, 7)
    p.store(0, 1, 5, 2, dbase, 12345)
    p.m(4, 5, 6, 7)
    p.store(32, 1, 7, 2, dbase + 32, 1763)
    p.reset_on_m_busy = 1
    p.finish()
    cases.append(("reset-busy", p))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(5, mask)
    p.constant(6, 2)
    for op in range(8):
        if width == 64 and op in (0, 4, 5, 6, 7):
            p.m(op, 5, 6, 7, 1)
        else:
            p.emit(ins_r(1, 6, 5, op, 7, 0x3b))
            p.illegal = 1
    p.finish()
    cases.append(("word-legality", p))
    return cases


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    if os.name == "nt":
        try:
            path = subprocess.check_output(["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)],
                                           text=True, timeout=30).strip()
            return subprocess.call(["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec", "python3", "-B",
                                    "scripts/test_m_core.py"], timeout=900)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv):
        result = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=180)
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    try:
        versions = {tool: run(tool + "-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        help_result = subprocess.run(["verilator", "--help"], capture_output=True, text=True, timeout=60)
        quiet = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_result.stdout + help_result.stderr, re.M) else []
        results, fixture_hashes = [], {}
        for config, width, ibase, dbase, mbase in CONFIGS:
            executables = {}
            for core, top, rtl in (("pipe", "tb_core_pipe", PIPE_RTL), ("single", "tb_cpu", SINGLE_RTL)):
                if config in ("rv32", "rv64"):
                    lint = run(f"{config}-{core}-lint", ["verilator", *quiet, "--lint-only", "--language", "1364-2005",
                        "-Wall", "-Irtl/core", "--top-module", "core_pipe" if core == "pipe" else "core_single",
                        f"-GXLEN={width}", "-GM_EXT=1", *rtl])
                    if lint.strip():
                        raise RuntimeError(f"unexpected lint output: {lint}")
                image = OUT / f"{config}-{core}.vvp"
                maps = (("XLEN", width), ("M_EXT", 1), ("IMEM_BASE", f"{width}'h{ibase:x}"),
                        ("DMEM_BASE", f"{width}'h{dbase:x}"), ("MMIO_BASE", f"{width}'h{mbase:x}"))
                run(f"{config}-{core}-compile", ["iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", top,
                    *(f"-P{top}.{key}={value}" for key, value in maps), "-o", str(image), *rtl, f"sim/tb/{top}.v"])
                executables[core] = image
            for name, p in fixtures(width, ibase, dbase, mbase):
                stem = f"{config}-{name}"
                if len(p.words) > 4096:
                    raise RuntimeError(f"oversized fixture: {stem}")
                imem, dmem = OUT / (stem + "-imem.hex"), OUT / (stem + "-dmem.hex")
                imem.write_text("".join(f"{w:08x}\n" for w in p.words + [0]*(4096-len(p.words))))
                dmem.write_text(("0"*(width//4)+"\n")*(16384//(width//8)))
                for path in (imem, dmem):
                    fixture_hashes[path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
                for core in ("pipe", "single"):
                    trace = OUT / f"{stem}-{core}.trace"
                    trace.unlink(missing_ok=True)
                    options = [f"+IMEM={imem}", f"+DMEM={dmem}", f"+TRACE={trace}", "+SWITCHES=10",
                               f"+EXPECT_ILLEGAL={p.illegal}", f"+EXPECT_ERROR={p.error}",
                               f"+EXPECT_REASON={p.reason}", f"+EXPECT_STATUS={p.status:x}"]
                    if core == "pipe" and p.reset_on_m_busy:
                        options.append("+RESET_ON_M_BUSY=1")
                    output = run(f"{stem}-{core}", ["vvp", str(executables[core]), *options])
                    check_output(output, trace.read_text(), [p])
                    if core == "pipe":
                        counters = re.findall(r"^PIPE_MD RUN=(\d+) STARTS=(\d+) STALLS=(\d+) CANCELLED=(\d+) RESETS=(\d+)$", output, re.M)
                        want = (1, p.md_starts, p.md_stalls, p.md_cancelled, p.reset_on_m_busy)
                        if len(counters) != 1 or tuple(map(int, counters[0])) != want:
                            raise RuntimeError(f"{stem}: incorrect M counts {counters}, expected {want}")
                        hazards = re.findall(r"^PIPE_HAZARDS RUN=(\d+) STALLS=(\d+) CANCELLED=(\d+) RESETS=(\d+)$", output, re.M)
                        if len(hazards) != 1 or tuple(map(int, hazards[0])) != (1, p.load_stalls, 0, 0):
                            raise RuntimeError(f"{stem}: wrong load-use counts")
                        timing = re.findall(r"^PIPE_CYCLES RUN=1 CYCLES=(\d+) RETIRED=(\d+)$", output, re.M)
                        redirects = sum((t[2] & 127) in (0x6f, 0x67) or
                                        ((t[2] & 127) == 0x63 and t[3] != t[1]+4) for t in p.trace)
                        want_cycles = len(p.trace) + 4 + p.load_stalls + p.md_stalls + 2*redirects
                        if len(timing) != 1 or tuple(map(int, timing[0])) != (want_cycles, len(p.trace)):
                            raise RuntimeError(f"{stem}: wrong cycles {timing}, expected {want_cycles}")
                compare_traces(OUT / f"{stem}-single.trace", OUT / f"{stem}-pipe.trace")
                results.append({"config": config, "case": name, "retired": len(p.trace), "md_starts": p.md_starts,
                                "md_stalls": p.md_stalls, "cancelled": p.md_cancelled,
                                "resets": p.reset_on_m_busy, "result": "PASS"})
            print(f"PASS M cores {config}: {len(fixtures(width, ibase, dbase, mbase))} images on both cores, exact state/trace/cycle/start checks", flush=True)
        (OUT / "results.json").write_text(json.dumps({"tools": versions, "results": results,
            "fixture_sha256": fixture_hashes,
            "sha256": {name: hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in SOURCES}}, indent=2) + "\n")
        print(f"PASS M integration: {len(results)} pipeline runs, {sum(r['retired'] for r in results)} records, "
              f"{sum(r['md_starts'] for r in results)} M starts; same images pass single-cycle reference")
        return 0
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
