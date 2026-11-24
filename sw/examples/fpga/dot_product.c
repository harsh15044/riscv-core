#include "print.h"
extern int campaign_dot_product(void);
int main(void) {
    int code = campaign_dot_product();
    print_str(code ? "dot_product FAIL\n" : "dot_product PASS\n");
    return code;
}
