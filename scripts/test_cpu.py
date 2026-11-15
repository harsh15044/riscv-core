#!/usr/bin/env python3
"""Check image-driven CPU programs, full retirement traces, RAM and functional I/O."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "cpu"
RTL = ("rtl/core/core_single.v", "rtl/core/decoder.v", "rtl/core/alu.v",
       "rtl/core/imm_gen.v", "rtl/core/branch_unit.v", "rtl/core/regfile.v",
       "rtl/core/lsu_align.v", "rtl/mem/imem.v", "rtl/mem/dmem.v")
SOURCES = (*RTL, "rtl/core/rv_defs.vh", "sim/tb/tb_cpu.v", "scripts/test_cpu.py",
           "sim/tb/tb_core_single.v", "scripts/test_core_single.py")
# Default capacities are retained; relocated RV64 regions exercise upper address bits.
CONFIGS = (("rv32", 32, 0, 0x10000, 0x10000000),
           ("rv64", 64, 0, 0x10000, 0x10000000),
           ("rv32-relocated", 32, 0x80000000, 0x80010000, 0x90000000),
           ("rv64-relocated", 64, 0x100000000, 0x200010000, 0x310000000))


def ins_i(imm, rs1, funct3, rd, opcode=0x13):
    return ((imm & 0xfff) << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode


def ins_s(imm, rs2, rs1, funct3):
    return (((imm >> 5) & 127) << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | ((imm & 31) << 7) | 0x23


def ins_b(imm, rs2, rs1, funct3):
    return (((imm >> 12) & 1) << 31) | (((imm >> 5) & 63) << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (((imm >> 1) & 15) << 8) | (((imm >> 11) & 1) << 7) | 0x63


class Program:
    """Encode fixtures and annotate supplied results; does not interpret instructions."""
    def __init__(self, width, ibase, dbase, mbase, seed=0):
        self.width, self.ibase, self.dbase, self.mbase = width, ibase, dbase, mbase
        self.b = width // 8
        self.mask = (1 << width) - 1
        self.words, self.trace, self.uart = [], [], []
        self.regs = [0] * 32
        self.memory = bytearray(16384)
        self.memory[:4] = seed.to_bytes(4, "little")
        self.leds, self.reason, self.status = 0, 1, 1
        self.illegal, self.error = 0, 0

    def expect(self, pos, rd=0, value=0, store=None, target=None, reason=0):
        value &= self.mask
        pc = self.ibase + 4 * pos
        packet = [len(self.trace), pc, self.words[pos],
                  self.ibase + 4 * target if target is not None else pc + 4,
                  int(rd != 0), rd, value if rd else 0, 0, 0, 0, 0, 0, reason]
        if rd:
            self.regs[rd] = value
        if store is not None:
            addr, size, payload = store
            nbytes = 1 << size
            payload &= (1 << (8 * nbytes)) - 1
            packet[7:12] = [1, addr, size, ((1 << nbytes) - 1) << (addr % self.b), payload]
            if self.dbase <= addr < self.dbase + len(self.memory):
                offset = addr - self.dbase
                self.memory[offset:offset+nbytes] = payload.to_bytes(nbytes, "little")
            elif addr == self.mbase:
                self.uart.append(payload & 255)
            elif addr == self.mbase + 8:
                self.leds = payload & 15
        self.trace.append(packet)

    def emit(self, word, **effects):
        pos = len(self.words)
        self.words.append(word)
        self.expect(pos, **effects)
        return pos

    def constant(self, rd, value):
        # Byte construction works for arbitrary full-width unsigned maps.
        data = value.to_bytes(self.b, "big").lstrip(b"\0") or b"\0"
        accum = data[0]
        self.emit(ins_i(accum, 0, 0, rd), rd=rd, value=accum)
        for byte in data[1:]:
            accum <<= 8
            self.emit(ins_i(8, rd, 1, rd), rd=rd, value=accum)
            if byte:
                accum |= byte
                self.emit(ins_i(byte, rd, 0, rd), rd=rd, value=accum)

    def load(self, offset, base, rd, funct3, expected):
        self.emit(ins_i(offset, base, funct3, rd, 3), rd=rd, value=expected)

    def store(self, offset, base, rs, size, addr, payload, accepted=True, reason=0):
        self.emit(ins_s(offset, rs, base, size),
                  store=(addr, size, payload) if accepted else None, reason=reason)

    def finish(self, reason=1, status=1):
        self.reason, self.status = reason, status
        if reason == 1:
            self.constant(20, self.mbase)
            self.emit(ins_i(status, 0, 0, 28), rd=28, value=status)
            self.store(16, 20, 28, 2, self.mbase + 16, status, reason=1)
        else:
            self.emit(0x00000073 if reason == 2 else 0x00100073, reason=reason)
        # Poison younger effects: neither may execute after completion.
        self.words.extend((ins_s(0, 28, 20, 0), 0xffffffff))

    def memory_words(self):
        return {i // self.b: int.from_bytes(self.memory[i:i+self.b], "little")
                for i in range(0, len(self.memory), self.b)
                if any(self.memory[i:i+self.b])}


def fixtures(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.emit(ins_i(0, 0, 0, 2), rd=2, value=0)
    p.emit(ins_i(1, 0, 0, 3), rd=3, value=1)
    p.emit(ins_i(11, 0, 0, 4), rd=4, value=11)
    loop = len(p.words)
    p.words.extend(((3 << 20) | (2 << 15) | (2 << 7) | 0x33,
                    ins_i(1, 3, 0, 3), ins_b(-8, 4, 3, 4)))
    for number in range(1, 11):
        p.expect(loop, rd=2, value=number * (number + 1) // 2)
        p.expect(loop + 1, rd=3, value=number + 1)
        p.expect(loop + 2, target=loop if number < 10 else loop + 3)
    p.store(0, 1, 2, 2, dbase, 55)
    p.load(0, 1, 5, 2, 55)
    p.emit(ins_i(-1, 0, 0, 6), rd=6, value=-1)
    p.store(p.b - 1, 1, 6, 0, dbase + p.b - 1, 255)
    p.load(p.b - 1, 1, 7, 4, 255)
    p.load(p.b - 1, 1, 8, 0, -1)
    p.store(p.b + 2, 1, 2, 1, dbase + p.b + 2, 55)
    p.load(p.b + 2, 1, 9, 5, 55)
    p.emit(ins_i(99, 0, 0, 0))
    p.emit((10 << 7) | 0x17, rd=10, value=ibase + 4 * len(p.words))
    jump = len(p.words)
    p.emit(0x0080006f | (11 << 7), rd=11, value=ibase + 4 * (jump + 1), target=jump + 2)
    p.words.append(0x00100073)  # Wrong-path halt.
    p.constant(20, mbase)
    p.emit(ins_i(65, 0, 0, 21), rd=21, value=65)
    p.store(0, 20, 21, 0, mbase, 65)
    p.emit(ins_i(66, 0, 0, 21), rd=21, value=66)
    p.store(0, 20, 21, 2, mbase, 66)
    p.emit(ins_i(13, 0, 0, 22), rd=22, value=13)
    p.store(8, 20, 22, 2, mbase + 8, 13)
    p.load(8, 20, 23, 2, 13)
    p.load(12, 20, 24, 6 if width == 64 else 2, 10)
    p.load(4, 20, 25, 2, 0)
    p.load(0, 20, 26, 2, 0)
    p.load(16, 20, 27, 2, 0)
    p.store(16, 20, 0, 2, mbase + 16, 0)  # Zero TOHOST must continue.
    p.finish()
    cases = [("sum-memory-io", [p], 0)]

    # A real input image seeds RAM to 7; reset alone produces 8 then 9.
    repeat = []
    for seed in (7, 8):
        p = Program(width, ibase, dbase, mbase, seed)
        p.constant(1, dbase)
        p.load(0, 1, 2, 2, seed)
        p.emit(ins_i(1, 2, 0, 2), rd=2, value=seed+1)
        p.store(0, 1, 2, 2, dbase, seed+1)
        p.finish()
        repeat.append(p)
    cases.append(("reset-retains-image", repeat, 0))

    for reason in (2, 3):
        p = Program(width, ibase, dbase, mbase)
        p.emit(ins_i(42, 0, 0, 5), rd=5, value=42)
        p.finish(reason, 0)
        cases.append(("ecall" if reason == 2 else "ebreak", [p], 0))
    for status in (3, 2):
        p = Program(width, ibase, dbase, mbase)
        p.finish(1, status)
        cases.append(("fail-status" if status == 3 else "protocol-status", [p], 0))

    p = Program(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    p.emit(ins_i(65, 0, 0, 21), rd=21, value=65)
    # Denied stores must not send bytes or affect a neighbouring slot.
    for offset, size in ((4, 2), (12, 2), (20, 2), (0, 1), (1, 0)):
        p.store(offset, 20, 21, size, mbase + offset, 65, accepted=False)
    p.load(20, 20, 6, 2, 0)  # Reserved slot reads zero with diagnostic.
    p.load(8, 20, 7, 0, 0)   # Unsupported MMIO byte read.
    p.load(4, 20, 8, 2, 0)
    p.finish()
    p.error = 1
    cases.append(("denied-mmio", [p], 0))

    p = Program(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    p.load(4, 20, 5, 2, 1)
    p.emit(ins_i(65, 0, 0, 21), rd=21, value=65)
    p.store(0, 20, 21, 0, mbase, 65, accepted=False)
    p.finish()
    p.error = 1
    cases.append(("busy-uart", [p], 1))

    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase + 16384 - 4)
    p.emit(ins_i(91, 0, 0, 2), rd=2, value=91)
    p.store(0, 1, 2, 2, dbase + 16384 - 4, 91)
    p.load(0, 1, 3, 2, 91)
    p.store(4, 1, 2, 2, dbase + 16384, 91, accepted=False)
    p.load(4, 1, 4, 2, 0)
    p.load(1, 1, 5, 2, 0)  # Misaligned transfer is suppressed by the core.
    p.finish()
    p.error = 1
    cases.append(("ram-boundary", [p], 0))
    return cases


def check_output(output, trace, programs):
    if re.search(r"^(?:FAIL\b|ERROR:|WARNING:)", output, re.MULTILINE):
        raise RuntimeError("simulation emitted a failure/error/warning")
    if re.findall(r"^CPU_DONE RUNS=(\d+)$", output, re.MULTILINE) != [str(len(programs))]:
        raise RuntimeError("missing or duplicate final summary")
    lines = trace.splitlines()
    header = "run order pc instr next_pc rd_we rd rd_value mem_we mem_addr mem_size mem_mask mem_data halt_reason"
    if not lines or lines[0] != header:
        raise RuntimeError("missing trace header")
    actual_trace = [[int(line.split()[0])] + [int(word, 16) for word in line.split()[1:]]
                    for line in lines[1:]]
    expected_trace = [[run, *packet] for run, p in enumerate(programs, 1) for packet in p.trace]
    if actual_trace != expected_trace:
        first = next((i for i, pair in enumerate(zip(actual_trace, expected_trace)) if pair[0] != pair[1]),
                     min(len(actual_trace), len(expected_trace)))
        raise RuntimeError(f"retirement mismatch at record {first}: actual={actual_trace[first:first+1]} expected={expected_trace[first:first+1]}")
    results = re.findall(r"^CPU_RESULT RUN=(\d+) XLEN=(\d+) RETIRED=(\d+) REASON=(\d+) STATUS=([0-9a-f]+) ILLEGAL=(\d+) ERROR=(\d+) LEDS=([0-9a-f]+) UART=(\d+) STORES=(\d+) WORDS=(\d+)$", output, re.MULTILINE)
    if len(results) != len(programs):
        raise RuntimeError("incomplete result summaries")
    all_regs = re.findall(r"^CPU_REG RUN=(\d+) INDEX=(\d+) VALUE=([0-9a-f]+)$", output, re.MULTILINE)
    all_mem = re.findall(r"^CPU_MEM RUN=(\d+) INDEX=(\d+) VALUE=([0-9a-f]+)$", output, re.MULTILINE)
    all_uart = re.findall(r"^CPU_UART RUN=(\d+) BYTE=([0-9a-f]+)$", output, re.MULTILINE)
    outcomes = re.findall(r"^CPU_OUTCOME RUN=(\d+) (\w+)$", output, re.MULTILINE)
    if len(all_regs) != 32 * len(programs) or len(outcomes) != len(programs):
        raise RuntimeError("incomplete state or outcome dump")
    for run, (p, result) in enumerate(zip(programs, results), 1):
        actual = tuple(int(value, 16 if i in (4, 7) else 10) for i, value in enumerate(result))
        expected = (run, p.width, len(p.trace), p.reason, p.status, p.illegal, p.error,
                    p.leds, len(p.uart), sum(row[7] for row in p.trace), 16384 // p.b)
        if actual != expected:
            raise RuntimeError(f"run {run}: result {actual} != {expected}")
        regs = [(int(i), int(v, 16)) for r, i, v in all_regs if int(r) == run]
        mem = [(int(i), int(v, 16)) for r, i, v in all_mem if int(r) == run]
        uart = [int(v, 16) for r, v in all_uart if int(r) == run]
        outcome = "HALTED" if p.reason != 1 else "PASS" if p.status == 1 else "FAIL" if p.status & 1 else "PROTOCOL_ERROR"
        if regs != list(enumerate(p.regs)) or mem != list(p.memory_words().items()) or uart != p.uart:
            raise RuntimeError(f"run {run}: register/RAM/UART state mismatch")
        if outcomes[run-1] != (str(run), outcome):
            raise RuntimeError(f"run {run}: incorrect outcome classification")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    if os.name == "nt":
        try:
            path = subprocess.check_output(["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)], text=True, timeout=30).strip()
            return subprocess.call(["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec", "python3", "-B", "scripts/test_cpu.py"], timeout=300)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv, failure=False):
        result = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=60)
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if failure:
            if result.returncode == 0 or "FAIL CPU" not in output or "CPU_DONE" in output:
                raise RuntimeError(f"{stage}: expected a rejected run\n{output}")
        elif result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    try:
        # Retain the broader directed instruction/negative-access tests and strict lint.
        directed = run("directed-core", [sys.executable, "-B", "scripts/test_core_single.py"])
        print(directed.strip(), flush=True)
        versions = {tool: run(tool + "-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        results, hashes, rejected, checker_rejections = [], {}, [], []
        for config, width, ibase, dbase, mbase in CONFIGS:
            executable = OUT / (config + ".vvp")
            compile_args = ["iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", "tb_cpu",
                            f"-Ptb_cpu.XLEN={width}", f"-Ptb_cpu.IMEM_BASE={width}'h{ibase:x}",
                            f"-Ptb_cpu.DMEM_BASE={width}'h{dbase:x}", f"-Ptb_cpu.MMIO_BASE={width}'h{mbase:x}"]
            run(config + "-compile", [*compile_args, "-o", str(executable), *RTL, "sim/tb/tb_cpu.v"])
            for name, programs, busy in fixtures(width, ibase, dbase, mbase):
                stem = config + "-" + name
                imem, dmem, trace = (OUT / (stem + suffix) for suffix in ("-imem.hex", "-dmem.hex", ".trace"))
                words = programs[0].words
                if any(p.words != words for p in programs):
                    raise RuntimeError("reset fixture changed its instruction image")
                if len(words) > 4096:
                    raise RuntimeError("fixture exceeds IMEM")
                imem.write_text("".join(f"{word:08x}\n" for word in words + [0] * (4096-len(words))), encoding="utf-8")
                seed = 7 if name == "reset-retains-image" else 0
                dmem.write_text(f"{seed:0{width//4}x}\n" + ("0" * (width//4) + "\n") * (16384//(width//8)-1), encoding="utf-8")
                golden = OUT / (stem + "-expected.json")
                golden.write_text(json.dumps([{"trace": p.trace, "registers": p.regs, "memory": p.memory_words(), "uart": p.uart} for p in programs], indent=2) + "\n", encoding="utf-8")
                for path in (imem, dmem, golden):
                    hashes[path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
                trace.unlink(missing_ok=True)
                args = ["vvp", str(executable), f"+IMEM={imem}", f"+DMEM={dmem}", f"+TRACE={trace}",
                        f"+RUNS={len(programs)}", "+SWITCHES=10", f"+UART_BUSY={busy}",
                        f"+EXPECT_ERROR={programs[0].error}", f"+EXPECT_ILLEGAL={programs[0].illegal}",
                        f"+EXPECT_REASON={programs[0].reason}", f"+EXPECT_STATUS={programs[0].status:x}"]
                output = run(stem, args)
                check_output(output, trace.read_text(encoding="utf-8"), programs)
                results.append({"config": config, "case": name, "runs": len(programs),
                                "retired": sum(len(p.trace) for p in programs), "result": "PASS"})
                if name == "sum-memory-io":
                    run(stem + "-timeout", [a for a in args if not a.startswith("+TRACE=")] + ["+MAX_CYCLES=1"], failure=True)
                    rejected.append(stem + "-timeout")
                    # Verify that software PASS alone cannot bypass state/trace checks.
                    good_trace = trace.read_text(encoding="utf-8")
                    probes = (
                        ("missing-summary", output.replace("CPU_DONE", "REMOVED_DONE"), good_trace),
                        ("wrong-register", re.sub(r"(CPU_REG RUN=1 INDEX=2 VALUE=)[0-9a-f]+", r"\g<1>0", output), good_trace),
                        ("missing-memory", re.sub(r"^CPU_MEM .+\n", "", output, flags=re.MULTILINE), good_trace),
                        ("missing-final-retirement", output, "\n".join(good_trace.splitlines()[:-1]) + "\n"),
                    )
                    for probe, bad_output, bad_trace in probes:
                        try:
                            check_output(bad_output, bad_trace, programs)
                        except RuntimeError:
                            checker_rejections.append(stem + "-" + probe)
                        else:
                            raise RuntimeError(f"checker accepted {probe}")
                if name == "denied-mmio":
                    run(stem + "-unexpected-error", [a for a in args if not a.startswith(("+TRACE=", "+EXPECT_ERROR="))], failure=True)
                    rejected.append(stem + "-unexpected-error")
                if name in ("ecall", "fail-status"):
                    run(stem + "-unexpected-completion", [a for a in args if not a.startswith(("+TRACE=", "+EXPECT_REASON=", "+EXPECT_STATUS="))], failure=True)
                    rejected.append(stem + "-unexpected-completion")
            run(config + "-missing-image", ["vvp", str(executable)], failure=True)
            run(config + "-unreadable-image", ["vvp", str(executable), "+IMEM=build/cpu/does-not-exist.hex"], failure=True)
            rejected.extend((config + "-missing-image", config + "-unreadable-image"))
            for name, parameter in (
                ("overlap", f"-Ptb_cpu.DMEM_BASE={width}'h{ibase:x}"),
                ("unaligned-mmio", f"-Ptb_cpu.MMIO_BASE={width}'h{mbase+4:x}"),
                ("wrapping-ram", f"-Ptb_cpu.DMEM_BASE={width}'h{(1 << width)-8:x}"),
            ):
                bad_executable = OUT / (config + "-" + name + ".vvp")
                prefix = parameter.split("=")[0] + "="
                options = [arg for arg in compile_args if not arg.startswith(prefix)]
                run(config + "-" + name + "-compile", [*options, parameter, "-o", str(bad_executable), *RTL, "sim/tb/tb_cpu.v"])
                run(config + "-" + name, ["vvp", str(bad_executable)], failure=True)
                rejected.append(config + "-" + name)
            print(f"PASS CPU {config}: 9 programs, 10 runs; full trace, state and I/O match", flush=True)
        summary = {"tools": versions, "results": results, "rejected": rejected,
                   "checker_rejections": checker_rejections, "fixture_sha256": hashes,
                   "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in SOURCES}}
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print(f"PASS CPU: {sum(r['runs'] for r in results)} image runs, {sum(r['retired'] for r in results)} retired records; {len(rejected)} rejected invalid runs")
        print(f"PASS checker: {len(checker_rejections)} incomplete/corrupted success outputs rejected")
        print("Logs, images, expected state and traces: build/cpu/")
        return 0
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
