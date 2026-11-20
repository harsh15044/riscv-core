#include "test.h"
    li t0, 195
    li t1, 3
    div t2, t0, t1
    mul t3, t2, t1
    bne t3, t0, fail
    la t0, buffer
    sw t3, 0(t0)
    lw t2, 0(t0)
    div t3, t2, t1
    check t3, 65
    passed
