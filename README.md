# RISC-V core for the Arty A7

A five-stage RISC-V processor written in Verilog for the Digilent Arty A7-100T.
The same RTL builds as **RV32I, RV32IM, RV64I or RV64IM**. Both IM configurations
ran at **50 MHz** on the board. With the UART loader enabled, you can switch from
one C or assembly program to another over USB using the same bitstream.

![Five-stage RV32/RV64 datapath showing the four pipeline registers, EX operand forwarding, branch redirects and register writeback.](docs/core-pipeline.svg)

## Run a program in simulation

You need Python 3.9+, pyelftools, a bare-metal RISC-V GCC toolchain and Icarus
Verilog. On Windows, install those tools in Ubuntu WSL and use `python` in place
of `python3` when running the command from PowerShell.

From the repository root, run the Hello example on the 32-bit pipeline:

```sh
python3 scripts/run_sim.py sw/examples/hello.c --xlen 32 --isa i --core pipe
```

The program prints 42 in hexadecimal. The simulator also reports the return value
from `main`:

```text
Hello from RISC-V
0x0000002A
PASS run 1: main returned 0
```

To try multiplication and division on the 64-bit pipeline, use
`sw/examples/muldiv.c` with `--xlen 64 --isa im --core pipe`.
The [software guide](docs/software.md) also covers writing your own program.

## Processor design

The pipeline forwards results to dependent instructions. If the next instruction
needs a value that is still being loaded, it stalls for one cycle. Taken branches
and jumps flush younger instructions. The optional M extension adds a registered
multiplier and an iterative divider. The [pipeline RTL](rtl/core/core_pipe.v)
shows how the stages connect.

The [system wrapper](rtl/soc/soc_top.v) connects either the pipeline or the
single-cycle reference core to the same memories and peripherals. Set
`PIPELINED=1` for the pipeline and `M_EXT=1` for multiply/divide. Both default
to zero on this wrapper. See the [RTL interfaces and memory map](docs/interfaces.md).

## Run on the Arty A7-100T

1. Build and program a loader-enabled bitstream for the desired width in Vivado.
   Follow the [FPGA build instructions](docs/fpga.md#rebuild-from-source) and
   [UART loader settings](docs/uart-loader.md#build-the-fpga-design-once).
2. Raise **SW3** to hold the CPU in reset. Upload a matching program ELF over the
   board’s USB-UART port. The [FPGA examples](docs/fpga-programs.md) give the build
   and upload commands for each program.
3. After `Upload verified`, lower **SW3**. The program starts and its UART output
   appears in the same terminal. With SW3 down, press **BTN0** to restart it.

### Board results

Both builds below include forwarding, the M extension and the UART loader.
Resource counts and setup slack are from Vivado after routing.

| Arty A7-100T | RV32IM | RV64IM |
|:---|---:|---:|
| CPU clock | 50 MHz | 50 MHz |
| LUTs | 9,986 | 13,063 |
| Flip-flops | 2,422 | 4,074 |
| DSP blocks | 4 | 16 |
| Worst setup slack | +0.283 ns | +0.155 ns |
| Programs with expected UART output and green status LED | 10 | 12 |

The [verification results](docs/verification.md) cover individual RTL blocks,
compiled programs, ISA tests, Ripes comparisons and board runs. In the full
regression (`python3 scripts/regress.py --phase 4`), the two misaligned-access
tests fail because loads and stores require natural alignment. The two
`FENCE.I` tests are excluded. [ISA test breakdown and reproduction commands](docs/verification.md#compiled-programs-official-isa-tests-and-independent-results).
