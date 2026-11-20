#include "demo_io.h"

int main(void)
{
    uint32_t result = 1;
    for (uint32_t i = 2; i <= 10; ++i)
        result *= i;
    if (result != 3628800)
        return 1;
    show_result("factorial(10)", (int)result);
    return 0;
}
