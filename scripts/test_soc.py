#!/usr/bin/env python3
"""Run machine-code images on the synthesizable SoC with its real MMIO and serial UART."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from test_cpu import CONFIGS, Program, check_output, fixtures, ins_b, ins_i  # noqa: E402
from test_cpu import RTL as CPU_RTL  # noqa: E402

OUT = ROOT / "build" / "soc"
RTL = (*CPU_RTL, "rtl/soc/uart_tx.v", "rtl/soc/mmio.v", "rtl/soc/soc_top.v")
SOURCES = (*RTL, "rtl/core/rv_defs.vh", "sim/tb/tb_soc.v", "scripts/test_soc.py",
           "scripts/test_cpu.py")
CYCLES_PER_BIT = 4
# Fixtures whose instruction sequence does not depend on UART timing: full trace comparison.
TRACE_EXACT = ("reset-retains-image", "ecall", "ebreak", "fail-status", "protocol-status",
               "denied-mmio", "ram-boundary")


def wait_uart(p):
    """lw x5, UART_STATUS; bne x5, x0, back. Iteration count depends on timing, so untraced."""
    p.words.extend((ins_i(4, 20, 2, 5, 3), ins_b(-4, 0, 5, 1)))
    p.regs[5] = 0


def send(p, char, size=0):
    wait_uart(p)
    p.emit(ins_i(char, 0, 0, 21), rd=21, value=char)
    p.store(0, 20, 21, size, p.mbase, char)


def uart_programs(width, ibase, dbase, mbase):
    """Programs with real UART timing, checked by output and final state (PLAN 1.9 item 6)."""
    cases = []
    runs = []
    for _ in range(2):  # the second run follows a reset with no image reload
        p = Program(width, ibase, dbase, mbase)
        p.constant(20, mbase)
        for position, char in enumerate(f"Hello from RV{width}\n".encode()):
            send(p, char, 2 if position == 1 else 0)  # one SW, the rest SB
        p.load(4, 20, 6, 2, 1)                            # busy right after a send
        p.load(12, 20, 7, 6 if width == 64 else 2, 10)    # switches through the synchroniser
        p.emit(ins_i(3, 7, 0, 22), rd=22, value=13)
        p.store(8, 20, 22, 2, mbase + 8, 13)
        p.load(8, 20, 23, 2, 13)
        p.finish()
        runs.append(p)
    cases.append(("hello", runs))

    p = Program(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    send(p, ord("X"))
    p.emit(ins_i(ord("Y"), 0, 0, 21), rd=21, value=ord("Y"))
    p.store(0, 20, 21, 0, mbase, ord("Y"), accepted=False)  # refused: transmitter busy
    send(p, ord("Z"))
    p.finish()
    p.error = 1
    cases.append(("busy-refusal", [p]))

    p = Program(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    send(p, ord("E"))
    p.finish(2, 0)  # ECALL while the byte is still on the wire: it must still drain
    cases.append(("halt-while-sending", [p]))
    return cases


def wrapper_programs(width, ibase, dbase, mbase):
    """Address-decode cases in the SoC wrapper that the CPU fixtures do not reach."""
    mask = (1 << width) - 1
    p = Program(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    p.emit(ins_i(7, 0, 0, 22), rd=22, value=7)
    outside = [mbase + 64]                          # first byte after the window
    if width == 64:
        outside.append(mbase + (1 << 32))           # same low 32 bits, different upper bits
    for register, base in zip((24, 25), outside):
        p.constant(register, base)
        p.store(8, register, 22, 2, base + 8, 7, accepted=False)
    p.load(8, 20, 23, 2, 0)                         # LEDS still zero
    p.emit(ins_i(13, 0, 0, 26), rd=26, value=13)
    p.store(8, 20, 26, 2, mbase + 8, 13)
    p.load(8, 20, 27, 0, 0)                         # refused LB from a nonzero slot returns zero
    p.finish()
    p.error = 1
    cases = [("outside-window", [p], "trace")]

    # Jump to IMEM_BASE-4: that fetch is outside IMEM (error, executes as NOP) and the next PC wraps
    # back to IMEM_BASE. A flag in RAM makes the second pass finish. Re-execution: state check.
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.load(0, 1, 2, 2, 0)
    branch = len(p.words)
    p.words.append(0)
    p.emit(ins_i(1, 0, 0, 2), rd=2, value=1)
    p.store(0, 1, 2, 2, dbase, 1)
    p.constant(3, (ibase - 4) & mask)
    p.words.append(ins_i(0, 3, 0, 0, 0x67))         # jalr x0, 0(x3)
    p.words[branch] = ins_b(4 * (len(p.words) - branch), 0, 2, 1)
    p.finish()
    p.regs[2] = 1
    p.error = 1
    cases.append(("fetch-outside-imem", [p], "state"))
    return cases


def check_state(output, trace, programs):
    """Like check_output, but polling loops make the exact trace and retired count timing-dependent."""
    if re.search(r"^(?:FAIL\b|ERROR:|WARNING:)", output, re.MULTILINE):
        raise RuntimeError("simulation emitted a failure/error/warning")
    if re.findall(r"^CPU_DONE RUNS=(\d+)$", output, re.MULTILINE) != [str(len(programs))]:
        raise RuntimeError("missing or duplicate final summary")
    rows = [line.split() for line in trace.splitlines()[1:]]
    results = re.findall(r"^CPU_RESULT RUN=(\d+) XLEN=(\d+) RETIRED=(\d+) REASON=(\d+) STATUS=([0-9a-f]+) ILLEGAL=(\d+) ERROR=(\d+) LEDS=([0-9a-f]+) UART=(\d+) STORES=(\d+) WORDS=(\d+)$", output, re.MULTILINE)
    all_regs = re.findall(r"^CPU_REG RUN=(\d+) INDEX=(\d+) VALUE=([0-9a-f]+)$", output, re.MULTILINE)
    all_mem = re.findall(r"^CPU_MEM RUN=(\d+) INDEX=(\d+) VALUE=([0-9a-f]+)$", output, re.MULTILINE)
    all_uart = re.findall(r"^CPU_UART RUN=(\d+) BYTE=([0-9a-f]+)$", output, re.MULTILINE)
    outcomes = re.findall(r"^CPU_OUTCOME RUN=(\d+) (\w+)$", output, re.MULTILINE)
    if len(results) != len(programs) or len(outcomes) != len(programs) or len(all_regs) != 32 * len(programs):
        raise RuntimeError("incomplete result, state or outcome dump")
    for run, (p, result) in enumerate(zip(programs, results), 1):
        actual = tuple(int(value, 16 if i in (4, 7) else 10) for i, value in enumerate(result))
        run_rows = [row for row in rows if int(row[0]) == run]
        expected = (run, p.width, actual[2], p.reason, p.status, p.illegal, p.error,
                    p.leds, len(p.uart), sum(row[7] for row in p.trace), 16384 // p.b)
        if actual != expected or actual[2] < len(p.trace) or len(run_rows) != actual[2]:
            raise RuntimeError(f"run {run}: result {actual} != {expected}")
        if [int(row[1], 16) for row in run_rows] != list(range(len(run_rows))) or int(run_rows[-1][13], 16) != p.reason:
            raise RuntimeError(f"run {run}: trace order or final record mismatch")
        regs = [(int(i), int(v, 16)) for r, i, v in all_regs if int(r) == run]
        mem = [(int(i), int(v, 16)) for r, i, v in all_mem if int(r) == run]
        uart = [int(v, 16) for r, v in all_uart if int(r) == run]
        outcome = "HALTED" if p.reason != 1 else "PASS" if p.status == 1 else "FAIL"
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
            return subprocess.call(["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec", "python3", "-B", "scripts/test_soc.py"], timeout=600)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv, failure=None):
        result = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=120)
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if failure is not None:
            if result.returncode == 0 or failure not in output or "CPU_DONE" in output:
                raise RuntimeError(f"{stage}: expected a rejected run\n{output}")
        elif result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    def write_images(stem, width, programs, seed=0):
        words = programs[0].words
        if any(p.words != words for p in programs):
            raise RuntimeError("reset fixture changed its instruction image")
        if len(words) > 4096:
            raise RuntimeError("fixture exceeds IMEM")
        imem, dmem, golden = (OUT / (stem + suffix) for suffix in ("-imem.hex", "-dmem.hex", "-expected.json"))
        imem.write_text("".join(f"{word:08x}\n" for word in words + [0] * (4096 - len(words))), encoding="utf-8")
        dmem.write_text(f"{seed:0{width//4}x}\n" + ("0" * (width//4) + "\n") * (16384 // (width//8) - 1), encoding="utf-8")
        golden.write_text(json.dumps([{"trace": p.trace, "registers": p.regs, "memory": p.memory_words(), "uart": p.uart} for p in programs], indent=2) + "\n", encoding="utf-8")
        for path in (imem, dmem, golden):
            hashes[path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
        return imem, dmem

    def expectations(p):
        return [f"+EXPECT_ERROR={p.error}", f"+EXPECT_ILLEGAL={p.illegal}",
                f"+EXPECT_REASON={p.reason}", f"+EXPECT_STATUS={p.status:x}"]

    try:
        versions = {tool: run(tool + "-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        help_result = subprocess.run(["verilator", "--help"], cwd=ROOT, capture_output=True, text=True, timeout=60)
        lint_options = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_result.stdout + help_result.stderr, re.MULTILINE) else []
        results, hashes, rejected, checker_rejections = [], {}, [], []

        for config, width, ibase, dbase, mbase in CONFIGS:
            maps = [f"-Ptb_soc.XLEN={width}", f"-Ptb_soc.IMEM_BASE={width}'h{ibase:x}",
                    f"-Ptb_soc.DMEM_BASE={width}'h{dbase:x}", f"-Ptb_soc.MMIO_BASE={width}'h{mbase:x}"]
            compile_args = ["iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", "tb_soc",
                            f"-Ptb_soc.CYCLES_PER_BIT={CYCLES_PER_BIT}", *maps]
            executable = OUT / (config + ".vvp")
            run(config + "-compile", [*compile_args, "-o", str(executable), *RTL, "sim/tb/tb_soc.v"])
            lint = run(config + "-lint", [
                "verilator", *lint_options, "--lint-only", "--language", "1364-2005", "-Wall",
                "-Irtl/core", "--top-module", "soc_top", f"-GXLEN={width}",
                f"-GIMEM_BASE={width}'h{ibase:x}", f"-GDMEM_BASE={width}'h{dbase:x}",
                f"-GMMIO_BASE={width}'h{mbase:x}", *RTL])
            if lint.strip():
                raise RuntimeError(f"{config}: unexpected lint output\n{lint}")

            exact = [(name, programs) for name, programs, _ in fixtures(width, ibase, dbase, mbase)
                     if name in TRACE_EXACT]
            if sorted(name for name, _ in exact) != sorted(TRACE_EXACT):
                raise RuntimeError("expected CPU fixtures are missing")
            cases = ([(name, programs, "trace") for name, programs in exact] +
                     [(name, programs, "state") for name, programs in uart_programs(width, ibase, dbase, mbase)] +
                     wrapper_programs(width, ibase, dbase, mbase))
            for name, programs, kind in cases:
                stem = config + "-" + name
                imem, dmem = write_images(stem, width, programs, 7 if name == "reset-retains-image" else 0)
                trace = OUT / (stem + ".trace")
                trace.unlink(missing_ok=True)
                args = ["vvp", str(executable), f"+IMEM={imem}", f"+DMEM={dmem}", f"+TRACE={trace}",
                        f"+RUNS={len(programs)}", "+SWITCHES=10", *expectations(programs[0])]
                output = run(stem, args)
                (check_output if kind == "trace" else check_state)(output, trace.read_text(encoding="utf-8"), programs)
                results.append({"config": config, "case": name, "check": kind, "runs": len(programs),
                                "uart_bytes": sum(len(p.uart) for p in programs), "result": "PASS"})
                if name == "hello":
                    run(stem + "-timeout", [a for a in args if not a.startswith("+TRACE=")] + ["+MAX_CYCLES=5"], failure="FAIL SOC")
                    good = trace.read_text(encoding="utf-8")
                    probes = (
                        ("wrong-uart-byte", output.replace("BYTE=48", "BYTE=49", 1)),
                        ("missing-uart-byte", re.sub(r"^CPU_UART RUN=1 BYTE=0a\n", "", output, count=1, flags=re.MULTILINE)),
                        ("wrong-leds", output.replace("LEDS=d", "LEDS=c", 1)),
                    )
                    for probe, bad in probes:
                        try:
                            check_state(bad, good, programs)
                        except RuntimeError:
                            checker_rejections.append(stem + "-" + probe)
                        else:
                            raise RuntimeError(f"checker accepted {probe}")
                    rejected.append(stem + "-timeout")
                if name == "busy-refusal":
                    run(stem + "-unexpected-error", [a for a in args if not a.startswith(("+TRACE=", "+EXPECT_ERROR="))], failure="FAIL SOC")
                    rejected.append(stem + "-unexpected-error")
            run(config + "-missing-image", ["vvp", str(executable)], failure="FAIL SOC")
            rejected.append(config + "-missing-image")
            bad_map = [arg for arg in compile_args if not arg.startswith("-Ptb_soc.DMEM_BASE=")]
            run(config + "-overlap-compile", [*bad_map, f"-Ptb_soc.DMEM_BASE={width}'h{ibase:x}",
                                              "-o", str(OUT / (config + "-overlap.vvp")), *RTL, "sim/tb/tb_soc.v"],
                failure="soc_top_invalid_memory_map_parameters")
            rejected.append(config + "-overlap-compile")
            traced = sum(kind == "trace" for _, _, kind in cases)
            print(f"PASS SoC {config}: {traced} trace-exact and {len(cases) - traced} state-checked programs; "
                  "serial output, state and completion match; lint clean", flush=True)

        # Load the images through the SoC parameters, as an FPGA build does.
        for config, width, ibase, dbase, mbase in CONFIGS[:2]:
            name, programs = uart_programs(width, ibase, dbase, mbase)[0]
            stem = config + "-init-" + name
            imem, dmem = write_images(stem, width, programs)
            executable = OUT / (stem + ".vvp")
            run(stem + "-compile", ["iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", "tb_soc",
                                    f"-Ptb_soc.CYCLES_PER_BIT={CYCLES_PER_BIT}", f"-Ptb_soc.XLEN={width}",
                                    f'-Ptb_soc.IMEM_INIT="{imem.relative_to(ROOT)}"',
                                    f'-Ptb_soc.DMEM_INIT="{dmem.relative_to(ROOT)}"',
                                    "-o", str(executable), *RTL, "sim/tb/tb_soc.v"])
            trace = OUT / (stem + ".trace")
            trace.unlink(missing_ok=True)
            output = run(stem, ["vvp", str(executable), f"+TRACE={trace}", f"+RUNS={len(programs)}",
                                "+SWITCHES=10", *expectations(programs[0])])
            check_state(output, trace.read_text(encoding="utf-8"), programs)
            results.append({"config": config, "case": "init-" + name, "check": "state",
                            "runs": len(programs), "uart_bytes": sum(len(p.uart) for p in programs),
                            "result": "PASS"})
            print(f"PASS SoC {config}: images loaded through IMEM_INIT/DMEM_INIT", flush=True)

        summary = {"tools": versions, "results": results, "rejected": rejected,
                   "checker_rejections": checker_rejections, "fixture_sha256": hashes,
                   "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in SOURCES}}
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print(f"PASS SoC: {sum(r['runs'] for r in results)} image runs, "
              f"{sum(r['uart_bytes'] for r in results)} UART bytes decoded; {len(rejected)} rejected invalid runs")
        print(f"PASS checker: {len(checker_rejections)} corrupted success outputs rejected")
        print("Logs, images, expected state and traces: build/soc/")
        return 0
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
