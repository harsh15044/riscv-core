    .option norelax
    .section .text, "ax", @progbits
    .balign 4
    .globl main
    .type main, @function
main:
    li t0, 17
    li t1, 25
    add t2, t0, t1
    li t3, 42
    bne t2, t3, fail
    li a0, 0
    ret
fail:
    li a0, 1
    ret
    .size main, .-main
