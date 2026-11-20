    .section .text.init,"ax",@progbits
    .balign 4
    .globl _start
_start:
    lui t0, 0x80000
#if __riscv_xlen == 64
    slli t0, t0, 32
    srli t0, t0, 32
#endif
    li t1, 0x12345678
    sw t1, 0(t0)
    lw t2, 0(t0)
    bne t1, t2, fail
#if __riscv_xlen == 64
    lui t3, 0x80000             # a different, unmapped sign-extended address.
    lw t2, 0(t3)
    bnez t2, fail
    sw zero, 0(t3)
    lw t2, 0(t0)
    bne t1, t2, fail
#endif
    li t1, 1
    j finish
fail:
    li t1, 3
finish:
    la t0, __tohost
    sw t1, 0(t0)
1:
    j 1b
