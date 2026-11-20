#include "monitor.h"
    li t0, -2147483648
    li t1, 7
    sll s0, t0, t1
    srl s1, t0, t1
    sra s2, t0, t1
    slli s3, t0, 3
    srli s4, t0, 3
    srai s5, t0, 3
#if __riscv_xlen == 64
    li t1, 63
    sll s6, t0, t1
    srli s7, t0, 40
    srai s8, t0, 40
    li t1, 64
    srl s9, t0, t1          # register shift count is masked to six bits.
#else
    li t1, 31
    sll s6, t0, t1
    srli s7, t0, 31
    srai s8, t0, 31
    li t1, 32
    srl s9, t0, t1
#endif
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
