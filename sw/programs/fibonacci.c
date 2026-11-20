#include "demo_io.h"

int main(void)
{
    uint32_t a = 0, b = 1;
    for (unsigned int i = 0; i < 20; ++i) {
        uint32_t next = a + b;
        a = b;
        b = next;
    }
    if (a != 6765)
        return 1;
    show_result("fibonacci(20)", (int)a);
    return 0;
}
