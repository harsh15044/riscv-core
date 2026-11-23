"""Check uploader framing, retries and ELF preparation without opening a serial port."""
from dataclasses import replace
from pathlib import Path
import struct
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from uart_protocol import Board, CAPABILITIES, Client, Frame, crc16, decode_frame, read_frame, upload
from uart_load import prepare_images
from sw_common import MemoryMap
from test_sw_tools import fixture


class Port:
    def __init__(self, responder):
        self.responder, self.received, self.writes = responder, bytearray(), []

    def write(self, data):
        self.writes.append(data)
        self.received.extend(self.responder(data, len(self.writes)))
        return len(data)

    def flush(self):
        pass

    def read(self, count):
        if not self.received:
            time.sleep(0.0001)
        data = bytes(self.received[:count])
        del self.received[:count]
        return data


def capabilities(xlen=64, flags=1):
    return Frame(ord("I"), 0, data=CAPABILITIES.pack(1, xlen, 1, flags, 256, 0, 512, 0x10000, 64))


class UploaderTests(unittest.TestCase):
    def test_crc_known_answer_and_frame_boundaries(self):
        self.assertEqual(crc16(b"123456789"), 0x29b1)
        for size in (0, 1, 255, 256):
            for sequence in (0, 65535):
                frame = Frame(ord("L"), sequence, (1 << 64)-1, bytes(range(256))[:size])
                self.assertEqual(decode_frame(frame.encode()), frame)

    def test_reject_bad_frame_fields(self):
        for frame in (Frame(256, 0), Frame(1, -1), Frame(1, 65536), Frame(1, 0, -1),
                      Frame(1, 0, 1 << 64), Frame(1, 0, data=bytes(257))):
            with self.subTest(frame=frame), self.assertRaises(ValueError):
                frame.encode()

    def test_reject_damage_and_length(self):
        good = Frame(ord("L"), 7, 0x10000, b"hello").encode()
        for index in range(len(good)):
            damaged = bytearray(good)
            damaged[index] ^= 1
            with self.subTest(index=index), self.assertRaises(ValueError):
                decode_frame(damaged)
        for raw in (b"", good[:-1], good + b"x"):
            with self.assertRaises(ValueError):
                decode_frame(raw)

    def test_stream_resynchronises_after_junk_and_damaged_reply(self):
        frame = Frame(ord("K"), 3, data=b"L")
        bad = bytearray(frame.encode()); bad[-1] ^= 1
        port = Port(lambda *_: b"")
        port.received.extend(b"noise\x55" + bytes(bad) + frame.encode())
        self.assertEqual(read_frame(port, time.monotonic()+0.1), frame)

    def test_partial_reply_times_out(self):
        port = Port(lambda *_: b"")
        port.received.extend(b"\x55\xaa\x49")
        with self.assertRaises(TimeoutError):
            read_frame(port, time.monotonic()+0.003)

    def test_lost_ack_retries_identical_packet(self):
        def answer(raw, attempt):
            request = decode_frame(raw)
            return b"" if attempt == 1 else Frame(ord("K"), request.sequence, data=b"L").encode()
        port = Port(answer)
        client = Client(port, timeout=0.003, retries=1)
        client.exchange(Frame(ord("L"), 5, 0x10000, b"abc"))
        self.assertEqual(port.writes[0], port.writes[1])
        self.assertEqual(client.retry_count, 1)

    def test_retry_limit_and_device_rejection(self):
        client = Client(Port(lambda *_: b""), timeout=0.002, retries=2)
        with self.assertRaises(TimeoutError):
            client.exchange(Frame(ord("I"), 0))
        self.assertEqual(len(client.port.writes), 3)
        port = Port(lambda *_: Frame(ord("E"), 2, data=b"\x04").encode())
        with self.assertRaisesRegex(ValueError, "address"):
            Client(port).exchange(Frame(ord("L"), 2))
        self.assertEqual(len(port.writes), 1)

    def test_transient_crc_error_retries(self):
        port = Port(lambda raw, n: Frame(ord("E") if n == 1 else ord("K"), 1,
                                      data=b"\x01" if n == 1 else b"B").encode())
        client = Client(port, timeout=0.01, retries=1)
        client.exchange(Frame(ord("B"), 1))
        self.assertEqual(client.retry_count, 1)
        self.assertEqual(port.writes[0], port.writes[1])

    def test_wrong_sequence_is_ignored_but_wrong_ack_is_rejected(self):
        port = Port(lambda *_: Frame(ord("K"), 6, data=b"L").encode()
                    + Frame(ord("K"), 7, data=b"L").encode())
        Client(port).exchange(Frame(ord("L"), 7))
        for reply in (Frame(ord("K"), 7, data=b"G"), Frame(ord("K"), 7, 1, b"L"),
                      Frame(ord("E"), 7, data=b"")):
            with self.subTest(reply=reply), self.assertRaises(ValueError):
                Client(Port(lambda *_: reply.encode())).exchange(Frame(ord("L"), 7))

    def test_capabilities_are_validated(self):
        board = Board.from_reply(capabilities())
        self.assertEqual((board.xlen, board.imem_bytes, board.dmem_bytes), (64, 512, 64))
        for index, bad in ((0, 2), (1, 16), (2, 2), (3, 0), (4, 0), (4, 257)):
            fields = list(CAPABILITIES.unpack(capabilities().data))
            fields[index] = bad
            with self.subTest(index=index, bad=bad), self.assertRaises(ValueError):
                Board.from_reply(Frame(ord("I"), 0, data=CAPABILITIES.pack(*fields)))

    def test_complete_images_and_command_order(self):
        board = Board.from_reply(capabilities())
        port = Port(lambda raw, _: Frame(ord("K"), decode_frame(raw).sequence,
                                        data=bytes([decode_frame(raw).opcode])).encode())
        instruction = bytes(range(256))*2
        data = bytes(range(64))
        self.assertEqual(upload(Client(port), board, instruction, data), 576)
        requests = list(map(decode_frame, port.writes))
        self.assertEqual([chr(p.opcode) for p in requests], list("BLLLG"))
        self.assertEqual([p.sequence for p in requests], list(range(5)))
        self.assertEqual([p.address for p in requests[1:-1]], [0, 256, 0x10000])
        self.assertEqual(b"".join(p.data for p in requests[1:-1]), instruction+data)
        with self.assertRaises(ValueError):
            upload(Client(port), board, instruction[:-1], data)

    def test_elf_width_packing_gaps_bss_and_high_addresses(self):
        with tempfile.TemporaryDirectory() as temp:
            source = Path(temp)/"program.elf"
            for width, high in ((32, 0), (64, 0), (64, 1 << 32)):
                memory = MemoryMap(width, high, high+0x10000, imem_bytes=512, dmem_bytes=64)
                board = replace(Board.from_reply(capabilities(width)), imem_base=high, dmem_base=high+0x10000)
                source.write_bytes(fixture(memory))
                instruction, data = prepare_images(source, board)
                self.assertEqual(instruction, b"\x13\x00\x00\x00"*128)
                self.assertEqual(data, b"\x78\x56\x34\x12" + bytes(60))
                wrong = replace(board, xlen=64 if width == 32 else 32)
                with self.assertRaises(ValueError):
                    prepare_images(source, wrong)
            source.write_bytes(b"not an ELF")
            with self.assertRaises(ValueError):
                prepare_images(source, Board.from_reply(capabilities()))


if __name__ == "__main__":
    unittest.main()
