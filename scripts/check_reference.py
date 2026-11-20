#!/usr/bin/env python3
"""Compare both cores with committed, independently captured Ripes registers and memory."""
import argparse
import json
from pathlib import Path
import sys
import subprocess

from compare_traces import compare_traces
from reference_common import CASES, check_provenance, compare_snapshot, load_expected
from sw_common import ROOT, MemoryMap, dispatch_wsl, write_json
from verification import build_program, digest, execute, simulator


def run_cases(out, phase=4, evidence=None, only=None, ripes=False):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    evidence = Path(evidence or ROOT / "docs/reference/expected.json")
    expected = load_expected(evidence)
    executable = None
    if ripes:
        from external_tools import ensure_ripes
        executable = ensure_ripes()
    results = []
    for name, width, isa, due in CASES:
        if due > phase or (only and name != only):
            continue
        stem = f"{name}-rv{width}"
        record = expected[stem]
        memory = MemoryMap(width)
        program = build_program(ROOT / f"sw/reference/{name}.S", out / stem / "program", width, isa, phase=phase)
        registers, signature = check_provenance(record, program, memory, isa, evidence.parent)
        if executable:
            from capture_reference import capture
            directory = out / "ripes-output"
            fresh = capture(program, name, width, isa, due, directory, executable)
            fresh_registers, fresh_signature = check_provenance(fresh, program, memory, isa, directory)
            if fresh_registers != registers or fresh_signature != signature:
                raise ValueError(f"{stem}: fresh Ripes results disagree with stored expected values; review retained output")
        traces = []
        for core in (("single",) if phase == 1 else ("single", "pipe")):
            directory = out / stem / core
            rows = execute(program, directory, simulator(out / "cache", memory, isa, core), memory, reason=2)
            compare_snapshot(rows[0], record, registers, signature, memory)
            traces.append(directory / "retire.trace")
            results.append({"case": stem, "core": core, "result": "PASS", "registers": 13, "memory_bytes": 256,
                            "reference_mode": "live-ripes" if executable else "stored"})
        if len(traces) == 2:
            compare_traces(*traces)
        print(f"PASS reference {stem}: checkpoint/registers/memory ({len(traces)} cores)", flush=True)
    if not results:
        raise ValueError("no applicable independent reference cases")
    return results


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--phase", type=int, choices=range(1, 5), default=4)
    parser.add_argument("--evidence", type=Path)
    parser.add_argument("--case", choices=sorted({name for name, *_ in CASES}))
    parser.add_argument("--ripes", action="store_true", help="regenerate independent results using verified Ripes; download if needed")
    args = parser.parse_args()
    out = ROOT / "build/reference"
    (out / "results.json").unlink(missing_ok=True)
    try:
        results = run_cases(out, args.phase, args.evidence, args.case, args.ripes)
        inputs = ["scripts/check_reference.py", "scripts/reference_common.py", "scripts/verification.py", "scripts/external_tools.py", "scripts/capture_reference.py",
                  "scripts/build_sw.py", "scripts/run_sim.py", "scripts/sw_common.py", "scripts/elf2hex.py"]
        paths = [*(ROOT / name for name in inputs), *sorted((ROOT / "docs/reference").glob("*")),
                 *sorted((ROOT / "sw/reference").glob("*"))]
        write_json(out / "results.json", {"result": "PASS", "results": results,
                   "source_sha256": {str(path.relative_to(ROOT)): digest(path) for path in paths if path.is_file()}})
        print(f"PASS reference campaign: {len(results)} core runs")
        return 0
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"FAIL reference: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
