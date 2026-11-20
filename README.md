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
FPGA synthesis, timing and physical board validation remain pending.
