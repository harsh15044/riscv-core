#ifndef PRINT_H
#define PRINT_H

#include <stdint.h>

void uart_putc(char ch);
void print_str(const char *text);
void print_hex(uintptr_t value);
#ifdef __riscv_muldiv
void print_dec(int value);
#endif

#endif
