#!/usr/bin/env python3
"""Build once and reuse SoC simulations across the verification program matrix."""
from argparse import Namespace
import hashlib
import json
from pathlib import Path
import tempfile

from build_sw import build
from run_sim import RTL, check_output
from sw_common import ROOT, MemoryMap, run_tool, write_json


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def build_program(source, out, width, isa, *, memory=None, bare=False, include=(), illegal_words=(), phase=4):
    memory = memory or MemoryMap(width)
    args = Namespace(sources=[Path(source)], out_dir=Path(out), isa=isa, phase=phase, tool_prefix=None,
                     bare=bare, include=[Path(p) for p in include], _test_illegal_words=illegal_words,
                     **memory.__dict__)
    build(args)
    return Path(out)


def simulator(cache, memory, isa, core, uart_clks=4):
    cache = Path(cache)
    cache.mkdir(parents=True, exist_ok=True)
    settings = {**memory.__dict__, "isa": isa, "core": core, "uart_clks": uart_clks}
    settings["sources"] = {name: digest(ROOT / name) for name in (*RTL, "rtl/core/rv_defs.vh", "sim/tb/tb_soc.v")}
    key = hashlib.sha256(json.dumps(settings, sort_keys=True).encode()).hexdigest()[:16]
    # Tool execution is on POSIX (Ubuntu on Windows); the OS releases this lock on exit.
    import fcntl
    with (cache / (key + ".lock")).open("a+b") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        return _simulator_locked(cache, key, settings, memory, isa, core, uart_clks)


def _simulator_locked(cache, key, settings, memory, isa, core, uart_clks):
    image = cache / (key + ".vvp")
    stamp = cache / (key + ".json")
    if image.is_file() and stamp.is_file():
        try:
            if json.loads(stamp.read_text())["image_sha256"] == digest(image):
                return image
        except (ValueError, KeyError):
            pass
    parameters = {"XLEN": memory.xlen, "PIPELINED": int(core == "pipe"), "M_EXT": int(isa == "im"),
                  "IMEM_BYTES": memory.imem_bytes, "DMEM_BYTES": memory.dmem_bytes, "CYCLES_PER_BIT": uart_clks}
    for name in ("imem_base", "dmem_base", "mmio_base"):
        parameters[name.upper()] = f"{memory.xlen}'h{getattr(memory, name):x}"
    # Build privately, then replace complete files; concurrent checks never read a partial image.
    with tempfile.TemporaryDirectory(prefix=key + "-", dir=cache.resolve()) as directory:
        temporary = Path(directory)
        built = temporary / "soc.vvp"
        run_tool(["iverilog", "-g2005", "-Wall", "-I", ROOT / "rtl/core", "-s", "tb_soc",
                  *(f"-Ptb_soc.{name}={value}" for name, value in parameters.items()), "-o", built,
                  *(ROOT / path for path in RTL), ROOT / "sim/tb/tb_soc.v"], cache / (key + ".log"))
        receipt = temporary / "image.json"
        write_json(receipt, {"settings": settings, "image_sha256": digest(built)})
        built.replace(image)
        receipt.replace(stamp)
    return image


def execute(program, out, image, memory, *, runs=1, reason=1, illegal=0, error=0,
            expected_exit=0, serial=b"", switches=10, max_cycles=1000000, vcd=False):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "result.json").unlink(missing_ok=True)
    trace = out / "retire.trace"
    trace.unlink(missing_ok=True)
    options = [f"+IMEM={Path(program) / 'imem.mem'}", f"+DMEM={Path(program) / 'dmem.mem'}",
               f"+TRACE={trace}", f"+RUNS={runs}", f"+MAX_CYCLES={max_cycles}", "+CHECK_STATUS=0",
               f"+EXPECT_REASON={reason}", f"+EXPECT_ILLEGAL={illegal}", f"+EXPECT_ERROR={error}", f"+SWITCHES={switches}"]
    if vcd:
        options.append(f"+VCD={out / 'wave.vcd'}")
    text = run_tool(["vvp", image, *options], out / "simulation.log", timeout=180)
    rows = check_output(text, trace, memory, runs, serial, reason, illegal, error)
    if reason == 1 and any(row["exit_code"] != expected_exit for row in rows):
        raise ValueError(f"{out}: program reported a failure")
    write_json(out / "result.json", {"result": "PASS", "runs": rows})
    return rows


def memory_bytes(row, memory, address, count):
    if not memory.dmem_base <= address <= address + count <= memory.dmem_base + memory.dmem_bytes:
        raise ValueError("snapshot range outside DMEM")
    data = bytearray(memory.dmem_bytes)
    width = memory.xlen // 8
    for index, value in row["memory"].items():
        start = int(index) * width
        data[start:start + width] = int(value).to_bytes(width, "little")
    offset = address - memory.dmem_base
    return bytes(data[offset:offset + count])


def symbols(elf):
    from elftools.elf.elffile import ELFFile
    with Path(elf).open("rb") as stream:
        section = ELFFile(stream).get_section_by_name(".symtab")
        return {symbol.name: symbol["st_value"] for symbol in section.iter_symbols() if symbol.name}
