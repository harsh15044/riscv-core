# Each sample emits one instruction and its expected immediate.
# The rv64 flag marks OP-IMM-32 cases, which must return zero in RV32.
.option norvc
.option norelax
.section .text
.globl _start

.macro sample name, expected, rv64, code:vararg
\name:
    \code
    .pushsection .rodata
    .balign 8
    .dword \expected
    .dword \rv64
    .popsection
.endm

_start:
    sample i_zero,       0, 0, addi x5, x6, 0
    sample i_positive,   8, 0, addi x5, x6, 8
    sample i_negative,  -8, 0, addi x5, x6, -8
    sample i_max,     2047, 0, addi x5, x6, 2047
    sample i_min,    -2048, 0, addi x5, x6, -2048
    sample i_pattern1, 341, 0, addi x5, x6, 341
    sample i_pattern2, 682, 0, addi x5, x6, 682
    sample load_positive, 8, 0, lw x5, 8(x6)
    sample load_negative,-8, 0, lw x5, -8(x6)
    sample jalr_positive, 8, 0, jalr x5, 8(x6)
    sample jalr_negative,-8, 0, jalr x5, -8(x6)
    sample i_slli,       31, 0, slli x5, x6, 31
    sample i_srli,       63, 0, srli x5, x6, 63
    # SRAI retains its function bits in the raw I-format immediate.
    sample i_srai,     1055, 0, srai x5, x6, 31

    sample s_zero,       0, 0, sw x5, 0(x6)
    sample s_positive,  12, 0, sw x5, 12(x6)
    sample s_negative, -12, 0, sw x5, -12(x6)
    sample s_max,     2047, 0, sw x5, 2047(x6)
    sample s_min,    -2048, 0, sw x5, -2048(x6)

    sample b_zero,       0, 0, beq x5, x6, .
    sample b_forward,    8, 0, beq x5, x6, .+8
    sample b_backward,  -8, 0, beq x5, x6, .-8
    sample b_max,     4094, 0, beq x5, x6, .+4094
    sample b_min,    -4096, 0, beq x5, x6, .-4096

    sample lui_zero,       0, 0, lui x5, 0
    sample lui_positive, 0x12345000, 0, lui x5, 0x12345
    sample lui_negative,-2147483648, 0, lui x5, 0x80000
    sample lui_all_ones, -4096, 0, lui x5, 0xfffff
    sample auipc_positive, 0x12345000, 0, auipc x5, 0x12345
    sample auipc_negative,-2147483648, 0, auipc x5, 0x80000
    sample auipc_all_ones, -4096, 0, auipc x5, 0xfffff

    sample j_zero,          0, 0, jal x5, .
    sample j_forward,       8, 0, jal x5, .+8
    sample j_backward,     -8, 0, jal x5, .-8
    sample j_max,     1048574, 0, jal x5, .+1048574
    sample j_min,    -1048576, 0, jal x5, .-1048576

    sample w_positive,    8, 1, addiw x5, x6, 8
    sample w_negative,   -8, 1, addiw x5, x6, -8
    sample w_max,      2047, 1, addiw x5, x6, 2047
    sample w_min,     -2048, 1, addiw x5, x6, -2048
    sample w_slli,       31, 1, slliw x5, x6, 31
    sample w_srli,       31, 1, srliw x5, x6, 31
    sample w_srai,     1055, 1, sraiw x5, x6, 31

    # Walk each immediate bit to expose swapped or omitted fields.
    .irp bit,0,1,2,3,4,5,6,7,8,9,10
        sample i_bit_\bit, (1<<\bit), 0, addi x5, x6, (1<<\bit)
        sample s_bit_\bit, (1<<\bit), 0, sw x5, (1<<\bit)(x6)
        sample w_bit_\bit, (1<<\bit), 1, addiw x5, x6, (1<<\bit)
    .endr
    .irp bit,1,2,3,4,5,6,7,8,9,10,11
        sample b_bit_\bit, (1<<\bit), 0, beq x5, x6, .+(1<<\bit)
    .endr
    .irp bit,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19
        sample j_bit_\bit, (1<<\bit), 0, jal x5, .+(1<<\bit)
    .endr
    .irp bit,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18
        sample u_bit_\bit, (1<<(\bit+12)), 0, lui x5, (1<<\bit)
    .endr
