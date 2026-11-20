#include "print.h"

#ifndef __riscv_muldiv
#error "This example needs --isa im"
#endif

static volatile int dividend = -195;
static volatile int divisor = 3;

int main(void)
{
    int a = dividend, b = divisor;
    int product = a * b, quotient = a / b, remainder = a % b;
    if (product != -585 || quotient != -65 || remainder != 0)
        return 1;
    print_str("mul/div/rem OK: ");
    print_dec(quotient);
    uart_putc('\n');
    print_dec(0);
    uart_putc(' ');
    print_dec(2147483647);
    uart_putc(' ');
    print_dec(-2147483647 - 1);
    uart_putc('\n');
    return 0;
}
