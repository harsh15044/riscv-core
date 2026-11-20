    .option norelax
    .section .data, "aw", @progbits
    .balign 8
value:
    .word 7
    .word 0

    .section .text, "ax", @progbits
    .balign 4
    .globl main
    .type main, @function
main:
    la t0, value
    li t1, 7
    sw t1, 0(t0)                # rebuild the input on a reset-only rerun.
    lw t2, 0(t0)
    addi t2, t2, 3              # immediate load consumer exercises the stall.
    sw t2, 4(t0)
    lw t3, 4(t0)
    li t4, 10
    bne t3, t4, fail
    li a0, 0
    ret
fail:
    li a0, 2
    ret
    .size main, .-main
