#include "print.h"
extern int campaign_alu(void);
int main(void) {
    int code = campaign_alu();
    print_str(code ? "alu FAIL\n" : "alu PASS\n");
    return code;
}
