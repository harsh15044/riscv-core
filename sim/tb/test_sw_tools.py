"""Small synthetic ELF files test loading rules independently of the compiler."""
from dataclasses import replace
from pathlib import Path
import struct
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from elf2hex import convert
from build_sw import audit_listing
from sw_common import MemoryMap


def fixture(memory, segments=None, **changes):
    width = memory.xlen
    header = dict(machine=243, kind=2, flags=0, entry=memory.imem_base)
    header.update(changes)
    if segments is None:
        segments = [dict(address=memory.imem_base, data=b"\x13\x00\x00\x00", size=4, flags=5),
                    dict(address=memory.dmem_base, data=b"\x78\x56\x34\x12", size=16, flags=6)]
    ident = b"\x7fELF" + bytes([1 if width == 32 else 2, 1, 1]) + bytes(9)
    hsize, psize = (52, 32) if width == 32 else (64, 56)
    values = (header["kind"], header["machine"], 1, header["entry"], hsize, 0,
              header["flags"], hsize, psize, len(segments), 0, 0, 0)
    raw = bytearray(ident + struct.pack("<HHIIIIIHHHHHH" if width == 32 else "<HHIQQQIHHHHHH", *values))
    raw.extend(bytes(psize * len(segments)))
    for index, segment in enumerate(segments):
        address, data = segment["address"], segment["data"]
        offset = segment.get("offset", (index + 1) * 4096)
        physical = segment.get("physical", address)
        size, file_size = segment.get("size", len(data)), segment.get("file_size", len(data))
        flags, alignment = segment.get("flags", 6), segment.get("alignment", 4096)
        kind = segment.get("kind", 1)
        values = ((kind, offset, address, physical, file_size, size, flags, alignment) if width == 32
                  else (kind, flags, offset, address, physical, file_size, size, alignment))
        packed = struct.pack("<IIIIIIII" if width == 32 else "<IIQQQQQQ", *values)
        raw[hsize + index * psize:hsize + (index + 1) * psize] = packed
        if data:
            raw.extend(bytes(max(0, offset + len(data) - len(raw))))
            raw[offset:offset + len(data)] = data
    return bytes(raw)


class ImageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name)

    def load(self, raw, memory):
        source = self.path / "input.elf"
        source.write_bytes(raw)
        return convert(source, memory, self.path / "images")

    def test_word_packing_bss_and_high_addresses(self):
        for width, high in ((32, 0), (64, 0), (64, 0x100000000)):
            with self.subTest(width=width, high=high):
                memory = MemoryMap(width, high, high + 0x10000, high + 0x10000000)
                self.load(fixture(memory), memory)
                imem = (self.path / "images/imem.mem").read_text().splitlines()
                dmem = (self.path / "images/dmem.mem").read_text().splitlines()
                self.assertEqual(imem[0], "00000013")
                self.assertEqual(len(imem), 4096)
                self.assertEqual(len(dmem), 16384 // (width // 8))
                self.assertEqual(dmem[0], "12345678" if width == 32 else "0000000012345678")
                self.assertTrue(all(int(word, 16) == 0 for word in dmem[1:]))

    def test_reject_bad_headers(self):
        memory = MemoryMap()
        for changes in (dict(machine=62), dict(kind=1), dict(flags=1), dict(flags=4),
                        dict(flags=8), dict(entry=4)):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.load(fixture(memory, **changes), memory)
        with self.assertRaises(ValueError):
            self.load(fixture(MemoryMap(64)), memory)
        for raw in (b"", b"not an ELF", fixture(memory)[:60]):
            with self.subTest(length=len(raw)), self.assertRaises(ValueError):
                self.load(raw, memory)

    def test_reject_bad_segments(self):
        memory = MemoryMap(64)
        code = dict(address=0, data=b"\x13\x00\x00\x00", size=4, flags=5)
        data = dict(address=0x10000, data=b"1234", size=16, flags=6)
        changes = [dict(physical=0x20000), dict(size=3), dict(file_size=100000), dict(alignment=3),
                   dict(offset=8193), dict(address=0x20000), dict(address=0x100010000),
                   dict(address=0), dict(flags=7), dict(flags=5), dict(kind=2), dict(kind=3), dict(kind=7)]
        for change in changes:
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.load(fixture(memory, [code, {**data, **change}]), memory)
        for segments in ([data], [code, data, data], [{**code, "size": 8}], [{**code, "size": 3, "data": b"123"}]):
            with self.subTest(segments=segments), self.assertRaises(ValueError):
                self.load(fixture(memory, segments), memory)

    def test_reject_bad_maps(self):
        memory = MemoryMap()
        for changes in (dict(xlen=16), dict(dmem_base=0), dict(mmio_base=0x10000),
                        dict(imem_base=2), dict(dmem_bytes=12), dict(imem_bytes=1 << 25),
                        dict(dmem_base=0x100000000), dict(imem_base=-4)):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                replace(memory, **changes).validate()

    def test_instruction_audit_rejects_unsupported_or_missing_code(self):
        memory = MemoryMap()
        self.assertEqual(audit_listing(" 0: 00000013 addi zero,zero,0", memory, "i", 4), 1)
        for listing, count in ((" 0: 0001 c.nop", 4), (" 0: 30011073 csrrw zero,mstatus,sp", 4),
                               (" 0: 02000033 mul zero,zero,zero", 4), ("", 4),
                               (" 0: 00000013 addi zero,zero,0", 8)):
            with self.subTest(listing=listing), self.assertRaises(ValueError):
                audit_listing(listing, memory, "i", count)


if __name__ == "__main__":
    unittest.main()
