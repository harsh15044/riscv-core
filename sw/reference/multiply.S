#include "monitor.h"
    li t0, -195
    li t1, 3
    mul s0, t0, t1
    mulh s1, t0, t1
    mulhu s2, t0, t1
    mulhsu s3, t0, t1
    li t0, -1
    li t1, -1
    mulh s4, t0, t1
    mulhu s5, t0, t1
    mulhsu s6, t0, t1
#if __riscv_xlen == 64
    li t0, 0xabcdef0180000001
    li t1, 2
    mulw s7, t0, t1
#endif
    save s0, 0
    save s1, 1
    save s2, 2
    save s3, 3
    save s4, 4
    save s5, 5
    save s6, 6
    save s7, 7
    finish_reference
