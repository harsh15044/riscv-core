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

## Register file — module name: regfile

The register file holds 32 registers, x0 through x31, each XLEN bits wide.
It has two independent combinational read ports and one write port updated
on the rising edge of `clk`.

Parameter:

| Parameter | Default | Supported values | Meaning |
|---|---|---|---|
| XLEN | 32 | 32, 64 | Register and data width |
| WB_BYPASS | 0 | 0, 1 | 1 enables the write bypass described under Reads |

| Port | Direction | Width | Meaning |
|---|---|---|---|
| clk | Input | 1 | Clock; writes and reset occur on the rising edge |
| rst | Input | 1 | Synchronous, active-high reset |
| we | Input | 1 | Write enable for a valid register write |
| waddr | Input | 5 | Destination register number, 0–31 |
| wdata | Input | XLEN | Value to write |
| raddr1 | Input | 5 | First source register number, 0–31 |
| raddr2 | Input | 5 | Second source register number, 0–31 |
| rdata1 | Output | XLEN | Value selected by raddr1 |
| rdata2 | Output | XLEN | Value selected by raddr2 |

### Reset and writes

On a rising clock edge, `rst = 1` clears all stored registers to zero and
takes priority over a write. Otherwise, `we = 1` and `waddr != 0` write
`wdata` into the selected register. All other stored values are preserved.

x0 always reads zero, and writes to x0 are ignored.
Stored register contents before the first reset edge are unspecified.

### Reads

Reads do not wait for a clock edge. Each read port independently returns
zero for address x0, or the stored value of the addressed register otherwise.

With `WB_BYPASS = 0`, a read of the register being written returns its old
stored value before the write edge and the updated value after that edge.

### Write bypass (`WB_BYPASS = 1`)

Each read port independently returns `wdata` instead of the stored value when
`rst = 0`, `we = 1`, `waddr != 0` and `waddr` equals that port's read address.
The two ports are checked separately, so one port can be bypassed while the
other returns the stored value. Reads of x0 stay zero, and reset, `we = 0`
and writes to x0 never bypass. Bypassing changes only the values read; the
stored registers update exactly as without it. After the write edge both
settings return the same value.

This covers a producer in write-back while its consumer is in decode, which
the execute-stage forwarding paths cannot reach. `core_pipe` uses 1.
`core_single` must use 0: with 1, `addi x1,x1,1` would feed its own result
back to its own input through a combinational loop.

Since reset is synchronous, stored read values clear on the next rising
clock edge, rather than immediately when `rst` is asserted; x0 remains zero
throughout.

## Decoder — module name: decoder

The decoder translates a 32-bit instruction into controls for the datapath.
It is combinational and has no clock or reset. Parameter `XLEN` is 32 or 64, default 32.
`M_EXT=0` preserves base-I legality; `M_EXT=1` enables integer multiplication/division.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| instr | Input | 32 | Complete instruction |
| reg_write | Output | 1 | Instruction writes a destination register |
| uses_rs1, uses_rs2 | Output | 1 each | Instruction reads the corresponding source register |
| alu_a_sel | Output | 2 | First ALU operand: rs1 = 0, PC = 1, zero = 2 |
| alu_b_sel | Output | 1 | Second ALU operand: rs2 = 0, immediate = 1 |
| alu_op | Output | 4 | Existing ALU operation encoding |
| is_word | Output | 1 | RV64 32-bit ALU operation with sign-extended result |
| mem_read, mem_write | Output | 1 each | Load or store request |
| mem_size | Output | 2 | Byte = 0, halfword = 1, word = 2, doubleword = 3 |
| mem_unsigned | Output | 1 | Zero-extend a load instead of sign-extending |
| branch, jal, jalr | Output | 1 each | Conditional branch, PC-relative jump or register jump |
| wb_sel | Output | 1 | Writeback source: execution result = 0, loaded data = 1 |
| is_muldiv | Output | 1 | Always zero in this base-I implementation |
| halt | Output | 1 | Exact ECALL or EBREAK instruction |
| illegal | Output | 1 | Unsupported or invalid instruction encoding |

`rv_defs.vh` names these selections as `ALU_A_RS1/PC/ZERO`, `ALU_B_RS2/IMM`,
`MEM_BYTE/HALF/WORD/DOUBLE` and `WB_EXEC/MEM`.
The decoder supports RV32I instructions and RV64I additions. M instructions set illegal when
M_EXT=0; M_EXT=1 accepts all OP M rows and the five legal RV64 OP-32 M rows. CSRs, FENCE.I
and other unsupported encodings remain illegal. Reserved function fields are
checked, including five-bit RV32/word shifts and six-bit normal RV64 shifts.
FENCE (MISC-MEM funct3 = 000) is a no-op; its ordering fields, rs1 and rd are ignored.

Source-use flags describe instruction operands even when their register number is x0.
Similarly, `reg_write` remains asserted for a legal result-producing instruction with rd=x0;
the register file discards that write. Address fields come directly from the instruction.
Stores read both sources, branches compare both, and immediate arithmetic reads only rs1.
LUI uses zero/immediate/PASS_B; AUIPC uses PC/immediate/ADD. Branches and JAL select
PC/immediate/ADD; JALR and load/store addresses select rs1/immediate/ADD.
The branch unit performs comparisons separately. The core selects PC+4 as the execution
result for JAL/JALR before writeback; no third writeback source is needed.
`is_word` applies to RV64 ALU W instructions, not LW/LWU or SW.
`mem_unsigned` is zero except for LBU/LHU/LWU.

### Halt and illegal instructions

Only `0x00000073` (ECALL) and `0x00100073` (EBREAK) assert `halt`.
They have `illegal = 0` and no register write, memory request, redirect or source-register use.
Here they mean a project halt request; architectural traps, privilege transitions and system calls
are not implemented. `halt` is a decoded control, not a completion pulse or a simulation `$finish`.

During core integration, only a valid, surviving halt may stop execution. A single-cycle core
completes when that instruction retires. A pipelined core must preserve older instructions,
discard younger ones and complete when the halt retires; a wrong-path halt must do nothing.
ECALL/EBREAK alone indicate HALTED, not a passing program. Program results still need checking.
These execution-order requirements are not verified by the standalone decoder tests.

For an illegal encoding, every other output is reset to its inactive default: all enables/flags
zero, ALU A = rs1, ALU B = rs2, ALU operation = ADD, memory size = byte and writeback = execution.
These selector defaults have no architectural effect because all effect enables are off.
FENCE and halt instructions use the same defaults, with only `halt` asserted for ECALL/EBREAK.
The core should advance past an illegal instruction as a no-op and qualify its diagnostic with
instruction validity; squashed instructions must not publish an illegal diagnostic.
The flag does not request a trap or halt, and does not report misaligned/unmapped data accesses.
Those depend on the computed address and belong to later load/store and memory integration.

Encoding reference: [RISC-V RV32I](https://docs.riscv.org/reference/isa/unpriv/rv32.html)
and [RV64I](https://docs.riscv.org/reference/isa/unpriv/rv64.html).

## Load/store alignment — module name: lsu_align

The alignment block positions store bytes and extracts/extends load bytes.
It is combinational, with no clock or reset. Parameter `XLEN` is 32 or 64, default 32.
Let `B = XLEN/8`, the number of byte lanes in one memory bus word.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| addr_low | Input | 2 in RV32, 3 in RV64 | Lowest effective-address bits; starting byte lane |
| mem_read, mem_write | Input | 1 each | Load or store request |
| mem_size | Input | 2 | Existing byte/halfword/word/doubleword encoding, 0/1/2/3 |
| mem_unsigned | Input | 1 | Zero-extend a load; otherwise sign-extend |
| store_data | Input | XLEN | Original rs2 value, before lane positioning |
| mem_rdata | Input | XLEN | Complete aligned bus word returned by memory/MMIO |
| store_wdata | Output | XLEN | store_data shifted left by 8 * addr_low |
| store_mask | Output | B | One write-enable bit per byte lane |
| load_data | Output | XLEN | Selected bytes extended to the register width |
| access_error | Output | 1 | Current request has bad alignment, unsupported size or conflicting enables |

Lane 0 is bits [7:0] at the lowest address of the aligned word. For a valid store of N bytes,
mask bits addr_low through addr_low+N-1 are one. Memory updates only these bytes; unselected
store_wdata bytes may contain shifted source bits and must be ignored. For example, RV32 SB at
lane 2 with store_data=0xAA produces store_wdata=0x00AA0000 and store_mask=0100.

Loads shift the selected lane down once, then select 8/16/32/64 bits. Signed subword loads repeat
the selected value's sign bit; unsigned loads fill upper bits with zero. RV64 LW sign-extends bit 31,
while LWU zero-extends it. RV32 word loads and RV64 doubleword loads already fill XLEN.
mem_unsigned is ignored for stores and has no effect on a full-width load. Instruction legality
remains the decoder's responsibility; this block receives data-size controls, not instruction words.

Natural alignment requires byte/halfword/word/doubleword addresses to be multiples of 1/2/4/8.
Doubleword accesses are supported only in RV64. For these power-of-two sizes, natural alignment
and N<=B also keep the access inside one bus word; no cross-word split is performed.
With neither request asserted, every output is zero. A valid load has zero store outputs; a valid
store has zero load_data. Unsupported sizes, misalignment or simultaneous load/store requests
produce zero data/mask outputs and access_error=1. The error clears when the inputs change to an
idle or valid request; it is not a sticky register.

The core connects decoder controls, ALU address low bits and register-file rs2; memory supplies
the whole aligned read word. Keep the full address in the core/memory decoder for unsigned
full-XLEN region and boundary checks. DMEM/MMIO must use the same byte-lane convention and must
not pre-extract read data. Address-region validity and device permissions are outside this block.

The core must suppress bus requests when access_error or a region/device check fails, and qualify
all effects/diagnostics with instruction validity. It maintains a sticky access-error diagnostic
cleared by reset. Under the supported-access policy, a failed load writes zero to rd (unless x0),
while a failed store has no memory/MMIO effect. This is deterministic recovery, not an architectural
trap implementation. Those core/memory behaviors are not established by a standalone formatter test.

## Instruction memory — module name: imem

Instruction memory receives a byte address and returns one 32-bit instruction without waiting for a
clock edge. Instructions remain 32 bits wide in both RV32 and RV64.

| Parameter | Default | Meaning |
|---|---|---|
| XLEN | 32 | Address width, 32 or 64 |
| BASE_ADDR | 0 | XLEN-wide start address |
| DEPTH | 4096 | Number of 32-bit words; default capacity 16 KiB |
| INIT | "" | Optional hex image loaded once with readmemh |
| LOADER_EN | 0 | Enable the optional byte-write port |

| Port | Direction | Width | Meaning |
|---|---|---|---|
| addr | Input | XLEN | Full instruction byte address |
| instr | Output | 32 | Instruction word, or NOP for an invalid fetch address |
| clk | Input | 1 | Rising-edge loader write clock |
| loader_we | Input | 1 | Write one byte when LOADER_EN=1 |
| loader_addr | Input | XLEN | Absolute byte address for the loader write |
| loader_data | Input | 8 | Byte to write |

The module subtracts BASE_ADDR and selects word `(addr - BASE_ADDR)/4`. It checks the full unsigned
address range before narrowing the array index. Out-of-range or non-4-byte-aligned addresses return
NOP (0x00000013). With LOADER_EN=1, an in-range loader write replaces the addressed
byte on a rising edge; other bytes stay unchanged. Reads retain their existing timing.
With LOADER_EN=0, tie the loader inputs low. There is no reset input.

## Data memory — module name: dmem

Data memory receives a byte address and returns the complete aligned XLEN-wide word containing it.
Reads do not wait for a clock. Byte-enabled writes occur only on the rising edge.

| Parameter | Default | Meaning |
|---|---|---|
| XLEN | 32 | Address/data width, 32 or 64 |
| BASE_ADDR | 0x00010000 | XLEN-wide start address |
| DEPTH | 16384/(XLEN/8) | Number of bus words; default capacity 16 KiB |
| INIT | "" | Optional hex image loaded once with readmemh |

| Port | Direction | Width | Meaning |
|---|---|---|---|
| clk | Input | 1 | Rising-edge write clock |
| addr | Input | XLEN | Full data byte address |
| we | Input | 1 | Accepted store enable, supplied by the core |
| wdata | Input | XLEN | Lane-positioned store data from lsu_align |
| wmask | Input | XLEN/8 | One write enable per byte lane |
| rdata | Output | XLEN | Complete aligned read word; zero outside the memory region |

Let B=XLEN/8. The module selects word `(addr - BASE_ADDR)/B` after a full unsigned range check.
Every address in that word returns the same full word. For example, RV64 addresses 0x10000 through
0x10007 select the first word; lsu_align uses the low address bits to select load bytes. DMEM does
not extract loads or shift stores again. Mask bit 0 selects bits [7:0] at the word's lowest address.

On a rising edge with we=1 and an in-range address, only bytes with wmask=1 change; other bytes and
words survive. Zero mask or we=0 changes nothing. Reads of the word being written show old contents
before the edge and new contents after the clocked update settles. Out-of-range writes are ignored.
Transfer alignment and mask/address consistency remain lsu_align/core responsibilities.

### Memory configuration, initialization and errors

Both memories require positive DEPTH, XLEN=32/64, a bus-word-aligned BASE_ADDR and a region that fits
inside the address space without wrapping. IMEM base alignment is four bytes; DMEM alignment is B.
Non-power-of-two depths are supported. Verify these constraints when choosing parameters; the unit
runner/harness checks them, and a system build must also check region overlap before integration.

Hex files contain one complete word per entry: 8 hex digits for IMEM/RV32 DMEM, 16 for RV64 DMEM.
Entry zero belongs at BASE_ADDR; entries are not indexed by absolute CPU addresses. INIT="" performs
no automatic clear or load, so unwritten/uninitialized contents are unspecified. The simulation
harness may initialize arrays once for a new image. CPU reset does not reload or erase memory.
These FPGA RAM/ROM contents are not persistent storage across loss of power; reconfiguration can
load the initial image again.

There is no error output from these storage modules. The core must separately check valid fetches,
transfer sizes/alignment, regions/device permissions and instruction validity before effects, and
record diagnostics. A valid stored zero and an invalid-read fallback can both return zero; the value
itself never indicates whether the access was valid. IMEM NOP fallback likewise does not replace
fetch-error reporting. No architectural traps or MMIO behavior are implemented by these modules.

## Single-cycle core — module name: core_single

The core connects the existing decoder, register file, immediate generator, ALU, branch unit and
load/store alignment block. One running instruction finishes at each rising clock edge. Memories
and I/O remain outside the core. Parameters: XLEN=32/64 (default 32), M_EXT=0,
XLEN-wide RESET_PC=0 and TOHOST_ADDR=0x10000010. Reset PC must be four-byte aligned; TOHOST must be word aligned. The wrapper
must validate its full memory map and reset location before running.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| clk, rst | Input | 1 each | Clock; synchronous active-high reset |
| imem_addr | Output | XLEN | Current instruction byte address |
| imem_instr | Input | 32 | Instruction returned by external memory |
| imem_access_ok | Input | 1 | Wrapper permits this fetch, using the full address |
| dmem_valid | Output | 1 | Data request, already qualified for running/legal/aligned execution |
| dmem_write | Output | 1 | Request direction: one for store, zero for load |
| dmem_addr | Output | XLEN | Original effective byte address |
| dmem_size | Output | 2 | Existing transfer-size encoding |
| dmem_wdata | Output | XLEN | Lane-positioned store data |
| dmem_wmask | Output | XLEN/8 | Store byte enables |
| dmem_rdata | Input | XLEN | Complete aligned read word |
| dmem_access_ok | Input | 1 | Wrapper permits address, complete transfer and device operation |
| completion_pending | Output | 1 | Always zero in the single-cycle core |
| completed | Output | 1 | Completion latched until reset |
| completion_reason | Output | 2 | NONE=0, TOHOST=1, ECALL=2, EBREAK=3 |
| completion_status | Output | 32 | TOHOST status, zero for ECALL/EBREAK |
| illegal_seen, access_error | Output | 1 each | Sticky diagnostics, cleared by reset |

There is no ready/stall handshake: instruction, permission and read-data replies settle within the
cycle. The wrapper must accept memory/MMIO effects only on the rising edge with dmem_valid and
dmem_access_ok asserted (and dmem_write for stores). Request fields without dmem_valid are not
operations. Addresses/size/direction remain combinational; they need not be zero while inactive.
Permission/read-word logic must not depend on a completed side effect or on the current load result.
The core does not gate dmem_valid with dmem_access_ok, avoiding a request/reply feedback loop.

The wrapper checks full unsigned regions, end-of-transfer bounds and device permissions; it must
not discard RV64 upper address bits. The core checks fetch alignment and uses lsu_align for data
alignment/size. Bad fetches execute a substituted NOP; illegal instructions have no effects. A failed
load writes zero to rd unless x0, while failed stores never become accepted stores. These errors set
their sticky diagnostic but do not trap or halt. Normal tests must reject unexpected diagnostics.

Reset clears PC to RESET_PC, registers, diagnostics, completion and retirement state. It does not
reload external memories. Taken branches/JAL use PC+imm; JALR clears bit zero of rs1+imm. All jumps
write PC+4 through the common execution result. Ordinary instructions use PC+4 as their successor.

An accepted aligned SW with nonzero low 32-bit source data to TOHOST_ADDR completes at retirement.
Value 1 reports PASS; odd values above 1 identify failures; other nonzero values are protocol errors.
Zero stores continue. ECALL/EBREAK complete with HALTED semantics; verify program results separately.
Completion records the final instruction exactly once and suppresses all following effects until
reset. PC advances to that final instruction's recorded next_pc and then holds.

### Registered instruction record

| Output | Width | Meaning |
|---|---|---|
| retire_valid | 1 | One finished instruction at the latest rising edge |
| retire_order | 64 | Instruction number, starting at zero after reset |
| retire_pc, retire_next_pc | XLEN each | Instruction address and architectural successor |
| retire_instr | 32 | Executed instruction, including substituted NOP on a bad fetch |
| retire_rd_we, retire_rd, retire_rd_value | 1 / 5 / XLEN | Actual nonzero-register write |
| retire_mem_we, retire_mem_addr | 1 / XLEN | Accepted store and its original byte address |
| retire_mem_size, retire_mem_mask | 2 / XLEN/8 | Store size and lane mask |
| retire_mem_data | XLEN | Original low store-size bytes, not lane-positioned data |
| retire_halt_reason | 2 | Completion reason for this instruction, zero otherwise |

Unused record fields are zero; x0 is never reported as a write. Loads are represented by their
register write, with store fields zero. The completing instruction has retire_valid and completed
registered on the same edge. Sample the record on the following falling edge after clocked updates
settle. Completed/reset cycles do not retire; their record fields are zero. Full architectural
reference, pipeline ordering and final SoC/UART checks are separate integration requirements.

## UART transmitter — module name: uart_tx

Sends one byte at a time on a serial line in 8N1 format: one start bit (0), eight data bits with
the least significant bit first, one stop bit (1), no parity. The line stays high while idle.

| Parameter | Default | Meaning |
|---|---|---|
| CLK_FREQ | 50000000 | Clock frequency in Hz |
| BAUD | 115200 | Bits per second |

| Port | Direction | Width | Meaning |
|---|---|---|---|
| clk, rst | Input | 1 each | Clock; synchronous active-high reset |
| start | Input | 1 | Request to send `data`; taken only while not busy |
| data | Input | 8 | Byte to send, sampled on the rising edge that takes the request |
| busy | Output | 1 | A frame is being sent |
| tx | Output | 1 | Registered serial line |

Each bit lasts `CYCLES_PER_BIT = (CLK_FREQ + BAUD/2) / BAUD` clock cycles (rounded to the nearest
cycle): 434 at the defaults, an actual rate of about 115,207 bit/s (+0.006%). Requires
`CLK_FREQ >= BAUD`.

On a rising edge with `start = 1` and `busy = 0`, the start bit appears on `tx` and `busy` rises.
After the stop bit has lasted a full bit time, `busy` falls; the frame takes `10 * CYCLES_PER_BIT`
cycles. The earliest following request is taken on the next edge, so consecutive frames are
separated by one idle cycle. A `start` while busy is ignored and its data is not stored: the
module has no queue. The system must not send while busy (software polls the status bit).
Reset returns `tx` to 1 and `busy` to 0 at once; a frame cut short by reset is lost.

## Memory-mapped I/O — module name: mmio

Holds the device registers of the 64-byte MMIO window and the UART transmitter. The system wrapper
checks the full address against `MMIO_BASE` and passes only the 6-bit byte offset, so this block
never sees, or decides on, addresses outside the window.

| Parameter | Default | Meaning |
|---|---|---|
| XLEN | 32 | Data width, 32 or 64 |
| CLK_FREQ, BAUD | 50000000, 115200 | Passed to `uart_tx` |

| Port | Direction | Width | Meaning |
|---|---|---|---|
| clk, rst | Input | 1 each | Clock; synchronous active-high reset |
| valid | Input | 1 | Core data request whose full address is inside the window |
| write | Input | 1 | One for store, zero for load |
| offset | Input | 6 | Byte offset from `MMIO_BASE` |
| size | Input | 2 | Transfer size (0 byte, 1 half, 2 word, 3 double) |
| wdata | Input | XLEN | Lane-positioned store data, as for data memory |
| access_ok | Output | 1 | This offset, size and direction are supported now |
| rdata | Output | XLEN | Complete aligned bus word for the offset |
| switches_in | Input | 4 | Board switches, asynchronous |
| leds | Output | 4 | LEDS register |
| uart_tx, uart_busy | Output | 1 each | Serial line and transmitter busy flag |

| Offset | Slot | Supported accesses |
|---|---|---|
| 0x00 | UART_TX | SW or SB sends the low byte, only while not busy; LW reads 0 |
| 0x04 | UART_STATUS | LW: bit 0 = busy |
| 0x08 | LEDS | LW; SW stores bits [3:0] |
| 0x0C | SWITCHES | LW: bits [3:0], after a two-flip-flop synchroniser |
| 0x10 | TOHOST | SW accepted with no stored state (the core detects completion); LW reads 0 |
| other | reserved | none |

Every other combination is refused (`access_ok = 0`): halfword and doubleword accesses, misaligned
offsets, byte accesses other than SB to UART_TX, writes to read-only slots and a UART_TX write
while busy. `access_ok` depends only on offset, size, direction and the busy flag, never on
`valid`, so it forms no loop with the core's request. Effects happen on a rising edge with
`valid`, `write` and `access_ok` all high. The writable slots start at multiples of eight, so on
both widths their store data is in bits [31:0] of `wdata`; bits above those used are ignored.

`rdata` is the bus word containing the offset, whether or not the access is supported; the wrapper
uses it only for supported reads. On RV64 it holds two slots: `{slot at +4, slot at +0}` of the
aligned eight bytes, and the core's load alignment selects the addressed half. Reset clears LEDS,
the synchroniser and the UART; switch changes become readable two rising edges later.

## Register forwarding — module name: forward_unit

Combinational register matching for the pipelined core's EX operands. No clock, reset or XLEN
parameter: this module selects a source; the core selects the XLEN-wide data.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| ex_valid | Input | 1 | EX contains an instruction |
| ex_rs1, ex_rs2 | Input | 5 each | EX source registers; unused sources are represented by x0 |
| exmem_valid, exmem_reg_write, exmem_mem_read | Input | 1 each | Newer producer is present, writes a register, or is a load |
| exmem_rd | Input | 5 | Newer producer's destination |
| memwb_valid, memwb_reg_write | Input | 1 each | Older producer is present and writes a register |
| memwb_rd | Input | 5 | Older producer's destination |
| forward_a, forward_b | Output | 2 each | Source for rs1 and rs2, independently |

Selections in `rv_defs.vh`: `FORWARD_REG=0` selects the original register read,
`FORWARD_EXMEM=1` selects `exmem_ex_result`, and `FORWARD_MEMWB=2` selects `memwb_wb_data`.
The core treats other selector values as the original register read. A valid EX/MEM non-load
writer with a matching nonzero destination wins over a matching valid MEM/WB writer. Otherwise
the original read is used. An invalid consumer selects the original reads on both ports.

The corrected values feed ALU operand selection, branch comparison, JALR base calculation and
store-data capture, including TOHOST status. Load addresses are never forwarded from EX/MEM;
loads can forward their final extracted/extended value from MEM/WB. An immediate dependent
instruction waits one cycle through the load-use detector below, then uses this WB path.

## Pipeline hazard control — module name: hazard_unit

Combinational control for load-use holds, redirects, halts and completion. No clock or XLEN
parameter; rst is an input to the control decision, and pipeline state still resets synchronously.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| id_valid | Input | 1 | ID contains an instruction |
| id_uses_rs1, id_uses_rs2 | Input | 1 each | Decoder says which sources are actually read |
| id_rs1, id_rs2 | Input | 5 each | ID source register numbers |
| ex_valid, ex_mem_read, ex_reg_write | Input | 1 each | EX contains a load that writes a register |
| ex_rd | Input | 5 | EX destination register |
| rst | Input | 1 | Reset overrides all requests |
| ex_redirect_req, ex_halt | Input | 1 each | Core-qualified valid EX redirect or halt request |
| mem_complete | Input | 1 | Older accepted nonzero TOHOST store in MEM |
| completion_pending, completed | Input | 1 each | Stop accepting younger work during/after completion |
| md_wait | Input | 1 | A valid EX M instruction has not produced done |
| pc_redirect | Output | 1 | Allow the EX target to replace PC |
| pc_stall, ifid_stall | Output | 1 each | Hold PC and the instruction waiting in IF/ID |
| ifid_flush, idex_flush, exmem_flush | Output | 1 each | Clear the corresponding next stage input |
| fetch_stop | Output | 1 | Fetch is stopped for reset or completion/halt |
| idex_stall | Output | 1 | Keep the current EX instruction and its metadata during M execution |
| md_cancel | Output | 1 | Reset/completion or a higher-priority EX redirect/halt cancels M work/start |

With no higher-priority request, pc_stall, ifid_stall and idex_flush assert when a valid EX load writes a nonzero destination matching
a used source of the valid ID instruction. Unused instruction fields and writes to x0 do not
stall. Store addresses and store data both follow this rule.

The core holds PC and IF/ID, clears ID/EX valid and controls, and lets EX/MEM and MEM/WB advance.
On the next cycle the waiting instruction can enter EX while the load reaches WB; existing
MEM/WB forwarding supplies the extracted, extended load value, or zero for a refused load.
One bubble suffices for the current fixed-latency memory interface. A load with one intervening
independent instruction needs no stall.

Priority is defined in this unit. The core supplies valid-qualified EX requests; a raw EX
redirect does not itself change PC until pc_redirect is asserted.

| Winning condition | PC action | Cleared next stage inputs |
|---|---|---|
| rst, completed, mem_complete or completion_pending | Hold (reset register logic selects RESET_PC) | IF/ID, ID/EX, EX/MEM |
| EX halt | Hold | IF/ID, ID/EX; halt itself advances |
| EX redirect | Select EX target | IF/ID, ID/EX; redirect itself advances |
| M wait | Hold PC, IF/ID and ID/EX | EX/MEM next input only; older MEM/WB drain |
| Load-use dependency | Hold PC and IF/ID | ID/EX only; load advances |
| None | Advance | None |

A flush overrides an IF/ID hold. Clearing EX/MEM's next input does not discard the old MEM
instruction: it still advances into MEM/WB, and old WB retires normally. MEM/WB is never held
by this unit. External core interfaces and memory latency are unchanged. M waits do not set
fetch_stop: they hold existing instructions, whereas completion clears younger work.

## Multiply/divide execution — module name: muldiv

Parameter XLEN=32/64, default 32. The caller supplies a legal decoder-approved M instruction.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| clk | Input | 1 | Rising-edge clock |
| rst, cancel | Input | 1 each | Synchronous active-high cancellation; clear work, busy, done and result |
| start | Input | 1 | Accept operands/control when idle; ignored while busy |
| funct3 | Input | 3 | 0 MUL, 1 MULH, 2 MULHSU, 3 MULHU, 4 DIV, 5 DIVU, 6 REM, 7 REMU |
| is_word | Input | 1 | RV64 low-32-bit operation; legal forms MULW/DIVW/DIVUW/REMW/REMUW |
| a, b | Input | XLEN each | Operands captured on accepted start |
| busy | Output | 1 | Arithmetic operation is in progress |
| done | Output | 1 | One-cycle valid-result pulse |
| result | Output | XLEN | Valid on done, retained until a later result or reset/cancel |

The multiplier registers operands, full product and selected result. Done is asserted two
rising edges after the accepted start edge. Ordinary division performs one quotient bit per
cycle and a final sign/result stage: done after N+1 edges, N=XLEN or 32 for RV64 W division.
Divide-by-zero and signed-overflow results are produced on the accepted start edge with busy=0.
These counts are standalone-unit latency; pipeline holds include the start-accept edge as well.

Signed division truncates toward zero. Divide by zero returns all ones for quotient and the
dividend for remainder. Signed MIN/-1 returns MIN and zero remainder. Every RV64 W result is
sign-extended, including unsigned word division/remainder. MULHSU treats a as signed and b as
unsigned. RV32 ignores is_word. Reference: [RISC-V M extension](https://github.com/riscv/riscv-isa-manual/blob/main/src/unpriv/m-st-ext.adoc).

## M integration in the cores

Both cores add parameter M_EXT=0; existing base-I builds keep their behaviour. M_EXT=1 enables
M decoding and execution without changing core ports. Reserved OP-32 M forms remain illegal.

core_pipe starts muldiv once with forwarded EX operands. While waiting it holds PC/IF-ID/ID-EX,
bubbles next EX/MEM, and lets older MEM/WB finish once. The result advances as ex_result and
uses normal forwarding into ALU, store, branch and JALR operands. Older completion/reset prevents
a younger start and cancels the unit. Wrong-path M instructions are removed before starting.

core_single uses direct combinational arithmetic as a simulation reference when M_EXT=1.
Defining SYNTHESIS with this combination deliberately stops elaboration; FPGA M execution uses
core_pipe and the registered/iterative unit. M_EXT=0 single-cycle hardware remains supported.

## System top level — module name: soc_top

Connects the selected core, instruction memory, data memory and the MMIO block, and decides which
region every address belongs to. Set PIPELINED=1 and M_EXT=1 for the pipelined IM system.
Defaults preserve the single-cycle base-I system. Both selections share the same buses and devices.
The single-cycle M-enabled selection is a simulation reference and deliberately fails elaboration
when SYNTHESIS is defined; hardware IM builds use the pipeline.

| Parameter | Default | Meaning |
|---|---|---|
| XLEN | 32 | 32 or 64 |
| PIPELINED | 0 | 0 selects core_single; 1 selects core_pipe |
| M_EXT | 0 | 0 keeps base-I decoding; 1 enables M instructions |
| IMEM_BASE, DMEM_BASE, MMIO_BASE | 0, 0x00010000, 0x10000000 | XLEN-wide region start addresses |
| RESET_PC | IMEM_BASE | First instruction address |
| IMEM_BYTES, DMEM_BYTES | 16384 each | Memory capacities |
| IMEM_INIT, DMEM_INIT | "" | Optional hex images loaded once into the memories |
| CLK_FREQ, BAUD | 50000000, 115200 | UART timing |
| LOADER_EN | 0 | Enable guarded loader writes while the application is reset |

| Port | Direction | Width | Meaning |
|---|---|---|---|
| clk, rst | Input | 1 each | Clock; synchronous active-high reset |
| switches | Input | 4 | Board switches (synchronised inside the MMIO block) |
| leds | Output | 4 | LEDS register |
| uart_tx | Output | 1 | Serial output, 8N1 |
| uart_busy | Output | 1 | A byte is still being sent |
| completed, completion_reason, completion_status | Output | 1 / 2 / 32 | From the core |
| illegal_seen, access_error | Output | 1 each | Sticky diagnostics from the core |
| loader_active, loader_we | Input | 1 each | Hold application reset; request one byte write |
| loader_addr, loader_data | Input | XLEN / 8 | Absolute byte address and byte value |
| loader_accept | Output | 1 | This enabled loader write addresses IMEM or DMEM |

With LOADER_EN=1 and loader_active=1, CPU and application MMIO are held in reset.
Loader writes can reach IMEM and DMEM only; they cannot write peripherals. DMEM shares
its existing write port, with the loader byte placed into the addressed lane. CPU reset
does not erase either memory. Tie loader inputs low in builds without a loader.

Every range check subtracts the region start using one extra address bit and compares the offset
with the region size, so an address below a region wraps to a large offset and never matches.
All XLEN address bits take part. An instruction fetch is permitted when it is inside IMEM and
four-byte aligned. A data access goes to RAM when it is naturally aligned and starts inside DMEM;
because DMEM is a whole number of bus words, such an access also ends inside it. An address inside
the 64-byte MMIO window is passed to the MMIO block with its low six bits as the offset, and that
block decides whether the access is supported. Any other data address is refused: the core then
records `access_error`, a refused load writes zero and a refused store has no effect. RAM is
written only for an accepted store inside DMEM. The core's TOHOST address is `MMIO_BASE + 0x10`.

The parameters are checked when the design is built. Misaligned bases or sizes, a reset address
outside IMEM, a region past the end of the address space, overlapping regions or a selection flag
outside 0/1 stop elaboration
with an error naming `soc_top_invalid_memory_map_parameters`.

After completion the core stops, but the UART finishes the byte it is sending; wait for
`uart_busy = 0` before treating the program's output as complete. The core's instruction record
outputs are left unconnected here; a testbench reads them inside `gen_single.cpu` or `gen_pipe.cpu`.
Pipeline stalls and flushes may leave cycles without a retirement record. During a multiply/divide
wait, older stores advance once; holding the younger stages must not repeat RAM or peripheral writes.

## Arty A7-100T board connections

`fpga/arty_a7_100t/top_arty.v` connects the pipelined `soc_top` to the board. Parameters are
`XLEN=32` (32 or 64), `M_EXT=1` (0 or 1), `IMEM_INIT="imem.mem"` and
`DMEM_INIT="dmem.mem"` and `LOADER_EN=0`. Forwarding stays enabled. The memory map and 16 KB memory sizes
are the same as the default software build. Images must match the selected width and ISA.

| Port | Direction | Connection |
|---|---|---|
| `CLK100MHZ` | input | Board's 100 MHz oscillator |
| `btn_reset` | input | BTN0, active high |
| `sw[3:0]` | input | Switches, synchronised inside the existing MMIO block |
| `led[3:0]` | output | Four program-controlled LEDs |
| `uart_rxd_out` | output | FPGA TX to USB-UART, 115200 baud, 8N1 |
| `uart_txd_in` | input | USB-UART TX to FPGA RX, pin A9; used when LOADER_EN=1 |
| `led0_r/g/b` | output | RGB LED: red/green result, blinking blue while running |

`clk_gen.v` uses PLLE2_BASE and BUFG clock buffers to produce 50 MHz from 100 MHz
(multiply by 10, divide by 20). This is a timing target, not a measured maximum frequency.
`reset_sync.v` starts with reset asserted. BTN0 or loss of PLL lock asserts reset immediately;
after both clear, reset releases on the second CPU clock edge. The CPU then resumes on the
following edge. Reset release is synchronised; the button is not debounced. Memory contents
are preserved by CPU reset.

With LOADER_EN=1, synchronised SW3 selects load mode. SW3 up resets the application
and invalidates its old upload. SW3 down permits execution only after a complete,
checked upload and the final reply has drained. BTN0 restarts the uploaded application;
it does not reset the loader. PLL-lock loss resets both. The physical TX pin switches
between loader replies and application UART. See [UART loading](uart-loader.md).

The result LED waits for `completed && !uart_busy`. PASS is green, a failed or invalid TOHOST
status is red, and ECALL/EBREAK without PASS is red+green. A recorded illegal instruction or
access error makes the final indication red, including when followed by a PASS or halt.
Blue uses bit25 of a counter and stops after completion and UART drain. The four ordinary
LEDs remain entirely program-controlled.

`arty_a7_100t.xdc` maps every external port to the
[Digilent Arty A7-100 Rev. D/E pins](https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-100-Master.xdc)
and specifies the 10 ns board-clock period. The PLL uses the dedicated primitive described in
[AMD UG953](https://docs.amd.com/r/en-US/ug953-vivado-7series-libraries/PLLE2_BASE).
Only these board RTL files and the processor RTL belong in the Vivado design source set.
`sim/tb/arty_clock_models.v` supplies simulation stand-ins and must not be added to Vivado.
Build automation, implemented timing and physical-board checks are separate work.

## UART receiver and loader

`uart_rx` has CLK_FREQ=50000000 and BAUD=115200 parameters. Inputs are clk, synchronous
rst and serial rx. Outputs are data[7:0], a one-cycle valid pulse, and a one-cycle
framing_error pulse. It synchronises RX through two flip-flops, checks the start bit,
samples eight data bits and checks the stop bit. A fractional accumulator supplies
16 sample ticks per bit. A held-low line needs an idle-high level before another frame.

`uart_loader` parameters are XLEN=32, M_EXT=0, CLK_FREQ=50000000, IMEM_BASE=0,
IMEM_BYTES=16384, DMEM_BASE=0x10000 and DMEM_BYTES=16384.

| Port | Direction | Width | Meaning |
|---|---|---|---|
| clk, rst | Input | 1 each | Clock and synchronous controller reset |
| load_mode | Input | 1 | Synchronised load/run switch |
| rx_data, rx_valid, rx_error | Input | 8 / 1 / 1 | Decoded UART byte and receive pulses |
| tx_busy | Input | 1 | Response UART is sending a byte |
| mem_accept | Input | 1 | SoC accepts the current byte write |
| tx_data, tx_start | Output | 8 / 1 | Response byte and one-cycle send request |
| cpu_hold, image_valid | Output | 1 each | Application reset request and complete-image validity |
| mem_we, mem_addr, mem_data | Output | 1 / XLEN / 8 | Checked byte-write request |

The controller buffers a packet before checking CRC, sequence, address and remaining
coverage. Only accepted packets write RAM. The complete framing, commands, errors and
retry contract are specified in [uart-loader.md](uart-loader.md#packet-format).
