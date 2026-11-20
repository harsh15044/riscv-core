#include "demo_io.h"

int main(void)
{
    uint32_t a = 252, b = 198;
    while (b != 0) {
        uint32_t remainder = a % b;
        a = b;
        b = remainder;
    }
    if (a != 18)
        return 1;
    show_result("gcd(252,198)", (int)a);
    return 0;
}
