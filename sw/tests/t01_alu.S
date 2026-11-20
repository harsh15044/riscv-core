#include "test.h"
    li t0, -17
    li t1, 25
    add t2, t0, t1
    check t2, 8
    sub t2, t0, t1
    check t2, -42
    and t2, t0, t1
    check t2, 9
    or t2, t0, t1
    check t2, -1
    xor t2, t0, t1
    check t2, -10
    slt t2, t0, t1
    check t2, 1
    sltu t2, t0, t1
    check t2, 0
    add zero, t0, t1
    check zero, 0
    passed
