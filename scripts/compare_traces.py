#!/usr/bin/env python3
"""Compare complete deterministic retirement traces; timing is not part of a packet."""
import argparse
from pathlib import Path
import sys

HEADER = "run order pc instr next_pc rd_we rd rd_value mem_we mem_addr mem_size mem_mask mem_data halt_reason"


def read_trace(path):
    lines = Path(path).read_text(encoding="utf-8").splitlines()
    if not lines or lines[0] != HEADER:
        raise ValueError(f"{path}: missing trace header")
    packets = []
    run = order = 0
    complete = False
    for number, line in enumerate(lines[1:], 2):
        fields = line.split()
        if len(fields) != 14:
            raise ValueError(f"{path}:{number}: expected fourteen fields")
        try:
            packet = (int(fields[0], 10), *(int(value, 16) for value in fields[1:]))
        except ValueError as error:
            raise ValueError(f"{path}:{number}: invalid numeric field") from error
        if any(value < 0 or value >= (1 << 64) for value in packet):
            raise ValueError(f"{path}:{number}: field outside unsigned 64-bit range")
        if packet[0] != run:
            if packet[0] != run + 1 or (run and not complete):
                raise ValueError(f"{path}:{number}: incomplete/nonsequential run")
            run, order, complete = packet[0], 0, False
        if not run or complete or packet[1] != order or packet[-1] not in (0, 1, 2, 3):
            raise ValueError(f"{path}:{number}: invalid order or completion")
        complete = packet[-1] != 0
        order += 1
        packets.append(packet)
    if not packets or not complete:
        raise ValueError(f"{path}: empty or incomplete trace")
    return packets


def compare_traces(left, right):
    a, b = read_trace(left), read_trace(right)
    for index, (first, second) in enumerate(zip(a, b)):
        if first != second:
            raise ValueError(f"retirement mismatch at packet {index}: {first} != {second}")
    if len(a) != len(b):
        raise ValueError(f"retirement count mismatch: {len(a)} != {len(b)}")
    return len(a), a[-1][0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("left", type=Path)
    parser.add_argument("right", type=Path)
    args = parser.parse_args()
    try:
        records, runs = compare_traces(args.left, args.right)
        print(f"PASS traces: {records} retirement records across {runs} runs match")
        return 0
    except (OSError, ValueError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
