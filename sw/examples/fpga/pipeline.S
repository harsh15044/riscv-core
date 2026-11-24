    .option norelax
    .option norvc
#if __riscv_xlen == 64
#define STORE sd
#define LOAD ld
#else
#define STORE sw
#define LOAD lw
#endif
    .section .text, "ax", @progbits
    .balign 4
    .globl campaign_hazards
campaign_hazards:
    addi sp, sp, -32
    li a0, 1
    li t0, 7
    add t1, t0, t0
    add t2, t1, t0
    li t3, 21
    bne t2, t3, .Lhazard_fail
    li a0, 2
    li t0, 4
    addi t0, t0, 5
    add t1, t0, t0
    li t3, 18
    bne t1, t3, .Lhazard_fail
    li a0, 3
    li t0, 21
    STORE t0, 0(sp)
    LOAD t1, 0(sp)
    add t2, t1, t1
    li t3, 42
    bne t2, t3, .Lhazard_fail
    li a0, 4
    LOAD t1, 0(sp)
    STORE t1, 8(sp)
    LOAD t2, 8(sp)
    bne t2, t0, .Lhazard_fail
    li a0, 5
    LOAD t1, 0(sp)
    beq t1, zero, .Lhazard_fail
    li a0, 6
    addi zero, zero, 1
    add t1, zero, zero
    bnez t1, .Lhazard_fail
    li a0, 0
.Lhazard_fail:
    addi sp, sp, 32
    ret

    .globl campaign_branches
campaign_branches:
    addi sp, sp, -32
    li t0, 9
    STORE t0, 0(sp)
    li t4, 0
    li a0, 1
    beq zero, zero, .Lbranch_target
    STORE zero, 0(sp)
    li t4, 1
.Lbranch_target:
    LOAD t1, 0(sp)
    bne t1, t0, .Lbranch_fail
    bnez t4, .Lbranch_fail
    li a0, 2
    jal t6, .Ljump_target
.Ljump_link:
    STORE zero, 0(sp)
    li t4, 2
.Ljump_target:
    la t0, .Ljump_link
    bne t6, t0, .Lbranch_fail
    li a0, 3
    la t0, .Lindirect_target
    ori t0, t0, 1
    jalr t6, 0(t0)
.Lindirect_link:
    STORE zero, 0(sp)
    li t4, 3
.Lindirect_target:
    la t0, .Lindirect_link
    bne t6, t0, .Lbranch_fail
    LOAD t1, 0(sp)
    li t0, 9
    bne t1, t0, .Lbranch_fail
    bnez t4, .Lbranch_fail
    li a0, 4
    li t0, 3
    li t1, 0
.Lloop:
    add t1, t1, t0
    addi t0, t0, -1
    bnez t0, .Lloop
    li t0, 6
    bne t1, t0, .Lbranch_fail
    li a0, 5
    li t0, -1
    li t1, 1
    bge t0, t1, .Lbranch_fail
    bltu t0, t1, .Lbranch_fail
    blt t1, t0, .Lbranch_fail
    bgeu t1, t0, .Lbranch_fail
    li a0, 0
.Lbranch_fail:
    addi sp, sp, 32
    ret
