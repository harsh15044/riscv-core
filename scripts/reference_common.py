"""Parsing and provenance checks for independently captured Ripes results."""
import hashlib
import json
import re
from pathlib import Path

from sw_common import ROOT
from verification import digest, memory_bytes, symbols
from external_tools import RIPES

RIPES_VERSION = "2.3.1"
RIPES_COMMIT = "6b0a23d99550b8faee482bf159826c1d6efc6fce"
RIPES_EXE_SHA256 = "6138864c16e122a1024099ffdec6fac34ccdb81cd97be0ceb450027b93bf8eb6"
OBSERVED = [0, 8, 9, *range(18, 28)]
CASES = [(name, width, "i", 1) for name in ("alu", "immediate", "shifts", "control", "memory", "memory_unsigned", "algorithm") for width in (32, 64)]
CASES += [("word", 64, "i", 1)]
CASES += [(name, width, "im", 3) for name in ("multiply", "divide") for width in (32, 64)]
CASES += [("word_m", 64, "im", 3)]


def source_hashes(name):
    paths = [f"sw/reference/{name}.S", "sw/reference/monitor.h", "sw/common/crt0.S", "sw/common/link.ld"]
    if name == "memory_unsigned":
        paths.append("sw/reference/memory.S")
    return {path: hashlib.sha256((ROOT / path).read_bytes().replace(b"\r\n", b"\n")).hexdigest() for path in paths}


def parse_capture(register_text, memory_text, width):
    found = re.findall(r"^x(\d+):\s+-?\d+\s+\(0x([0-9a-fA-F]+)\)\s*$", register_text, re.M)
    registers = {int(index): int(value, 16) for index, value in found}
    if len(found) != 32 or set(registers) != set(range(32)) or registers[0] != 0:
        raise ValueError("incomplete or duplicate reference register dump")
    if any(value >= 1 << width for value in registers.values()):
        raise ValueError("reference value exceeds XLEN")
    signature = re.findall(r"^@([0-9a-f]{512})\r?$", memory_text, re.M)
    if len(signature) != 1:
        raise ValueError("missing/duplicate reference memory signature")
    return registers, bytes.fromhex(signature[0])


def check_provenance(record, program, memory, isa, evidence_dir):
    reference = dict(record["reference"])
    executable_hash = reference.pop("executable_sha256")
    if executable_hash not in {row[2] for row in RIPES.values()} or reference != {
            "tool": "Ripes", "version": RIPES_VERSION, "source_commit": RIPES_COMMIT,
            "model": f"RV{memory.xlen}_ISS", "extensions": ["M"] if isa == "im" else []}:
        raise ValueError("reference tool/model configuration changed")
    if (record["xlen"], record["isa"]) != (memory.xlen, isa):
        raise ValueError("reference ISA/width changed")
    if record["map"] != memory.__dict__ or record["initial_registers"] != [0] * 32:
        raise ValueError("reference initial state or memory map changed")
    if record["source_sha256"] != source_hashes(record["case"]):
        raise ValueError("reference program source changed; obtain new independent evidence")
    for name, expected in record["images_sha256"].items():
        if name not in ("imem.mem", "dmem.mem") or digest(Path(program) / name) != expected:
            raise ValueError("reference instruction/data image changed")
    if set(record["images_sha256"]) != {"imem.mem", "dmem.mem"}:
        raise ValueError("missing reference image hashes")
    if record["observed_registers"] != OBSERVED or set(record["registers"]) != {str(index) for index in OBSERVED}:
        raise ValueError("incomplete reference register selection")
    registers = {int(index): int(value, 16) for index, value in record["registers"].items()}
    signature = bytes.fromhex(record["memory_hex"])
    state = {key: record[key] for key in ("registers", "memory_hex")}
    if (len(signature) != 256 or registers[0] != 0 or
            any(not 0 <= value < 1 << memory.xlen for value in registers.values()) or
            hashlib.sha256(json.dumps(state, sort_keys=True).encode()).hexdigest() != record["expected_state_sha256"]):
        raise ValueError("stored expected state is incomplete or corrupted")
    # Live runs retain raw output separately; the normal check needs only compact expected data.
    if "raw" in record:
        texts = {}
        for key in ("registers", "memory"):
            path = Path(evidence_dir) / record["raw"][key]["file"]
            if path.parent.resolve() != Path(evidence_dir).resolve() or digest(path) != record["raw"][key]["sha256"]:
                raise ValueError("reference capture path/hash changed")
            texts[key] = path.read_text(encoding="utf-8")
        captured, data = parse_capture(texts["registers"], texts["memory"], memory.xlen)
        if data != signature or any(captured[index] != value for index, value in registers.items()):
            raise ValueError("reference metadata disagrees with raw output")
    expected = symbols(Path(program) / "program.elf")
    checkpoint = expected["reference_checkpoint"]
    if registers[27] != checkpoint or record["checkpoint"] != checkpoint or record["signature_address"] != expected["reference_signature"]:
        raise ValueError("reference checkpoint/signature symbol changed")
    return registers, signature


def load_expected(path):
    value = json.loads(Path(path).read_text(encoding="utf-8"))
    expected = {f"{name}-rv{width}" for name, width, *_ in CASES}
    if value.get("schema") != 1 or set(value.get("cases", {})) != expected:
        raise ValueError("stored reference file omits or adds unexpected cases")
    return value["cases"]


def compare_snapshot(row, record, registers, signature, memory):
    actual_registers = {int(index): int(value) for index, value in row["registers"].items()}
    for index in OBSERVED:
        if actual_registers[index] != registers[index]:
            raise ValueError(f"reference mismatch x{index}: {actual_registers[index]:x} != {registers[index]:x}")
    actual = memory_bytes(row, memory, record["signature_address"], len(signature))
    if actual != signature:
        offset = next(i for i, pair in enumerate(zip(actual, signature)) if pair[0] != pair[1])
        raise ValueError(f"reference memory mismatch at byte {offset}")
