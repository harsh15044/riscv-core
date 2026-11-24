    .option norelax
    .option norvc
    .section .text, "ax", @progbits
    .balign 4
#if __riscv_xlen == 64
#define MINIMUM 0x8000000000000000
#define HALF_UNSIGNED 0x7fffffffffffffff
#define UNSIGNED_REM 1
#else
#define MINIMUM 0x80000000
#define HALF_UNSIGNED 0x7fffffff
#define UNSIGNED_REM 3
#endif
    .macro check op, left, right, answer, number
    li a0, \number
    li t0, \left
    li t1, \right
    \op t2, t0, t1
    li t3, \answer
    bne t2, t3, .Lm_fail
    .endm
    .globl campaign_m
campaign_m:
    check mul, -195, 3, -585, 1
    check mulh, -1, 2, -1, 2
    check mulhsu, -2, -1, -2, 3
    check mulhu, -1, 2, 1, 4
    check div, -195, 3, -65, 5
    check divu, -1, 2, HALF_UNSIGNED, 6
    check rem, -195, 7, -6, 7
    check remu, -1, 7, UNSIGNED_REM, 8
    check div, 11, 0, -1, 9
    check divu, 11, 0, -1, 10
    check rem, 11, 0, 11, 11
    check remu, 11, 0, 11, 12
    check div, MINIMUM, -1, MINIMUM, 13
    check rem, MINIMUM, -1, 0, 14
    check div, 0, 7, 0, 15
    check div, 195, -7, -27, 16
    check rem, 195, -7, 6, 17
    check div, -195, -7, 27, 18
    check rem, -195, -7, -6, 19
    check mul, 0, -1, 0, 20
#if __riscv_xlen == 64
    check mulw, 0x1234567880000000, 1, -2147483648, 21
    check divw, 0x1234567880000000, 0xabcdef01ffffffff, -2147483648, 22
    check remw, 0x1234567880000000, 0xabcdef01ffffffff, 0, 23
    check divuw, 0x12345678ffffffff, 0xabcdef0100000002, 2147483647, 24
    check remuw, 0x12345678ffffffff, 0xabcdef0100000002, 1, 25
    check divw, 0x11111111ffffff3d, 0x2222222200000003, -65, 26
    check remw, 0x11111111ffffff3d, 0x2222222200000007, -6, 27
    check divw, 5, 0, -1, 28
    check divuw, 5, 0, -1, 29
    check remw, 0x1234567880000000, 0, -2147483648, 30
    check remuw, 0x12345678ffffffff, 0, -1, 31
#endif
    li a0, 32
    li t0, 7
    li t1, 9
    mul t2, t0, t1
    addi t3, t2, 1
    li t4, 64
    bne t3, t4, .Lm_fail
    div t2, t3, t0
    rem t3, t2, t0
    li t4, 2
    bne t3, t4, .Lm_fail
    li a0, 0
.Lm_fail:
    ret
