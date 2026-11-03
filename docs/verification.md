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
