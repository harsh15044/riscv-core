#include "demo_io.h"

static const int32_t left[9] = {1, 2, 3, 4, 5, 6, 7, 8, 9};
static const int32_t right[9] = {9, 8, 7, 6, 5, 4, 3, 2, 1};
static const int32_t expected[9] = {30, 24, 18, 84, 69, 54, 138, 114, 90};
static volatile int32_t product[9];

int main(void)
{
    int32_t total = 0;
    for (unsigned int row = 0; row < 3; ++row)
        for (unsigned int col = 0; col < 3; ++col) {
            int32_t value = 0;
            for (unsigned int k = 0; k < 3; ++k)
                value += left[row * 3 + k] * right[k * 3 + col];
            product[row * 3 + col] = value;
            if (value != expected[row * 3 + col])
                return 1;
            total += value;
        }
    show_result("matrix sum", total);
    return total == 621 ? 0 : 2;
}
