# Verification report

## ALU

### Results

All eleven normal operations and the five RV64 word operations passed unit testing.
Outputs were checked against fixed expected values and a separate Verilog reference model.

| XLEN | Directed | Random | Mismatches | RTL lint |
|---|---:|---:|---:|---|
| 32 | 1,009 | 10,000 | 0 | Clean |
| 64 | 1,098 | 10,000 | 0 | Clean |

**22,107 comparisons passed.** Coverage groups in `sim/tb/tb_alu.v` include known results and
boundary operands (D1–D2), every legal shift amount (D3), RV64 word behavior (D4), unused controls
(D5), and seeded random vectors (R1). The runner also rejected deliberately incorrect and incomplete runs.

Random seed: **324508639**. Tools: Icarus Verilog/vvp **12.0** and Verilator **5.020**, using Ubuntu WSL2.
These results cover the ALU; processor-level and FPGA testing remain pending.

### How to reproduce

From PowerShell at the project root:

```powershell
python scripts/test_alu.py
```

The runner invokes Ubuntu WSL automatically. On Linux/macOS with Icarus and Verilator installed,
use `python3 scripts/test_alu.py`. It compiles, simulates and lints both widths; failed or incomplete
checks return a nonzero exit status. Logs, source hashes and `results.json` are saved in `build/alu/`.

## Immediate generator

### Results

The runner assembles and links 125 RV64 instruction fixtures, then takes their instruction words
from `objdump`. Expected immediates are stored beside the assembly instructions in
`sim/tb/imm_cases.S`; they are not calculated with the RTL extraction formula.

| XLEN | Assembly fixtures | Checks | Mismatches | RTL lint |
|---|---:|---:|---:|---|
| 32 | 125 | 488 | 0 | Passed |
| 64 | 125 | 488 | 0 | Passed |

Each fixture is checked unchanged and with its non-immediate fields altered. Another 238 checks
cover all 119 unhandled opcodes. Cases include signed limits, individual immediate bits, forward/backward
offsets, U-format sign-extension, raw shift fields and RV32 rejection of OP-IMM-32.

All **976 immediate checks** passed, followed by the **22,107-check ALU regression**. A temporary copy
with swapped branch bits was rejected, as was a simulation that ended without its result summary.
Unused constants in the shared header are the only lint exemption; other warnings remain errors.
These are unit encoding checks; the assembly fixture is not executed as a CPU program.

### How to reproduce

From PowerShell at the project root:

```powershell
python scripts/test_imm_gen.py
```

Windows uses Ubuntu WSL automatically. On Linux/macOS, use `python3 scripts/test_imm_gen.py`.
The runner needs bare-metal RISC-V GCC, Icarus and Verilator; it accepts the `riscv-none-elf-`
or `riscv64-unknown-elf-` toolchain prefix. Set `RISCV_TOOLCHAIN_BIN` if needed.
Verified with GCC **13.2.0**, binutils **2.42**, Icarus/vvp **12.0** and Verilator **5.020**.
Generated instructions, `objdump` listing, logs and `results.json` are saved in `build/imm_gen/`.

## Branch unit

### Results

The current RTL passes **1,804 cases at XLEN=32** and **3,340 cases at XLEN=64**, with zero mismatches.
Each case checks both taken and target outputs.
Tests cover all eight `funct3` values with the branch enabled and disabled, sixteen fixed
operand pairs, every operand bit, and twelve target-addition cases. Expected operand relationships
and target values are supplied explicitly. Target cases include forward/backward B-format limits,
XLEN wraparound and computation while the branch is disabled or the control is reserved.

Native Mac tools: Icarus Verilog/vvp **13.0**, Verilator **5.054**.
A temporary RTL copy with unsigned BLT produced eight failures at XLEN=64 and simulation exit
status 1. The original RTL was preserved. The testbench uses Icarus's `$finish_and_return(1)`
on a mismatch or incomplete check count; it prints at most ten failure details and a final summary.

**Strict RTL lint passes at both widths with no warnings.** The leading zero assignment covers the
disabled path, and the case default covers reserved controls. Restoring the leading assignment fixed
a regression in which a disabled branch retained its previous taken value and inferred a latch.
These results cover the standalone branch unit, not instruction execution or FPGA operation.

### How to reproduce on macOS

From the project root on macOS:

```sh
python3 scripts/test_branch_unit.py
```

The runner checks both widths, requires complete zero-failure summaries and clean lint,
and saves logs, source hashes and `results.json` in `build/branch_unit/`. Newer Verilator
success statistics are suppressed when the tool supports that option; warnings remain fatal.
Windows uses Ubuntu WSL automatically, as with the other unit runners.

## Register file

### Results

| XLEN | WB_BYPASS | Paired-read checks | Mismatches | RTL lint |
|---|---:|---:|---:|---|
| 32 | 0 | 20,741 | 0 | Clean |
| 32 | 1 | 20,741 | 0 | Clean |
| 64 | 0 | 26,693 | 0 | Clean |
| 64 | 1 | 26,693 | 0 | Clean |

All **94,868 checks** passed; each checks both read outputs against an independent storage model.
With `WB_BYPASS = 1`, the model returns the write data for a nonzero matching register while a write
is enabled outside reset; otherwise it returns the stored value. Coverage includes all 1,024
read-address pairs in eight state sweeps, every data bit at every writable register with walking
ones/zeros, x0, disabled writes, overwrites and preservation of other registers. Reads are checked
before the rising edge, after it and after the falling edge. Reset cases cover write priority, held
reset and pulses between edges. Directed same-cycle cases cover a match on either port alone, both
ports, an x0 write, a disabled write, unrelated reads and a write during reset. Each configuration
also runs 2,000 mixed transactions with xorshift32 seed **0x51a7e123**.

Temporary faulty copies were rejected: a bypass that ignores `WB_BYPASS`, a bypass that never occurs,
a bypass without the reset or write-enable condition, either port compared with the other port's
address, and a bypassable x0. Earlier faulty copies with asynchronous reset, ignored write enable,
incorrect reset priority and RV64 data truncation were also rejected. The runner also rejects missing
result summaries and lint warnings, and removes stale success results before running.
`core_single` sets `WB_BYPASS = 0` explicitly; its directed programs and the CPU image tests pass
unchanged with this register file.
Tools: native macOS Python **3.11.7**, Icarus/vvp **13.0**, Verilator **5.054**.
Pipeline integration and FPGA testing remain pending.

### How to reproduce

```sh
python3 scripts/test_regfile.py
```

On Windows, use `python scripts/test_regfile.py`; the runner invokes Ubuntu WSL automatically.
This session verified native macOS execution, including execution from another working directory
with only the RTL, testbench and runner present. Logs, source hashes and `results.json` are saved
in `build/regfile/`. All four configurations must pass simulation and strict RTL lint for a successful exit.

## Decoder

### Results

| XLEN | Control checks | Mismatches | RTL lint |
|---|---:|---:|---|
| 32 | 24,241 | 0 | Clean |
| 64 | 24,241 | 0 | Clean |

All **48,482 checks** passed. Each compares every decoder output, including inactive defaults.
The testbench covers 52 named instructions with register/immediate variations, all OP/OP-32
function combinations, every 12-bit shift field, all function selections for memory/branch/
immediate groups, and every unhandled opcode. The 52 fixture mnemonics were independently
checked with GNU objdump. RV64-only instructions are accepted only at XLEN=64; M remains unsupported.

SYSTEM tests check all 4,096 immediate fields, changes to each ECALL/EBREAK bit, nonzero register
fields and unsupported function selections. Only exact ECALL/EBREAK words assert halt.
Instruction transitions check that writes, memory requests, redirects and halt do not retain old values.
Temporary faulty copies were rejected for function-field errors, wrong shift widths, wrong load
writeback, broad halt recognition, missing illegal suppression and a stale halt flag.
Missing summaries and lint warnings were also rejected; standalone execution passed.

Tools: Icarus Verilog/vvp **12.0** and Verilator **5.020**, using Ubuntu WSL2.
The existing ALU, immediate, branch and register-file regressions also passed: **75,619 checks**.
These are unit control checks. Halt retirement ordering, wrong-path suppression, instruction
execution and FPGA operation remain integration work; a decoded halt does not establish program PASS.

### How to reproduce

From PowerShell at the project root:

```powershell
python scripts/test_decoder.py
```

Windows invokes Ubuntu WSL automatically. On Linux/macOS, use `python3 scripts/test_decoder.py`
with Icarus and Verilator installed. The runner requires complete zero-failure summaries and clean
strict lint at both widths. Logs, source hashes and `results.json` are saved in `build/decoder/`.

## Load/store alignment

### Results

| XLEN | Checks | Mismatches | RTL lint |
|---|---:|---:|---|
| 32 | 7,184 | 0 | Clean |
| 64 | 20,504 | 0 | Clean |

All **27,688 checks** passed. Every check compares store data, byte enables, load data and the error
flag. A test memory word also checks the resulting store bytes and preservation of neighbours.
Expected results use literal examples and a byte-by-byte reference, independently of the RTL shifts.

Coverage includes every size/lane/request combination, both extension settings, eight data patterns,
walking ones/zeros across every data bit, and all 256 byte values in every lane. Directed cases check
RV64 upper-word stores, LW/LWU extension and full-width LD/SD. Misaligned accesses, RV32 doubleword
requests and conflicting read/write enables produce zero outputs with an error; idle clears it.

Standalone execution passed. Nine faulty RTL copies were rejected, covering lane shifts, byte/word
sign-extension, store masks/data, alignment, RV32 size rejection, conflicting requests and stale errors.
Missing result summaries and lint warnings were rejected too. Tools: Icarus Verilog/vvp **12.0** and
Verilator **5.020**, using Ubuntu WSL2. The existing **124,101** module checks and strict lint also pass.
These results cover formatting/alignment only; full-address checks, MMIO permissions, bus gating,
sticky error state and processor/FPGA execution remain integration work.

### How to reproduce

From PowerShell at the project root:

```powershell
python scripts/test_lsu_align.py
```

Windows invokes Ubuntu WSL automatically. On Linux/macOS, use `python3 scripts/test_lsu_align.py`
with Icarus and Verilator installed. Both widths must finish with the expected zero-failure counts
and clean strict lint. Logs, source hashes and `results.json` are saved in `build/lsu_align/`.

## Instruction and data memories

### Results

| Configuration | XLEN | IMEM/DMEM words | Checks | Mismatches | RTL lint |
|---|---:|---|---:|---:|---|
| Small, relocated | 32 | 5 / 5 | 1,629 | 0 | Clean |
| Small, above 4 GiB | 64 | 5 / 5 | 37,745 | 0 | Clean |
| Single word, top of address space | 32 | 1 / 1 | 1,533 | 0 | Clean |
| Single word, top of address space | 64 | 1 / 1 | 37,585 | 0 | Clean |
| Default 16 KiB each | 32 | 4,096 / 4,096 | 99,813 | 0 | Clean |
| Default 16 KiB each | 64 | 4,096 / 2,048 | 129,705 | 0 | Clean |

All **308,010 checks** passed. Tests use full byte addresses and check every initialized word,
misaligned instruction fetches, every address bit, region boundaries and invalid-address fallbacks.
DMEM tests cover all 16/256 byte masks at every lane of selected words, disabled writes, every data
bit and preservation of other bytes/words. Reads are checked before a rising edge, after it and
after the falling edge with changed write inputs. INIT="" RAM is written through its public port;
idle clock edges retain the new data. Instruction contents survive data-memory writes.

Standalone execution passed. Twenty-four negative cases were rejected: faulty RTL/image handling,
bad parameter configurations, missing summaries and lint warnings. The runner rejects unexpected
simulation warnings/errors and removes stale success results. Icarus's compile-time array-sensitivity
messages remain in logs; strict RTL lint is clean without new exemptions.
Tools: Icarus Verilog/vvp **12.0**, Verilator **5.020**, using Ubuntu WSL2.
The previous **151,789** unit checks and strict lint also pass. CPU execution, combined memory-map/
MMIO checks, reset-only program reruns, synthesis and FPGA operation remain integration work.

### How to reproduce

From PowerShell at the project root:

```powershell
python scripts/test_memories.py
```

Windows invokes Ubuntu WSL automatically. On Linux/macOS, use `python3 scripts/test_memories.py`
with Icarus and Verilator installed. The runner generates the hex fixtures, requires exact complete
summaries and clean strict lint for both modules in all six configurations, and saves logs, image/
source hashes and `results.json` in `build/memories/`.

## Single-cycle core

### Results

| Configuration | XLEN | Program runs | Retired instructions | Checks | RTL lint |
|---|---:|---:|---:|---:|---|
| Default addresses | 32 | 16 | 159 | 1,725 | Clean |
| Default addresses | 64 | 16 | 201 | 1,825 | Clean |
| Relocated reset/TOHOST | 32 | 16 | 159 | 1,725 | Clean |
| Reset/TOHOST above 4 GiB | 64 | 16 | 222 | 1,867 | Clean |

All **64 directed runs**, **741 instruction records** and **7,142 checks** matched their expected
results. The core uses the existing datapath blocks and real instruction/data memories. Fixtures
are machine words built in the Verilog testbench, with supplied expected results rather than an ISA
interpreter. Checks cover requests before the edge, every retirement field, final registers and
all data-memory words. Records are sampled at the following falling edge.

Programs cover base arithmetic, RV64 shifts/W operations, all branch conditions taken/not taken,
JAL/JALR links and bit clearing, wrong-path halt/store suppression, all byte lanes, signed/unsigned
loads and wider stores. Negative cases check illegal instructions, bad fetches, misalignment,
denied nonzero load data, unmapped/high-address accesses and sticky diagnostics.

Completion tests check ECALL/EBREAK, zero/PASS/FAIL/protocol-error TOHOST statuses, wrong addresses,
wrong sizes and denied TOHOST stores. The final record and completion coincide, with no following
requests or retirements. Reset clears registers/flags/order at the rising edge. A reset-only rerun
increments stored memory from 0 to 1, then 1 to 2 without reloading either image.

Standalone execution passed. Sixteen faulty core copies, a missing-summary run and a lint-warning
copy were rejected; stale success results were removed. Icarus Verilog/vvp **12.0**, Verilator
**5.020**, Ubuntu WSL2. The previous **459,799** module checks and strict lint also pass.
These are directed integration checks. Full SoC/MMIO/UART behavior, compiler-built programs,
independent architectural-reference coverage, synthesis and FPGA operation remain pending.

### How to reproduce

From PowerShell at the project root:

```powershell
python scripts/test_core_single.py
```

Windows invokes Ubuntu WSL automatically. On Linux/macOS, use `python3 scripts/test_core_single.py`
with Icarus and Verilator installed. All four configurations must match the full expected summaries
and pass strict lint. Logs, source hashes and `results.json` are saved in `build/core_single/`.

## Image-driven CPU simulation

`sim/tb/tb_cpu.v` connects `core_single` directly to the instruction/data memories and behavioural
memory-mapped devices. It does not instantiate a separate system wrapper. `scripts/test_cpu.py`
first runs the existing directed core suite and strict core lint, then checks image-driven programs.

Run from the project root:

```sh
python3 -B scripts/test_cpu.py
```

On Windows, use `python -B scripts/test_cpu.py`; the runner invokes Ubuntu WSL automatically.
No additional Python packages or compiler are needed for these machine-code fixtures.

The four configurations use XLEN=32/64 with default or relocated full-width memory maps; the
relocated RV64 instruction, data and device regions are above 4 GiB. Each configuration runs nine
programs, with the reset-retention program executed twice: **40 image runs and 674 retirement
records** overall. These supplement the existing **64 directed runs, 741 records and 7,142 checks**.
Every image-driven retirement field, all 32 final registers, all nonzero RAM words, the LED value,
UART bytes and accepted-store count must match explicit fixture expectations. RAM is initialized
to zero, and every word is checked for unknown values before the sparse final dump.

Programs check a loop summing 1 through 10, loads/stores and signed byte extension, x0, AUIPC,
JAL links and wrong-path halt suppression; UART byte/word writes, device reads and RV64 upper-lane
packing; zero/PASS/FAIL/protocol-error TOHOST values; ECALL/EBREAK; denied MMIO operations,
busy UART rejection, RAM boundaries and misalignment. A supplied data image starts at 7; two runs
with CPU reset alone leave 8 then 9 in RAM. The harness checks three quiet cycles after completion.

The runner also requires **36 invalid runs** to fail: timeouts, unapproved diagnostics/completions,
missing/unreadable instruction images, overlapping regions, unaligned device bases and wrapping RAM.
Sixteen modified success outputs with missing summaries, wrong registers, missing RAM or a missing
final retirement record must also be rejected. Tool versions: Icarus Verilog/vvp **13.0**, Verilator
**5.054**, Python **3.11.7**, macOS. Strict core RTL lint passes; Icarus compile-time timescale and
array-sensitivity advisories are retained in logs. Runtime warnings/errors are rejected.

### Loading another program

The runner leaves compiled testbenches in `build/cpu/`. For example, after running it, load a default-map
RV64 image with:

```sh
vvp build/cpu/rv64.vvp +IMEM=/absolute/path/program.hex \
  +DMEM=/absolute/path/data.hex +TRACE=build/cpu/custom.trace \
  +VCD=build/cpu/custom.vcd +MAX_CYCLES=10000
```

Hex instruction entries are 32 bits; data entries are XLEN bits. Indices are relative to their
memory base, with little-endian bytes inside each entry. Use complete padded images to avoid
short-image warnings: 4096 instruction entries and 4096/2048 data entries for RV32/RV64.
`+DMEM` is optional; absent data starts at zero. Images are loaded once, never during CPU reset.

| Option | Behavior / default |
|---|---|
| `+IMEM=file` | Required instruction image |
| `+DMEM=file` | Optional data image |
| `+TRACE=file` | Retirement fields with a leading decimal run identifier; other fields hexadecimal |
| `+VCD=file` | Optional waveform output |
| `+MAX_CYCLES=N` | Execution limit per reset run; default 10000 |
| `+RUNS=N` | Repeat using reset alone; default 1 |
| `+SWITCHES=N` | Fixed four-bit switch input; default 0 |
| `+UART_BUSY=0/1` | Fixed functional UART status; default 0 |
| `+EXPECT_REASON=N` | Expected completion: TOHOST=1, ECALL=2, EBREAK=3; default 1 |
| `+EXPECT_STATUS=hex` | Expected TOHOST status; default 1. Use zero with ECALL/EBREAK |
| `+EXPECT_ERROR=0/1`, `+EXPECT_ILLEGAL=0/1` | Expected final sticky diagnostics; default zero |

`CPU_OUTCOME` distinguishes PASS, FAIL, PROTOCOL_ERROR and HALTED. Unexpected completion/diagnostics
and timeouts exit unsuccessfully. A deliberately expected failure or halt is classified accordingly;
it is not relabelled as a software PASS. For custom images, inspect/compare the architectural state
and trace as well as completion; only the supplied fixtures have automatic golden-state comparison.

The UART model logs accepted bytes immediately and has no serial transmission delay. It is not a
physical UART waveform/drain check. This suite exercises the single-cycle base-I CPU, not a pipeline
or M extension. Compiler-built programs, independent architectural-reference results, final
synthesizable system/UART integration, synthesis and FPGA operation remain pending.

## UART transmitter

### Results

| CLK_FREQ | BAUD | Cycles per bit | Cycle checks | Bytes decoded | Mismatches | RTL lint |
|---:|---:|---:|---:|---:|---:|---|
| 1 | 1 | 1 | 6,865 | 588 | 0 | Clean |
| 2 | 1 | 2 | 9,456 | 435 | 0 | Clean |
| 3 | 1 | 3 | 12,045 | 379 | 0 | Clean |
| 80 | 10 | 8 | 24,973 | 302 | 0 | Clean |
| 50,000,000 | 115,200 | 434 | 1,129,345 | 259 | 0 | Clean |
| 100,000,000 | 115,200 | 868 | — | — | — | Clean |

Two independent checks run together. A cycle-exact reference model predicts `tx` and `busy` after
every rising edge, and both outputs are compared on every falling edge (unknown values fail). A
separate receiver watches only the `tx` line, samples each bit in its middle as a real receiver
does, checks the start and stop bits and compares each decoded byte with the bytes the model
accepted, in order. Coverage: all 256 byte values sent back to back while `start` is held with the
next byte (so requests during a frame must be ignored), reset during a data bit, reset during the
stop bit, reset together with `start`, recovery after reset, and 4,000 cycles of random requests,
data and occasional resets (xorshift32 seed **0x12345678**). The runner requires the exact check
and byte counts for each configuration.

Temporary faulty copies were rejected: bits one cycle too short, most-significant bit first, a
frame missing one bit, a low stop bit, a line that is low after reset and a reset that only acts
during a frame. Tools: native macOS Python **3.13.12**, Icarus/vvp **13.0**, Verilator **5.054**.
Integration in the SoC and board testing remain pending.

### How to reproduce

```sh
python3 scripts/test_uart_tx.py
```

On Windows, use `python scripts/test_uart_tx.py`; the runner invokes Ubuntu WSL automatically.
Logs, source hashes and `results.json` are saved in `build/uart_tx/`.

## Memory-mapped I/O

### Results

| XLEN | UART cycles per bit | Cycle checks | UART bytes decoded | Mismatches |
|---:|---:|---:|---:|---:|
| 32 | 1 | 27,760 | 789 | 0 |
| 64 | 1 | 27,753 | 770 | 0 |
| 32 | 3 | 38,058 | 721 | 0 |
| 64 | 3 | 38,033 | 717 | 0 |
| 32 | 4 | 43,173 | 700 | 0 |
| 64 | 4 | 43,190 | 688 | 0 |

Strict RTL lint is clean at both widths with the default 50 MHz clock and 115,200 baud.

A reference model built from the memory-map table predicts `access_ok`, the read word, the LEDs and
the busy flag; all four are compared on every falling edge. A serial receiver decodes `uart_tx` and
compares each byte with the accepted UART writes, in order. Every offset (0–63), size and direction
is tried with the transmitter idle and busy, both without `valid` (permission and read word only)
and with it (real effects). Further cases: a write during reset, switch changes through the
synchroniser, and 20,000 cycles of random traffic with random full-width store data and occasional
resets (xorshift32 seed **0x0badcafe**). Each run must reach minimum counts of UART sends, busy
refusals, LED and TOHOST writes, refused reads and writes, supported reads and resets.

Temporary faulty copies were rejected: a UART write accepted while busy, SB accepted at any offset,
RV64 read halves swapped (64-bit only, as expected), a one-flip-flop synchroniser, LEDs taken from
the wrong bits, a readable reserved offset, a refused TOHOST write, a writable status slot and LEDs
not cleared by reset. Tools: native macOS Python **3.13.12**, Icarus/vvp **13.0**,
Verilator **5.054**. Integration in the SoC remains pending.

### How to reproduce

```sh
python3 scripts/test_mmio.py
```

On Windows, use `python scripts/test_mmio.py`; the runner invokes Ubuntu WSL automatically.
Logs, source hashes and `results.json` are saved in `build/mmio/`.

## System on chip

### Results

| Map | XLEN | Trace-exact programs | State-checked programs | Lint |
|---|---:|---:|---:|---|
| Default | 32 | 8 | 4 | Clean |
| Default | 64 | 8 | 4 | Clean |
| Relocated | 32 | 8 | 4 | Clean |
| Relocated | 64 | 8 | 4 | Clean |

The relocated maps place IMEM/DMEM/MMIO at 0x80000000/0x80010000/0x90000000 (RV32) and at
0x100000000/0x200010000/0x310000000 (RV64), above 4 GiB. Two more runs load the RV32 and RV64
images through the `IMEM_INIT`/`DMEM_INIT` parameters, as an FPGA build does. In total, **60 image
runs** pass and **204 UART bytes** are decoded from the serial line. The UART runs at four clock
cycles per bit to keep simulations short; the transmitter itself is verified at the real rate above.

Programs whose instruction sequence does not depend on UART timing are compared record by record
with the expected instruction trace, exactly as in the image-driven CPU simulation: ECALL, EBREAK,
failure and protocol-error statuses, reset without reloading memory, refused MMIO accesses, the RAM
boundary, and accesses just outside the MMIO window (also 4 GiB above it on RV64) together with a
refused byte read of a nonzero slot. Programs that wait for the transmitter repeat a status read a
timing-dependent number of times, so they are checked by their serial output, final registers,
RAM, LEDs, store count and completion instead: a greeting sent with byte and word stores and run
twice with only a reset in between, a write refused while the transmitter is busy, an ECALL while a
byte is still being sent (the byte must still arrive), and a jump just below IMEM whose fetch is
refused and then wraps back into IMEM. The switches are read through the synchroniser. Every run
checks that the processor stays frozen after completion while the last UART byte drains.

Rejected as expected: a run that times out, an unexpected diagnostic, a missing program image and an
overlapping memory map (elaboration stops). The output checker rejects a wrong or missing UART byte
and wrong LEDs. Tools: native macOS Python **3.13.12**, Icarus/vvp **13.0**, Verilator **5.054**.
FPGA synthesis and board tests remain pending.

The same suite also passes through Windows/Ubuntu WSL with Icarus/vvp **12.0** and Verilator
**5.020**: 60 image runs, 204 UART bytes, 16 invalid runs and 12 corrupted-output checks rejected
as expected. Both memory-size constants explicitly add `32'd0` before widening; their values are
unchanged, and strict lint is clean in all four map configurations.

### How to reproduce

```sh
python3 scripts/test_soc.py
```

On Windows, use `python scripts/test_soc.py`; the runner invokes Ubuntu WSL automatically.
Images, expected results, traces and logs are saved in `build/soc/`.

## Pipelined core — spaced baseline programs

### Results

| Map | XLEN | Programs | Result on `core_pipe` | Same programs on `core_single` |
|---|---:|---:|---|---|
| Default | 32 | 17 | Pass | Pass |
| Default | 64 | 17 | Pass | Pass |
| Relocated | 32 | 17 | Pass | Pass |
| Relocated | 64 | 17 | Pass | Pass |

Strict RTL lint of `core_pipe` is clean at both widths. In total **72 image runs** pass (the
reset-retention program runs twice per map), with **5,209 retirement records** in 5,657 cycles.

`sim/tb/tb_core_pipe.v` is the image-driven harness of the single-cycle core with the same
behavioural memories and devices, connected to `core_pipe`. Cycles without a retirement are
allowed, but retirement numbers must stay consecutive; `completion_pending` must rise before
completion and clear when it is reached, and nothing may change for three cycles afterwards.

The initial baseline had no forwarding or load-use stall, so these programs place three instructions between a
register write and its first use (one program uses exactly two, which only works through the
register file's write bypass). Taken branches and jumps already remove the two younger
instructions, so no padding is needed after them. Each program is checked record by record against
explicit expectations, together with all registers, nonzero RAM words, LEDs, UART bytes and the
accepted-store count, and is then run unchanged on the single-cycle core, which must produce the
same records.

Programs cover: every ALU operation including RV64 word operations, LUI and AUIPC; a loop summing
1 through 10; every load and store size at every naturally aligned lane with sign and zero
extension; all six branch conditions taken and not taken, JAL and JALR (bit 0 cleared) with
wrong-path halts, stores and illegal words that must have no effect; device reads and writes,
refused device accesses and a busy UART; the RAM boundary and a misaligned load; an illegal word,
an M-extension instruction and an illegal JALR acting as no-ops; a fetch outside instruction
memory that retires as a no-op with a diagnostic; reset without reloading memory; and completion
order: a store directly before ECALL takes effect, a UART store directly after ECALL does not, an
ECALL directly after a completing TOHOST store does not change the reason, and EBREAK, failure
and protocol-error statuses. The runner also requires a timeout, an unexpected diagnostic and a
missing image to be rejected (**12 rejected runs**). Tools: native macOS Python **3.13.12**,
Icarus/vvp **13.0**, Verilator **5.054**. These counts describe the initial spaced baseline;
the forwarding additions are listed separately below.

### How to reproduce

```sh
python3 scripts/test_core_pipe.py
```

On Windows, use `python scripts/test_core_pipe.py`; the runner invokes Ubuntu WSL automatically.
Images, traces and logs are saved in `build/core_pipe/`.

## Forwarding unit and dependent pipeline programs

### Results

The unit test passes **2,097,164 selector-pair checks** with zero mismatches and clean strict lint.
The pipeline suite passes **96 runs**, **6,012 retirement records** in **6,628 cycles**, across
RV32/RV64 default and relocated maps. Each image also passes unchanged on the single-cycle core.
Strict pipeline lint is clean at both widths; all 12 invalid-run checks are rejected as expected.

The unit test checks both selectors together over all source-register numbers, both producer
destinations and all valid/write/load control combinations, with twelve additional named cases.
The combined pipeline suite runs 23 cases per map; reset
retention runs twice, giving 24 runs per map. Pipeline fixtures add arithmetic chains,
newest-writer priority, x0, LUI/AUIPC, RAM/MMIO store operands,
load results forwarded from WB, every branch condition, JAL/JALR and RV64 sign-extended word
results. Each runs on both cores against supplied full retirement and final-state expectations.
Existing spaced programs remain. These counts describe the forwarding snapshot; load-use
coverage is added below.

Both runners pass from a project-only directory with spaces, invoked from another working
directory. Nine faulty-copy checks are rejected: forwarding x0, forwarding a load address,
selecting the wrong producer, and using stale store, branch or JALR operands (both widths).
Tools: Windows Python **3.13.0**, Ubuntu WSL Python **3.12.3**, Icarus/vvp **12.0**,
Verilator **5.020**. The complete existing module, CPU, UART, MMIO and SoC regression also passes
after explicitly sizing the SoC memory constants. All configured strict lint checks pass;
no warnings were disabled.

### How to reproduce

```sh
python3 scripts/test_forward_unit.py
python3 scripts/test_core_pipe.py
```

On Windows, use `python` instead of `python3`; both runners invoke Ubuntu WSL automatically.
Logs and results are saved in `build/forward_unit/` and `build/core_pipe/`.

## Load-use stalls

### Results

The detector passes **2,097,168 hold/bubble checks**, including every source-register pair,
destination and valid/use/load/write combination, plus sixteen named cases. Strict lint is clean.
The expanded pipeline suite passes **132 runs**, **7,154 retirement records** in **8,138 cycles**
across both widths and default/relocated maps. Each image also passes on core_single against
the same supplied trace, register, RAM and I/O expectations. All 12 invalid runs are rejected.

Nine new program groups cover every supported load size and sign/zero extension, arithmetic
sources, consecutive dependencies, newest-writer priority, store addresses/data, UART/LED/TOHOST
writes, all six branch conditions and JALR. Independent instructions, one-instruction gaps, x0,
unused fields and illegal loads cause no false stalls. Refused and misaligned loads forward zero.

Cycle-level checks confirm **152 one-cycle stalls**: PC and IF/ID hold, ID/EX becomes a bubble,
and the load advances. Exact cycle totals include only pipeline fill, the expected stalls and
taken redirects. Four older TOHOST completions override a dependency; four resets interrupt a
dependency and restart without reloading RAM. No instruction or accepted store is duplicated.
The complete existing module, single-cycle CPU, UART, MMIO, SoC and forwarding regression passes;
configured strict RTL lint is clean. Tools: Icarus/vvp **12.0**, Verilator **5.020** through Ubuntu WSL.

Both runners also pass from a project-only directory with spaces, invoked from another working
directory. Twelve faulty copies are rejected: false x0/unused-source/invalid-producer stalls,
missing rs2 detection, broken PC or IF/ID holds, missing bubble/load advance, incorrect completion
or reset priority, and stale WB operands at both widths.

### How to reproduce

```sh
python3 scripts/test_hazard_unit.py
python3 scripts/test_core_pipe.py
```

On Windows, use `python` instead of `python3`; both runners invoke Ubuntu WSL automatically.
Logs and results are saved in `build/hazard_unit/` and `build/core_pipe/`.

## Central hazard control and combined events

### Results

The hazard unit passes **2,097,296 checks** with strict lint clean. The original register/control
matrix remains, with 128 additional combinations of reset, completion, pending completion,
EX halt, EX redirect and a present/absent load dependency. All seven outputs are checked.

The expanded pipeline suite passes **172 runs**, **7,809 retirement records** in **8,997 cycles**
across both widths and default/relocated maps. The same programs pass on core_single against
supplied trace, final-register, memory and I/O expectations. All prior fixtures remain; ten new
groups per map check TOHOST cancelling a younger branch/JAL/JALR/halt/illegal/store, wrong-path
UART/access errors/register writes, a stalled branch followed by a flush, and older RAM/UART
writes draining before ECALL/EBREAK. Twelve actual completion/redirect collisions are required.
There are 156 one-cycle stalls, four completion/dependency collisions and four dependency resets.
All twelve invalid runs are rejected.

Clock-edge checks verify PC selection/holding, younger-stage clearing, preservation of the
redirect/halt instruction itself, and load advancement. The complete existing module, CPU,
UART, MMIO, SoC and forwarding regression passes with configured strict lint. Only hazard/pipeline
RTL and their tests changed; other module source hashes are unchanged.

A standalone unit runner passes from another working directory with spaces in the project path.
Twelve faulty copies are rejected: missing older/pending completion priority, dropped halt or
redirect tokens, raw redirects bypassing priority, retained younger EX/ID work, and stopped
MEM/WB draining. Core faults are checked at both widths. Tools: Icarus/vvp **12.0**,
Verilator **5.020** through Ubuntu WSL.

### How to reproduce

```sh
python3 scripts/test_hazard_unit.py
python3 scripts/test_core_pipe.py
```

On Windows use `python`; both runners dispatch to Ubuntu WSL. Logs and results remain in
`build/hazard_unit/` and `build/core_pipe/`.

## M extension and mixed pipeline hazards

### Results

The arithmetic unit passes **80,800 RV32** and **132,197 RV64** vectors, including 10,000
seeded random cases per supported operation. Every vector is checked against Python integer
arithmetic and a direct Verilog arithmetic reference. Exact latency, captured operands and
ignored busy starts are checked. Another **168 reset/cancel/restart scenarios** cover early,
late and idle cancellation; no cancelled result may reappear.

Both cores pass the same **82 M-enabled images**, with **20,437 retirement records** on the
pipeline. Checks require **1,818 starts**, **42,418 M wait cycles**, twelve older-completion
cancellations and four resets while division is busy. Arithmetic covers all eight M operations,
all five RV64 word forms, signed/unsigned high products, divide by zero, MIN/-1, dirty upper word
bits, x0 and reserved word encodings. Mixed programs cover M-to-M/ALU/branch/JALR/store dependencies,
load-to-M stalls, older UART/RAM writes during division, wrong-path M, and M immediately before halt.
Exact wait and pipeline-cycle expectations check for extra or missing stalls.

M_EXT=0 compatibility runs still pass **172 base-I pipeline runs/7,809 records**. The decoder
passes **96,964 control checks** across both widths and both M settings. Central hazard control
passes **2,097,424 checks**, including M-wait and cancellation priority. Full prior CPU, memory,
UART, MMIO, SoC and module regression passes; all configured strict lint is clean.

Project-only standalone M runners pass from a different working directory with spaces in the
path. Eighteen faulty RTL copies are rejected: mixed signs, word extension, quotient sign,
live controls, ignored cancel, busy restart, missing EX hold, stale operand capture, start during
completion, wrong result selection, missing initial wait and stopped older-stage draining.
Integration faults are checked at both widths. The single-cycle M simulation reference is
deliberately rejected with SYNTHESIS defined; the base-I single-cycle synthesis build is accepted.
Tools: Icarus/vvp **12.0**, Verilator **5.020**, Ubuntu Python **3.12.3**.

### How to reproduce

```sh
python3 scripts/test_muldiv.py
python3 scripts/test_decoder.py
python3 scripts/test_hazard_unit.py
python3 scripts/test_m_core.py
python3 scripts/test_core_pipe.py
```

On Windows use `python`; the runners invoke Ubuntu WSL. Results, case hashes, traces and logs
are saved in `build/muldiv/`, `build/m_core/` and the existing module directories.

## Retirement comparison

### Results

Both deterministic core suites now compare their actual retirement packets directly, in addition
to checking supplied expected traces, final registers/RAM, I/O and completion. The reusable
comparator rejects empty, truncated, changed and post-completion traces. Trace agreement alone
is not independent architectural validation. Timing-dependent UART polling must use final-state
and decoded-byte checks rather than requiring identical instruction counts.

### How to reproduce

```sh
python3 scripts/test_core_pipe.py
python3 scripts/test_m_core.py
python3 scripts/compare_traces.py build/m_core/rv32-back-to-back-single.trace build/m_core/rv32-back-to-back-pipe.trace
```

## Selectable pipelined system and serial output

### Results

The selectable SoC passes **158 image runs** with **422 decoded UART bytes**: 152 pipeline
runs across base-I/IM, both widths and default/relocated maps, plus six single-cycle IM
simulation-reference runs. The original single-cycle base-I suite also passes all **60 runs**
and **204 UART bytes**. Configured strict lint is clean for both selections and M settings.

Programs check real instruction/data memories, UART bit timing, LED/switch registers, refused
accesses, completion and reset-only reruns. The M cases require **60 starts**, exact wait counts,
reset during busy division, and cancellation of younger work after TOHOST. A serial sequence
sends an older byte while division runs, then sends computed results: extra or repeated UART
writes fail the byte-count/state checks. RAM writes, word extension and peripheral reset are
also checked. ECALL/TOHOST stop the CPU while an accepted UART byte finishes transmission.

Image parameters and runtime images both work; serial reruns also pass with the **434-cycle**
UART bit divider. M-disabled instructions remain illegal. All **28 invalid runs** are rejected,
including missing images, timeout, unexpected diagnostics and invalid selection flags.

A project-only copy passes the full matrix from another working directory with spaces in its
path. Ten faulty RTL/testbench copies are rejected across both widths: disabled M wiring,
wrong RAM data, wrong MMIO offset, disconnected peripheral reset and omitted UART drain.
Four corrupted checker inputs are rejected: wrong/missing serial byte and wrong/missing M
protocol summary. All eighteen current module/system result groups match their source hashes.

Pipeline IM elaborates with SYNTHESIS defined at both widths. This is an elaboration check;
Vivado synthesis, timing/resource measurements and physical board operation remain pending.

### How to reproduce

```sh
python3 scripts/test_soc.py
python3 scripts/test_soc_pipe.py
```

On Windows use `python`; the runners invoke Ubuntu WSL. Images, traces, UART transcripts,
configured lint logs and result hashes are regenerated in `build/soc/` and `build/soc_pipe/`.

## Compiled C/assembly and software build flow

### Results

The software-flow suite passes **93 program runs** across RV32/RV64, single-cycle/pipeline
and I/IM builds. C examples check UART string/hex/decimal output, initialized data, `.bss`
clearing, stack accesses and function calls. Assembly examples check dependent arithmetic
and load/store instructions. M-enabled examples execute multiply, divide and remainder;
decimal printing includes zero and both signed 32-bit limits. Intentional failure programs
must return their expected failure code rather than being mistaken for successful programs.

Programs run twice using CPU/peripheral reset without reloading RAM. Received serial bytes
are compared exactly, and completion, diagnostics, retirement records, final-state summaries
and byte/store counts are checked. Relocated maps include RV64 addresses above 4 GiB.
Build-only, standalone ELF conversion, paths with spaces and waveform generation also pass.

Five ELF/audit unit tests include subcases for both word widths, little-endian packing,
zero-filled data, upper address bits, malformed/truncated segments, wrong ELF/ABI flags,
overlaps, load/run-address differences and unsupported instructions. Another **21 failure
and corruption cases** check invalid options, stale success markers, oversized programs,
unsupported code, timeout, unexpected program failure and altered/missing output or traces.

All existing configured module/core/system regressions pass again, including strict RTL lint.
The project-only export passes the complete 18-check configuration and the same 93-run suite.
Processor RTL is unchanged. The shared SoC testbench keeps its previous status-checking default;
the new runner checks program return status itself so arbitrary failures can be reported clearly.

These are build-flow and self-checking-program results. The full official ISA suite,
independent-reference campaign and FPGA validation remain separate work.

### How to reproduce

```sh
python3 scripts/test_software.py
python3 scripts/run_sim.py sw/examples/hello.c --xlen 32 --isa i --core pipe
python3 scripts/run_sim.py sw/examples/memory.c --xlen 64 --isa im --core pipe --runs 2
python3 scripts/run_sim.py sw/examples/add.S --xlen 32 --isa i --core single --vcd
```

On Windows use `python`; these scripts invoke Ubuntu WSL. Suite summaries and logs are in
`build/software-tests/`. Individual runs write to `build/sw/` by default. The
[software guide](software.md) explains the files, supported program types and failure checks.

## Compiled programs, official ISA tests and independent results

### Results

The two official `ma_data.S` tests are reported as
**FAIL: misaligned loads and stores are not implemented**.
They require successful unaligned transfers; our CPU currently rejects them. The full
regression therefore returns a nonzero exit status. The two `fence_i.S` tests remain excluded
because self-modifying code and FENCE.I are outside the supported design.

The complete project-only run records **811 PASS entries, two FAIL entries, two exclusions
and one RV32 not-applicable case**. All 19 module, system and checker gates pass, including
strict lint. The only failing files are the two misaligned-access tests described above.

The compiled assembly and C campaign passes **196 core runs**. The assembly tests cover
arithmetic, shifts, memory, branches/jumps, forwarding, load-use dependencies, flushes,
M operations, completion, MMIO, high addresses and rejected accesses. Eight C programs
check Fibonacci, factorial, sorting, matrix multiplication, primes, GCD, string reversal
and reset behavior. Their serial output matches separately specified answers and host C runs.
Every program configuration is run twice without reloading RAM. RV32 does not run the RV64-only test.

The pinned [riscv-tests](https://github.com/riscv-software-src/riscv-tests) revision is
`3df703cd52d5f0d8224e3c50bf03c6cb70efff98`, with environment submodule
`6de71edb142be36319e380ce782c3d1830c65d68`. The **113 supported files** pass on both cores:

| Suite | Passing files | Passing core runs | Failed files | Excluded files |
|---|---:|---:|---:|---:|
| RV32 UI | 40 | 160 | 1 | 1 |
| RV32 UM | 8 | 16 | 0 | 0 |
| RV64 UI | 52 | 208 | 1 | 1 |
| RV64 UM | 13 | 26 | 0 | 0 |
| Total | 113 | 410 | 2 | 2 |

UI tests run with M disabled and enabled. UM tests run with M enabled. The upstream
instruction checks are unchanged; the local header supplies startup/completion without CSRs.
`rv32ui/fence_i.S` and `rv64ui/fence_i.S` require FENCE.I and instruction-memory writes.
`rv32ui/ma_data.S` and `rv64ui/ma_data.S` require successful misaligned transfers.
The two misaligned-access files are failures, not exclusions. Each is run on both cores
with M disabled and enabled. The manifest records the missing implementation explicitly.

Independent Ripes captures cover **20 program/width combinations and 40 core runs**.
Each checks the labelled checkpoint, 13 registers and 256 physical memory bytes, with
signed/unsigned loads at every naturally aligned lane. Other cases cover base-I operation
families, control flow, an algorithm, RV64 word forms and M exceptions. Both cores also
produce matching deterministic retirement traces. Image, source, map and expected-state
hashes must match the recorded reference evidence. Compact expected values are stored in
`docs/reference/expected.json`; they were captured from Ripes independently of either RTL core.

The reference uses the unmodified Ripes 2.3.1 functional ISA models. A visual-model word-division
issue was found in RV64_SS, so the checks use RV32_ISS/RV64_ISS from the same release.
No word test was dropped or RTL result used as a reference value.

Thirteen checker tests exercise missing manifest requirements, stale/corrupted expected values,
incorrect register/memory values, genuine upstream edits, damaged caches and concurrent
cache builds. Runtime inputs are hashed before and after the regression so edits during
a run cannot silently inherit a passing result. No processor RTL change was required.

### How to reproduce

```sh
python3 scripts/regress.py --phase 4
```

On Windows use `python`; the runner uses Ubuntu WSL. Official tests are downloaded at the
pinned revision into `build/tools/` if needed. Our adapter supplies startup and completion;
no upstream test source is included in this repository. Smaller groups can be selected with
`--group programs`, `--group official` or `--group reference`; those report only their own
scope. Summary output is in `build/regress.md` and `build/regress/results.json`.

Normal reference checks use the stored expected values and do not launch or download Ripes.
To regenerate independent reference results during the comparison, use:

```sh
python3 scripts/regress.py --phase 4 --group reference --ripes
```

The flag first looks for a compatible Ripes executable on PATH, in common application
locations or in the local cache. If none is found, it downloads the pinned official release
and verifies its checksum. Set `RIPES_BIN` in the tool environment (Ubuntu when using WSL)
for an executable in another location. An explicitly
selected incompatible executable produces an error. Other installed versions are left unchanged.
Fresh output is saved under `build/` and compared with the stored answers and both CPU cores;
the stored expected file is never overwritten by this check. A mismatch fails the comparison.
The same flag can be added to the full regression command.

Ripes [2.3.1](https://github.com/mortbopet/Ripes/releases/tag/v2.3.1), source revision
`6b0a23d99550b8faee482bf159826c1d6efc6fce`, is the independent reference tool.
Live execution has been verified on Windows/WSL. Native Linux/macOS execution remains
unverified; Linux may require Qt/runtime libraries. Another-laptop execution remains pending.
The following sections record the subsequent FPGA demonstrations.

## Arty A7-100T board connections

### Results

The board wrapper passed **84 full program runs and 168 decoded UART bytes** across RV32/RV64,
with M disabled and enabled. Each case runs twice with reset only. Tests check switches reaching
the program-controlled LEDs, retained RAM, arithmetic results, button reset during UART/division,
clock-lock loss/recovery and the final RGB indication after the last UART byte.
PASS, failure, invalid TOHOST status, ECALL/EBREAK and illegal/access-error cases are covered.

The reset circuit passed **75 checks**, including short pulses at different clock phases,
reassertion during release and reset with a stopped clock. All four configurations pass strict
Verilator lint. Seven deliberately broken clock/reset/status/pin variants were rejected.

Vivado 2025.2 RTL elaboration passes for RV32IM and RV64IM on `xc7a100tcsg324-1`, using real
PLL/clock-buffer primitives and all 14 pin assignments. It reports no critical warnings or errors.
Existing processor modules still emit declaration-order, zero-replication and unused/debug-port
warnings; this is not a warning-free synthesis result.

Simulation uses small PLL/BUFG stand-ins to exercise the surrounding logic. It cannot establish
physical clock behaviour or timing. A subsequent RV32IM Hello build was routed at 50 MHz with
WNS +5.431 ns, WHS +0.046 ns and zero TNS/THS. Its placed reports show 4,737 LUTs, 1,840 flip-flops,
four DSPs and zero block RAM tiles. Expected UART output and steady green after reset were
confirmed on the board. External I/O-delay and methodology warnings remain; this is not a
fully clean constraint signoff. RV64IM also meets the configured 50 MHz internal timing:
WNS +2.288 ns, WHS +0.031 ns and zero TNS/THS. Its combined demo produced the expected
UART output on the board. Its second physical reset run and explicit final RGB confirmation
are deferred. No higher-frequency build has been tested.

### How to reproduce

```sh
python scripts/test_arty.py
```

On Windows the command uses the installed Ubuntu WSL tools. Logs, generated test images and
source-hashed results are saved in `build/arty/`. The runner checks pin coverage, both widths/M
settings, actual UART bit timing and reset behaviour. It does not access the board.

For Vivado, select `top_arty`, add processor RTL plus the three board `.v` files, set the
`rtl/core` include directory and add `arty_a7_100t.xdc`. Supply matching `IMEM_INIT`/`DMEM_INIT`
images. Open the elaborated design for each `XLEN` value with `M_EXT=1`.
Do not add `sim/tb/arty_clock_models.v` to the Vivado design sources.

## Combined RV64IM demonstration program

### Results

The C/assembly image passed two pipelined-SoC runs with CPU reset and no memory reload.
Each run returned zero, reported no illegal/access diagnostics and produced the same 73 UART
bytes at 434 clocks/bit. Its six groups check memory/stack/reset, forwarding/load-use, control
flow, 64-bit/word operations, M arithmetic and switch/LED MMIO before printing `ALL PASS`.

Assembly fixes the instruction order for dependent ALU/load/store/branch sequences and
wrong-path stores after taken branches, JAL and JALR. All 13 M forms are present, including
divide-by-zero, signed overflow and dirty upper halves in word operations. The executed
trace/disassembly confirms the intended adjacent hazard pairs in both runs. A deliberately
incorrect expected answer in a disposable copy produces the failure message and nonzero
return/status; the successful images remain unchanged. No processor RTL changes were needed.

Only this image was tested for this step. It was subsequently implemented on the FPGA at
50 MHz and its physical UART output matched all eight expected lines, ending in `ALL PASS`.
This is one confirmed hardware run; the second reset-only run is deferred. The two simulation
reset runs remain separate evidence. Advanced RV32 cases were tested in simulation; its
physical demonstration used the Hello program.

### How to reproduce

```sh
python scripts/test_board_demo.py
```

The command builds the two sources and checks both runs against fixed UART text.
Use the resulting `build/fpga/board-rv64/imem.mem` and `dmem.mem` for `top_arty` with
`XLEN=64`, `M_EXT=1`. Expected output, the disassembly, trace and source-hashed result
are saved beside the images. See `docs/software.md` for the output and board procedure.

## UART program loader

### Results

The receiver passes all 256 byte values, consecutive frames, false starts, framing-error
recovery and reset during a frame. Tests use both 16 and 434 clocks/bit; the 434-clock
case also checks a sender running 2% faster and slower.

Six loader/SoC configurations pass: RV32/RV64 with M disabled/enabled, plus both RV64
settings with memory addresses above 4 GiB. Each checks two uploaded programs and a
reset-only rerun: **18 application runs**. The tests inspect every uploaded byte, RAM
retention, UART text, LEDs, completion, and suppression of CPU effects during loading.
Bad CRC, command, length, address/order, sequence, session, incomplete images, framing,
timeout and refused-write cases are covered. Identical retries do not repeat writes.

All **12 host tests** pass on Windows and Ubuntu. They cover framing/CRC, reply parsing,
retries and failures, capability checks, complete-image ordering and ELF conversion for
both widths. Three disposable RTL faults—disabled CRC checks, duplicate suppression and
CPU holding—are rejected by the tests.

The complete board-wrapper simulation passes two 115200-baud probes, one at each width.
An RV64IM run then sends two full 32 KiB firmware images through the RX pin, checks
65,536 accepted writes, and runs the first image twice with BTN0 before replacing it.
All three application runs pass; 4,784 physical TX-pin bytes match the expected loader
replies and program output. Only serial timing is accelerated to 16 clocks/bit for these
full uploads; the CPU clock stays at 50 MHz. Loader-enabled board lint passes at both widths.

Affected legacy checks also pass: 308,010 memory checks; 60 single-cycle SoC runs;
158 pipeline/IM SoC runs; and 84 board-wrapper runs with 75 reset checks. Strict lint
passes for the tested configurations. Six standalone CPU testbench configurations
elaborate with the new memory-port tie-offs. Unchanged module suites and the full
Phase 4 campaign were not rerun.

Vivado 2025.2 RTL elaboration passes with LOADER_EN=1 at both widths, real clock
primitives and all 15 external pin assignments. There are no critical warnings/errors;
existing processor/debug-port warnings remain. This does not establish routed timing
or a physical upload. Earlier FPGA results describe builds with the loader disabled.

### How to reproduce

```sh
python scripts/test_uart_loader.py
python scripts/test_uart_loader_board.py
```

The first command runs receiver, controller/SoC, host tests and lint. The second checks
the top-level serial pins, reply/application TX selection and board reset/run controls.
Logs and source-hashed results go under `build/uart-loader/` and `build/uart-loader-board/`.
See [UART loading](uart-loader.md) for FPGA build and upload instructions. Physical
loading of two programs and loader-enabled routed timing remain pending.
