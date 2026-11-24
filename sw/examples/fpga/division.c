#include "print.h"
extern int campaign_division(void);
int main(void) {
    int code = campaign_division();
    print_str(code ? "division FAIL\n" : "division PASS\n");
    return code;
}
