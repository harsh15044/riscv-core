#include "print.h"
extern int board_rv64(void);
int main(void) {
    int code = board_rv64();
    print_str(code ? "rv64 FAIL\n" : "rv64 PASS\n");
    return code;
}
