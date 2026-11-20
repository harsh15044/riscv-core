#!/usr/bin/env python3
"""Shared configuration and tool launching for compiled programs."""
from dataclasses import asdict, dataclass
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def number(value):
    return int(value, 0)


@dataclass(frozen=True)
class MemoryMap:
    xlen: int = 32
    imem_base: int = 0
    dmem_base: int = 0x10000
    mmio_base: int = 0x10000000
    imem_bytes: int = 16384
    dmem_bytes: int = 16384

    def validate(self):
        if self.xlen not in (32, 64):
            raise ValueError("XLEN must be 32 or 64")
        regions = []
        for name, base, size in (("IMEM", self.imem_base, self.imem_bytes),
                                 ("DMEM", self.dmem_base, self.dmem_bytes),
                                 ("MMIO", self.mmio_base, 64)):
            alignment = 64 if name == "MMIO" else self.xlen // 8
            if base < 0 or base % alignment:
                raise ValueError(f"{name} base must be nonnegative and aligned to {alignment} bytes")
            if size < alignment or size & (size - 1) or size > (1 << 24):
                raise ValueError(f"{name} size must be a power of two from {alignment} to 16777216 bytes")
            if base + size > (1 << self.xlen):
                raise ValueError(f"{name} exceeds the full RV{self.xlen} address range")
            regions.append((base, base + size, name))
        for first, second in zip(sorted(regions), sorted(regions)[1:]):
            if first[1] > second[0]:
                raise ValueError(f"{first[2]} and {second[2]} overlap")
        return self


def add_map_options(parser):
    parser.add_argument("--xlen", type=int, choices=(32, 64), default=32)
    for key, default in (("imem-base", 0), ("dmem-base", 0x10000), ("mmio-base", 0x10000000),
                         ("imem-bytes", 16384), ("dmem-bytes", 16384)):
        parser.add_argument("--" + key, type=number, default=default)


def map_from_args(args):
    return MemoryMap(**{key: getattr(args, key) for key in MemoryMap.__dataclass_fields__}).validate()


def add_build_options(parser):
    parser.add_argument("sources", nargs="+", type=Path, help="C or preprocessed assembly (.S) files")
    add_map_options(parser)
    parser.add_argument("--isa", choices=("i", "im"), help="default: i for phases 1/2, im otherwise")
    parser.add_argument("--phase", type=int, choices=range(1, 7), default=3)
    parser.add_argument("--tool-prefix", help="compiler prefix, e.g. riscv-none-elf-")
    parser.add_argument("--bare", action="store_true", help="assembly supplies _start instead of the common runtime")
    parser.add_argument("--include", action="append", type=Path, default=[], help="additional compiler include directory")
    parser.add_argument("--out-dir", type=Path, help="default: build/sw/<program>-rv<XLEN><ISA>")


def selected_isa(args):
    isa = args.isa or ("i" if args.phase < 3 else "im")
    if args.phase < 3 and isa == "im":
        raise ValueError("phases 1 and 2 only support --isa i")
    return isa


def dispatch_wsl(script):
    """Use the installed Ubuntu tools when these commands are launched from PowerShell."""
    if os.name != "nt":
        return None
    def linux_path(path):
        return subprocess.check_output(["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(path)],
                                       text=True, timeout=30).strip()
    try:
        argv = [linux_path(arg) if re.match(r"^[A-Za-z]:[\\/]", arg) else arg for arg in sys.argv[1:]]
        return subprocess.call(["wsl.exe", "-d", "Ubuntu", "--cd", linux_path(Path.cwd()),
                                "--exec", "python3", "-B", linux_path(script), *argv], timeout=1800)
    except (OSError, subprocess.SubprocessError) as error:
        print(f"ERROR: cannot launch Ubuntu tools: {error}", file=sys.stderr)
        return 2


def tool_environment():
    env = dict(os.environ)
    bins = sorted((ROOT / ".tools").glob("xpack-riscv-none-elf-gcc-*/bin"), reverse=True)
    tool_bin = env.get("RISCV_TOOLCHAIN_BIN") or (str(bins[0]) if bins else None)
    if tool_bin:
        env["PATH"] = tool_bin + os.pathsep + env.get("PATH", "")
    return env


def compiler_tools(prefix, env):
    prefixes = [prefix] if prefix else ["riscv-none-elf-", "riscv64-unknown-elf-"]
    for candidate in prefixes:
        gcc = shutil.which(candidate + "gcc", path=env.get("PATH"))
        if gcc:
            # Use the binutils beside this compiler, not a second installation.
            objdump = gcc[:-3] + "objdump"
            if not Path(objdump).is_file():
                raise ValueError(f"missing matching objdump: {objdump}")
            return gcc, objdump
    raise ValueError("RISC-V GCC not found; use --tool-prefix or RISCV_TOOLCHAIN_BIN")


def run_tool(argv, log, env=None, timeout=120):
    try:
        result = subprocess.run([str(arg) for arg in argv], capture_output=True, text=True,
                                env=env, timeout=timeout)
    except (OSError, subprocess.SubprocessError) as error:
        log.write_text(str(error) + "\n", encoding="utf-8")
        raise ValueError(f"tool failed: {error}; see {log}") from error
    log.write_text(result.stdout + result.stderr, encoding="utf-8")
    if result.returncode:
        raise ValueError(f"{Path(str(argv[0])).name} failed; see {log}")
    return result.stdout + result.stderr


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def map_dict(memory):
    return asdict(memory)
