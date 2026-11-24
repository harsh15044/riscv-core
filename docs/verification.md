# Verification

## Contents

- [ALU](#alu)
- [Immediate generator](#immediate-generator)
- [Branch unit](#branch-unit)
- [Register file](#register-file)
- [Decoder](#decoder)
- [Load/store alignment](#loadstore-alignment)
- [Instruction and data memories](#instruction-and-data-memories)
- [Single-cycle core](#single-cycle-core)
- [Image-driven CPU simulation](#image-driven-cpu-simulation)
- [UART transmitter](#uart-transmitter)
- [Memory-mapped I/O](#memory-mapped-io)
- [Single-cycle system on chip](#single-cycle-system-on-chip)
- [Pipeline baseline](#pipeline-baseline)
- [Forwarding](#forwarding)
- [Load-use stalls](#load-use-stalls)
- [Central hazard control](#central-hazard-control)
- [M extension and mixed pipeline hazards](#m-extension-and-mixed-pipeline-hazards)
- [Retirement comparison](#retirement-comparison)
- [Selectable pipelined system and serial output](#selectable-pipelined-system-and-serial-output)
- [Compiled C/assembly and software build flow](#compiled-cassembly-and-software-build-flow)
- [Compiled programs, official ISA tests and independent results](#compiled-programs-official-isa-tests-and-independent-results)
- [Arty A7-100T board connections](#arty-a7-100t-board-connections)
- [Combined RV64IM demonstration program](#combined-rv64im-demonstration-program)
- [UART program loader](#uart-program-loader)
- [FPGA program results](#fpga-program-results)
- [FPGA implementation results](#fpga-implementation-results)
- [Simulated workload performance](#simulated-workload-performance)

Commands run from the repository root. On Linux/macOS, use `python3` instead of `python`.
Windows simulation commands use Ubuntu WSL. Stage snapshots are labelled; their counts are not additive.

## ALU

### Results

| XLEN | Directed comparisons | Random comparisons | Mismatches | RTL lint |
|---|---:|---:|---:|---|
| 32 | 1,009 | 10,000 | 0 | Passed |
| 64 | 1,098 | 10,000 | 0 | Passed |

**22,107 comparisons passed**, covering all eleven normal operations and five RV64 word operations.
Incorrect and incomplete result summaries were rejected.

### How to reproduce

```sh
python scripts/test_alu.py
```

## Immediate generator

### Results

| XLEN | Assembly fixtures | Checks | Mismatches | RTL lint |
|---|---:|---:|---:|---|
| 32 | 125 | 488 | 0 | Passed |
| 64 | 125 | 488 | 0 | Passed |

**976 checks passed.** Swapped branch-immediate bits and missing summaries were rejected.

### How to reproduce

```sh
python scripts/test_imm_gen.py
```

## Branch unit

### Results

| XLEN | Taken/target cases | Mismatches | RTL lint |
|---|---:|---:|---|
| 32 | 1,804 | 0 | Passed |
| 64 | 3,340 | 0 | Passed |

**5,144 cases passed.** A faulty unsigned implementation of signed BLT was rejected.

### How to reproduce

```sh
python scripts/test_branch_unit.py
```

## Register file

### Results

| XLEN | WB_BYPASS | Paired-read checks | Mismatches | RTL lint |
|---|---:|---:|---:|---|
| 32 | 0 | 20,741 | 0 | Passed |
| 32 | 1 | 20,741 | 0 | Passed |
| 64 | 0 | 26,693 | 0 | Passed |
| 64 | 1 | 26,693 | 0 | Passed |

**94,868 checks passed.** Faulty bypass, x0, write-enable and reset implementations were rejected.

### How to reproduce

```sh
python scripts/test_regfile.py
```

## Decoder

### Results

| XLEN | M_EXT | Control checks | Mismatches | RTL lint |
|---|---:|---:|---:|---|
| 32 | 0 | 24,241 | 0 | Passed |
| 32 | 1 | 24,241 | 0 | Passed |
| 64 | 0 | 24,241 | 0 | Passed |
| 64 | 1 | 24,241 | 0 | Passed |

**96,964 checks passed.** Exact ECALL/EBREAK recognition, illegal-instruction suppression and M-setting compatibility passed.

### How to reproduce

```sh
python scripts/test_decoder.py
```

## Load/store alignment

### Results

| XLEN | Checks | Mismatches | RTL lint |
|---|---:|---:|---|
| 32 | 7,184 | 0 | Passed |
| 64 | 20,504 | 0 | Passed |

**27,688 checks passed.** Store masks, neighbouring bytes and load extension matched expected values.
Misaligned requests were correctly rejected; successful misaligned transfers are not implemented.
Nine faulty RTL copies were rejected.

### How to reproduce

```sh
python scripts/test_lsu_align.py
```

## Instruction and data memories

### Results

| Configuration | XLEN | IMEM/DMEM words | Checks | Mismatches | RTL lint |
|---|---:|---|---:|---:|---|
| Small, relocated | 32 | 5 / 5 | 1,629 | 0 | Passed |
| Small, above 4 GiB | 64 | 5 / 5 | 37,745 | 0 | Passed |
| Single word, top of address space | 32 | 1 / 1 | 1,533 | 0 | Passed |
| Single word, top of address space | 64 | 1 / 1 | 37,585 | 0 | Passed |
| Default 16 KiB each | 32 | 4,096 / 4,096 | 99,813 | 0 | Passed |
| Default 16 KiB each | 64 | 4,096 / 2,048 | 129,705 | 0 | Passed |

**308,010 checks passed**, including full-width address checks, byte writes and reset retention.

### How to reproduce

```sh
python scripts/test_memories.py
```

## Single-cycle core

### Results

| Configuration | XLEN | Program runs | Retired instructions | Checks | RTL lint |
|---|---:|---:|---:|---:|---|
| Default addresses | 32 | 16 | 159 | 1,725 | Passed |
| Default addresses | 64 | 16 | 201 | 1,825 | Passed |
| Relocated reset/TOHOST | 32 | 16 | 159 | 1,725 | Passed |
| Reset/TOHOST above 4 GiB | 64 | 16 | 222 | 1,867 | Passed |

**64 runs, 741 retirement records and 7,142 checks passed.** Sixteen faulty core copies were rejected.

### How to reproduce

```sh
python scripts/test_core_single.py
```

## Image-driven CPU simulation

### Results

| Check | Result |
|---|---|
| RV32/RV64, default/relocated maps | 40 image runs passed |
| Retirement records | 674 matched |
| Invalid configurations/runs | 36 rejected as expected |
| Corrupted result records | 16 rejected as expected |
| Reset without reloading RAM | Passed |
| Strict core RTL lint | Passed |

### How to reproduce

```sh
python scripts/test_cpu.py
```

For another complete, padded image after compiling the testbench:

```sh
vvp build/cpu/rv64.vvp +IMEM=path/to/imem.mem +DMEM=path/to/dmem.mem +TRACE=build/cpu/custom.trace +MAX_CYCLES=10000
```

## UART transmitter

### Results

| Clock/baud configuration | Clocks per bit | Cycle checks | Decoded bytes | Result |
|---|---:|---:|---:|---|
| 1 / 1 | 1 | 6,865 | 588 | Passed |
| 2 / 1 | 2 | 9,456 | 435 | Passed |
| 3 / 1 | 3 | 12,045 | 379 | Passed |
| 80 / 10 | 8 | 24,973 | 302 | Passed |
| 50 MHz / 115200 | 434 | 1,129,345 | 259 | Passed |
| 100 MHz / 115200 | 868 | Not run | Not run | Lint only, passed |

All simulated configurations had zero mismatches and passed RTL lint. Six faulty transmitter copies were rejected.

### How to reproduce

```sh
python scripts/test_uart_tx.py
```

## Memory-mapped I/O

### Results

| XLEN | UART clocks per bit | Cycle checks | Decoded UART bytes | Mismatches |
|---|---:|---:|---:|---:|
| 32 | 1 | 27,760 | 789 | 0 |
| 64 | 1 | 27,753 | 770 | 0 |
| 32 | 3 | 38,058 | 721 | 0 |
| 64 | 3 | 38,033 | 717 | 0 |
| 32 | 4 | 43,173 | 700 | 0 |
| 64 | 4 | 43,190 | 688 | 0 |

RTL lint passed at both widths. Nine faulty MMIO copies were rejected.

### How to reproduce

```sh
python scripts/test_mmio.py
```

## Single-cycle system on chip

### Results

| Memory map | XLEN | Trace-exact programs | State-checked programs | RTL lint |
|---|---:|---:|---:|---|
| Default | 32 | 8 | 4 | Passed |
| Default | 64 | 8 | 4 | Passed |
| Relocated | 32 | 8 | 4 | Passed |
| Relocated | 64 | 8 | 4 | Passed |

**60 image runs passed; 204 UART bytes matched.** Parameter-loaded images and reset-only repeats passed.
The Windows/WSL check also rejected 16 invalid runs and 12 corrupted outputs.

### How to reproduce

```sh
python scripts/test_soc.py
```

## Pipeline baseline

### Results

Earlier spaced-program baseline; later runners include this coverage.

| Memory map | XLEN | Programs | Pipeline/reference results |
|---|---:|---:|---|
| Default | 32 | 17 | Matched |
| Default | 64 | 17 | Matched |
| Relocated | 32 | 17 | Matched |
| Relocated | 64 | 17 | Matched |

**72 runs passed, with 5,209 retirement records in 5,657 cycles.** RTL lint passed; 12 invalid runs were rejected.

### How to reproduce

```sh
python scripts/test_core_pipe.py
```

## Forwarding

### Results

| Check | Result |
|---|---|
| Forwarding unit | 2,097,164 selector-pair checks passed |
| Forwarding-stage pipeline snapshot | 96 runs passed |
| Snapshot retirement records / cycles | 6,012 / 6,628 |
| Pipeline/reference traces and final state | Matched |
| Faulty RTL copies | 9 rejected |
| RTL lint | Passed |

### How to reproduce

```sh
python scripts/test_forward_unit.py
python scripts/test_core_pipe.py
```

## Load-use stalls

### Results

| Check | Result |
|---|---|
| Load-use-only detector snapshot | 2,097,168 checks passed |
| Load-use-stage pipeline snapshot | 132 runs passed |
| Snapshot retirement records / cycles | 7,154 / 8,138 |
| One-cycle stalls checked | 152 |
| Completion/dependency collisions | 4 passed |
| Resets interrupting a dependency | 4 passed |
| Faulty RTL copies | 12 rejected |
| RTL lint | Passed |

### How to reproduce

```sh
python scripts/test_hazard_unit.py
python scripts/test_core_pipe.py
```

## Central hazard control

### Results

| Check | Result |
|---|---|
| Base-I control snapshot | 2,097,296 checks passed |
| Current control including M wait/cancel | 2,097,424 checks passed |
| Integrated base-I pipeline runs | 172 passed |
| Retirement records / cycles | 7,809 / 8,997 |
| One-cycle load-use stalls checked | 156 |
| Completion/redirect collisions | 12 passed |
| Completion/dependency collisions / dependency resets | 4 / 4 passed |
| Invalid runs / faulty RTL copies | 12 / 12 rejected |
| RTL lint | Passed |

### How to reproduce

```sh
python scripts/test_hazard_unit.py
python scripts/test_core_pipe.py
```

## M extension and mixed pipeline hazards

### Results

| XLEN | Arithmetic vectors | Mismatches | RTL lint |
|---|---:|---:|---|
| 32 | 80,800 | 0 | Passed |
| 64 | 132,197 | 0 | Passed |

| Integration check | Result |
|---|---|
| Reset/cancel/restart scenarios | 168 passed |
| M-enabled core images | 82 passed on pipeline and single-cycle reference |
| Pipeline retirement records | 20,437 matched |
| M starts / M wait cycles | 1,818 / 42,418 matched |
| Older-completion cancellations / busy-division resets | 12 / 4 passed |
| Faulty RTL copies | 18 rejected |
| Base-I compatibility | 172 runs still passed |

All eight full-width M operations and five RV64 word forms passed, including divide by zero,
signed overflow and word sign extension. The single-cycle M implementation is simulation-only.

### How to reproduce

```sh
python scripts/test_muldiv.py
python scripts/test_m_core.py
```

## Retirement comparison

### Results

- Deterministic pipeline/reference retirement traces, registers, RAM and completion matched.
- Empty, truncated, modified and post-completion traces were rejected.
- Timing-dependent UART cases passed decoded-output and final-state comparisons.

### How to reproduce

```sh
python scripts/test_core_pipe.py
python scripts/test_m_core.py
python scripts/compare_traces.py build/m_core/rv32-back-to-back-single.trace build/m_core/rv32-back-to-back-pipe.trace
```

## Selectable pipelined system and serial output

### Results

| Check | Result |
|---|---|
| Selectable-SoC images | 158 passed: 152 pipeline, 6 single-cycle IM reference |
| Decoded UART bytes | 422 matched |
| Original single-cycle base-I suite | 60 runs / 204 UART bytes passed |
| M starts checked | 60 |
| Reset during division, cancellation and no repeated writes | Passed |
| Serial reruns at 434 clocks/bit | Passed |
| Invalid runs | 28 rejected |
| Faulty RTL/TB copies / corrupted checker inputs | 10 / 4 rejected |
| Configured RTL lint | Passed |

### How to reproduce

```sh
python scripts/test_soc.py
python scripts/test_soc_pipe.py
```

## Compiled C/assembly and software build flow

### Results

| Check | Result |
|---|---|
| RV32/RV64, single/pipeline, I/IM program runs | 93 passed |
| ELF/conversion/audit unit tests | 5 passed |
| Failure/corruption cases | 21 rejected as expected |
| Exact UART, return status, traces and final state | Matched |
| Reset-only repeats, relocated maps, paths with spaces | Passed |
| Build-only and waveform generation | Passed |

### How to reproduce

```sh
python scripts/test_software.py
python scripts/run_sim.py sw/examples/hello.c --xlen 32 --isa i --core pipe
python scripts/run_sim.py sw/examples/memory.c --xlen 64 --isa im --core pipe --runs 2
```

## Compiled programs, official ISA tests and independent results

### Results

| Campaign | Recorded result |
|---|---|
| Complete regression manifest | 811 PASS, 2 FAIL, 2 EXCLUDED, 1 NOT-APPLICABLE |
| Module/system/checker gates | 19 passed, including configured RTL lint |
| Compiled assembly/C programs | 196 core runs passed |
| Host-compiled C checks | 8 passed |
| Independent Ripes comparison | 20 program/width combinations, 40 core runs passed |
| Checker robustness tests | 13 passed |

| Official suite | Passing files | Passing core runs | Failed files | Excluded files |
|---|---:|---:|---:|---:|
| RV32 UI | 40 | 160 | 1 | 1 |
| RV32 UM | 8 | 16 | 0 | 0 |
| RV64 UI | 52 | 208 | 1 | 1 |
| RV64 UM | 13 | 26 | 0 | 0 |
| Total | 113 | 410 | 2 | 2 |

| Test | Outcome | Reason |
|---|---|---|
| `rv32ui/ma_data.S`, `rv64ui/ma_data.S` | FAIL | Successful misaligned loads/stores are not implemented |
| `rv32ui/fence_i.S`, `rv64ui/fence_i.S` | EXCLUDED | FENCE.I/self-modifying code is outside the supported design |
| RV64-only compiled test on RV32 | NOT-APPLICABLE | Requires RV64 instructions |

The full regression returns nonzero because of the two `ma_data.S` failures.
Independent comparisons matched 13 registers and 256 memory bytes per run using Ripes ISS models.

[riscv-tests](https://github.com/riscv-software-src/riscv-tests) revision:
`3df703cd52d5f0d8224e3c50bf03c6cb70efff98`; environment: `6de71edb142be36319e380ce782c3d1830c65d68`.
[Ripes 2.3.1](https://github.com/mortbopet/Ripes/releases/tag/v2.3.1) source:
`6b0a23d99550b8faee482bf159826c1d6efc6fce`.

### How to reproduce

```sh
python scripts/regress.py --phase 4
python scripts/regress.py --phase 4 --group programs
python scripts/regress.py --phase 4 --group official
python scripts/regress.py --phase 4 --group reference --ripes
```

Official sources are fetched at the pinned revision. `--ripes` uses an installed compatible
release or downloads/verifies it; without that flag, reference checks use stored expected values.

## Arty A7-100T board connections

### Results

| Check | Result |
|---|---|
| Board-wrapper simulation | 84 program runs passed |
| Decoded UART bytes | 168 matched |
| Clock/reset checks | 75 passed |
| Faulty clock/reset/status/pin variants | 7 rejected |
| Both widths and M settings | Configured RTL lint passed |
| Native Vivado elaboration | RV32IM/RV64IM passed with real PLL/BUFG primitives |

### How to reproduce

```sh
python scripts/test_arty.py
```

This command simulates the wrapper. For native elaboration, follow [FPGA setup](fpga.md)
and open the elaborated design with `XLEN=32` and then `64`, keeping `M_EXT=1`.

## Combined RV64IM demonstration program

### Results

| Check | Result |
|---|---|
| Pipelined-SoC simulation, CPU reset between runs | 2 runs passed |
| UART at 434 clocks/bit | 73 exact bytes per run |
| M operations in the image / starts per run | 13 forms / 29 starts |
| Adjacent dependency sequences and wrong-path stores | Passed |
| Illegal/access diagnostics | None |
| Deliberately incorrect expected answer | Failure message and nonzero status detected |
| Loader-enabled physical FPGA run and BTN0 repeat | Both printed all six OK groups and ALL PASS; green confirmed |

### How to reproduce

```sh
python scripts/test_board_demo.py
```

For hardware, use [the combined-demo commands](fpga-programs.md#12-combined-rv64im-demo).

## UART program loader

### Results

| Check | Result |
|---|---|
| RX at 16 and 434 clocks/bit | All 256 byte values, framing/reset recovery passed |
| RX at 434 clocks/bit, sender baud offset | +2% and -2% passed |
| Loader/SoC configurations | 6 passed, including RV64 maps above 4 GiB |
| Uploaded-program/reset-only application runs | 18 passed |
| Packet/session error categories | All 10 covered |
| Host protocol/ELF tests | 12 passed on Windows and Ubuntu |
| Disabled CRC, duplicate suppression or CPU hold | All 3 faulty copies rejected |
| Real-baud top-level serial probes | RV32IM and RV64IM passed |
| Full-image top-level simulation | 2 uploads, 65,536 writes, 3 application runs passed |
| Top-level TX-pin bytes | 4,784 matched |
| Loader-enabled RTL lint / native elaboration | Both widths passed; 15 external pins checked |

The full-image simulation used 16 clocks/bit; real-baud probes used 434.
These are simulation/elaboration results. Physical program results are listed below.

### How to reproduce

```sh
python scripts/test_uart_loader.py
python scripts/test_uart_loader_board.py
```

## FPGA program results

### Results

Both configurations used the pipeline, forwarding, M extension and UART loader at 50 MHz.
All 22 tested program/configuration combinations produced the expected UART output and green RGB status.

| Program/check group | RV32IM | RV64IM |
|---|---|---|
| Hello | Passed, including replacement upload | Passed, including replacement upload |
| Memory/stack/startup | Passed, including BTN0 repeat | Passed, including BTN0 repeat |
| ALU | Passed | Passed |
| Load/store byte lanes | Passed | Passed |
| Forwarding/load-use | Passed | Passed |
| Branches/jumps | Passed | Passed |
| M extension/corner cases | Passed | Passed |
| Array sum | Passed | Passed |
| Dot product | Passed | Passed |
| Division/remainder loop | Passed | Passed |
| RV64 wide/word operations | Not applicable | Passed |
| Combined demo | Not applicable | Passed, including BTN0 repeat |

| Physical record | RV32IM | RV64IM | Total |
|---|---:|---:|---:|
| Distinct passing program/configuration combinations | 10 | 12 | 22 |
| Successful UART captures with green confirmed | 12 | 15 | 27 |

Memory reset-only runs passed at both widths; the combined demo also passed its RV64 BTN0 repeat.
Rebuilt example sources produced 22 instruction/data image pairs identical to the tested inputs.

### How to reproduce

1. Follow [the individual program commands](fpga-programs.md) with a matching loader-enabled bitstream.
2. Run the ten applicable programs at each width, plus the two RV64-only programs.
3. Repeat memory with BTN0 at both widths and the combined demo with BTN0 at RV64.
4. Upload Hello, then memory, then Hello again to check program replacement without reprogramming.
5. Compare UART text and final RGB with the guide.

## FPGA implementation results

### Results

Arty A7-100T, `xc7a100tcsg324-1`, Vivado 2025.2. Whole-system loader-enabled results:

| Metric | RV32IM | RV64IM |
|---|---:|---:|
| Configured clock | 50 MHz | 50 MHz |
| LUTs | 9,986 (15.75%) | 13,063 (20.60%) |
| Flip-flops | 2,422 (1.91%) | 4,074 (3.21%) |
| LUTs as memory | 6,204 | 6,204 |
| DSPs | 4 | 16 |
| BRAM tiles | 0 | 0 |
| Clock buffers / PLLs | 2 / 1 | 2 / 1 |
| Bonded I/O | 15 | 15 |
| Setup WNS | +0.283 ns | +0.155 ns |
| Setup TNS / failing endpoints | 0 ns / 0 | 0 ns / 0 |
| Hold WHS | +0.047 ns | +0.019 ns |
| Hold THS / failing endpoints | 0 ns / 0 | 0 ns / 0 |
| Worst pulse-width slack | +3.000 ns | +3.000 ns |
| Setup-only frequency estimate | 50.72 MHz | 50.39 MHz |
| Estimated on-chip power | 0.218 W | 0.223 W |

Earlier loader-disabled builds, with Hello on RV32 and the combined demo on RV64:

| Metric | RV32IM preload | RV64IM preload |
|---|---:|---:|
| Configured clock | 50 MHz | 50 MHz |
| LUTs | 4,737 (7.47%) | 8,348 (13.17%) |
| Flip-flops | 1,840 (1.45%) | 3,365 (2.65%) |
| LUTs as memory | 2,048 | 2,048 |
| DSPs / BRAM tiles | 4 / 0 | 16 / 0 |
| Setup WNS | +5.431 ns | +2.288 ns |
| Hold WHS | +0.046 ns | +0.031 ns |
| Setup TNS / hold THS | 0 / 0 ns | 0 / 0 ns |
| Setup-only frequency estimate | 68.64 MHz | 56.46 MHz |
| Estimated on-chip power | 0.214 W | 0.221 W |

| Build | Worst reported setup path | Data delay | Routing delay |
|---|---|---:|---:|
| RV32 preload | EX/MEM destination register to EX/MEM result reset | 13.702 ns | 10.946 ns |
| RV64 preload | ID/EX valid register to multiplier DSP enable | 16.681 ns | 13.977 ns |
| RV32 loader | Loader write-address register to instruction RAM | 19.407 ns | 18.951 ns |
| RV64 loader | Loader write-address register to instruction RAM | 19.792 ns | 19.336 ns |

Specified internal timing passed at 50 MHz. Higher frequencies were not tested; the frequency
figures are setup-slack estimates, and power is a tool estimate, not a board measurement.
External I/O-delay, configuration-voltage and DSP warnings remain; full interface signoff is not claimed.
These are whole-system builds with different preload firmware, not isolated measurements of XLEN cost.

### How to reproduce

Build each width using [FPGA setup](fpga.md), with `M_EXT=1`, `LOADER_EN=1` and 16 KiB per memory.
After implementation, run these commands individually in the Vivado Tcl Console:

```tcl
open_run impl_1
set out [file join [get_property DIRECTORY [current_project]] results]
file mkdir $out
report_utilization -file [file join $out utilization.rpt]
report_timing_summary -report_unconstrained -file [file join $out timing.rpt]
report_timing -max_paths 10 -file [file join $out critical-paths.rpt]
report_power -file [file join $out power-estimate.rpt]
```

For the preload rows, use `LOADER_EN=0` with the listed firmware. Placement/routing can change
between builds, so a rebuild need not produce the identical resource/slack numbers.
For the 20 ns target, the setup-only estimate in MHz is `1000 / (20 - WNS in ns)`.

## Simulated workload performance

### Results

Pipeline, forwarding and M enabled. These are labelled retirement windows, excluding startup
and UART printing; both reset-only simulation runs gave the same window counts.

| Workload | XLEN | Retired instructions | Cycles | CPI | Calculated time at 50 MHz |
|---|---:|---:|---:|---:|---:|
| Sum 64 array entries | 32 | 328 | 518 | 1.5793 | 10.36 us |
| Sum 64 array entries | 64 | 328 | 518 | 1.5793 | 10.36 us |
| Dot product of 64 entries | 32 | 522 | 904 | 1.7318 | 18.08 us |
| Dot product of 64 entries | 64 | 522 | 904 | 1.7318 | 18.08 us |
| 64 divisions and 64 remainders | 32 | 456 | 4,934 | 10.8202 | 98.68 us |
| 64 divisions and 64 remainders | 64 | 456 | 9,030 | 19.8026 | 180.60 us |

All 22 FPGA example configurations also passed two reset-only SoC simulations each: **44 runs**.
These are directed workloads, not standard benchmark scores or onboard counter measurements.

### How to reproduce

Select `array_sum`, `dot_product` or `division`, and repeat at each width:

```powershell
$xlen = 64
$program = "array_sum"
python scripts/run_sim.py "sw/examples/fpga/$program.c" sw/examples/fpga/workloads.S --xlen $xlen --isa im --core pipe --uart-clks 434 --runs 2 --vcd --out-dir "build/performance/$program-rv$xlen"
```

1. Get `<program>_begin` and `<program>_end` addresses from the ELF symbol table. For example, in Ubuntu:

   ```sh
   riscv64-unknown-elf-nm build/performance/array_sum-rv64/program.elf
   ```

2. Open `pipe.vcd`. Observe `tb_soc.clk`, `tb_soc.cpu_retire_valid` and `tb_soc.cpu_retire_pc`.
3. Count retirement events from the begin PC through the end PC, inclusive. Cycles equal
   `(last retirement time - first retirement time) / waveform clock period + 1`.
4. Calculate `CPI = cycles / retired instructions` and `time in us at 50 MHz = cycles / 50`.
   The waveform clock scale is a simulation setting, not a measured board frequency.
