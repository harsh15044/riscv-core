# Loading programs over UART

The optional loader replaces instruction and data RAM through the board's USB-UART port.
Build and program a loader-enabled bitstream once. Later program changes need only a new
ELF upload. Changing XLEN, M support or processor RTL still requires a new bitstream.

## Build the FPGA design once

Follow [the FPGA build instructions](fpga.md#rebuild-from-source), including all `.v` files
in `rtl/soc`. Set `LOADER_EN=1` on `top_arty`, together with the desired `XLEN` and `M_EXT`.
Keep valid `IMEM_INIT`/`DMEM_INIT` paths for elaboration; the loader waits for an upload
before executing, even if those files contain a program. The XDC includes RX on A9 and TX
on D10. Rebuild synthesis, implementation and bitstream, check timing, then program it.

The existing prebuilt Hello/demo bitstreams have `LOADER_EN=0` and cannot accept uploads.
Loader-enabled RV32IM and RV64IM builds meet their specified internal timing at 50 MHz
and have run the [FPGA example programs](fpga-programs.md). That guide lists individual
build/upload commands and expected output.

## Upload and run

Install the sender's dependencies in native Windows Python:

```powershell
python -m pip install pyserial pyelftools
```

1. Build a program matching the FPGA's width and ISA. For an RV64IM build:

   ```powershell
   python scripts/build_sw.py sw/examples/hello.c --xlen 64 --isa im --out-dir build/hello64
   ```

2. Raise **SW3**. This stops the CPU and enters load mode. Close miniterm or any other
   program using the serial port.
3. Upload the ELF using the port shown in Device Manager:

   ```powershell
   python scripts/uart_load.py build/hello64/program.elf --port COM11
   ```

4. Wait for `Upload verified`, then lower **SW3**. The sender stays open to show program
   output. Ctrl+C closes it. Add `--no-console` to exit after uploading instead.
5. **BTN0** restarts the uploaded program without erasing RAM. Raise SW3 again to replace it.

SW0–SW2 remain available to the application. SW3 is reserved for load/run control when
the loader is enabled. The port uses 115200 baud, 8N1, without flow control. The sender
uses the Windows COM port directly; the software compiler continues to use WSL.

The sender queries the memory map and converts the ELF into complete RAM images. Unused
instruction space receives NOPs; unused data and BSS receive zero. Each default upload
replaces 16 KiB of instructions and 16 KiB of data. The ELF must fit the board's map;
compile for base-I when `M_EXT=0`. ELF conversion does not prove that every instruction
is supported by the selected CPU.

## Reset and failed uploads

The CPU stays reset throughout loading and after an incomplete upload. Packet checks
finish before that packet writes RAM. Lost acknowledgements can be retried without
writing the same packet twice. CRC16 detects transfer errors; it is not authentication.

An interrupted upload may have changed part of RAM. Keep SW3 up and rerun the sender to
replace both images completely. Lowering SW3 early cannot run a partial image. Re-entering
load mode invalidates the previous image. BTN0 preserves a completed upload; loss of PLL
lock clears its validity. Power-off loses the FPGA configuration and RAM contents.

## Packet format

All multibyte fields are little-endian. Both requests and replies use:

| Field | Bytes | Meaning |
|---|---:|---|
| Magic | 2 | `55 AA` |
| Opcode | 1 | Command or response |
| Sequence | 2 | Request number, echoed in the reply |
| Address | 8 | Absolute byte address; zero in replies |
| Length | 2 | Payload length, at most 256 |
| Payload | Length | Data |
| CRC16 | 2 | CCITT: polynomial 0x1021, initial 0xFFFF, no reflection/final XOR |

CRC covers opcode through payload. The inter-byte timeout is 250 ms. The host sends one
packet and waits for its reply; defaults are a 3-second reply timeout and three retries.
Only an identical retry of the immediately previous successful command is acknowledged
without repeating its effects.

| Command | Address / payload | Action |
|---|---|---|
| `I` | Zero / empty | Query capabilities; does not advance the upload sequence |
| `B` | Zero / empty, sequence 0 | Begin a fresh full upload; next sequence is 1 |
| `L` | Next absolute address / 1–256 bytes | Write IMEM in increasing order, then DMEM |
| `G` | Zero / empty | Validate full coverage and permit execution after SW3 goes down |

Packets cannot skip bytes or cross a memory-region boundary. `L` and `G` advance the
16-bit sequence, wrapping at 65535. Responses are `K` with the original command byte,
`E` with one error byte, or `I` with the 30-byte capability payload:
version/u8, XLEN/u8, M enabled/u8, flags/u8, max payload/u16, IMEM base/u64,
IMEM bytes/u32, DMEM base/u64, DMEM bytes/u32. Flags bit0 means load mode; bit1 means
a complete image is valid. Protocol version is 1.

| Error | Meaning |
|---:|---|
| 1 | CRC mismatch |
| 2 | Unknown command |
| 3 | Invalid length or control-command address |
| 4 | Invalid address/order or a packet crossing a region boundary |
| 5 | Wrong sequence |
| 6 | No active upload session or wrong mode |
| 7 | Images incomplete |
| 8 | UART framing error |
| 9 | Inter-byte timeout |
| 10 | Memory refused a write |

## Checks

```powershell
python scripts/test_uart_loader.py
python scripts/test_uart_loader_board.py
```

These commands use the installed simulation tools through WSL on Windows. They do not
program the board. The board-port check transfers two complete images and can take
several minutes. Results and the exact test scope are in [verification.md](verification.md#uart-program-loader).
