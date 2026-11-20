#include "monitor.h"
    li t0, 0x1234567880000000
    li t1, 0xabcdef01ffffffff
    divw s0, t0, t1
    remw s1, t0, t1
    divuw s2, t0, t1
    remuw s3, t0, t1
    divw s4, t0, zero
    remw s5, t0, zero
    divuw s6, t0, zero
    remuw s7, t0, zero
    mulw s8, t0, t1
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
