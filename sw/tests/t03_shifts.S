#include "test.h"
    li t0, -16
    srai t1, t0, 2
    check t1, -4
    li t0, 1
    slli t1, t0, 5
    check t1, 32
    srli t1, t1, 4
    check t1, 2
    li t2, __riscv_xlen
    sll t1, t0, t2
    check t1, 1
#if __riscv_xlen == 64
    slli t1, t0, 40
    srli t1, t1, 35
    check t1, 32
#endif
    passed
