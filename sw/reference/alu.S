#include "monitor.h"
    li t0, -17
    li t1, 25
    add s0, t0, t1
    sub s1, t0, t1
    and s2, t0, t1
    or s3, t0, t1
    xor s4, t0, t1
    slt s5, t0, t1
    sltu s6, t0, t1
    addi s7, zero, -1
    addi s8, s7, 1
    add zero, s7, t1
    add s9, zero, zero
    save s0, 0
    save s1, 1
    save s2, 2
    save s3, 3
    save s4, 4
    save s5, 5
    save s6, 6
    save s7, 7
    save s8, 8
    save s9, 9
    finish_reference
