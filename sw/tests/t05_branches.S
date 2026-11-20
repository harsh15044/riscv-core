#include "test.h"
    li t0, -1
    li t1, 1
    beq t0, t1, fail
    bne t0, t0, fail
    blt t1, t0, fail
    bge t0, t1, fail
    bltu t0, t1, fail
    bgeu t1, t0, fail
    beq t0, t0, 1f
    j fail
1:
    bne t0, t1, 2f
    j fail
2:
    blt t0, t1, 3f
    j fail
3:
    bge t1, t0, 4f
    j fail
4:
    bltu t1, t0, 5f
    j fail
5:
    bgeu t0, t1, 6f
    j fail
6:
    passed
