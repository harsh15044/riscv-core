#include "test.h"
    jal t0, 1f
link1:
    j fail
1:
    la t1, link1
    bne t0, t1, fail
    la t1, 2f
    ori t1, t1, 1
    jalr t0, 0(t1)
link2:
    j fail
2:
    la t1, link2
    bne t0, t1, fail
    passed
