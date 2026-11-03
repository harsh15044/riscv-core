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

## Immediate generator — module name: imm_gen

The immediate generator extracts an instruction's immediate value.
It is combinational and has no clock or reset.

Parameter:
- XLEN: supported values are 32 and 64.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| instr | Input | 32 | Complete instruction |
| imm | Output | XLEN | Extracted and sign-extended immediate |

The instruction opcode, instr[6:0], selects the immediate format.

Supported formats: I, S, B, U and J.

B-format and J-format outputs include the implicit zero lowest bit,
so they represent byte offsets.

U-format places twelve zeros below the encoded immediate, then
sign-extends that 32-bit value when XLEN is 64.

RV64 OP-IMM-32 instructions use I-format when XLEN is 64.

Unhandled opcodes produce zero. Instruction legality is checked
by the decoder.

The output is the immediate value or offset. Address calculations
are performed by other blocks.

Shift instructions return the complete I-format field, including function bits.
The ALU selects the low five or six bits for its shift amount.

## Branch unit — module name: branch_unit

The branch unit is combinational, with no clock or reset. `XLEN` is 32 or 64.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| a, b | Input | XLEN each | Register operands to compare |
| funct3 | Input | 3 | Branch condition from the instruction |
| is_branch | Input | 1 | Enables the branch condition |
| pc | Input | XLEN | Address of the branch instruction |
| imm | Input | XLEN | Sign-extended byte offset from the immediate generator |
| branch_taken | Output | 1 | Enabled branch condition is true |
| branch_target | Output | XLEN | `pc + imm`, truncated to XLEN bits |

`funct3` selects BEQ (000), BNE (001), BLT (100), BGE (101), BLTU (110),
or BGEU (111). BLT/BGE compare signed operands; BLTU/BGEU compare unsigned
operands. Reserved values 010/011 and `is_branch = 0` produce `branch_taken = 0`.
Instruction legality remains the decoder's responsibility.

`branch_target` is computed regardless of `branch_taken`; the core selects whether
to use it. The offset already includes the B-format low zero bit and must not be
shifted again. This unit does not implement JALR bit clearing or address validation.
