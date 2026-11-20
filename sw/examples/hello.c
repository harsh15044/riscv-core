#include "print.h"

int main(void)
{
    print_str("Hello from RISC-V\n");
    print_hex(42);
    uart_putc('\n');
    return 0;
}
