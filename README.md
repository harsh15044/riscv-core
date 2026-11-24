# RISC-V Processor

A configurable five-stage pipelined RISC-V processor for the Arty A7-100T FPGA board.

The RTL implements RV32I/RV64I execution, forwarding, central hazard control and optional integer
multiplication/division. Set `M_EXT=1` on `core_pipe` for RV32IM/RV64IM; existing base-I builds
default to `M_EXT=0`. The single-cycle core is retained as a simulation reference.

For the complete system, set `PIPELINED=1` and `M_EXT=1` on `soc_top`. Both core selections
use the same instruction/data memories, UART and switch/LED registers. The wrapper defaults
remain single-cycle base-I for existing builds.

Interfaces and reproducible simulation results are in `docs/interfaces.md` and `docs/verification.md`.
To compile and run your own C or assembly programs, follow [the software guide](docs/software.md).
Run the combined verification campaign with `python scripts/regress.py --phase 4`;
add `--ripes` to regenerate the independent reference results with Ripes.
See [test results and instructions](docs/verification.md#compiled-programs-official-isa-tests-and-independent-results),
including the unimplemented misaligned-access cases.
The Arty board wrapper, 50 MHz clock/reset circuits and pin constraints are in
`fpga/arty_a7_100t/`; see [board connections](docs/interfaces.md#arty-a7-100t-board-connections).
Run their simulation checks with `python scripts/test_arty.py`.
Both RV32IM and RV64IM have been implemented at 50 MHz and have produced the expected UART
output on the Arty A7-100T: Hello on RV32 and the combined self-check program on RV64.
The loader-enabled RV64 demo also reproduced its output after BTN0 with green observed.
Vivado warnings and known ISA limitations remain documented. See [FPGA programming and builds](docs/fpga.md).

Optional UART program loading is available with `LOADER_EN=1` on `top_arty`.
After one loader-enabled bitstream build, upload a new ELF through USB-UART without
rebuilding the hardware. See [the loader guide](docs/uart-loader.md).
Both loader-enabled widths have routed timing and physical program checks at 50 MHz.
Run the [FPGA example programs individually](docs/fpga-programs.md), including their
build/upload commands and expected output.
