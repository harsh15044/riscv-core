#!/usr/bin/env python3
"""Upload a linked ELF through the optional UART loader, then show program output."""
import argparse
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from elf2hex import convert
from sw_common import MemoryMap
from uart_protocol import Board, Client, Frame, upload


def prepare_images(elf, board):
    memory = MemoryMap(xlen=board.xlen, imem_base=board.imem_base, imem_bytes=board.imem_bytes,
                       dmem_base=board.dmem_base, dmem_bytes=board.dmem_bytes).validate()
    with TemporaryDirectory(prefix="riscv-uart-") as temporary:
        output = Path(temporary)
        convert(elf, memory, output)
        images = []
        for name, word_bytes in (("imem", 4), ("dmem", board.xlen // 8)):
            words = (output / (name + ".mem")).read_text(encoding="ascii").splitlines()
            images.append(b"".join(int(word, 16).to_bytes(word_bytes, "little") for word in words))
        return tuple(images)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("elf", type=Path)
    parser.add_argument("--port", required=True, help="board serial port, e.g. COM11")
    parser.add_argument("--baud", type=int, default=115200)
    parser.add_argument("--timeout", type=float, default=3.0)
    parser.add_argument("--retries", type=int, default=3)
    parser.add_argument("--no-console", action="store_true", help="exit after the upload acknowledgement")
    args = parser.parse_args()
    try:
        if not args.elf.is_file():
            raise ValueError("ELF file does not exist; build it with scripts/build_sw.py first")
        if args.baud <= 0:
            raise ValueError("baud must be positive")
        # Native Windows uses COM ports directly; this command deliberately does not dispatch to WSL.
        import serial
        print("Raise SW3. Close any other terminal using this serial port.", flush=True)
        with serial.Serial(args.port, args.baud, timeout=0.05, write_timeout=args.timeout,
                           rtscts=False, dsrdtr=False) as port:
            port.reset_input_buffer()
            client = Client(port, args.timeout, args.retries)
            board = Board.from_reply(client.exchange(Frame(ord("I"), 0)))
            print(f"Board: RV{board.xlen}{'IM' if board.m_ext else 'I'}, "
                  f"IMEM {board.imem_bytes} bytes, DMEM {board.dmem_bytes} bytes", flush=True)
            instructions, data = prepare_images(args.elf, board)
            sent = upload(client, board, instructions, data)
            print(f"Upload verified: {sent} bytes, {client.packets} acknowledged packets, "
                  f"{client.retry_count} retries.", flush=True)
            print("Lower SW3 to run. BTN0 reruns this image without another upload.", flush=True)
            if not args.no_console:
                print("Console open; Ctrl+C exits.", flush=True)
                try:
                    while True:
                        received = port.read(port.in_waiting or 1)
                        if received:
                            sys.stdout.buffer.write(received)
                            sys.stdout.buffer.flush()
                except KeyboardInterrupt:
                    print("\nConsole closed.", flush=True)
        return 0
    except ImportError as error:
        print(f"ERROR: {error}. Install pyserial and pyelftools for this Python interpreter.", file=sys.stderr)
        return 2
    except (OSError, ValueError, TimeoutError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\nUpload interrupted. Keep SW3 up and retry a complete upload.", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
