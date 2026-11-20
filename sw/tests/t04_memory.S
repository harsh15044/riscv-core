#include "test.h"
    la t0, buffer
    li t1, 0x11223344
    sw t1, 0(t0)
    li t1, 0xaa
    sb t1, 1(t0)
    li t1, 0xdead
    sh t1, 2(t0)
    lbu t2, 0(t0)
    check t2, 0x44
    lbu t2, 1(t0)
    check t2, 0xaa
    lb t2, 1(t0)
    check t2, -86
    lhu t2, 2(t0)
    check t2, 0xdead
    lh t2, 2(t0)
    check t2, -8531
    li t1, -1
    sw t1, 4(t0)
    lw t2, 4(t0)
    check t2, -1
#if __riscv_xlen == 64
    lwu t2, 4(t0)
    check t2, 0xffffffff
    li t1, 0x8877665544332211
    sd t1, 8(t0)
    ld t2, 8(t0)
    bne t1, t2, fail
#endif
    passed
