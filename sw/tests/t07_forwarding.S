#include "test.h"
    li t0, 17
    add t1, t0, t0
    add t2, t1, t0
    sub t3, t2, t1
    bne t3, t0, fail
    la s0, buffer
    addi t2, t2, 1
    sw t2, 0(s0)
    lw t3, 0(s0)
    check t3, 52
    passed
