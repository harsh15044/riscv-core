#if __riscv_xlen != 64 || !defined(__riscv_muldiv)
#error "Build these checks with --xlen 64 --isa im"
#endif
    .option norelax
    .option norvc
    .section .text, "ax", @progbits
    .balign 4

    #leaf functions use caller-saved registers and return 0 or a local check number.
    .macro expect reg, value, fail
    li t5, \value
    bne \reg, t5, \fail
    .endm

    .globl board_hazards
    .type board_hazards, @function
board_hazards:
    addi sp, sp, -16
    li a0, 1
    li t0, 7
.Lforward_pair:
    add t1, t0, t0
    add t2, t1, t0
    expect t2, 21, .Lhazard_fail

    #the newest write to t0 must win over an older value still in the pipeline.
    li a0, 2
    li t0, 4
    addi t0, t0, 5
    add t1, t0, t0
    expect t1, 18, .Lhazard_fail

    li a0, 3
    li t0, 21
    sd t0, 0(sp)
.Lload_use_pair:
    ld t1, 0(sp)
    add t2, t1, t1
    expect t2, 42, .Lhazard_fail

    #a loaded value must also reach a following store and branch.
    li a0, 4
    ld t1, 0(sp)
    sd t1, 8(sp)
    ld t2, 8(sp)
    expect t2, 21, .Lhazard_fail
    li a0, 5
    ld t1, 0(sp)
    beq t1, zero, .Lhazard_fail

    li a0, 6
    addi zero, zero, 1
    add t1, zero, zero
    bne t1, zero, .Lhazard_fail
    li a0, 0
.Lhazard_fail:
    addi sp, sp, 16
    ret
    .size board_hazards, .-board_hazards

    .globl board_branches
    .type board_branches, @function
board_branches:
    addi sp, sp, -16
    li t0, 9
    sd t0, 0(sp)
    li t4, 0
    li a0, 1
    beq zero, zero, .Lbranch_target
    sd zero, 0(sp)                 #wrong-path writes must be discarded.
    addi t4, zero, 1
.Lbranch_target:
    ld t1, 0(sp)
    expect t1, 9, .Lbranch_fail
    bne t4, zero, .Lbranch_fail

    li a0, 2
    jal t6, .Ljump_target
.Ljump_link:
    sd zero, 0(sp)
    addi t4, zero, 2
.Ljump_target:
    la t0, .Ljump_link
    bne t6, t0, .Lbranch_fail

    li a0, 3
    la t0, .Lindirect_target
    ori t0, t0, 1                  #JALR must clear target bit0.
    jalr t6, 0(t0)
.Lindirect_link:
    sd zero, 0(sp)
    addi t4, zero, 3
.Lindirect_target:
    la t0, .Lindirect_link
    bne t6, t0, .Lbranch_fail
    ld t1, 0(sp)
    expect t1, 9, .Lbranch_fail
    bne t4, zero, .Lbranch_fail

    #the last loop branch is not taken; the three additions must total 6.
    li a0, 4
    li t0, 3
    li t1, 0
.Lloop:
    add t1, t1, t0
    addi t0, t0, -1
    bne t0, zero, .Lloop
    expect t1, 6, .Lbranch_fail
    li a0, 0
.Lbranch_fail:
    addi sp, sp, 16
    ret
    .size board_branches, .-board_branches

    .globl board_rv64
    .type board_rv64, @function
board_rv64:
    addi sp, sp, -16
    li a0, 1
    li t0, 0x1122334455667788
    sd t0, 0(sp)
    ld t1, 0(sp)
    bne t0, t1, .Lrv64_fail
    srli t2, t1, 32
    expect t2, 0x11223344, .Lrv64_fail

    li a0, 2
    li t0, 1
    slli t0, t0, 40
    addi t1, t0, 5
    sub t2, t1, t0
    expect t2, 5, .Lrv64_fail
    srli t2, t1, 40
    expect t2, 1, .Lrv64_fail

    #word arithmetic ignores upper bits and sign-extends the low32-bit result.
    li a0, 3
    li t0, 0x123456787fffffff
    addiw t1, t0, 1
    expect t1, -2147483648, .Lrv64_fail
    li t2, 1
    addw t1, t0, t2
    expect t1, -2147483648, .Lrv64_fail
    subw t1, zero, t2
    expect t1, -1, .Lrv64_fail

    li a0, 4
    slliw t1, t2, 31
    expect t1, -2147483648, .Lrv64_fail
    li t3, 31
    sllw t1, t2, t3
    expect t1, -2147483648, .Lrv64_fail
    li t3, 1
    srliw t4, t1, 1
    expect t4, 0x40000000, .Lrv64_fail
    srlw t4, t1, t3
    expect t4, 0x40000000, .Lrv64_fail
    sraiw t4, t1, 1
    expect t4, -1073741824, .Lrv64_fail
    sraw t4, t1, t3
    expect t4, -1073741824, .Lrv64_fail
    li a0, 0
.Lrv64_fail:
    addi sp, sp, 16
    ret
    .size board_rv64, .-board_rv64

    .macro mcheck op, left, right, answer, number
    li a0, \number
    li t0, \left
    li t1, \right
    \op t2, t0, t1
    expect t2, \answer, .Lm_fail
    .endm

    .globl board_m
    .type board_m, @function
board_m:
    #all eight full-width M operations with fixed, separately calculated answers.
    mcheck mul,    -195, 3, -585, 1
    mcheck mulh,   -1, 2, -1, 2
    mcheck mulhsu, -2, -1, -2, 3
    mcheck mulhu,  -1, 2, 1, 4
    mcheck div,    -195, 3, -65, 5
    mcheck divu,   -1, 2, 0x7fffffffffffffff, 6
    mcheck rem,    -195, 7, -6, 7
    mcheck remu,   -1, 7, 1, 8

    #division by zero returns all ones; remainder returns the dividend.
    mcheck div,   11, 0, -1, 9
    mcheck divu,  11, 0, -1, 10
    mcheck rem,   11, 0, 11, 11
    mcheck remu,  11, 0, 11, 12
    mcheck div,   0x8000000000000000, -1, 0x8000000000000000, 13
    mcheck rem,   0x8000000000000000, -1, 0, 14
    mcheck div,   0, 7, 0, 15

    #all five word forms; deliberately nonzero upper halves must be ignored.
    mcheck mulw,  0x1234567880000000, 1, -2147483648, 16
    mcheck divw,  0x1234567880000000, 0xabcdef01ffffffff, -2147483648, 17
    mcheck remw,  0x1234567880000000, 0xabcdef01ffffffff, 0, 18
    mcheck divuw, 0x12345678ffffffff, 0xabcdef0100000002, 2147483647, 19
    mcheck remuw, 0x12345678ffffffff, 0xabcdef0100000002, 1, 20
    mcheck divw,  0x11111111ffffff3d, 0x2222222200000003, -65, 21
    mcheck remw,  0x11111111ffffff3d, 0x2222222200000007, -6, 22
    mcheck divw,  5, 0, -1, 23
    mcheck divuw, 5, 0, -1, 24
    mcheck remw,  0x1234567880000000, 0, -2147483648, 25
    mcheck remuw, 0x12345678ffffffff, 0, -1, 26

    #dependent arithmetic and back-to-back M operations must see the newest result.
    li a0, 27
    li t0, 7
    li t1, 9
    mul t2, t0, t1
    addi t3, t2, 1
    expect t3, 64, .Lm_fail
    div t2, t3, t0
    rem t3, t2, t0
    expect t3, 2, .Lm_fail
    li a0, 0
.Lm_fail:
    ret
    .size board_m, .-board_m
