#include <stdint.h>
#include "print.h"

static volatile uint32_t initial_value = 7;
static volatile uint32_t zero_value;
static volatile uint32_t work[4];
static const uint32_t seed[4] = {3, 5, 7, 9};

__attribute__((noinline)) static uint32_t sum(uint32_t first)
{
    volatile uint32_t local[4]; //force real stack reads and writes.
    uint32_t total = 0;
    for (unsigned int i = 0; i < 4; ++i) {
        local[i] = first + i;
        total += local[i];
    }
    return total;
}

int main(void)
{
    if (zero_value != 0)
        return 1;
    //initial_value is loaded as 7 once, then deliberately retained as 99 on reset.
    if (initial_value != 7 && initial_value != 99)
        return 2;
    initial_value = 7; //rebuild mutable .data explicitly for a repeat run.
    for (unsigned int i = 0; i < 4; ++i)
        work[i] = seed[i];
    if (sum(initial_value) != 34 || work[3] != 9)
        return 3;
    initial_value = 99;
    zero_value = 123; //startup must clear this .bss variable before the next run.
    print_str("memory/stack OK\n");
    return 0;
}
