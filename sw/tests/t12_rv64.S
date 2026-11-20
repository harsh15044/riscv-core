#include "test.h"
    li t0, 0x123456787fffffff
    addiw t1, t0, 1
    check t1, -2147483648
    addw t1, t1, zero
    check t1, -2147483648
    srliw t2, t1, 1
    check t2, 0x40000000
    sraiw t2, t1, 1
    check t2, -1073741824
    li t0, 0xabcdef0180000000
    li t1, -1
    divw t2, t0, t1
    check t2, -2147483648
    remw t2, t0, t1
    check t2, 0
    divuw t2, t0, zero
    check t2, -1
    la t0, buffer
    li t1, 0x8877665544332211
    sd t1, 0(t0)
    ld t2, 0(t0)
    bne t1, t2, fail
    passed
