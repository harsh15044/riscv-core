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
