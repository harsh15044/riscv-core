#include "monitor.h"
    li t0, -195
    li t1, 7
    div s0, t0, t1
    rem s1, t0, t1
    divu s2, t0, t1
    remu s3, t0, t1
    div s4, t0, zero
    rem s5, t0, zero
    divu s6, t0, zero
    remu s7, t0, zero
    li t0, 1
    slli t0, t0, (__riscv_xlen - 1)
    li t1, -1
    div s8, t0, t1
    rem s9, t0, t1
    save s0, 0
    save s1, 1
    save s2, 2
    save s3, 3
    save s4, 4
    save s5, 5
    save s6, 6
    save s7, 7
    save s8, 8
    save s9, 9
    finish_reference
