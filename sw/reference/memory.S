#include "monitor.h"
#ifdef UNSIGNED_LOADS
#define LOAD_BYTE lbu
#define LOAD_HALF lhu
#if __riscv_xlen == 64
#define LOAD_WORD lwu
#else
#define LOAD_WORD lw
#endif
#else
#define LOAD_BYTE lb
#define LOAD_HALF lh
#define LOAD_WORD lw
#endif
    # Exercise every naturally aligned lane; keep gaps poisoned to expose bad masks.
    addi t0, t6, 192
    mv t3, t6
    li t1, (__riscv_xlen / 8)
    li t2, 128
1:
    sb t2, 0(t0)
    LOAD_BYTE s0, 0(t0)
    STORE s0, 0(t3)
    addi t0, t0, 1
    addi t3, t3, SLOT
    addi t2, t2, 1
    addi t1, t1, -1
    bnez t1, 1b

    addi t0, t6, 208
    addi t3, t6, 64
    li t1, (__riscv_xlen / 16)
    li t2, 0x8001
2:
    sh t2, 0(t0)
    LOAD_HALF s1, 0(t0)
    STORE s1, 0(t3)
    addi t0, t0, 2
    addi t3, t3, SLOT
    addi t2, t2, 1
    addi t1, t1, -1
    bnez t1, 2b

    addi t0, t6, 224
    addi t3, t6, 96
    li t1, (__riscv_xlen / 32)
    li t2, 0x80000001
3:
    sw t2, 0(t0)
    LOAD_WORD s2, 0(t0)
    STORE s2, 0(t3)
    addi t0, t0, 4
    addi t3, t3, SLOT
    addi t2, t2, 1
    addi t1, t1, -1
    bnez t1, 3b
#if __riscv_xlen == 64
    li t2, 0x8877665544332211
    sd t2, 240(t6)
    ld s3, 240(t6)
    save s3, 14
#endif
    finish_reference
