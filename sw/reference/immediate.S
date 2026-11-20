#include "monitor.h"
    li t0, -17
    slti s0, t0, -16
    sltiu s1, t0, -16
    andi s2, t0, 0x7f
    ori s3, t0, 0x100
    xori s4, t0, -1
    lui s5, 0x80000
    auipc s6, 0
    addi s7, zero, -2048
    addi s8, zero, 2047
    save s0, 0
    save s1, 1
    save s2, 2
    save s3, 3
    save s4, 4
    save s5, 5
    save s6, 6
    save s7, 7
    save s8, 8
    finish_reference
