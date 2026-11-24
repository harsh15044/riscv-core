    .option norelax
    .option norvc
    .section .text, "ax", @progbits
    .balign 4
    #Labels bound the measured retirement window; no UART or startup inside it.
    .globl campaign_array_sum, array_sum_begin, array_sum_end
campaign_array_sum:
array_sum_begin:
    la t0, values
    li t1, 64
    li t2, 0
.Lsum_loop:
    lw t3, 0(t0)
    add t2, t2, t3
    addi t0, t0, 4
    addi t1, t1, -1
    bnez t1, .Lsum_loop
    li a0, 1
    li t4, 2080
array_sum_end:
    bne t2, t4, .Lsum_return
    li a0, 0
.Lsum_return:
    ret

    .globl campaign_dot_product, dot_product_begin, dot_product_end
campaign_dot_product:
dot_product_begin:
    la t0, values
    la t1, reverse_values
    li t2, 64
    li t3, 0
.Ldot_loop:
    lw t4, 0(t0)
    lw t5, 0(t1)
    mul t6, t4, t5
    add t3, t3, t6
    addi t0, t0, 4
    addi t1, t1, 4
    addi t2, t2, -1
    bnez t2, .Ldot_loop
    li a0, 1
    li t4, 45760
dot_product_end:
    bne t3, t4, .Ldot_return
    li a0, 0
.Ldot_return:
    ret

    .globl campaign_division, division_begin, division_end
campaign_division:
division_begin:
    li t0, 1000
    li t1, 3
    li t2, 64
    li t3, 0
.Ldivision_loop:
    div t4, t0, t1
    rem t5, t0, t1
    add t3, t3, t4
    add t3, t3, t5
    addi t0, t0, 1
    addi t2, t2, -1
    bnez t2, .Ldivision_loop
    li a0, 1
    li t4, 22048
division_end:
    bne t3, t4, .Ldivision_return
    li a0, 0
.Ldivision_return:
    ret

    .section .rodata, "a", @progbits
    .balign 8
values:
    .word 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16
    .word 17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32
    .word 33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48
    .word 49,50,51,52,53,54,55,56,57,58,59,60,61,62,63,64
reverse_values:
    .word 64,63,62,61,60,59,58,57,56,55,54,53,52,51,50,49
    .word 48,47,46,45,44,43,42,41,40,39,38,37,36,35,34,33
    .word 32,31,30,29,28,27,26,25,24,23,22,21,20,19,18,17
    .word 16,15,14,13,12,11,10,9,8,7,6,5,4,3,2,1
