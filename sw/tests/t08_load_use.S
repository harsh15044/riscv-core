#include "test.h"
    la t0, buffer
    li t1, 21
    sw t1, 0(t0)
    lw t2, 0(t0)
    add t3, t2, t2
    check t3, 42
    lw t2, 0(t0)
    beq t2, zero, fail
    lw t2, 0(t0)
    sw t2, 4(t0)
    lw t3, 4(t0)
    check t3, 21
    passed
