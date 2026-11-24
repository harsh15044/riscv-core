#include "print.h"
extern int campaign_lanes(void);
int main(void) {
    int code = campaign_lanes();
    print_str(code ? "lanes FAIL\n" : "lanes PASS\n");
    return code;
}
