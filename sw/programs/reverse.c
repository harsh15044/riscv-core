#include "demo_io.h"

static const char seed[] = "architecture";
static const char expected[] = "erutcetihcra";
static volatile char work[sizeof(seed)];

int main(void)
{
    unsigned int length = sizeof(seed) - 1;
    for (unsigned int i = 0; i <= length; ++i)
        work[i] = seed[i];
    for (unsigned int i = 0; i < length / 2; ++i) {
        char temp = work[i];
        work[i] = work[length - 1 - i];
        work[length - 1 - i] = temp;
    }
    print_str("reverse: ");
    for (unsigned int i = 0; i <= length; ++i) {
        if (work[i] != expected[i])
            return 1;
        if (i < length)
            uart_putc(work[i]);
    }
    uart_putc('\n');
    return 0;
}
