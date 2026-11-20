    .option norelax
    .section .text.init, "ax", @progbits
    .balign 4
    .globl _start
    .type _start, @function
_start:
    # Prepare the stack and clear .bss on every run, including a CPU-only reset.
    la sp, __stack_top
    la t0, __bss_start
    la t1, __bss_end
1:
    bgeu t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    call main

    # main returns 0 for PASS, or a positive failure code up to 0x7fffffff.
#if __riscv_xlen == 64
    slli a0, a0, 32
    srai a0, a0, 32
#endif
    bltz a0, 4f
    slli t1, a0, 1
    ori t1, t1, 1
    j 5f
4:
    li t1, -1                  # a negative return is a failure too.
5:
    la t0, __tohost
    sw t1, 0(t0)
6:
    j 6b                       # completion stops the core; never fall into data.
    .size _start, .-_start
