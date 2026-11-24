#include "print.h"
extern int campaign_branches(void);
int main(void) {
    int code = campaign_branches();
    print_str(code ? "branches FAIL\n" : "branches PASS\n");
    return code;
}
