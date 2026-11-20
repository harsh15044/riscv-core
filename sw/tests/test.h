    .macro check reg, value
    li t4, \value
    bne \reg, t4, fail
    .endm
    .macro passed
    li a0, 0
    ret
fail:
    li a0, 1
    ret
    .endm
    .section .data,"aw",@progbits
    .balign 16
buffer:
    .space 64
    .section .text,"ax",@progbits
    .balign 4
    .globl main
main:
