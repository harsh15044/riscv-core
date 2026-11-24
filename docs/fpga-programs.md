# FPGA example programs

Run these programs individually on the Arty A7-100T using the UART loader.
Use a pipelined bitstream with forwarding, `M_EXT=1` and `LOADER_EN=1` at 50 MHz.
Changing programs requires an ELF upload. Changing XLEN requires the matching bitstream.
See [FPGA setup](fpga.md) and [UART loading](uart-loader.md) for the initial setup.

The small C entry files call an assembly check and print its result. They run on the
processor. Hello, memory and the combined demo use their existing example sources.

## Before running

Run the commands from the repository root in PowerShell. Set the software width to
match the programmed FPGA:

```powershell
$xlen = 64
```

Use `$xlen = 32` for an RV32IM bitstream. The final two examples require RV64IM.
Replace `COM11` in the commands with the board's serial port. Find it with:

```powershell
python -m serial.tools.list_ports
```

For each program:

1. Build it with the command shown below.
2. Close the previous serial console with Ctrl+C. Raise **SW3** fully.
3. Run the upload command. Wait for `Upload verified`.
4. Lower **SW3** fully. The same terminal displays the program's output.
5. Compare the text with the expected output. Successful completion leaves RGB LD0 green.

Keep SW3 down and press/release **BTN0** to rerun without uploading. This resets the
CPU without restoring RAM; startup clears BSS and the memory examples rebuild their inputs.
There is no need to repeat synthesis or implementation between these programs.

## 1. Hello and UART

Print a message and the value 42 in hexadecimal.

```powershell
python scripts/build_sw.py sw/examples/hello.c --xlen $xlen --isa im --out-dir "build/fpga/hello-rv$xlen"
python scripts/uart_load.py "build/fpga/hello-rv$xlen/program.elf" --port COM11
```

RV32 output:

```text
Hello from RISC-V
0x0000002A
```

RV64 output:

```text
Hello from RISC-V
0x000000000000002A
```

## 2. Memory, stack and startup

Check initialized data, BSS clearing, array accesses and stack storage in a function.
Repeat with BTN0 to check startup with retained RAM contents.

```powershell
python scripts/build_sw.py sw/examples/memory.c --xlen $xlen --isa im --out-dir "build/fpga/memory-rv$xlen"
python scripts/uart_load.py "build/fpga/memory-rv$xlen/program.elf" --port COM11
```

Expected: `memory/stack OK`

## 3. ALU operations

Check addition, subtraction, bitwise operations, signed/unsigned comparisons and shifts,
including masking of the register shift amount.

```powershell
python scripts/build_sw.py sw/examples/fpga/alu.c sw/examples/fpga/alu.S --xlen $xlen --isa im --out-dir "build/fpga/alu-rv$xlen"
python scripts/uart_load.py "build/fpga/alu-rv$xlen/program.elf" --port COM11
```

Expected: `alu PASS`

## 4. Load/store byte lanes

Check aligned byte, halfword and word transfers, signed/unsigned loads and preservation
of neighbouring bytes. RV64 also checks LWU, LD/SD and SW in the upper half of a memory word.
These checks do not implement or test support for misaligned transfers.

```powershell
python scripts/build_sw.py sw/examples/fpga/lanes.c sw/examples/fpga/lanes.S --xlen $xlen --isa im --out-dir "build/fpga/lanes-rv$xlen"
python scripts/uart_load.py "build/fpga/lanes-rv$xlen/program.elf" --port COM11
```

Expected: `lanes PASS`

## 5. Forwarding and load-use dependencies

Check consecutive dependent ALU instructions, selection of the newest register value,
and loads followed immediately by an arithmetic instruction, store or branch.

```powershell
python scripts/build_sw.py sw/examples/fpga/hazards.c sw/examples/fpga/pipeline.S --xlen $xlen --isa im --out-dir "build/fpga/hazards-rv$xlen"
python scripts/uart_load.py "build/fpga/hazards-rv$xlen/program.elf" --port COM11
```

Expected: `hazards PASS`

## 6. Branches and jumps

Check taken/not-taken branches, signed/unsigned comparisons, loops and JAL/JALR link
addresses. Instructions after taken redirects must not change registers or memory.

```powershell
python scripts/build_sw.py sw/examples/fpga/branches.c sw/examples/fpga/pipeline.S --xlen $xlen --isa im --out-dir "build/fpga/branches-rv$xlen"
python scripts/uart_load.py "build/fpga/branches-rv$xlen/program.elf" --port COM11
```

Expected: `branches PASS`

## 7. M extension

Check all eight full-width M operations, divide-by-zero and signed overflow results,
negative operands, dependent arithmetic and consecutive M instructions. RV64 also
checks the five word forms, ignored upper operand bits and result sign extension.

```powershell
python scripts/build_sw.py sw/examples/fpga/m_extension.c sw/examples/fpga/muldiv.S --xlen $xlen --isa im --out-dir "build/fpga/m-extension-rv$xlen"
python scripts/uart_load.py "build/fpga/m-extension-rv$xlen/program.elf" --port COM11
```

Expected: `m_extension PASS`

## 8. Array sum

Sum 64 entries, containing 1 through 64, and check that the result is 2080.

```powershell
python scripts/build_sw.py sw/examples/fpga/array_sum.c sw/examples/fpga/workloads.S --xlen $xlen --isa im --out-dir "build/fpga/array-sum-rv$xlen"
python scripts/uart_load.py "build/fpga/array-sum-rv$xlen/program.elf" --port COM11
```

Expected: `array_sum PASS`

## 9. Integer dot product

Multiply corresponding entries from the arrays 1..64 and 64..1, sum the products,
and check that the result is 45760.

```powershell
python scripts/build_sw.py sw/examples/fpga/dot_product.c sw/examples/fpga/workloads.S --xlen $xlen --isa im --out-dir "build/fpga/dot-product-rv$xlen"
python scripts/uart_load.py "build/fpga/dot-product-rv$xlen/program.elf" --port COM11
```

Expected: `dot_product PASS`

## 10. Division and remainder loop

Divide each integer from 1000 through 1063 by 3, add the quotients and remainders,
and check that the total is 22048.

```powershell
python scripts/build_sw.py sw/examples/fpga/division.c sw/examples/fpga/workloads.S --xlen $xlen --isa im --out-dir "build/fpga/division-rv$xlen"
python scripts/uart_load.py "build/fpga/division-rv$xlen/program.elf" --port COM11
```

Expected: `division PASS`

## 11. RV64-specific instructions

RV64IM only. Check values above 32 bits, LD/SD and the arithmetic/shift word operations.

```powershell
python scripts/build_sw.py sw/examples/fpga/rv64.c sw/examples/board_checks.S --xlen 64 --isa im --out-dir build/fpga/rv64-checks
python scripts/uart_load.py build/fpga/rv64-checks/program.elf --port COM11
```

Expected: `rv64 PASS`

## 12. Combined RV64IM demo

Run the memory, hazard, branch, RV64 and M checks together. Sample the switches into
the ordinary LEDs and check their MMIO readback. With the loader enabled, SW3 is
reserved for upload/run control; use SW0–SW2 for the application.

```powershell
python scripts/build_sw.py sw/examples/board_demo.c sw/examples/board_checks.S --xlen 64 --isa im --out-dir build/fpga/combined-rv64
python scripts/uart_load.py build/fpga/combined-rv64/program.elf --port COM11
```

Expected:

```text
RV64IM demo
Memory OK
Hazards OK
Branches OK
RV64 OK
M OK
IO OK
ALL PASS
```

Press/release BTN0 with SW3 down to repeat. Change SW0–SW2 before the repeat to
sample a different switch setting.

