#!/usr/bin/env python3
"""Extract checked little-endian RISC-V ELF segments into separate memory images."""
import argparse
from io import BytesIO
from pathlib import Path
import sys

from sw_common import add_map_options, dispatch_wsl, map_from_args, map_dict, write_json


def convert(elf_path, memory, out_dir):
    # Delay this import so help and configuration errors do not need pyelftools.
    try:
        from elftools.elf.elffile import ELFFile
        from elftools.common.exceptions import ELFError
    except ImportError as error:
        raise ValueError("pyelftools is required in the environment running the compiler") from error
    memory.validate()
    raw = Path(elf_path).read_bytes()
    try:
        elf = ELFFile(BytesIO(raw))
        if elf.elfclass != memory.xlen or not elf.little_endian:
            raise ValueError("ELF class/byte order does not match the selected little-endian XLEN")
        if elf["e_machine"] != "EM_RISCV" or elf["e_type"] != "ET_EXEC":
            raise ValueError("expected a linked RISC-V executable")
        if elf["e_flags"] != 0:
            raise ValueError("unsupported ELF flags (compressed instructions, floating ABI or other ABI)")
        if elf["e_entry"] != memory.imem_base:
            raise ValueError("ELF entry must equal the configured reset PC / IMEM base")

        images = {"imem": bytearray(b"\x13\x00\x00\x00" * (memory.imem_bytes // 4)),
                  "dmem": bytearray(memory.dmem_bytes)}
        regions = {"imem": (memory.imem_base, memory.imem_bytes),
                   "dmem": (memory.dmem_base, memory.dmem_bytes)}
        occupied, segments = [], []
        entry_loaded = False
        for segment in elf.iter_segments():
            kind = segment["p_type"]
            if kind in ("PT_INTERP", "PT_DYNAMIC", "PT_TLS"):
                raise ValueError("dynamic linking and thread-local storage are unsupported")
            if kind != "PT_LOAD":
                continue
            address, physical = segment["p_vaddr"], segment["p_paddr"]
            size, file_size, offset = segment["p_memsz"], segment["p_filesz"], segment["p_offset"]
            alignment, flags = segment["p_align"], segment["p_flags"]
            if address != physical:
                raise ValueError("PT_LOAD physical and virtual addresses must agree; no runtime data copy")
            if file_size > size or offset + file_size > len(raw):
                raise ValueError("truncated or invalid PT_LOAD file range")
            if not size:
                continue
            if alignment > 1 and (alignment & (alignment - 1) or address % alignment != offset % alignment):
                raise ValueError("invalid PT_LOAD alignment")
            if flags not in (4, 5, 6):
                raise ValueError("unsupported PT_LOAD permissions")
            target = "imem" if flags & 1 else "dmem"
            base, capacity = regions[target]
            if address < base or address + size > base + capacity:
                raise ValueError(f"PT_LOAD outside configured {target.upper()} region")
            if target == "imem" and (address % 4 or size % 4 or file_size != size):
                raise ValueError("instruction segments must contain complete 32-bit instructions")
            if any(address < end and start < address + size for start, end in occupied):
                raise ValueError("overlapping PT_LOAD segments")
            occupied.append((address, address + size))
            start = address - base
            images[target][start:start + size] = raw[offset:offset + file_size] + bytes(size - file_size)
            if target == "imem" and address <= elf["e_entry"] < address + file_size:
                entry_loaded = True
            segments.append({"memory": target, "address": address, "file_bytes": file_size, "memory_bytes": size})
        if not entry_loaded:
            raise ValueError("entry point is not backed by executable instruction bytes")
    except (ELFError, IndexError, KeyError, TypeError) as error:
        raise ValueError(f"malformed ELF: {error}") from error

    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    for name, data in images.items():
        word_bytes = 4 if name == "imem" else memory.xlen // 8
        text = "".join(f"{int.from_bytes(data[i:i + word_bytes], 'little'):0{word_bytes * 2}x}\n"
                       for i in range(0, len(data), word_bytes))
        (out_dir / (name + ".mem")).write_text(text, encoding="ascii")
    info = {"map": map_dict(memory), "entry": elf["e_entry"], "segments": segments}
    write_json(out_dir / "images.json", info)
    return info


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("elf", type=Path)
    parser.add_argument("--out-dir", required=True, type=Path)
    add_map_options(parser)
    args = parser.parse_args()
    # Never leave an earlier success manifest after a rejected conversion.
    (args.out_dir / "images.json").unlink(missing_ok=True)
    try:
        convert(args.elf, map_from_args(args), args.out_dir)
        print(f"PASS images: {args.out_dir / 'imem.mem'} and {args.out_dir / 'dmem.mem'}")
        return 0
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
