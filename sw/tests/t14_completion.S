#include "test.h"
    la t0, __tohost
    li t1, 3
    beq zero, zero, 1f
    sw t1, 0(t0)
    ecall
1:
    jal zero, 2f
    ebreak
    .word 0xffffffff
2:
    la t0, __mmio_base
    li t1, 65
    beq zero, zero, 3f
    sb t1, 0(t0)
    sw t1, 8(t0)
3:
    lw t2, 8(t0)
    check t2, 0
    passed
