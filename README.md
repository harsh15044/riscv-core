# RISC-V Processor

A configurable five-stage pipelined RISC-V processor for the Arty A7-100T FPGA board.

The RTL implements RV32I/RV64I execution, forwarding, central hazard control and optional integer
multiplication/division. Set `M_EXT=1` on `core_pipe` for RV32IM/RV64IM; existing base-I builds
default to `M_EXT=0`. The single-cycle core is retained as a simulation reference.

Interfaces and reproducible simulation results are in `docs/interfaces.md` and `docs/verification.md`.
FPGA synthesis, timing and physical board validation remain pending.
