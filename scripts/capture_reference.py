#!/usr/bin/env python3
"""Run the pinned Ripes model and retain fresh independent output under build/."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

from external_tools import ensure_ripes
from reference_common import CASES, OBSERVED, RIPES_COMMIT, RIPES_VERSION, parse_capture, source_hashes
from sw_common import ROOT, MemoryMap, dispatch_wsl, write_json
from verification import build_program, digest, symbols


def capture(program, name, width, isa, phase, out, executable):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    stem = f"{name}-rv{width}"
    report = out / (stem + "-registers.txt")
    report.unlink(missing_ok=True)

    def native_path(path):
        if executable.suffix.lower() == ".exe" and os.name != "nt":
            return subprocess.check_output(["wslpath", "-w", str(path.resolve())], text=True, timeout=10).strip()
        return str(path.resolve())

    options = ["--mode", "cli", "--src", native_path(program / "program.elf"), "-t", "elf",
               "--proc", f"RV{width}_ISS", "--reginit", "gpr:" + ",".join(f"{i}=0" for i in range(32)),
               "--regs", "--output", native_path(report), "--timeout", "15000"]
    if isa == "im":
        options += ["--isaexts", "M"]
    env = dict(os.environ)
    env.setdefault("QT_QPA_PLATFORM", "offscreen")
    run = subprocess.run([str(executable), *options], capture_output=True, text=True, timeout=30, env=env)
    log = out / (stem + "-ripes.log")
    log.write_text(run.stdout + run.stderr, encoding="utf-8")
    if run.returncode or "ERROR:" in run.stdout + run.stderr or not report.exists():
        raise ValueError(f"Ripes execution failed; see {log}. Native Qt/runtime libraries may be required.")
    register_text = report.read_text(encoding="utf-8")
    registers, signature = parse_capture(register_text, run.stdout, width)
    labels = symbols(program / "program.elf")
    if registers[27] != labels["reference_checkpoint"]:
        raise ValueError("Ripes did not reach the labelled reference checkpoint")
    raw = {}
    for kind, text in (("registers", register_text), ("memory", run.stdout)):
        target = out / f"{stem}-{kind}.txt"
        target.write_text(text.replace("\r\n", "\n"), encoding="utf-8")
        raw[kind] = {"file": target.name, "sha256": digest(target)}
    record = {"case": name, "xlen": width, "isa": isa, "phase": phase,
              "reference": {"tool": "Ripes", "version": RIPES_VERSION, "source_commit": RIPES_COMMIT,
                            "executable_sha256": digest(executable), "model": f"RV{width}_ISS",
                            "extensions": ["M"] if isa == "im" else []},
              "map": MemoryMap(width).__dict__, "initial_registers": [0] * 32,
              "source_sha256": source_hashes(name), "elf_sha256_at_capture": digest(program / "program.elf"),
              "images_sha256": {n: digest(program / n) for n in ("imem.mem", "dmem.mem")},
              "checkpoint": registers[27], "signature_address": labels["reference_signature"],
              "observed_registers": OBSERVED,
              "registers": {str(i): f"0x{registers[i]:0{width // 4}x}" for i in OBSERVED},
              "memory_hex": signature.hex(), "raw": raw}
    state = {key: record[key] for key in ("registers", "memory_hex")}
    record["expected_state_sha256"] = hashlib.sha256(json.dumps(state, sort_keys=True).encode()).hexdigest()
    write_json(out / (stem + ".json"), record)
    return record


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--capture", action="store_true", required=True)
    parser.add_argument("--case", choices=sorted({name for name, *_ in CASES}))
    args = parser.parse_args()
    try:
        executable = ensure_ripes()
        out = ROOT / "build/reference-capture"
        for name, width, isa, phase in CASES:
            if args.case and name != args.case:
                continue
            program = build_program(ROOT / f"sw/reference/{name}.S", out / f"{name}-rv{width}" / "program", width, isa)
            capture(program, name, width, isa, phase, out / "evidence", executable)
            print(f"CAPTURED Ripes {name}-rv{width}", flush=True)
        return 0
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"FAIL reference capture: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
