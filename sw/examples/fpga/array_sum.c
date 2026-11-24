#include "print.h"
extern int campaign_array_sum(void);
int main(void) {
    int code = campaign_array_sum();
    print_str(code ? "array_sum FAIL\n" : "array_sum PASS\n");
    return code;
}
