#include "test.h"
    li t0, -195
    li t1, 3
    mul t2, t0, t1
    check t2, -585
    mulh t2, t0, t1
    check t2, -1
    mulhu t2, t0, t1
    check t2, 2
    mulhsu t2, t0, t1
    check t2, -1
    passed
