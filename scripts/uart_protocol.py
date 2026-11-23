"""Framing and stop-and-wait transfers for the FPGA UART loader."""
from dataclasses import dataclass
import binascii
import struct
import time

MAGIC = b"\x55\xaa"
HEADER = struct.Struct("<BHQH")
CAPABILITIES = struct.Struct("<BBBBHQIQI")
MAX_DATA = 256
ERRORS = {1: "CRC mismatch", 2: "unknown command", 3: "invalid length",
          4: "address or image order", 5: "unexpected sequence", 6: "not in an active load session",
          7: "incomplete images", 8: "UART framing error", 9: "partial-frame timeout",
          10: "memory write refused"}


def crc16(data):
    return binascii.crc_hqx(data, 0xffff)


@dataclass(frozen=True)
class Frame:
    opcode: int
    sequence: int
    address: int = 0
    data: bytes = b""

    def encode(self):
        if (not 0 <= self.opcode <= 255 or not 0 <= self.sequence <= 65535
                or not 0 <= self.address < 1 << 64 or len(self.data) > MAX_DATA):
            raise ValueError("invalid loader frame fields")
        body = HEADER.pack(self.opcode, self.sequence, self.address, len(self.data)) + self.data
        return MAGIC + body + struct.pack("<H", crc16(body))


def decode_frame(raw):
    if len(raw) < 17 or raw[:2] != MAGIC:
        raise ValueError("missing loader frame header")
    op, seq, address, length = HEADER.unpack(raw[2:15])
    if length > MAX_DATA or len(raw) != 17 + length:
        raise ValueError("invalid loader frame length")
    if struct.unpack("<H", raw[-2:])[0] != crc16(raw[2:-2]):
        raise ValueError("invalid loader frame CRC")
    return Frame(op, seq, address, raw[15:-2])


def read_frame(port, deadline):
    def exact(count):
        data = bytearray()
        while len(data) < count:
            if time.monotonic() >= deadline:
                raise TimeoutError("loader response timed out; check SW3, the bitstream and serial port")
            data.extend(port.read(count - len(data)))
        return bytes(data)

    matched = False
    while time.monotonic() < deadline:
        value = exact(1)[0]
        if not matched or value != 0xaa:
            matched = value == 0x55
            continue
        header = exact(HEADER.size)
        length = HEADER.unpack(header)[3]
        matched = False
        if length > MAX_DATA:
            continue
        raw = MAGIC + header + exact(length + 2)
        try:
            return decode_frame(raw)
        except ValueError:
            # Ignore a damaged reply and keep looking until this attempt's deadline.
            continue
    raise TimeoutError("loader response timed out")


class Client:
    def __init__(self, port, timeout=3.0, retries=3):
        if timeout <= 0 or not 0 <= retries <= 10:
            raise ValueError("timeout must be positive; retries must be 0..10")
        self.port, self.timeout, self.retries = port, timeout, retries
        self.packets = 0
        self.retry_count = 0

    def exchange(self, request):
        encoded = request.encode()
        failure = None
        for attempt in range(self.retries + 1):
            if attempt:
                self.retry_count += 1
            self.port.write(encoded)
            self.port.flush()
            deadline = time.monotonic() + self.timeout
            try:
                while True:
                    reply = read_frame(self.port, deadline)
                    if reply.sequence != request.sequence:
                        continue
                    if reply.address != 0:
                        raise ValueError("loader reply has a nonzero address")
                    if reply.opcode == ord("E"):
                        if len(reply.data) != 1:
                            raise ValueError("malformed loader error")
                        code = reply.data[0]
                        message = ERRORS.get(code, f"unknown error {code}")
                        if code in (1, 8, 9):
                            failure = TimeoutError(message)
                            break
                        raise ValueError(f"loader rejected {chr(request.opcode)}: {message}")
                    if request.opcode == ord("I"):
                        if reply.opcode != ord("I"):
                            raise ValueError("wrong capability response")
                    elif reply.opcode != ord("K") or reply.data != bytes([request.opcode]):
                        raise ValueError("loader acknowledged the wrong command")
                    self.packets += 1
                    return reply
            except TimeoutError as error:
                failure = error
        raise TimeoutError(f"loader transfer failed after {self.retries + 1} attempts: {failure}")


@dataclass(frozen=True)
class Board:
    xlen: int
    m_ext: int
    flags: int
    max_data: int
    imem_base: int
    imem_bytes: int
    dmem_base: int
    dmem_bytes: int

    @classmethod
    def from_reply(cls, reply):
        if reply.opcode != ord("I") or len(reply.data) != CAPABILITIES.size:
            raise ValueError("invalid board capability response")
        version, xlen, m_ext, flags, maximum, ibase, ibytes, dbase, dbytes = CAPABILITIES.unpack(reply.data)
        if version != 1 or xlen not in (32, 64) or m_ext not in (0, 1) or not 1 <= maximum <= MAX_DATA:
            raise ValueError("unsupported loader version or configuration")
        if not flags & 1:
            raise ValueError("raise SW3 before uploading")
        return cls(xlen, m_ext, flags, maximum, ibase, ibytes, dbase, dbytes)


def upload(client, board, instruction_bytes, data_bytes, progress=None):
    if len(instruction_bytes) != board.imem_bytes or len(data_bytes) != board.dmem_bytes:
        raise ValueError("upload must cover both complete memory images")
    client.exchange(Frame(ord("B"), 0))
    seq, sent = 1, 0
    for base, image in ((board.imem_base, instruction_bytes), (board.dmem_base, data_bytes)):
        for offset in range(0, len(image), board.max_data):
            payload = image[offset:offset + board.max_data]
            client.exchange(Frame(ord("L"), seq, base + offset, payload))
            seq = (seq + 1) & 0xffff
            sent += len(payload)
            if progress:
                progress(sent, board.imem_bytes + board.dmem_bytes)
    client.exchange(Frame(ord("G"), seq))
    return sent
