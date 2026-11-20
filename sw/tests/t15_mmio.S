#include "test.h"
    la t0, __mmio_base
1:
    lw t1, 4(t0)
    bnez t1, 1b
    li t1, 77
    sb t1, 0(t0)
    li t1, 11
    sw t1, 8(t0)
    lw t2, 8(t0)
    check t2, 11
    lw t2, 12(t0)
    check t2, 10
#if __riscv_xlen == 64
2:
    lwu t2, 4(t0)
    bnez t2, 2b
#endif
    passed
