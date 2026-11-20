#include "demo_io.h"

static const uint32_t seed[8] = {9, 1, 7, 3, 8, 2, 5, 4};
static const uint32_t expected[8] = {1, 2, 3, 4, 5, 7, 8, 9};
static volatile uint32_t values[8];

int main(void)
{
    //Rebuild the working array after every reset; RAM itself is retained.
    for (unsigned int i = 0; i < 8; ++i)
        values[i] = seed[i];
    for (unsigned int end = 8; end > 1; --end)
        for (unsigned int i = 1; i < end; ++i)
            if (values[i - 1] > values[i]) {
                uint32_t temp = values[i - 1];
                values[i - 1] = values[i];
                values[i] = temp;
            }
    uint32_t checksum = 0;
    for (unsigned int i = 0; i < 8; ++i) {
        if (values[i] != expected[i])
            return 1;
        checksum += (i + 1) * values[i];
    }
    show_result("sorted checksum", (int)checksum);
    return checksum == 225 ? 0 : 2;
}
