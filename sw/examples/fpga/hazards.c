#include "print.h"
extern int campaign_hazards(void);
int main(void) {
    int code = campaign_hazards();
    print_str(code ? "hazards FAIL\n" : "hazards PASS\n");
    return code;
}
