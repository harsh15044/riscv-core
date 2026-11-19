#!/usr/bin/env python3
"""Check M arithmetic, exact latency, input capture and reset/cancel priority."""
import hashlib
import json
import os
from pathlib import Path
import random
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build/muldiv"
SOURCES = ("rtl/core/muldiv.v", "sim/tb/tb_muldiv.v", "scripts/test_muldiv.py")
SEED = 0x4D554C44
RANDOM_PER_OP = 10000


def signed(value, bits):
    return value - (1 << bits) if value & (1 << (bits - 1)) else value


def expected(width, op, word, a, b):
    bits = 32 if word else width
    mask = (1 << bits) - 1
    a, b = a & mask, b & mask
    sa, sb = signed(a, bits), signed(b, bits)
    special = False
    if op == 0:
        value = a * b
    elif op < 4:
        value = ((sa if op in (1, 2) else a) * (sb if op == 1 else b)) >> bits
    else:
        left, right = (sa, sb) if op % 2 == 0 else (a, b)
        special = b == 0 or (op % 2 == 0 and sa == -(1 << (bits-1)) and sb == -1)
        if b == 0:
            value = a if op >= 6 else mask
        else:
            quotient = abs(left) // abs(right)
            if (left < 0) != (right < 0):
                quotient = -quotient
            value = left - quotient * right if op >= 6 else quotient
    value &= mask
    if word:
        value = signed(value, 32)
    cycles = 2 if op < 4 else 0 if special else bits + 1
    return value & ((1 << width) - 1), cycles


def generate(width):
    rng = random.Random(SEED + width)
    mask = (1 << width) - 1
    edges = sorted({x & mask for x in (0, 1, 2, 3, -1, -2, 1 << (width-1),
                   (1 << (width-1)) - 1, (1 << (width-1)) + 1, 0x80000000,
                   0x7fffffff, 0xffffffff, 0x1234567887654321)})
    for word in ((0, 1) if width == 64 else (0,)):
        for op in range(8):
            if word and op in (1, 2, 3):
                continue
            for a in edges:
                for b in edges:
                    yield op, word, a, b, *expected(width, op, word, a, b)
            for _ in range(RANDOM_PER_OP):
                a, b = rng.getrandbits(width), rng.getrandbits(width)
                yield op, word, a, b, *expected(width, op, word, a, b)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    if os.name == "nt":
        try:
            path = subprocess.check_output(["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)],
                                           text=True, timeout=30).strip()
            return subprocess.call(["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec", "python3", "-B",
                                    "scripts/test_muldiv.py"], timeout=900)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv, timeout=300):
        result = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    try:
        versions = {tool: run(tool + "-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        help_result = subprocess.run(["verilator", "--help"], capture_output=True, text=True, timeout=60)
        quiet = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_result.stdout + help_result.stderr, re.M) else []
        results = []
        for width in (32, 64):
            lint = run(f"lint-{width}", ["verilator", *quiet, "--lint-only", "--language", "1364-2005", "-Wall",
                                        "--top-module", "muldiv", f"-GXLEN={width}", "rtl/core/muldiv.v"])
            if lint.strip():
                raise RuntimeError(f"unexpected lint output:\n{lint}")
            cases = OUT / f"rv{width}.cases"
            count = 0
            with cases.open("w", encoding="ascii") as stream:
                for op, word, a, b, value, cycles in generate(width):
                    stream.write(f"{op:x} {word} {a:x} {b:x} {value:x} {cycles}\n")
                    count += 1
            image = OUT / f"tb_muldiv{width}.vvp"
            run(f"compile-{width}", ["iverilog", "-g2005", "-Wall", "-s", "tb_muldiv", f"-Ptb_muldiv.XLEN={width}",
                                      "-o", str(image), "rtl/core/muldiv.v", "sim/tb/tb_muldiv.v"])
            output = run(f"simulation-{width}", ["vvp", str(image), f"+CASES={cases}", f"+COUNT={count}"])
            summary = re.findall(r"^MULDIV_RESULT VECTORS=(\d+) HANDSHAKES=(\d+) FAIL=(\d+)$", output, re.M)
            handshakes = 104 if width == 64 else 64
            if (len(summary) != 1 or tuple(map(int, summary[0])) != (count, handshakes, 0)
                    or re.search(r"(?:^|\n)(?:FAIL\b|WARNING:|ERROR:|FATAL:)", output)):
                raise RuntimeError(f"failed or incomplete simulation:\n{output}")
            results.append({"xlen": width, "vectors": count, "handshakes": handshakes, "result": "PASS",
                            "fixture_sha256": hashlib.sha256(cases.read_bytes()).hexdigest()})
            print(f"PASS muldiv XLEN={width}: {count} arithmetic cases, {handshakes} reset/cancel/restart cases, lint clean", flush=True)
        (OUT / "results.json").write_text(json.dumps({"tools": versions, "seed": SEED,
            "random_per_operation": RANDOM_PER_OP, "results": results,
            "sha256": {name: hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in SOURCES}}, indent=2) + "\n")
        return 0
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
