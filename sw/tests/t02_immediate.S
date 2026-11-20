#include "test.h"
    addi t0, zero, -2048
    check t0, -2048
    slti t1, t0, -1
    check t1, 1
    sltiu t1, t0, 1
    check t1, 0
    xori t1, t0, -1
    check t1, 2047
    ori t1, zero, 1024
    andi t1, t1, 1023
    check t1, 0
    lui t0, 0x80000
    check t0, -2147483648
1:
    auipc t0, 0
    la t1, 1b
    bne t0, t1, fail
    passed
