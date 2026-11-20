#include "monitor.h"
    li t0, -1
    li t1, 1
    li s0, 0
    beq t0, t1, 9f
    addi s0, s0, 1
    bne t0, t1, 1f
    j 9f
1:
    addi s0, s0, 2
    blt t0, t1, 2f
    j 9f
2:
    bge t1, t0, 3f
    j 9f
3:
    bltu t0, t1, 9f
    bgeu t0, t1, 4f
    j 9f
4:
    li s1, 5
5:
    addi s1, s1, -1
    bne s1, zero, 5b
    jal s2, 6f
    li s0, -99
6:
    la t0, 7f
    ori t0, t0, 1
    jalr s3, 0(t0)         # JALR must clear target bit zero.
    li s0, -98
7:
    li s4, 42
    j 10f
9:
    li s0, -1
10:
    save s0, 0
    save s1, 1
    save s2, 2
    save s3, 3
    save s4, 4
    finish_reference
