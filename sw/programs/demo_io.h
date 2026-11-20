#ifndef DEMO_IO_H
#define DEMO_IO_H

#include <stdint.h>
#ifdef HOST_TEST
#include <stdio.h>
static inline void print_str(const char *text) { fputs(text, stdout); }
static inline void uart_putc(char ch) { putchar(ch); }
static inline void print_dec(int value) { printf("%d", value); }
#else
#include "print.h"
#endif

static inline void show_result(const char *name, int value)
{
    print_str(name);
    print_str(": ");
    print_dec(value);
    uart_putc('\n');
}
#endif
