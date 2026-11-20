#include "demo_io.h"

int main(void)
{
    uint32_t count = 0, sum = 0;
    for (uint32_t value = 2; value <= 100; ++value) {
        unsigned int prime = 1;
        for (uint32_t divisor = 2; divisor * divisor <= value; ++divisor)
            if (value % divisor == 0) {
                prime = 0;
                break;
            }
        if (prime) {
            ++count;
            sum += value;
        }
    }
    if (count != 25 || sum != 1060)
        return 1;
    show_result("prime sum", (int)sum);
    return 0;
}
