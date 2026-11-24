    .option norelax
    .option norvc
    .section .text, "ax", @progbits
    .balign 4
    .macro check op, left, right, answer, number
    li a0, \number
    li t0, \left
    li t1, \right
    \op t2, t0, t1
    li t3, \answer
    bne t2, t3, .Lalu_fail
    .endm

    .globl campaign_alu
campaign_alu:
    check add, 17, 25, 42, 1
    check add, -1, 1, 0, 2
    check sub, 7, 20, -13, 3
    check sub, -7, -20, 13, 4
    check and, 0x5a, 0x3c, 0x18, 5
    check or,  0x5a, 0x3c, 0x7e, 6
    check xor, 0x5a, 0x3c, 0x66, 7
    check slt, -1, 1, 1, 8
    check slt, 1, -1, 0, 9
    check sltu, -1, 1, 0, 10
    check sltu, 1, -1, 1, 11
    check sll, 1, 7, 128, 12
    check srl, 128, 7, 1, 13
    check sra, -128, 7, -1, 14
    check sll, 9, __riscv_xlen, 9, 15
    check srl, 9, __riscv_xlen, 9, 16
    check sra, -9, __riscv_xlen, -9, 17
    check sll, 1, (__riscv_xlen - 1), (1 << (__riscv_xlen - 1)), 18
    check srl, -1, (__riscv_xlen - 1), 1, 19
    check slt, -9, -9, 0, 20
    check sltu, 9, 9, 0, 21
    li a0, 22
    addi zero, zero, 1
    bne zero, zero, .Lalu_fail
    li a0, 0
.Lalu_fail:
    ret
