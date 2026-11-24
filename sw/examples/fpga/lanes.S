    .option norelax
    .option norvc
    .section .text, "ax", @progbits
    .balign 4
    .globl campaign_lanes
campaign_lanes:
    addi sp, sp, -32
    li t0, 0x5a5a5a5a
    sw t0, 0(sp)
    sw t0, 4(sp)
    sw t0, 8(sp)
    sw t0, 12(sp)

    #write each byte, check signed/unsigned reads and all untouched neighbours.
    li a0, 1
    li t1, 0
.Lbyte:
    add t2, sp, t1
    li t3, 0x80
    sb t3, 0(t2)
    lb t4, 0(t2)
    li t5, -128
    bne t4, t5, .Llane_fail
    li t3, 0
.Lbyte_neighbours:
    add t4, sp, t3
    lbu t4, 0(t4)
    li t5, 0x5a
    bne t3, t1, .Lbyte_compare
    li t5, 0x80
.Lbyte_compare:
    bne t4, t5, .Llane_fail
    addi t3, t3, 1
    li t4, 16
    blt t3, t4, .Lbyte_neighbours
    li t3, 0x5a
    sb t3, 0(t2)
    addi t1, t1, 1
    li t3, 16
    blt t1, t3, .Lbyte

    #repeat for every naturally aligned halfword in the two/four memory words.
    li a0, 2
    li t1, 0
.Lhalf:
    add t2, sp, t1
    li t3, 0x8001
    sh t3, 0(t2)
    lhu t4, 0(t2)
    bne t4, t3, .Llane_fail
    lh t4, 0(t2)
    li t5, -32767
    bne t4, t5, .Llane_fail
    li t3, 0
.Lhalf_neighbours:
    add t4, sp, t3
    lbu t4, 0(t4)
    li t5, 0x5a
    sub t6, t3, t1
    bnez t6, .Lhalf_second
    li t5, 1
.Lhalf_second:
    li a1, 1
    bne t6, a1, .Lhalf_compare
    li t5, 0x80
.Lhalf_compare:
    bne t4, t5, .Llane_fail
    addi t3, t3, 1
    li t4, 16
    blt t3, t4, .Lhalf_neighbours
    li t3, 0x5a5a
    sh t3, 0(t2)
    addi t1, t1, 2
    li t3, 16
    blt t1, t3, .Lhalf

    #RV64 includes SW at byte offset4, in the upper half of an eight-byte word.
    li a0, 3
    li t1, 0
.Lword:
    add t2, sp, t1
    li t3, 0x80000001
    sw t3, 0(t2)
    lw t4, 0(t2)
    li t5, -2147483647
    bne t4, t5, .Llane_fail
#if __riscv_xlen == 64
    lwu t4, 0(t2)
    bne t4, t3, .Llane_fail
#endif
    li t3, 0
.Lword_neighbours:
    add t4, sp, t3
    lbu t4, 0(t4)
    li t5, 0x5a
    sub t6, t3, t1
    li a1, 4
    bgeu t6, a1, .Lword_compare
    li t5, 0
    bnez t6, .Lword_high
    li t5, 1
.Lword_high:
    li a1, 3
    bne t6, a1, .Lword_compare
    li t5, 0x80
.Lword_compare:
    bne t4, t5, .Llane_fail
    addi t3, t3, 1
    li t4, 16
    blt t3, t4, .Lword_neighbours
    sw t0, 0(t2)
    addi t1, t1, 4
    li t3, 16
    blt t1, t3, .Lword
#if __riscv_xlen == 64
    li a0, 4
    li t1, 0x1122334455667788
    sd t1, 0(sp)
    ld t2, 0(sp)
    bne t1, t2, .Llane_fail
    lw t2, 8(sp)
    bne t2, t0, .Llane_fail
    sw t0, 0(sp)
    sw t0, 4(sp)
    sd t1, 8(sp)
    ld t2, 8(sp)
    bne t1, t2, .Llane_fail
    lw t2, 0(sp)
    bne t2, t0, .Llane_fail
#endif
    li a0, 0
.Llane_fail:
    addi sp, sp, 32
    ret
