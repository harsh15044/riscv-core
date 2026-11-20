#ifndef PROJECT_RISCV_TEST_H
#define PROJECT_RISCV_TEST_H

/* Startup/completion adapter only. Instruction tests and their expected values are upstream. */
#define RVTEST_RV32U
#define RVTEST_RV64U
#define TESTNUM gp
#define RVTEST_CODE_BEGIN .section .text.init,"ax",@progbits; .balign 4; .globl _start; _start: li TESTNUM, 1;
#define RVTEST_CODE_END li TESTNUM, 1; RVTEST_FAIL
#define RVTEST_PASS fence; li gp, 1; la t5, __tohost; sw gp, 0(t5); 1: j 1b;
#define RVTEST_FAIL bnez gp, 9f; li gp, 1; 9: fence; slli gp, gp, 1; ori gp, gp, 1; la t5, __tohost; sw gp, 0(t5); 1: j 1b;
#define RVTEST_DATA_BEGIN .section .data,"aw",@progbits; .balign 16;
#define RVTEST_DATA_END

#endif
