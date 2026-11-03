# Module interfaces

## ALU — module name: alu

The ALU is combinational: its output depends on its current inputs.
It has no clock or reset input.

Parameter:
- XLEN: register/data width; supported values are 32 and 64.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| a | Input | XLEN | First operand |
| b | Input | XLEN | Second operand |
| alu_op | Input | 4 | Selects the operation |
| is_word | Input | 1 | Selects RV64 32-bit word operation |
| y | Output | XLEN | Result |

Operations:
ADD, SUB, SLL, SLT, SLTU, XOR, SRL, SRA, OR, AND, PASS_B.

PASS_B copies operand b to the output.

For normal operations, shifts use the lowest 5 bits of b in RV32
and the lowest 6 bits in RV64.

For RV64 word operations, ADD, SUB, SLL, SRL and SRA operate on
32-bit operands and sign-extend the 32-bit result to 64 bits.
Word shifts use the lowest 5 bits of b.

is_word is ignored when XLEN is 32.

Operation encodings (`alu_op`, four bits):

| ADD | SUB | SLL | SLT | SLTU | XOR | SRL | SRA | OR | AND | PASS_B |
|---|---|---|---|---|---|---|---|---|---|---|
| 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 |

Codes 11–15 return zero. RV64 word mode also returns zero for operations other than
ADD, SUB, SLL, SRL and SRA; the decoder must not request those combinations.
