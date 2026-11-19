#!/usr/bin/env python3
"""Check selectable pipelined I/IM systems with real serial UART and reset-retained RAM."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from test_cpu import CONFIGS, Program, fixtures as cpu_fixtures, check_output, ins_i, ins_s, ins_b
from test_core_pipe import PIPE_RTL, ins_r, ECALL, EBREAK, ILLEGAL
from test_m_core import MProgram
from test_soc import RTL as SINGLE_SOC_RTL, TRACE_EXACT, uart_programs, wrapper_programs, check_state, wait_uart, send

OUT = ROOT / "build/soc_pipe"
RTL = tuple(dict.fromkeys((*SINGLE_SOC_RTL, *PIPE_RTL)))
SOURCES = (*RTL, "rtl/core/rv_defs.vh", "sim/tb/tb_soc.v", "scripts/test_soc_pipe.py", "scripts/test_soc.py",
           "scripts/test_cpu.py", "scripts/test_core_pipe.py", "scripts/test_m_core.py",
           "scripts/test_muldiv.py", "scripts/compare_traces.py")


def m_programs(width, ibase, dbase, mbase):
    def serial():
        p = MProgram(width, ibase, dbase, mbase)
        p.constant(1, dbase)
        p.constant(20, mbase)
        p.constant(11, 195)
        p.constant(12, 3)
        send(p, 65)
        p.m(4, 11, 12, 13)                             # A is being transmitted while DIV waits
        p.store(0, 1, 13, 2, dbase, 65)
        wait_uart(p)
        p.store(0, 20, 13, 0, mbase, 65)
        p.store(8, 20, 13, 2, mbase + 8, 65)
        p.load(8, 20, 14, 2, 1)
        p.constant(15, 66)
        p.m(0, 14, 15, 16)
        wait_uart(p)
        p.store(0, 20, 16, 0, mbase, 66)
        if width == 64:
            p.constant(11, 0x1234567880000000)
            p.constant(12, 1)
            value = p.m(0, 11, 12, 13, 1)
            p.store(8, 1, 13, 3, dbase + 8, value)
        p.finish(2, 0)                                   # the last byte must drain after ECALL
        return p

    cases = [("m-serial-drain-repeat", [serial(), serial()], "state")]
    p = MProgram(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(20, mbase)
    p.constant(11, 195)
    p.constant(12, 3)
    p.store(0, 1, 11, 2, dbase, 195)
    p.load(0, 1, 11, 2, 195)
    p.m(4, 11, 12, 13)
    p.reset_on_m_busy = 1
    wait_uart(p)
    p.store(0, 20, 13, 0, mbase, 65)
    p.finish(2, 0)
    cases.append(("m-reset-busy", [p], "state"))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    p.constant(11, 195)
    p.constant(12, 3)
    p.constant(28, 1)
    send(p, 66)
    p.emit(ins_i(7, 0, 0, 13), rd=13, value=7)
    p.store(16, 20, 28, 2, mbase + 16, 1, reason=1)
    p.words.extend((ins_r(1, 12, 11, 4, 13), ins_s(0, 13, 20, 0), EBREAK, ILLEGAL))
    p.md_cancelled = 1
    cases.append(("m-tohost-kills-div", [p], "state"))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    p.constant(11, 195)
    p.constant(12, 3)
    branch = len(p.words)
    p.emit(ins_b(12, 0, 0, 0), target=branch + 3)
    p.words.extend((ins_r(1, 12, 11, 4, 13), ins_s(0, 11, 20, 0)))
    send(p, 67)
    p.finish()
    cases.append(("m-wrong-path", [p], "state"))

    p = MProgram(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(20, mbase)
    p.constant(11, 1 << (width-1))
    p.constant(12, (1 << width)-1)
    size = 3 if width == 64 else 2
    for op, offset in ((4, 0), (6, 8)):
        value = p.m(op, 11, 12, 13)
        p.store(offset, 1, 13, size, dbase + offset, value)
    p.constant(12, 0)
    for op, offset in ((5, 16), (7, 24)):
        value = p.m(op, 11, 12, 13)
        p.store(offset, 1, 13, size, dbase + offset, value)
    send(p, 90)
    p.finish()
    cases.append(("m-corners", [p], "state"))
    return cases


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    if os.name == "nt":
        try:
            path = subprocess.check_output(["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)],
                                           text=True, timeout=30).strip()
            return subprocess.call(["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec", "python3", "-B",
                                    "scripts/test_soc_pipe.py"], timeout=900)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv, failure=None):
        result = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=180)
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if failure is not None:
            if result.returncode == 0 or failure not in output or "CPU_DONE" in output:
                raise RuntimeError(f"{stage}: invalid run was not rejected:\n{output}")
        elif result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    try:
        versions = {tool: run(tool + "-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        help_result = subprocess.run(["verilator", "--help"], capture_output=True, text=True, timeout=60)
        quiet = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_result.stdout + help_result.stderr, re.M) else []
        results, hashes, rejected = [], {}, []

        def compile_soc(stem, width, ibase, dbase, mbase, m_ext, ratio=4, images=None, pipelined=1):
            image = OUT / (stem + ".vvp")
            parameters = (("XLEN", width), ("PIPELINED", pipelined), ("M_EXT", m_ext), ("CYCLES_PER_BIT", ratio),
                ("IMEM_BASE", f"{width}'h{ibase:x}"), ("DMEM_BASE", f"{width}'h{dbase:x}"), ("MMIO_BASE", f"{width}'h{mbase:x}"))
            options = [f"-Ptb_soc.{key}={value}" for key, value in parameters]
            if images:
                options += [f'-Ptb_soc.IMEM_INIT="{images[0].relative_to(ROOT)}"',
                            f'-Ptb_soc.DMEM_INIT="{images[1].relative_to(ROOT)}"']
            run(stem + "-compile", ["iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", "tb_soc",
                *options, "-o", str(image), *RTL, "sim/tb/tb_soc.v"])
            return image

        def write_images(stem, width, programs, seed=0):
            words = programs[0].words
            if any(p.words != words for p in programs) or len(words) > 4096:
                raise RuntimeError("inconsistent or oversized image")
            imem, dmem = OUT / (stem + "-imem.hex"), OUT / (stem + "-dmem.hex")
            imem.write_text("".join(f"{w:08x}\n" for w in words + [0]*(4096-len(words))))
            dmem.write_text(f"{seed:0{width//4}x}\n"+("0"*(width//4)+"\n")*(16384//(width//8)-1))
            for path in (imem, dmem):
                hashes[path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
            return imem, dmem

        def check_case(stem, width, image, programs, kind, images=None, pipelined=1):
            trace = OUT / (stem + ".trace")
            trace.unlink(missing_ok=True)
            p0 = programs[0]
            options = [f"+RUNS={len(programs)}", f"+TRACE={trace}", "+SWITCHES=10",
                       f"+EXPECT_REASON={p0.reason}", f"+EXPECT_STATUS={p0.status:x}",
                       f"+EXPECT_ERROR={p0.error}", f"+EXPECT_ILLEGAL={p0.illegal}"]
            if images:
                options += [f"+IMEM={images[0]}", f"+DMEM={images[1]}"]
            if getattr(p0, "reset_on_m_busy", 0):
                options.append("+RESET_ON_M_BUSY=1")
            output = run(stem, ["vvp", str(image), *options])
            (check_output if kind == "trace" else check_state)(output, trace.read_text(), programs)
            md_rows = re.findall(r"^SOC_MD RUN=(\d+) STARTS=(\d+) WAITS=(\d+) CANCELLED=(\d+) RESETS=(\d+)$", output, re.M)
            want = [(n, getattr(p, "md_starts", 0), getattr(p, "md_stalls", 0),
                     getattr(p, "md_cancelled", 0), getattr(p, "reset_on_m_busy", 0)) if pipelined else (n, 0, 0, 0, 0)
                    for n, p in enumerate(programs, 1)]
            if [tuple(map(int, row)) for row in md_rows] != want:
                raise RuntimeError(f"{stem}: wrong M start/wait/cancel/reset counts {md_rows}, expected {want}")
            results.append({"case": stem, "core": "pipe" if pipelined else "single-reference", "check": kind, "runs": len(programs),
                "uart_bytes": sum(len(p.uart) for p in programs), "md_starts": sum(row[1] for row in want),
                "md_waits": sum(row[2] for row in want), "cancelled": sum(row[3] for row in want),
                "busy_resets": sum(row[4] for row in want), "result": "PASS"})
            return output, options

        for m_ext in (0, 1):
            for config, width, ibase, dbase, mbase in CONFIGS:
                prefix = f"{config}-m{m_ext}"
                image = compile_soc(prefix, width, ibase, dbase, mbase, m_ext)
                lint = run(prefix + "-lint", ["verilator", *quiet, "--lint-only", "--language", "1364-2005", "-Wall",
                    "-Irtl/core", "--top-module", "soc_top", f"-GXLEN={width}", "-GPIPELINED=1", f"-GM_EXT={m_ext}",
                    f"-GIMEM_BASE={width}'h{ibase:x}", f"-GDMEM_BASE={width}'h{dbase:x}", f"-GMMIO_BASE={width}'h{mbase:x}", *RTL])
                if lint.strip():
                    raise RuntimeError(f"unexpected lint: {lint}")
                cases = [(n, ps, "trace") for n, ps, _ in cpu_fixtures(width, ibase, dbase, mbase) if n in TRACE_EXACT]
                cases += [(n, ps, "state") for n, ps in uart_programs(width, ibase, dbase, mbase)]
                cases += wrapper_programs(width, ibase, dbase, mbase)
                if m_ext:
                    cases += m_programs(width, ibase, dbase, mbase)
                else:
                    p = Program(width, ibase, dbase, mbase)
                    p.constant(11, 7)
                    p.constant(12, 3)
                    for op, opcode in ((0, 0x33), (4, 0x33), (0, 0x3b)):
                        p.emit(ins_r(1, 12, 11, op, 13, opcode))
                    p.emit(ins_i(1, 13, 0, 14), rd=14, value=1)
                    p.illegal = 1
                    p.finish()
                    cases.append(("m-disabled", [p], "trace"))
                for name, programs, kind in cases:
                    stem = prefix + "-" + name
                    images = write_images(stem, width, programs, 7 if name == "reset-retains-image" else 0)
                    output, options = check_case(stem, width, image, programs, kind, images)
                    if name == "hello":
                        run(stem + "-timeout", ["vvp", str(image), *options, "+MAX_CYCLES=5"], failure="FAIL SOC")
                        rejected.append(stem + "-timeout")
                    if name == "busy-refusal":
                        run(stem + "-diagnostic", ["vvp", str(image), *[a for a in options if not a.startswith("+EXPECT_ERROR=")]], failure="FAIL SOC")
                        rejected.append(stem + "-diagnostic")
                run(prefix + "-missing-image", ["vvp", str(image)], failure="FAIL SOC")
                rejected.append(prefix + "-missing-image")
                print(f"PASS pipeline SoC {prefix}: {len(cases)} images, real UART/state and M protocol checks, lint clean", flush=True)

        for m_ext in (0, 1):
            for config, width, ibase, dbase, mbase in CONFIGS[:2]:
                name, programs = (m_programs(width, ibase, dbase, mbase)[0][:2] if m_ext else uart_programs(width, ibase, dbase, mbase)[0])
                stem = f"{config}-m{m_ext}-parameter-init"
                images = write_images(stem, width, programs)
                image = compile_soc(stem, width, ibase, dbase, mbase, m_ext, images=images)
                check_case(stem, width, image, programs, "state")

        for config, width, ibase, dbase, mbase in CONFIGS[:2]:
            name, programs, kind = m_programs(width, ibase, dbase, mbase)[0]
            stem = config + "-m1-real-divider"
            images = write_images(stem, width, programs)
            image = compile_soc(stem, width, ibase, dbase, mbase, 1, ratio=434)
            check_case(stem, width, image, programs, kind, images)
            #The optional single-cycle IM selection is a simulation reference only.
            stem = config + "-single-m1"
            image = compile_soc(stem, width, ibase, dbase, mbase, 1, pipelined=0)
            lint = run(stem + "-lint", ["verilator", *quiet, "--lint-only", "--language", "1364-2005", "-Wall",
                "-Irtl/core", "--top-module", "soc_top", f"-GXLEN={width}", "-GPIPELINED=0", "-GM_EXT=1",
                f"-GIMEM_BASE={width}'h{ibase:x}", f"-GDMEM_BASE={width}'h{dbase:x}",
                f"-GMMIO_BASE={width}'h{mbase:x}", *RTL])
            if lint.strip():
                raise RuntimeError(f"unexpected reference lint: {lint}")
            for name, programs, kind in (m_programs(width, ibase, dbase, mbase)[0], m_programs(width, ibase, dbase, mbase)[-1]):
                case_stem = stem + "-" + name
                images = write_images(case_stem, width, programs)
                check_case(case_stem, width, image, programs, kind, images, pipelined=0)
            for option in ("PIPELINED", "M_EXT"):
                stem = f"{config}-invalid-{option}"
                run(stem, ["iverilog", "-g2005", "-I", "rtl/core", "-s", "tb_soc", f"-Ptb_soc.XLEN={width}",
                    f"-Ptb_soc.{option}=2", "-o", str(OUT / (stem + ".vvp")), *RTL, "sim/tb/tb_soc.v"],
                    failure="soc_top_invalid_memory_map_parameters")
                rejected.append(stem)
            run(config + "-pipeline-synthesis-elaboration", ["iverilog", "-g2005", "-DSYNTHESIS", "-I", "rtl/core",
                "-s", "soc_top", f"-Psoc_top.XLEN={width}", "-Psoc_top.PIPELINED=1", "-Psoc_top.M_EXT=1",
                "-o", str(OUT / (config + "-synthesis.vvp")), *RTL])
        (OUT / "results.json").write_text(json.dumps({"tools": versions, "results": results, "rejected": rejected,
            "fixture_sha256": hashes, "sha256": {name: hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in SOURCES}}, indent=2) + "\n")
        print(f"PASS pipeline SoC: {sum(r['runs'] for r in results)} image runs, {sum(r['uart_bytes'] for r in results)} "
              f"decoded UART bytes, {sum(r['md_starts'] for r in results)} M starts, {len(rejected)} rejected invalid runs")
        return 0
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
