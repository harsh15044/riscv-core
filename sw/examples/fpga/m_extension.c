#include "print.h"
extern int campaign_m(void);
int main(void) {
    int code = campaign_m();
    print_str(code ? "m_extension FAIL\n" : "m_extension PASS\n");
    return code;
}
