#include <stdint.h>
#include "mmio.h"
#include "print.h"

#if __riscv_xlen != 64 || !defined(__riscv_muldiv)
#error "Build this demo with --xlen 64 --isa im"
#endif

int board_hazards(void);
int board_branches(void);
int board_rv64(void);
int board_m(void);

static volatile uint32_t initial_value = 7;
static volatile uint32_t zero_value;
static volatile uint32_t work[4];
static const uint32_t seed[4] = {3, 5, 7, 9};

__attribute__((noinline)) static uint32_t stack_sum(uint32_t first)
{
    volatile uint32_t local[4];
    uint32_t total = 0;
    for (unsigned int i = 0; i < 4; ++i) {
        local[i] = first + i;
        total += local[i];
    }
    return total;
}

static int memory_check(void)
{
    //startup clears .bss; initialized data remains changed after a CPU reset.
    if (zero_value != 0)
        return 1;
    if (initial_value != 7 && initial_value != 99)
        return 2;

    initial_value = 7;
    for (unsigned int i = 0; i < 4; ++i)
        work[i] = seed[i];
    if (stack_sum(initial_value) != 34 || work[0] != 3 || work[3] != 9)
        return 3;

    //leave both regions changed so the second run checks the reset policy.
    initial_value = 99;
    zero_value = 123;
    work[3] = 0;
    return 0;
}

static int report(const char *name, int code)
{
    print_str(name);
    if (code != 0) {
        print_str(" FAIL ");
        print_hex((uintptr_t)code);
        uart_putc('\n');
    } else {
        print_str(" OK\n");
    }
    return code;
}

int main(void)
{
    int code;
    print_str("RV64IM demo\n");
    if ((code = report("Memory", memory_check())) != 0)
        return code;
    if ((code = report("Hazards", board_hazards())) != 0)
        return 0x20 + code;
    if ((code = report("Branches", board_branches())) != 0)
        return 0x40 + code;
    if ((code = report("RV64", board_rv64())) != 0)
        return 0x60 + code;
    if ((code = report("M", board_m())) != 0)
        return 0x80 + code;

    //sample switches once per run and display them on the four ordinary LEDs.
    uint32_t switches = SWITCHES;
    LEDS = switches;
    if (report("IO", LEDS != (switches & 15u)) != 0)
        return 0xc1;
    print_str("ALL PASS\n");
    return 0; //startup reports PASS; the RGB LED waits for the last UART byte.
}
