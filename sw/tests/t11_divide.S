#include "test.h"
    li t0, -195
    li t1, 7
    div t2, t0, t1
    check t2, -27
    rem t2, t0, t1
    check t2, -6
    div t2, t0, zero
    check t2, -1
    rem t2, t0, zero
    bne t2, t0, fail
    li t0, 1
    slli t0, t0, (__riscv_xlen - 1)
    li t1, -1
    div t2, t0, t1
    bne t2, t0, fail
    rem t2, t0, t1
    check t2, 0
    passed
