#include "test.h"
    la t0, buffer
    li t1, 9
    sw t1, 0(t0)
    beq zero, zero, 1f
    ecall
    sw zero, 0(t0)
1:
    jal zero, 2f
    ebreak
    .word 0xffffffff
2:
    lw t2, 0(t0)
    check t2, 9
    passed
