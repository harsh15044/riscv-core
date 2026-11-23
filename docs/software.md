# Running C and assembly programs

The scripts compile a program and run it on the simulated RISC-V CPU. UART text is
shown in the terminal, followed by PASS or FAIL.

GCC compiles and links the program with startup code. The ELF converter puts its
instructions in `imem.mem` and initial data in `dmem.mem`. The simulator loads these
files, runs the CPU and checks completion and any execution errors.

## How to run

Run these commands from the project root:

```powershell
python scripts/run_sim.py sw/examples/hello.c --xlen 32 --isa i --core pipe
python scripts/run_sim.py sw/examples/add.S --xlen 64 --isa i --core single
python scripts/run_sim.py sw/examples/muldiv.c --xlen 64 --isa im --core pipe
```

Choose `--xlen 32` or `64`, `--isa i` or `im`, and `--core single` or `pipe`.
The pipeline always includes forwarding and hazard handling. Single-cycle IM is
available as a simulation reference. Add `--runs 2` to reset and run the program
again without reloading RAM.

The tools required are Python 3.9+, pyelftools, RISC-V GCC/binutils and Icarus Verilog.
On Windows, the scripts use Ubuntu WSL. On Linux/macOS, use `python3` instead of
`python`. Both `riscv-none-elf-` and `riscv64-unknown-elf-` compiler prefixes are supported.

To build the memory images without running simulation:

```powershell
python scripts/build_sw.py sw/examples/hello.c --xlen 32 --isa i
```

For a loader-enabled FPGA, send the resulting `program.elf` using
`python scripts/uart_load.py build/sw/hello-rv32i/program.elf --port COM11`.
See [UART loading](uart-loader.md) for the one-time FPGA build and SW3 controls.

To run the software-flow tests:

```powershell
python scripts/test_software.py
```

## Writing your own C program

Create a C file, for example `sw/examples/my_program.c`:

```c
#include "print.h"

static volatile unsigned int input = 7;

int main(void)
{
    unsigned int answer = input + 3;
    if (answer != 10)
        return 1;

    print_str("Answer: ");
    print_hex(answer);
    uart_putc('\n');
    return 0;
}
```

Run it with:

```powershell
python scripts/run_sim.py sw/examples/my_program.c --xlen 32 --isa i --core pipe
```

Return `0` when your checks pass, or a positive error code when they fail. The runner
uses this return value to report PASS or FAIL, so include checks for the expected answer.
Use `print_str`, `print_hex` and `uart_putc` for output; `print_dec` is also available
with `--isa im`. Standard `printf` and other libc functions are not provided.

Startup prepares the stack and clears zero-initialized variables. Modified initialized
globals are kept across reset, so rebuild those inputs yourself before each run.
For assembly, use a `.S` file, export `main`, put the return code in `a0` and use `ret`.
The examples in `sw/examples` show both styles.

## Combined RV64 board demo

`sw/examples/board_demo.c` and `board_checks.S` run memory/stack, forwarding/load-use,
branch/jump, RV64 word and M-instruction checks in one image. C prints the results; assembly
keeps the dependent instructions adjacent. Failure prints the group/check number and returns
a nonzero code. Success prints `ALL PASS` and returns zero for the green status LED.

```powershell
python scripts/test_board_demo.py
```

This builds RV64IM and simulates only this image twice with CPU reset, retained RAM and
the board UART divider of 434 cycles/bit. Both runs must match:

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

Use the resulting `build/fpga/board-rv64/imem.mem` and `dmem.mem` in Vivado, with
`top_arty`, `XLEN=64` and `M_EXT=1`. Set `IMEM_INIT`/`DMEM_INIT` to their absolute paths.
Rebuild synthesis/implementation, check timing and generate/program the bitstream.
At 115200 baud, press BTN0 twice and compare each run with `expected-uart.txt` in the same
output directory. Ordinary LEDs display the switch value sampled during each run;
the RGB result should finish green. The program does not provide a switch menu.

