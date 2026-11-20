#include "monitor.h"
    li t0, 10
    li s0, 0
    li s1, 1
1:
    add s2, s0, s1
    mv s0, s1
    mv s1, s2
    addi t0, t0, -1
    bnez t0, 1b
    save s0, 0
    save s1, 1
    save s2, 2
    finish_reference
