#!/usr/bin/env python3
"""Compile a freestanding C/assembly program and create its two memory images."""
import argparse
import hashlib
from pathlib import Path
import re
import sys

from elf2hex import convert
from sw_common import (ROOT, add_build_options, compiler_tools, dispatch_wsl, map_from_args,
                       map_dict, run_tool, selected_isa, tool_environment, write_json)

BASE_OPS = set("lui auipc jal jalr beq bne blt bge bltu bgeu lb lh lw lbu lhu sb sh sw "
               "addi slti sltiu xori ori andi slli srli srai add sub sll slt sltu xor srl sra or and "
               "fence ecall ebreak".split())
RV64_OPS = set("ld lwu sd addiw slliw srliw sraiw addw subw sllw srlw sraw".split())
M_OPS = set("mul mulh mulhsu mulhu div divu rem remu".split())
M64_OPS = set("mulw divw divuw remw remuw".split())


def audit_listing(listing, memory, isa, expected_bytes, unsupported_words=()):
    allowed = BASE_OPS | (RV64_OPS if memory.xlen == 64 else set())
    if isa == "im":
        allowed |= M_OPS | (M64_OPS if memory.xlen == 64 else set())
    words = {}
    for line in listing.splitlines():
        match = re.match(r"^\s*([0-9a-f]+):\s+([0-9a-f]+)\s+(\S+)", line)
        if not match:
            continue
        address, bits, operation = match.groups()
        address = int(address, 16)
        if len(bits) != 8 or address % 4 or (operation not in allowed and int(bits, 16) not in unsupported_words):
            raise ValueError(f"unsupported instruction at 0x{address:x}: {line.strip()}")
        if address in words or not memory.imem_base <= address < memory.imem_base + memory.imem_bytes:
            raise ValueError("invalid/duplicate instruction address in disassembly")
        words[address] = int(bits, 16)
    if len(words) * 4 != expected_bytes:
        raise ValueError("disassembly did not cover all executable bytes")
    return len(words)


def build(args):
    label = args.isa or ("i" if args.phase < 3 else "im")
    out = (args.out_dir or ROOT / "build/sw" / f"{args.sources[0].stem}-rv{args.xlen}{label}").resolve()
    for name in ("build.json", "images.json", "result.json"):
        (out / name).unlink(missing_ok=True)
    memory, isa = map_from_args(args), selected_isa(args)
    sources = [source.resolve(strict=True) for source in args.sources]
    if any(source.suffix not in (".c", ".S") for source in sources):
        raise ValueError("inputs must be C (.c) or preprocessed assembly (.S)")
    out.mkdir(parents=True, exist_ok=True)
    env = tool_environment()
    gcc, objdump = compiler_tools(args.tool_prefix, env)
    versions = {"gcc": run_tool([gcc, "--version"], out / "gcc-version.log", env).splitlines()[0],
                "objdump": run_tool([objdump, "--version"], out / "objdump-version.log", env).splitlines()[0]}
    elf = out / "program.elf"
    definitions = [f"-Wl,--defsym=__cfg_{key}=0x{value:x}" for key, value in map_dict(memory).items() if key != "xlen"]
    flags = [f"-march=rv{memory.xlen}{isa}", "-mabi=" + ("ilp32" if memory.xlen == 32 else "lp64"),
             "-mcmodel=medany", "-mno-relax", "-msmall-data-limit=0", "-O2", "-std=c11",
             "-Wall", "-Wextra", "-Werror", "-ffreestanding", "-fno-builtin", "-fno-pic", "-fno-pie",
             "-fno-stack-protector", "-fno-unwind-tables", "-fno-asynchronous-unwind-tables",
             "-ffunction-sections", "-fdata-sections", "-nostdlib", "-nostartfiles",
             "-I", str(ROOT / "sw/common"), *definitions, "-T", str(ROOT / "sw/common/link.ld"),
             "-Wl,--no-relax,--gc-sections,--build-id=none,--orphan-handling=error",
             f"-Wl,-Map={out / 'program.map'}"]
    flags += [option for directory in getattr(args, "include", []) for option in ("-I", str(directory.resolve(strict=True)))]
    runtime = [] if getattr(args, "bare", False) else [ROOT / "sw/common/crt0.S", ROOT / "sw/common/print.c"]
    run_tool([gcc, *flags, *runtime, *sources, "-o", elf], out / "compile.log", env)
    listing = run_tool([objdump, "-d", "-z", "-M", "no-aliases", elf], out / "program.dis", env)
    info = convert(elf, memory, out)
    executable_bytes = sum(s["file_bytes"] for s in info["segments"] if s["memory"] == "imem")
    instructions = audit_listing(listing, memory, isa, executable_bytes, getattr(args, "_test_illegal_words", ()))
    inputs = [*sources, *runtime, ROOT / "sw/common/link.ld", ROOT / "sw/common/mmio.h", ROOT / "sw/common/print.h"]
    metadata = {"xlen": memory.xlen, "isa": isa, "phase": args.phase, "map": map_dict(memory),
                "sources": [str(path) for path in sources], "versions": versions,
                "instructions": instructions, "command": [str(v) for v in [gcc, *flags, *runtime, *sources, "-o", elf]],
                "input_sha256": {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs},
                "image_sha256": {name: hashlib.sha256((out / name).read_bytes()).hexdigest()
                                 for name in ("program.elf", "imem.mem", "dmem.mem")}}
    write_json(out / "build.json", metadata)
    print(f"BUILD RV{memory.xlen}{isa.upper()}: {out}", flush=True)
    return out, memory, isa


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    parser = argparse.ArgumentParser(description=__doc__)
    add_build_options(parser)
    args = parser.parse_args()
    try:
        build(args)
        return 0
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
