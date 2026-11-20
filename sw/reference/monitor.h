#if __riscv_xlen == 64
#define SLOT 8
#define STORE sd
#else
#define SLOT 4
#define STORE sw
#endif

    .macro save reg, index
    STORE \reg, (\index * SLOT)(t6)
    .endm

    .macro finish_reference
    .globl reference_checkpoint
reference_checkpoint:
    auipc s11, 0               # both models expose the labelled checkpoint PC.
    li a7, 11
    li a0, 64                  # Ripes prints '@'; our CPU halts at this ECALL.
    ecall

    # Reference-only tail: read actual signature bytes and print them as hex.
    # It changes scratch/argument registers only; s0-s11 and memory stay unchanged.
    la t0, reference_signature
    li t1, 256
1:
    lbu t2, 0(t0)
    srli t3, t2, 4
    li t4, 10
    bltu t3, t4, 2f
    addi t3, t3, 39
2:
    addi a0, t3, 48
    ecall
    andi t3, t2, 15
    bltu t3, t4, 3f
    addi t3, t3, 39
3:
    addi a0, t3, 48
    ecall
    addi t0, t0, 1
    addi t1, t1, -1
    bnez t1, 1b
    li a0, 10
    ecall
    li a7, 10
    ecall
4:
    j 4b
    .endm

    .section .data,"aw",@progbits
    .balign 16
    .globl reference_signature
reference_signature:
    .fill 256, 1, 0xa5
    .section .text,"ax",@progbits
    .balign 4
    .globl main
main:
    la t6, reference_signature
