#include "demo_io.h"

static volatile uint32_t initialized = 7;
static volatile uint32_t cleared;
static volatile uint32_t work[4];
static const uint32_t seed[4] = {2, 4, 6, 8};

int main(void)
{
    if (cleared != 0 || (initialized != 7 && initialized != 99))
        return 1;
    initialized = 7;
    uint32_t sum = 0;
    for (unsigned int i = 0; i < 4; ++i) {
        work[i] = seed[i];
        sum += work[i];
    }
    if (sum != 20 || initialized != 7)
        return 2;
    initialized = 99;
    cleared = 123;
    show_result("reset sum", (int)sum);
    return 0;
}
