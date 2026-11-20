#include "mmio.h"
#include "print.h"

void uart_putc(char ch)
{
    //wait before writing; a write while UART is busy would be refused.
    while (UART_STATUS & 1u) {
    }
    UART_TX = (unsigned char)ch;
}

void print_str(const char *text)
{
    while (*text != '\0')
        uart_putc(*text++);
}

void print_hex(uintptr_t value)
{
    //print a fixed-width value, including leading zeros and the 0x prefix.
    static const char digits[] = "0123456789ABCDEF";
    print_str("0x");
    for (int shift = (int)(sizeof(value) * 8) - 4; shift >= 0; shift -= 4)
        uart_putc(digits[(value >> shift) & 15u]);
}

#ifdef __riscv_muldiv
void print_dec(int value)
{
    char digits[10];
    unsigned int count = 0;
    unsigned int magnitude = (unsigned int)value;
    if (value < 0) {
        uart_putc('-');
        magnitude = 0u - magnitude; //unsigned subtraction also handles INT_MIN.
    }
    do {
        digits[count++] = (char)('0' + magnitude % 10u);
        magnitude /= 10u;
    } while (magnitude != 0);
    while (count != 0)
        uart_putc(digits[--count]);
}
#endif
