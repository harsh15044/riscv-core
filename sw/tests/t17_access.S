#include "test.h"
    la t0, buffer
    li t1, 0x11223344
    sw t1, 0(t0)
    sw zero, 1(t0)            # misaligned store must leave all bytes unchanged.
    lh t2, 1(t0)
    check t2, 0
    lw t2, 0(t0)
    bne t1, t2, fail
    li t3, 0x13fff
    lh t2, 0(t3)             # crosses the last DMEM byte and is misaligned.
    check t2, 0
    li t3, 0x20000
    lw t2, 0(t3)
    check t2, 0
    la t3, __mmio_base
    sw zero, 4(t3)           # read-only slot, without a UART/LED side effect.
    lw t2, 8(t3)
    check t2, 0
#if __riscv_xlen == 32
    li t0, 5
    .word 0x00003283         # RV64 LD encoding is an illegal NOP in RV32.
    check t0, 5
#endif
    passed
