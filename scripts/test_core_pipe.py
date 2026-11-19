#!/usr/bin/env python3
"""Check baseline programs, EX forwarding and one-cycle load-use stalls.

Every program also runs on the verified single-cycle core with the same expected results, so the
expectations are checked independently and both cores must agree record by record.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from test_cpu import CONFIGS, Program, check_output, ins_b, ins_i, ins_s  # noqa: E402
from test_cpu import RTL as SINGLE_RTL  # noqa: E402
from compare_traces import compare_traces  # noqa: E402

OUT = ROOT / "build" / "core_pipe"
BLOCKS = tuple(path for path in SINGLE_RTL if path != "rtl/core/core_single.v")
PIPE_RTL = (*BLOCKS, "rtl/core/forward_unit.v", "rtl/core/hazard_unit.v", "rtl/core/muldiv.v", "rtl/core/core_pipe.v")
SOURCES = (*PIPE_RTL, "rtl/core/core_single.v", "rtl/core/rv_defs.vh", "sim/tb/tb_core_pipe.v",
           "sim/tb/tb_cpu.v", "scripts/test_core_pipe.py", "scripts/test_cpu.py", "scripts/compare_traces.py")
NOP = 0x00000013
ECALL, EBREAK, ILLEGAL = 0x00000073, 0x00100073, 0xffffffff
SPACING = 3  # retain the original spaced programs alongside the forwarding cases


def ins_r(funct7, rs2, rs1, funct3, rd, opcode=0x33):
    return (funct7 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode


class Spaced(Program):
    """Program whose every instruction is followed by NOPs, except a completing one."""
    def __init__(self, *args, spacing=SPACING, **kwargs):
        super().__init__(*args, **kwargs)
        self.pad = True
        self.spacing = spacing

    def emit(self, word, **effects):
        pos = super().emit(word, **effects)
        if self.pad and not effects.get("reason"):
            for _ in range(self.spacing):
                super().emit(NOP)
        return pos

    def raw(self, method, *args, **kwargs):
        """Emit without trailing NOPs (for back-to-back ordering cases)."""
        self.pad = False
        try:
            return method(*args, **kwargs)
        finally:
            self.pad = True

    def read(self, offset, size, signed):
        value = int.from_bytes(self.memory[offset:offset + size], "little")
        if signed and value >> (8 * size - 1):
            value -= 1 << (8 * size)
        return value


def signed(value, bits):
    value &= (1 << bits) - 1
    return value - (1 << bits) if value >> (bits - 1) else value


def alu_program(width, ibase, dbase, mbase):
    p = Spaced(width, ibase, dbase, mbase)
    mask, shift_mask = p.mask, width - 1
    a = 0x87654321 if width == 32 else 0xF0E1D2C3B4A59687
    b, c = 43, -7
    p.constant(1, a)
    p.constant(2, b)
    p.emit(ins_i(c, 0, 0, 3), rd=3, value=c)
    targets = iter([5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26,
                    27, 29, 30, 31] * 2)

    def op(word, value):
        p.emit(word | (next_rd() << 7), rd=current[0], value=value)

    current = [0]

    def next_rd():
        current[0] = next(targets)
        return current[0]

    sa, sc = signed(a, width), signed(c, width)
    sh = b & shift_mask
    for funct7, funct3, value in (
            (0, 0, a + c), (0x20, 0, a - c), (0, 1, a << sh), (0, 2, int(sa < sc)),
            (0, 3, int(a < (c & mask))), (0, 4, a ^ (c & mask)), (0, 5, a >> sh),
            (0x20, 5, sa >> sh), (0, 6, a | (c & mask)), (0, 7, a & (c & mask))):
        rs2 = 2 if funct3 in (1, 5) else 3
        op(ins_r(funct7, rs2, 1, funct3, 0), value)
    shamt = 13 if width == 32 else 37
    for funct3, imm, value in (
            (0, -300, a - 300), (2, -1, int(sa < -1)), (3, -1, int(a < mask)), (4, 0x555, a ^ 0x555),
            (6, -0x100, a | ((-0x100) & mask)), (7, 0x7f0, a & 0x7f0), (1, shamt, a << shamt),
            (5, shamt, a >> shamt), (5, 0x400 | shamt, sa >> shamt)):
        op(ins_i(imm, 1, funct3, 0), value)
    pos = len(p.words)
    op(0x0FEDC037, signed(0x0FEDC << 12, 32))                               # lui
    op(0xFFFFF017, ibase + 4 * (pos + 4) + signed(0xFFFFF << 12, 32))       # auipc (next slot)
    if width == 64:
        def word32(value):
            return signed(value, 32)
        a32 = a & 0xffffffff
        for word, value in (
                (ins_i(-300, 1, 0, 0, 0x1b), word32(a - 300)), (ins_i(5, 1, 1, 0, 0x1b), word32(a << 5)),
                (ins_i(5, 1, 5, 0, 0x1b), word32(a32 >> 5)),
                (ins_i(0x400 | 5, 1, 5, 0, 0x1b), word32(signed(a32, 32) >> 5)),
                (ins_r(0, 3, 1, 0, 0, 0x3b), word32(a + c)), (ins_r(0x20, 3, 1, 0, 0, 0x3b), word32(a - c)),
                (ins_r(0, 2, 1, 1, 0, 0x3b), word32(a << (b & 31))),
                (ins_r(0, 2, 1, 5, 0, 0x3b), word32(a32 >> (b & 31))),
                (ins_r(0x20, 2, 1, 5, 0, 0x3b), word32(signed(a32, 32) >> (b & 31)))):
            op(word, value)
    p.finish()
    return [p]


def loop_program(width, ibase, dbase, mbase):
    """Sum 1..10 with a backward branch; the not-taken exit falls through."""
    p = Spaced(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.emit(ins_i(0, 0, 0, 2), rd=2, value=0)
    p.emit(ins_i(1, 0, 0, 3), rd=3, value=1)
    p.emit(ins_i(11, 0, 0, 4), rd=4, value=11)
    loop = len(p.words)
    body = [ins_r(0, 3, 2, 0, 2)] + [NOP] * SPACING + [ins_i(1, 3, 0, 3)] + [NOP] * SPACING
    p.words.extend(body + [ins_b(-4 * len(body), 4, 3, 4)])                  # blt x3, x4, loop
    for number in range(1, 11):
        p.expect(loop, rd=2, value=number * (number + 1) // 2)
        for k in range(SPACING):
            p.expect(loop + 1 + k)
        p.expect(loop + 1 + SPACING, rd=3, value=number + 1)
        for k in range(SPACING):
            p.expect(loop + 2 + SPACING + k)
        p.expect(loop + len(body), target=loop if number < 10 else loop + len(body) + 1)
    p.store(0, 1, 2, 2, dbase, 55)
    p.load(0, 1, 5, 2, 55)
    p.finish()
    return [p]


def memory_program(width, ibase, dbase, mbase):
    """Every size at every naturally aligned lane, signed and unsigned loads."""
    p = Spaced(width, ibase, dbase, mbase)
    lanes = width // 8
    p.constant(1, dbase)
    for k in range(lanes):
        p.emit(ins_i(0x80 + k, 0, 0, 6), rd=6, value=0x80 + k)
        p.store(k, 1, 6, 0, dbase + k, 0x80 + k)
    for k in range(lanes):
        p.load(k, 1, 7, 0, p.read(k, 1, True))
        p.load(k, 1, 8, 4, p.read(k, 1, False))
    for k in range(0, lanes, 2):
        p.load(k, 1, 9, 1, p.read(k, 2, True))
        p.load(k, 1, 10, 5, p.read(k, 2, False))
    for k in range(0, lanes, 4):
        p.load(k, 1, 11, 2, p.read(k, 4, True))
        if width == 64:
            p.load(k, 1, 12, 6, p.read(k, 4, False))
    if width == 64:
        p.load(0, 1, 13, 3, p.read(0, 8, False))
    pattern = 0xA5B6C7D8 if width == 32 else 0x0123456789ABCDEF
    p.constant(6, pattern)
    base = lanes
    for k in range(0, lanes, 2):
        p.store(base + k, 1, 6, 1, dbase + base + k, pattern)
        p.load(base + k, 1, 14, 1, p.read(base + k, 2, True))
    for k in range(0, lanes, 4):
        p.store(2 * base + k, 1, 6, 2, dbase + 2 * base + k, pattern)
        p.load(2 * base + k, 1, 15, 2, p.read(2 * base + k, 4, True))
    if width == 64:
        p.store(3 * base, 1, 6, 3, dbase + 3 * base, pattern)
        p.load(3 * base, 1, 16, 3, p.read(3 * base, 8, False))
    p.finish()
    return [p]


def control_program(width, ibase, dbase, mbase):
    """All six branch types taken and not taken, JAL and JALR; wrong-path effects must not occur."""
    p = Spaced(width, ibase, dbase, mbase)
    p.emit(ins_i(-1, 0, 0, 11), rd=11, value=-1)
    p.emit(ins_i(1, 0, 0, 12), rd=12, value=1)
    p.constant(20, mbase)
    cases = ((0, 11, 11, True), (0, 11, 12, False), (1, 11, 12, True), (1, 11, 11, False),
             (4, 11, 12, True), (4, 12, 11, False), (5, 12, 11, True), (5, 11, 12, False),
             (6, 12, 11, True), (6, 11, 12, False), (7, 11, 12, True), (7, 12, 11, False))
    for index, ((funct3, rs1, rs2, taken), rd) in enumerate(zip(cases, (13, 14, 15, 16, 17, 18, 19,
                                                                        21, 22, 23, 24, 25))):
        branch = len(p.words)
        p.words.extend((ins_b(8, rs2, rs1, funct3), ins_i(index + 1, 0, 0, rd)))
        p.expect(branch, target=branch + 2 if taken else None)
        if not taken:
            p.expect(branch + 1, rd=rd, value=index + 1)
    # JAL over a wrong-path halt, breakpoint, UART store and illegal word.
    jump = len(p.words)
    p.words.extend((0x0000006f | (26 << 7) | (20 << 20), ECALL, EBREAK, ins_s(0, 11, 20, 0), ILLEGAL))
    p.expect(jump, rd=26, value=ibase + 4 * (jump + 1), target=jump + 5)
    # JALR to a computed address with bit 0 set (it must be cleared).
    auipc = len(p.words)
    p.emit((8 << 7) | 0x17, rd=8, value=ibase + 4 * auipc)
    target = auipc + 2 * (1 + SPACING) + 1 + 2
    p.emit(ins_i(4 * (target - auipc) + 1, 8, 0, 8), rd=8, value=ibase + 4 * target + 1)
    link = len(p.words)
    p.words.extend((ins_i(0, 8, 0, 9, 0x67), ins_i(77, 0, 0, 27), ECALL))
    p.expect(link, rd=9, value=ibase + 4 * (link + 1), target=target)
    p.finish()
    return [p]


def mmio_program(width, ibase, dbase, mbase):
    p = Spaced(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    p.emit(ins_i(65, 0, 0, 21), rd=21, value=65)
    p.store(0, 20, 21, 0, mbase, 65)                      # SB to UART_TX
    p.emit(ins_i(13, 0, 0, 22), rd=22, value=13)
    p.store(8, 20, 22, 2, mbase + 8, 13)                  # LEDS
    p.load(8, 20, 23, 2, 13)
    p.load(12, 20, 24, 6 if width == 64 else 2, 10)       # SWITCHES (+SWITCHES=10)
    p.load(4, 20, 25, 2, 0)                               # UART_STATUS idle
    p.load(16, 20, 26, 2, 0)                              # TOHOST reads zero
    p.store(16, 20, 0, 2, mbase + 16, 0)                  # zero TOHOST continues
    for offset, size in ((4, 2), (12, 2), (20, 2), (0, 1), (1, 0)):
        p.store(offset, 20, 21, size, mbase + offset, 65, accepted=False)
    p.load(20, 20, 6, 2, 0)                               # reserved slot: zero with diagnostic
    p.load(8, 20, 7, 0, 0)                                # byte read of LEDS refused
    p.finish()
    p.error = 1
    return [p]


def busy_program(width, ibase, dbase, mbase):
    p = Spaced(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    p.load(4, 20, 5, 2, 1)
    p.emit(ins_i(65, 0, 0, 21), rd=21, value=65)
    p.store(0, 20, 21, 0, mbase, 65, accepted=False)
    p.finish()
    p.error = 1
    return [p]


def ram_boundary_program(width, ibase, dbase, mbase):
    p = Spaced(width, ibase, dbase, mbase)
    p.constant(1, dbase + 16384 - 4)
    p.emit(ins_i(91, 0, 0, 2), rd=2, value=91)
    p.store(0, 1, 2, 2, dbase + 16384 - 4, 91)
    p.load(0, 1, 3, 2, 91)
    p.store(4, 1, 2, 2, dbase + 16384, 91, accepted=False)
    p.load(4, 1, 4, 2, 0)
    p.load(1, 1, 5, 2, 0)                                 # misaligned: suppressed in the core
    p.finish()
    p.error = 1
    return [p]


def illegal_program(width, ibase, dbase, mbase):
    p = Spaced(width, ibase, dbase, mbase)
    p.emit(ins_i(5, 0, 0, 5), rd=5, value=5)
    p.emit(ILLEGAL)
    p.emit(ins_r(1, 5, 5, 0, 6))                          # MUL: not in this base-I core
    p.emit(ins_i(0, 5, 1, 8, 0x67))                       # JALR with funct3=1: must not write x8
    p.emit(ins_i(6, 0, 0, 7), rd=7, value=6)
    p.finish()
    p.illegal = 1
    return [p]


def fetch_error_program(width, ibase, dbase, mbase):
    """Jump just below IMEM: that fetch fails, retires as a NOP with a diagnostic, and the next
    sequential PC wraps back to IMEM_BASE; a pass counter in x5 ends the second pass."""
    p = Spaced(width, ibase, dbase, mbase)
    p.emit(ins_i(1, 5, 0, 5), rd=5, value=1)              # x5 = pass number
    p.emit(ins_i(2, 0, 0, 6), rd=6, value=2)
    branch = len(p.words)
    p.words.append(0)                                     # beq x5, x6, done (patched below)
    p.expect(branch)
    p.constant(7, (ibase - 4) & p.mask)
    jump = len(p.words)
    p.words.append(ins_i(0, 7, 0, 0, 0x67))               # jalr x0, 0(x7)
    p.expect(jump, target=-1)
    p.trace[-1][3] &= p.mask                              # IMEM_BASE-4 wraps for a zero base
    p.trace.append([len(p.trace), (ibase - 4) & p.mask, NOP, ibase, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    p.expect(0, rd=5, value=2)                            # second pass from IMEM_BASE
    for k in range(1, 1 + SPACING):
        p.expect(k)
    p.expect(1 + SPACING, rd=6, value=2)
    for k in range(2 + SPACING, 2 + 2 * SPACING):
        p.expect(k)
    done = len(p.words)
    p.words[branch] = ins_b(4 * (done - branch), 6, 5, 0)
    for packet in p.trace:                                # first packet recorded the placeholder
        if packet[1] == ibase + 4 * branch:
            packet[2] = p.words[branch]
    p.expect(branch, target=done)
    p.finish()
    p.error = 1
    return [p]


def bypass_program(width, ibase, dbase, mbase):
    """Two instructions between producer and consumer: the consumer is in ID while the producer
    writes in WB, so only the register-file write bypass supplies the new value."""
    p = Spaced(width, ibase, dbase, mbase, spacing=2)
    p.constant(1, dbase)
    p.emit(ins_i(10, 0, 0, 5), rd=5, value=10)
    for step in range(1, 6):
        p.emit(ins_i(step, 5, 0, 5), rd=5, value=10 + step * (step + 1) // 2)
    p.emit(ins_r(0, 5, 5, 0, 6), rd=6, value=50)          # both sources from the bypass
    p.store(0, 1, 6, 2, dbase, 50)                        # store data from the bypass
    p.load(0, 1, 7, 2, 50)
    branch = len(p.words)
    p.words.append(ins_b(8, 6, 7, 0))                     # beq x7, x6: operands from the bypass
    p.words.append(ins_i(1, 0, 0, 8))                     # skipped when equal
    p.expect(branch, target=branch + 2)
    p.finish()
    return [p]


def reset_programs(width, ibase, dbase, mbase):
    """Seed 7 is loaded once; reset alone must produce 8 and then 9."""
    runs = []
    for seed in (7, 8):
        p = Spaced(width, ibase, dbase, mbase, seed)
        p.constant(1, dbase)
        p.load(0, 1, 2, 2, seed)
        p.emit(ins_i(1, 2, 0, 2), rd=2, value=seed + 1)
        p.store(0, 1, 2, 2, dbase, seed + 1)
        p.finish()
        runs.append(p)
    return runs


def ordering_programs(width, ibase, dbase, mbase):
    """Completion order with neighbours issued back to back (no NOPs between them)."""
    cases = []
    p = Spaced(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.emit(ins_i(33, 0, 0, 6), rd=6, value=33)
    p.raw(p.store, 0, 1, 6, 2, dbase, 33)                 # older store directly before ECALL
    p.finish(2, 0)                                        # younger UART store/illegal follow it
    cases.append(("store-then-ecall", [p]))

    p = Spaced(width, ibase, dbase, mbase)
    p.finish()
    p.words[-2] = ECALL                                   # younger halt directly behind TOHOST
    cases.append(("tohost-beats-younger-halt", [p]))

    p = Spaced(width, ibase, dbase, mbase)
    p.constant(20, mbase)
    p.emit(ins_i(66, 0, 0, 28), rd=28, value=66)
    p.finish(2, 0)                                        # younger SB to UART_TX directly behind ECALL
    cases.append(("ecall-blocks-younger-uart", [p]))

    for name, reason, status in (("ebreak", 3, 0), ("fail-status", 1, 3), ("protocol-status", 1, 2)):
        p = Spaced(width, ibase, dbase, mbase)
        p.emit(ins_i(42, 0, 0, 5), rd=5, value=42)
        p.finish(reason, status)
        cases.append((name, [p]))
    return cases


def forwarding_alu_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.emit(ins_i(7, 0, 0, 1), rd=1, value=7)
    p.emit(ins_i(9, 0, 0, 2), rd=2, value=9)
    p.emit(ins_r(0, 2, 1, 0, 3), rd=3, value=16)          # WB rs1, EX/MEM rs2
    p.emit(ins_i(1, 3, 0, 3), rd=3, value=17)
    p.emit(ins_r(0, 3, 3, 0, 4), rd=4, value=34)          # newer x3 wins on both ports
    p.emit(ins_i(3, 0, 0, 5), rd=5, value=3)
    p.emit(ins_r(0x20, 5, 4, 0, 6), rd=6, value=31)      # independent selectors
    p.emit(ins_i(41, 0, 0, 7), rd=7, value=41)
    p.emit(NOP)
    p.emit(ins_r(0, 7, 7, 0, 8), rd=8, value=82)         # WB on both ports
    p.emit(ins_i(99, 0, 0, 0))                           # never forward a write to x0
    p.emit(ins_i(5, 0, 0, 9), rd=9, value=5)
    p.emit(ins_r(0, 0, 9, 0, 10), rd=10, value=5)
    p.emit((0x12345 << 12) | (11 << 7) | 0x37, rd=11, value=0x12345000)
    p.emit(ins_i(6, 11, 0, 12), rd=12, value=0x12345006)
    pos = len(p.words)
    p.emit((13 << 7) | 0x17, rd=13, value=ibase + 4 * pos)
    p.emit(ins_i(4, 13, 0, 14), rd=14, value=ibase + 4 * pos + 4)
    # Byte construction is itself a back-to-back dependency chain, including RV64 upper bits.
    pattern = 0x87654321 if width == 32 else 0xF123456789ABCDEF
    p.constant(15, pattern)
    p.emit(ins_r(0, 15, 15, 4, 16), rd=16, value=0)
    p.emit(ins_i(1, 15, 0, 17), rd=17, value=pattern + 1)
    p.finish()
    return [p]


def forwarding_store_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.emit(ins_i(127, 0, 0, 2), rd=2, value=127)
    p.store(0, 1, 2, 2, dbase, 127)                      # WB address, EX/MEM data
    p.emit(ins_i(8, 1, 0, 1), rd=1, value=dbase + 8)
    p.emit(NOP)
    p.store(0, 1, 2, 2, dbase + 8, 127)                  # WB address
    p.emit(ins_i(-1, 0, 0, 2), rd=2, value=-1)
    p.emit(NOP)
    p.store(1, 1, 2, 0, dbase + 9, -1)                  # WB data, shifted byte lane
    p.emit(ins_i(8, 1, 0, 1), rd=1, value=dbase + 16)
    p.emit(ins_i(-128, 0, 0, 2), rd=2, value=-128)
    p.store(2, 1, 2, 1, dbase + 18, -128)                # mixed paths, shifted halfword
    p.emit(ins_i(8, 1, 0, 1), rd=1, value=dbase + 24)
    p.store(0, 1, 2, 2, dbase + 24, -128)                # EX/MEM address
    p.constant(2, 0x89ABCDEF if width == 32 else 0x1234567889ABCDEF)
    payload = 0x89ABCDEF if width == 32 else 0x1234567889ABCDEF
    p.store(4 if width == 32 else 0, 1, 2, 2 if width == 32 else 3,
            dbase + (28 if width == 32 else 24), payload)
    p.constant(20, mbase)
    p.emit(ins_i(70, 0, 0, 21), rd=21, value=70)
    p.store(0, 20, 21, 0, mbase, 70)                     # forwarded UART data
    p.emit(ins_i(13, 0, 0, 22), rd=22, value=13)
    p.emit(NOP)
    p.store(8, 20, 22, 2, mbase + 8, 13)
    p.finish()                                          # forwarded nonzero TOHOST status
    return [p]


def forwarding_load_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.emit(ins_i(-128, 0, 0, 2), rd=2, value=-128)
    p.store(0, 1, 2, 0, dbase, -128)
    for rd, funct3, value in ((5, 0, -128), (7, 4, 128)):
        p.load(0, 1, rd, funct3, value)
        p.emit(NOP)                                     # one gap: load reaches WB before use
        p.emit(ins_r(0, rd, rd, 0, rd + 1), rd=rd + 1, value=value * 2)
    p.emit(ins_i(33, 0, 0, 10), rd=10, value=33)
    p.load(0, 1, 11, 4, 128)
    p.emit(ins_r(0, 10, 10, 0, 12), rd=12, value=66)    # WB forwarding beside an EX/MEM load
    p.load(1, 1, 13, 2, 0)                              # refused load writes zero
    p.emit(NOP)
    p.emit(ins_i(1, 13, 0, 14), rd=14, value=1)          # forward final zero, not its address
    p.finish()
    p.error = 1
    return [p]


def forwarding_branch_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    cases = ((0, 3, 3, True), (0, 3, 4, False), (1, 3, 4, True), (1, 3, 3, False),
             (4, -1, 1, True), (4, 1, -1, False), (5, 1, -1, True), (5, -1, 1, False),
             (6, 1, -1, True), (6, -1, 1, False), (7, -1, 1, True), (7, 1, -1, False))
    for index, (funct3, a, b, taken) in enumerate(cases):
        # Alternate the order so each branch source uses each forwarding path.
        for rd, value in (((5, a), (6, b)) if index % 2 == 0 else ((6, b), (5, a))):
            p.emit(ins_i(value, 0, 0, rd), rd=rd, value=value)
        branch = len(p.words)
        p.words.append(ins_b(12, 6, 5, funct3))
        p.words.extend((ins_s(0, 5, 1, 2), EBREAK) if taken else (ins_i(index, 0, 0, 7), NOP))
        p.expect(branch, target=branch + 3 if taken else None)
        if not taken:
            p.expect(branch + 1, rd=7, value=index)
            p.expect(branch + 2)
    p.finish()
    return [p]


def forwarding_jump_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    for gap in (0, 1):
        pos = len(p.words)
        target = pos + 5 + gap
        p.emit((8 << 7) | 0x17, rd=8, value=ibase + 4 * pos)
        p.emit(ins_i(4 * (target - pos) + 1, 8, 0, 8), rd=8, value=ibase + 4 * target + 1)
        if gap:
            p.emit(NOP)
        link = len(p.words)
        p.emit(ins_i(0, 8, 0, 8, 0x67), rd=8, value=ibase + 4 * (link + 1), target=target)
        p.words.extend((ECALL, ILLEGAL))                  # squashed after JALR; rd == rs1
        p.emit(ins_i(0, 8, 0, 9), rd=9, value=ibase + 4 * (link + 1))
    jump = len(p.words)
    p.emit(0x0080006f | (10 << 7), rd=10, value=ibase + 4 * (jump + 1), target=jump + 2)
    p.words.append(EBREAK)
    p.emit(ins_i(0, 10, 0, 11), rd=11, value=ibase + 4 * (jump + 1))
    p.finish()
    return [p]


def forwarding_word_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    if width == 64:
        p.constant(5, 0x123456787FFFFFFF)
        p.emit(ins_i(1, 5, 0, 6, 0x1b), rd=6, value=-2147483648)
        p.emit(ins_i(1, 6, 0, 7), rd=7, value=-2147483647) # sign-extended W result from EX/MEM
        p.emit(ins_r(0, 6, 6, 0, 8), rd=8, value=-4294967296) # same W result from WB
        p.emit(ins_i(0x401, 6, 5, 9, 0x1b), rd=9, value=-1073741824)
        p.emit(ins_i(1, 9, 0, 10), rd=10, value=-1073741823)
    else:
        p.emit(ins_i(1, 0, 0, 5), rd=5, value=1)
        p.emit(ins_i(1, 5, 0, 6, 0x1b))                  # RV64-only: no write or forwarding
        p.emit(ins_i(2, 6, 0, 7), rd=7, value=2)
        p.illegal = 1
    p.finish()
    return [p]


def load_use_sizes_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    pattern = 0x87658080 if width == 32 else 0xFEDCBA9887658080
    p.constant(2, pattern)
    p.store(0, 1, 2, 2 if width == 32 else 3, dbase, pattern)
    p.emit(ins_i(9, 0, 0, 7), rd=7, value=9)
    cases = [(0, -128), (4, 128), (1, -32640), (5, 32896), (2, signed(0x87658080, 32))]
    if width == 64:
        cases.extend(((6, 0x87658080), (3, signed(pattern, 64))))
    for index, (funct3, value) in enumerate(cases):
        p.load(0, 1, 5, funct3, value)
        rs1, rs2 = ((5, 7), (7, 5), (5, 5))[index % 3]
        p.emit(ins_r(0, rs2, rs1, 0, 6), rd=6, value=value * 2 if rs1 == rs2 else value + 9)
    p.load_stalls = len(cases)
    if width == 64:
        p.load(0, 1, 5, 2, signed(0x87658080, 32))
        p.emit(ins_i(1, 5, 0, 6, 0x1b), rd=6, value=signed(0x87658081, 32))
        p.load_stalls += 1
    p.finish()
    return [p]


def load_use_chain_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(2, 37)
    p.store(0, 1, 2, 2, dbase, 37)
    p.store(64, 1, 2, 2, dbase + 64, 37)
    p.constant(3, dbase + 64)
    p.store(8, 1, 3, 2 if width == 32 else 3, dbase + 8, dbase + 64)
    p.emit(ins_i(99, 0, 0, 5), rd=5, value=99)
    p.load(0, 1, 5, 2, 37)
    p.emit(ins_i(1, 5, 0, 6), rd=6, value=38)          # newer load beats the older x5 write
    p.load(8, 1, 5, 2 if width == 32 else 3, dbase + 64)
    p.load(0, 5, 6, 2, 37)                            # loaded pointer is the next load's base
    p.emit(ins_r(0, 6, 6, 0, 7), rd=7, value=74)      # consecutive dependencies, two separate bubbles
    p.load(0, 1, 8, 2, 37)
    p.load(0, 1, 8, 2, 37)                            # matching destination alone must not stall
    p.emit(ins_i(1, 8, 0, 8), rd=8, value=38)
    p.load_stalls = 4
    p.finish()
    return [p]


def load_use_store_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(20, mbase)
    p.constant(2, 86)
    p.store(0, 1, 2, 2, dbase, 86)
    p.constant(3, dbase + 96)
    p.store(8, 1, 3, 2 if width == 32 else 3, dbase + 8, dbase + 96)
    p.constant(4, 1)
    p.store(16, 1, 4, 2, dbase + 16, 1)
    p.store(0, 20, 2, 0, mbase, 86)                    # older UART store must happen once during the stall
    p.load(0, 1, 5, 2, 86)
    p.emit(ins_i(1, 5, 0, 6), rd=6, value=87)
    sizes = [(0, 65), (1, 66), (2, 68)] + ([(3, 72)] if width == 64 else [])
    for size, offset in sizes:
        p.load(0, 1, 5, 2, 86)
        p.store(offset, 1, 5, size, dbase + offset, 86)
    p.load(8, 1, 5, 2 if width == 32 else 3, dbase + 96)
    p.store(0, 5, 2, 2, dbase + 96, 86)                # load -> store address
    p.load(8, 1, 5, 2 if width == 32 else 3, dbase + 96)
    p.store(0, 5, 5, 2, dbase + 96, dbase + 96)       # same loaded register is address and data
    p.load(0, 1, 5, 2, 86)
    p.store(0, 20, 5, 0, mbase, 86)
    p.load(0, 1, 5, 2, 86)
    p.store(8, 20, 5, 2, mbase + 8, 86)
    p.load(16, 1, 5, 2, 1)
    p.store(16, 20, 5, 2, mbase + 16, 1, reason=1)     # load -> completing TOHOST store
    p.words.extend((ins_s(0, 5, 20, 0), ILLEGAL))
    p.load_stalls = len(sizes) + 6
    return [p]


def load_use_branch_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    cases = ((0, 3, 3, True), (0, 3, 4, False), (1, 3, 4, True), (1, 3, 3, False),
             (4, -1, 1, True), (4, 1, -1, False), (5, 1, -1, True), (5, -1, 1, False),
             (6, 1, -1, True), (6, -1, 1, False), (7, -1, 1, True), (7, 1, -1, False))
    for index, (funct3, a, b, taken) in enumerate(cases):
        load_rd, load_value = (5, a) if index % 2 == 0 else (6, b)
        other_rd, other_value = (6, b) if load_rd == 5 else (5, a)
        p.emit(ins_i(other_value, 0, 0, other_rd), rd=other_rd, value=other_value)
        p.emit(ins_i(load_value, 0, 0, 2), rd=2, value=load_value)
        p.store(0, 1, 2, 2, dbase, load_value)
        p.load(0, 1, load_rd, 2, load_value)
        branch = len(p.words)
        p.emit(ins_b(12, 6, 5, funct3), target=branch + 3 if taken else None)
        if taken:
            p.words.extend((ins_s(0, 5, 1, 2), EBREAK))
        else:
            p.emit(ins_i(index, 0, 0, 7), rd=7, value=index)
            p.emit(NOP)
    p.load(0, 1, 5, 2, -1)
    branch = len(p.words)
    p.emit(ins_b(12, 5, 5, 0), target=branch + 3)      # both branch operands use the load
    p.words.extend((ILLEGAL, ECALL))
    p.load_stalls = len(cases) + 1
    p.finish()
    return [p]


def load_use_jump_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    pos = len(p.words)
    target = pos + 7
    p.emit((8 << 7) | 0x17, rd=8, value=ibase + 4 * pos)
    p.emit(ins_i(4 * (target - pos) + 1, 8, 0, 8), rd=8, value=ibase + 4 * target + 1)
    p.store(0, 1, 8, 2 if width == 32 else 3, dbase, ibase + 4 * target + 1)
    p.load(0, 1, 8, 2 if width == 32 else 3, ibase + 4 * target + 1)
    jump = len(p.words)
    p.emit(ins_i(0, 8, 0, 8, 0x67), rd=8, value=ibase + 4 * (jump + 1), target=target)
    p.words.extend((ECALL, ILLEGAL))                    # bit 0 clears; rd == loaded rs1
    p.emit(ins_i(0, 8, 0, 9), rd=9, value=ibase + 4 * (jump + 1))
    p.load_stalls = 1
    p.finish()
    return [p]


def load_use_independent_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(2, 42)
    p.store(0, 1, 2, 2, dbase, 42)
    p.load(0, 1, 0, 2, 0)
    p.emit(ins_r(0, 0, 0, 0, 6), rd=6, value=0)
    p.load(0, 1, 5, 2, 42)
    p.emit(ins_i(5, 0, 0, 6), rd=6, value=5)          # immediate bits match rd, unused rs2
    upper = (5 << 20) | (5 << 15)
    for opcode in (0x37, 0x17):
        p.load(0, 1, 5, 2, 42)
        pos = len(p.words)
        p.emit(upper | (6 << 7) | opcode, rd=6,
               value=upper + (ibase + 4 * pos if opcode == 0x17 else 0))
    p.load(0, 1, 5, 2, 42)
    p.emit(ins_i(5, 5, 7, 6, 3))                      # illegal load: no sources, no producer
    p.emit(ins_i(1, 5, 0, 6), rd=6, value=43)
    p.illegal = 1
    p.load(0, 1, 5, 2, 42)
    p.load(0, 1, 7, 2, 42)                            # two independent loads
    p.emit(ins_i(1, 5, 0, 6), rd=6, value=43)          # one instruction gap: WB forwarding only
    p.load(0, 1, 8, 2, 42)
    jump = len(p.words)
    p.emit(0x0080006f | (9 << 7), rd=9, value=ibase + 4 * (jump + 1), target=jump + 2)
    p.words.append(EBREAK)                             # JAL's unused rs2 field is 8
    p.load(0, 1, 5, 2, 42)
    p.finish(2, 0)                                    # ECALL does not use x5
    p.load_stalls = 0
    return [p]


def load_use_error_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(20, mbase)
    p.constant(5, 99)
    p.load(1, 1, 5, 2, 0)
    p.emit(ins_i(1, 5, 0, 6), rd=6, value=1)
    p.constant(3, dbase + 16384)
    p.load(0, 3, 7, 2, 0)
    p.emit(ins_r(0, 7, 7, 0, 8), rd=8, value=0)
    p.load(8, 20, 9, 0, 0)                             # unsupported MMIO byte read
    p.emit(ins_i(2, 9, 0, 10), rd=10, value=2)
    p.load(1, 1, 0, 2, 0)                             # still an access error, never an x0 dependency
    p.emit(ins_r(0, 0, 0, 0, 11), rd=11, value=0)
    p.error = 1
    p.load_stalls = 3
    p.finish()
    return [p]


def load_use_completion_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(20, mbase)
    p.constant(28, 1)
    p.store(16, 20, 28, 2, mbase + 16, 1, reason=1)
    #TOHOST is in MEM while the younger load is in EX and its consumer is in ID.
    p.words.extend((ins_i(1, 1, 2, 5, 3), ins_r(0, 5, 5, 0, 6), ins_s(0, 28, 20, 0), ILLEGAL))
    p.load_stalls = 0
    p.cancelled_loaduses = 1
    return [p]


def load_use_reset_program(width, ibase, dbase, mbase):
    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(2, 42)
    p.store(0, 1, 2, 2, dbase, 42)
    p.load(0, 1, 5, 2, 42)
    p.emit(ins_i(1, 5, 0, 6), rd=6, value=43)
    p.load_stalls = 1
    p.reset_on_load_use = 1
    p.finish()
    return [p]


def combined_control_programs(width, ibase, dbase, mbase):
    cases = []
    for name in ("branch", "jal", "jalr", "halt", "illegal", "ram", "uart"):
        p = Program(width, ibase, dbase, mbase)
        p.constant(1, dbase)
        p.constant(20, mbase)
        p.constant(2, 86)
        p.constant(5, ibase + 1)
        p.constant(28, 1)
        p.emit(ins_i(42, 0, 0, 6), rd=6, value=42)    # older WB write survives completion in MEM
        p.store(16, 20, 28, 2, mbase + 16, 1, reason=1)
        younger = {"branch": ins_b(12, 0, 0, 0), "jal": 0x00c003ef,
                   "jalr": ins_i(0, 5, 0, 7, 0x67), "halt": EBREAK,
                   "illegal": ILLEGAL, "ram": ins_s(0, 2, 1, 2),
                   "uart": ins_s(0, 2, 20, 0)}[name]
        p.words.extend((younger, ins_s(0, 2, 20, 0), ILLEGAL, ECALL))
        p.load_stalls = 0
        p.killed_redirects = int(name in ("branch", "jal", "jalr"))
        cases.append(("completion-kills-" + name, [p], 0))

    p = Program(width, ibase, dbase, mbase)
    p.constant(1, dbase)
    p.constant(20, mbase)
    p.constant(2, 86)
    p.constant(3, 1)
    poison_pairs = ((ins_s(0, 2, 20, 0), ECALL), (ILLEGAL, ins_i(1, 1, 2, 5, 3)),
                    (ins_i(1, 1, 2, 5, 3), EBREAK), (ins_i(99, 0, 0, 6), ins_s(0, 2, 1, 2)))
    for first, second in poison_pairs:
        branch = len(p.words)
        p.emit(ins_b(12, 3, 3, 0), target=branch + 3)
        p.words.extend((first, second))
    p.store(0, 1, 3, 2, dbase, 1)
    p.load(0, 1, 5, 2, 1)
    branch = len(p.words)
    p.emit(ins_b(12, 3, 5, 0), target=branch + 3)     # stalled branch then kills a store/halt
    p.words.extend((ins_s(0, 2, 20, 0), EBREAK))
    p.load_stalls = 1
    p.finish()
    cases.append(("control-squashes-effects", [p], 0))

    for reason in (2, 3):
        p = Program(width, ibase, dbase, mbase)
        p.constant(1, dbase)
        p.constant(20, mbase)
        p.constant(2, 72)
        p.store(0, 20, 2, 0, mbase, 72)
        p.store(0, 1, 2, 2, dbase, 72)
        p.emit(ins_i(77, 0, 0, 5), rd=5, value=77)
        p.load_stalls = 0
        p.finish(reason, 0)
        cases.append(("halt-drains-older-" + str(reason), [p], 0))
    return cases


def fixtures(width, ibase, dbase, mbase):
    """(name, programs, UART busy) for every case."""
    cases = [(name, build(width, ibase, dbase, mbase), 0) for name, build in (
        ("alu", alu_program), ("loop-sum", loop_program), ("memory-lanes", memory_program),
        ("branches-jumps", control_program), ("mmio", mmio_program),
        ("ram-boundary", ram_boundary_program), ("illegal", illegal_program),
        ("fetch-error", fetch_error_program), ("writeback-bypass", bypass_program),
        ("reset-retains-image", reset_programs))]
    cases.append(("busy-uart", busy_program(width, ibase, dbase, mbase), 1))
    cases.extend((name, programs, 0) for name, programs in ordering_programs(width, ibase, dbase, mbase))
    cases.extend((name, build(width, ibase, dbase, mbase), 0) for name, build in (
        ("forward-alu", forwarding_alu_program), ("forward-stores", forwarding_store_program),
        ("forward-load-wb", forwarding_load_program), ("forward-branches", forwarding_branch_program),
        ("forward-jumps", forwarding_jump_program), ("forward-word", forwarding_word_program)))
    cases.extend((name, build(width, ibase, dbase, mbase), 0) for name, build in (
        ("load-use-sizes", load_use_sizes_program), ("load-use-chain", load_use_chain_program),
        ("load-use-stores", load_use_store_program), ("load-use-branches", load_use_branch_program),
        ("load-use-jalr", load_use_jump_program), ("load-use-independent", load_use_independent_program),
        ("load-use-errors", load_use_error_program), ("load-use-completion", load_use_completion_program),
        ("load-use-reset", load_use_reset_program)))
    cases.extend(combined_control_programs(width, ibase, dbase, mbase))
    return cases


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    if os.name == "nt":
        try:
            path = subprocess.check_output(["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)], text=True, timeout=30).strip()
            return subprocess.call(["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec", "python3", "-B", "scripts/test_core_pipe.py"], timeout=600)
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

    try:
        versions = {tool: run(tool + "-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        help_result = subprocess.run(["verilator", "--help"], cwd=ROOT, capture_output=True, text=True, timeout=60)
        lint_options = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_result.stdout + help_result.stderr, re.MULTILINE) else []
        for width in (32, 64):
            lint = run(f"lint-xlen{width}", ["verilator", *lint_options, "--lint-only", "--language", "1364-2005",
                                             "-Wall", "-Irtl/core", "--top-module", "core_pipe",
                                             f"-GXLEN={width}", *PIPE_RTL])
            if lint.strip():
                raise RuntimeError(f"core_pipe XLEN={width}: unexpected lint output\n{lint}")
        print("PASS core_pipe: strict lint clean at XLEN=32 and XLEN=64", flush=True)

        results, hashes, rejected = [], {}, []
        total_cycles = total_retired = total_stalls = total_cancelled = total_resets = 0
        for config, width, ibase, dbase, mbase in CONFIGS:
            maps = [f"XLEN={width}", f"IMEM_BASE={width}'h{ibase:x}", f"DMEM_BASE={width}'h{dbase:x}",
                    f"MMIO_BASE={width}'h{mbase:x}"]
            executables = {}
            for core, bench, rtl in (("pipe", "tb_core_pipe", PIPE_RTL), ("single", "tb_cpu", SINGLE_RTL)):
                executables[core] = OUT / f"{config}-{core}.vvp"
                run(f"{config}-{core}-compile", ["iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", bench,
                                                 *(f"-P{bench}.{m}" for m in maps), "-o", str(executables[core]),
                                                 *rtl, f"sim/tb/{bench}.v"])
            cases = fixtures(width, ibase, dbase, mbase)
            for name, programs, busy in cases:
                stem = f"{config}-{name}"
                words = programs[0].words
                if any(p.words != words for p in programs) or len(words) > 4096:
                    raise RuntimeError(f"{stem}: inconsistent or oversized image")
                imem, dmem = OUT / f"{stem}-imem.hex", OUT / f"{stem}-dmem.hex"
                imem.write_text("".join(f"{w:08x}\n" for w in words + [0] * (4096 - len(words))), encoding="utf-8")
                seed = 7 if name == "reset-retains-image" else 0
                dmem.write_text(f"{seed:0{width//4}x}\n" + ("0" * (width//4) + "\n") * (16384 // (width//8) - 1), encoding="utf-8")
                for path in (imem, dmem):
                    hashes[path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
                p0 = programs[0]
                common = [f"+IMEM={imem}", f"+DMEM={dmem}", f"+RUNS={len(programs)}", "+SWITCHES=10",
                          f"+UART_BUSY={busy}", f"+EXPECT_ERROR={p0.error}", f"+EXPECT_ILLEGAL={p0.illegal}",
                          f"+EXPECT_REASON={p0.reason}", f"+EXPECT_STATUS={p0.status:x}"]
                for core in ("pipe", "single"):
                    trace = OUT / f"{stem}-{core}.trace"
                    trace.unlink(missing_ok=True)
                    reset_option = ["+RESET_ON_LOAD_USE=1"] if core == "pipe" and getattr(p0, "reset_on_load_use", 0) else []
                    output = run(f"{stem}-{core}", ["vvp", str(executables[core]), f"+TRACE={trace}",
                                                   *common, *reset_option])
                    check_output(output, trace.read_text(encoding="utf-8"), programs)
                    if core == "pipe":
                        cycle_rows = re.findall(r"^PIPE_CYCLES RUN=(\d+) CYCLES=(\d+) RETIRED=(\d+)$",
                                                output, re.MULTILINE)
                        if len(cycle_rows) != len(programs):
                            raise RuntimeError(f"{stem}: missing or duplicate pipeline cycle summary")
                        hazard_rows = re.findall(r"^PIPE_HAZARDS RUN=(\d+) STALLS=(\d+) CANCELLED=(\d+) RESETS=(\d+)$",
                                                 output, re.MULTILINE)
                        if len(hazard_rows) != len(programs):
                            raise RuntimeError(f"{stem}: missing or duplicate pipeline hazard summary")
                        control_rows = re.findall(r"^PIPE_CONTROL RUN=(\d+) KILLED_REDIRECTS=(\d+)$",
                                                  output, re.MULTILINE)
                        if len(control_rows) != len(programs):
                            raise RuntimeError(f"{stem}: missing or duplicate pipeline control summary")
                        md_rows = re.findall(r"^PIPE_MD RUN=(\d+) STARTS=(\d+) STALLS=(\d+) CANCELLED=(\d+) RESETS=(\d+)$", output, re.M)
                        if [tuple(map(int, row)) for row in md_rows] != [(n, 0, 0, 0, 0) for n in range(1, len(programs)+1)]:
                            raise RuntimeError(f"{stem}: M activity in a base-I run")
                        for run_id, ((run_number, cycles, retired), program) in enumerate(zip(cycle_rows, programs), 1):
                            if (int(run_number) != run_id or int(retired) != len(program.trace)
                                    or int(cycles) < int(retired) + 4):
                                raise RuntimeError(f"{stem}: inconsistent pipeline cycle summary")
                            expected_hazards = (run_id, getattr(program, "load_stalls", 0),
                                                getattr(program, "cancelled_loaduses", 0),
                                                getattr(program, "reset_on_load_use", 0))
                            if tuple(map(int, hazard_rows[run_id - 1])) != expected_hazards:
                                raise RuntimeError(f"{stem}: wrong stall/cancellation/reset count: "
                                                   f"{hazard_rows[run_id - 1]}, expected {expected_hazards}")
                            if tuple(map(int, control_rows[run_id - 1])) != (run_id, getattr(program, "killed_redirects", 0)):
                                raise RuntimeError(f"{stem}: wrong completion/redirect collision count")
                            if hasattr(program, "load_stalls"):
                                redirects = sum((packet[2] & 127) in (0x6f, 0x67) or
                                                ((packet[2] & 127) == 0x63 and packet[3] != packet[1] + 4)
                                                for packet in program.trace)
                                expected_cycles = len(program.trace) + 4 + program.load_stalls + 2 * redirects
                                if int(cycles) != expected_cycles:
                                    raise RuntimeError(f"{stem}: {cycles} cycles, expected {expected_cycles}")
                            total_cycles += int(cycles)
                            total_retired += int(retired)
                            total_stalls += expected_hazards[1]
                            total_cancelled += expected_hazards[2]
                            total_resets += expected_hazards[3]
                compare_traces(OUT / f"{stem}-single.trace", OUT / f"{stem}-pipe.trace")
                results.append({"config": config, "case": name, "runs": len(programs),
                                "retired": sum(len(p.trace) for p in programs),
                                "load_stalls": sum(getattr(p, "load_stalls", 0) for p in programs),
                                "cancelled_loaduses": sum(getattr(p, "cancelled_loaduses", 0) for p in programs),
                                "reset_stalls": sum(getattr(p, "reset_on_load_use", 0) for p in programs),
                                "killed_redirects": sum(getattr(p, "killed_redirects", 0) for p in programs),
                                "result": "PASS"})
                if name == "alu":
                    run(f"{stem}-timeout", ["vvp", str(executables["pipe"]), *common, "+MAX_CYCLES=5"], failure="FAIL PIPE")
                    rejected.append(f"{stem}-timeout")
                if name == "mmio":
                    run(f"{stem}-unexpected-error", ["vvp", str(executables["pipe"]),
                                                     *[a for a in common if not a.startswith("+EXPECT_ERROR=")]],
                        failure="FAIL PIPE")
                    rejected.append(f"{stem}-unexpected-error")
            run(f"{config}-missing-image", ["vvp", str(executables["pipe"])], failure="FAIL PIPE")
            rejected.append(f"{config}-missing-image")
            print(f"PASS core_pipe {config}: {len(cases)} programs; full trace, state and I/O match, "
                  "and match core_single", flush=True)

        summary = {"tools": versions, "results": results, "rejected": rejected, "fixture_sha256": hashes,
                   "cycles": total_cycles, "retired": total_retired,
                   "load_stalls": total_stalls, "cancelled_loaduses": total_cancelled, "reset_stalls": total_resets,
                   "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in SOURCES}}
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print(f"PASS core_pipe: {sum(r['runs'] for r in results)} image runs, {total_retired} retired records "
              f"in {total_cycles} cycles; {len(rejected)} rejected invalid runs")
        print(f"PASS load-use: {total_stalls} one-cycle stalls, {total_cancelled} completion overrides, "
              f"{total_resets} resets during a dependency")
        print("Logs, images and traces: build/core_pipe/")
        return 0
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
