# FPGA programming and builds

The target is an Arty A7-100T (`xc7a100tcsg324-1`). Both builds use the five-stage pipeline,
forwarding and M extension at 50 MHz. The RV32 bitstream contains Hello; the RV64 bitstream
contains the combined memory/hazard/branch/word/M/MMIO self-check program.

## Use the prebuilt bitstreams

The submission ZIP contains `hardware/rv32im/rv32im-hello.bit` and
`hardware/rv64im/rv64im-demo.bit`. A `.bit` file configures the FPGA and includes the
program/data memory contents. Programming it does not require a compiler or a synthesis run.

1. Connect the board's PROG/UART USB port with a data cable and power the board.
2. In Vivado, open **Hardware Manager → Open Target → Auto Connect**.
3. Right-click the detected FPGA → **Program Device** and select the desired `.bit` file.
4. Open the board's serial port at **115200 baud, 8 data bits, no parity, 1 stop bit**,
   with flow control disabled. For example, with pySerial installed:

   ```powershell
   python -m serial.tools.miniterm COM11 115200
   ```

   Replace COM11 with the port shown by Windows Device Manager. Exit miniterm with Ctrl+].
5. Press and release **BTN0 after opening the terminal**. The program starts immediately
   after programming, so this reset lets the terminal capture the complete output.

RV32 output:

```text
Hello from RISC-V
0x0000002A
```

RV64 output:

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

The RGB LED indicates the final result after the UART drains: green for PASS, red for
failure/diagnostics, red+green for a halt without PASS. In the RV64 demo, the four ordinary
LEDs show the switches sampled during the run. Press BTN0 to sample another switch setting.

CPU reset restarts execution without reloading RAM. Reprogramming loads the initial images
again. USB/JTAG programming is temporary; after power-off, load the bitstream again unless
the board has been separately configured for flash boot. This project does not set up flash boot.

## Rebuild from source

Use the existing software tools described in [software.md](software.md) to build the images:

```powershell
python scripts/build_sw.py sw/examples/hello.c --xlen 32 --isa im --out-dir build/fpga/hello-rv32
python scripts/build_sw.py sw/examples/board_demo.c sw/examples/board_checks.S --xlen 64 --isa im --out-dir build/fpga/board-rv64
```

Create a Vivado RTL project under `build/`, select the exact FPGA part above and add:

- The `.v` files from `rtl/core`, `rtl/mem`, `rtl/soc` and `fpga/arty_a7_100t`.
- `rtl/core/rv_defs.vh`, with `rtl/core` as an include directory.
- `fpga/arty_a7_100t/arty_a7_100t.xdc` as constraints.

Set `top_arty` as top. Simulation files, including `sim/tb/arty_clock_models.v`, are not
Vivado design sources; Vivado supplies the real PLL/clock-buffer primitives.

For RV64, set these in the Tcl Console, replacing the source location:

```tcl
set root [file normalize {C:/path/to/source}]
set_property include_dirs [list "$root/rtl/core"] [current_fileset]
set images "$root/build/fpga/board-rv64"
set_property generic [list XLEN=64 M_EXT=1 \
    "IMEM_INIT=\"$images/imem.mem\"" "DMEM_INIT=\"$images/dmem.mem\""] [current_fileset]
```

For RV32, use `XLEN=32` and the `hello-rv32` image directory. Keep M enabled for these builds.
When reusing a project, save the previous bitstream/reports, then reset `synth_1` and its
dependent implementation run. Run **Synthesis → Implementation**, inspect final routed
setup/hold timing and design-rule messages, then **Generate Bitstream**.
Use the new `.bit` file from `<project>.runs/impl_1/` in Hardware Manager.

## Results and limits

The optional [UART loader](uart-loader.md) uses `LOADER_EN=1` on `top_arty`.
Include `rtl/soc/uart_rx.v` and `uart_loader.v` along with the other design sources.
Add `LOADER_EN=1` to the generic list above, rebuild once and check the new routed timing.
Then SW3 up selects uploading and SW3 down runs a complete uploaded image. BTN0 reruns it.
The prebuilt bitstreams above have the loader disabled. Existing 50 MHz results apply
to those earlier builds; loader-enabled timing and physical transfers remain pending.

Both widths meet their configured internal timing at 50 MHz and have produced the expected
physical UART output. The extra physical RV64 reset-repeat/RGB check is deferred; two
reset-only RV64 runs already pass in simulation. Timing/methodology/DRC warnings remain in
the supplied reports, including external I/O-delay, reset, configuration-voltage and DSP
recommendations. These builds are not claimed as warning-free signoff or verified maximum
frequencies. The known ISA test failures/exclusions are listed in [verification.md](verification.md).

Source pin assignments and board interfaces are described in [interfaces.md](interfaces.md#arty-a7-100t-board-connections).
