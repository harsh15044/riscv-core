#include "monitor.h"
    li t0, 0x123456787fffffff
    li t1, 1
    addw s0, t0, t1
    subw s1, s0, t1
    addiw s2, t0, 1
    slliw s3, t0, 1
    srliw s4, s0, 1
    sraiw s5, s0, 1
    sllw s6, t0, t1
    srlw s7, s0, t1
    sraw s8, s0, t1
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
