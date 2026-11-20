#!/usr/bin/env python3
"""Check compiled C/assembly, images, serial output, reset reruns and rejected inputs."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

from run_sim import RTL, check_output
from sw_common import ROOT, MemoryMap, dispatch_wsl, write_json

OUT = ROOT / "build/software-tests"


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--xlen", type=int, choices=(32, 64))
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    results, rejected = [], []

    def command(name, argv, expected=0, contains=None, absent=None):
        process = subprocess.run([str(value) for value in argv], cwd=ROOT, capture_output=True, text=True, timeout=240)
        text = process.stdout + process.stderr
        (OUT / (name + ".log")).write_text(text, encoding="utf-8")
        if process.returncode != expected or (contains and contains not in text) or (absent and absent in text):
            raise ValueError(f"{name}: wrong return/output ({process.returncode}); see {OUT / (name + '.log')}")
        return text

    try:
        command("unit", [sys.executable, "-B", "-m", "unittest", "discover", "-s", "sim/tb", "-p", "test_sw_tools.py", "-v"], contains="OK")
        for width in (args.xlen,) if args.xlen else (32, 64):
            for core in ("single", "pipe"):
                for isa in ("i", "im"):
                    cases = [("hello.c", f"Hello from RISC-V\n0x{42:0{width // 4}X}\n", 0),
                             ("memory.c", "memory/stack OK\n", 0), ("add.S", "", 0),
                             ("load_store.S", "", 0), ("fail.c", "", 3)]
                    if isa == "im":
                        cases.append(("muldiv.c", "mul/div/rem OK: -65\n0 2147483647 -2147483648\n", 0))
                    for filename, serial, exit_code in cases:
                        stem = f"rv{width}{isa}-{core}-{Path(filename).stem}"
                        destination = OUT / stem
                        expected_uart = OUT / (stem + "-uart.txt")
                        expected_uart.write_bytes(serial.encode("ascii"))
                        command(stem, [sys.executable, "-B", "scripts/run_sim.py", "sw/examples/" + filename,
                                "--xlen", width, "--isa", isa, "--core", core, "--runs", 2,
                                "--expect-exit", exit_code, "--expect-uart", expected_uart,
                                "--out-dir", destination], contains="main returned " + str(exit_code))
                        record = json.loads((destination / "result.json").read_text())
                        if not record["checks_passed"] or len(record["runs"]) != 2:
                            raise ValueError(f"{stem}: incomplete result")
                        if filename == "muldiv.c":
                            listing = (destination / "program.dis").read_text()
                            if any(not re.search(r"\s" + operation + r"w?\s", listing) for operation in ("mul", "div", "rem")):
                                raise ValueError(f"{stem}: compiler did not exercise multiply/divide/remainder")
                        results.append({"case": stem, "runs": 2, "expected_exit": exit_code, "result": "PASS"})
                    print(f"PASS compiled RV{width}{isa.upper()} {core}: C/assembly, UART, stack/data, reset reruns", flush=True)

            # Relocation above 4 GiB in RV64 catches upper-bit truncation in all build stages.
            high = 0x100000000 if width == 64 else 0x80000000
            stem = f"rv{width}-relocated"
            command(stem, [sys.executable, "-B", "scripts/run_sim.py", "sw/examples/hello.c", "--isa", "im",
                    "--xlen", width, "--core", "pipe", "--runs", 2, "--imem-base", hex(high),
                    "--dmem-base", hex(high + 0x10000), "--mmio-base", hex(high + 0x10000000),
                    "--out-dir", OUT / stem], contains="PASS run 2")
            results.append({"case": stem, "runs": 2, "result": "PASS"})

        command("vcd", [sys.executable, "-B", "scripts/run_sim.py", "sw/examples/add.S", "--isa", "i",
                "--vcd", "--out-dir", OUT / "vcd"], contains="PASS run 1")
        if "$enddefinitions" not in (OUT / "vcd/pipe.vcd").read_text():
            raise ValueError("missing waveform definitions")
        results.append({"case": "vcd", "runs": 1, "result": "PASS"})

        # The build-only entry point and standalone converter also work with spaces in paths.
        destination = OUT / "build only"
        command("build-only", [sys.executable, "-B", "scripts/build_sw.py", "sw/examples/hello.c",
                "--isa", "i", "--out-dir", destination], contains="BUILD RV32I")
        command("convert-only", [sys.executable, "-B", "scripts/elf2hex.py", destination / "program.elf",
                "--xlen", 32, "--out-dir", OUT / "converted only"], contains="PASS images")
        for name in ("imem.mem", "dmem.mem"):
            if (destination / name).read_bytes() != (OUT / "converted only" / name).read_bytes():
                raise ValueError("standalone conversion disagrees with build images")
        command("stale-build", [sys.executable, "-B", "scripts/build_sw.py", "sw/examples/hello.c",
                "--dmem-base", 0, "--out-dir", destination], expected=2, contains="overlap")
        if (destination / "build.json").exists() or (destination / "images.json").exists():
            raise ValueError("rejected build left an earlier success manifest")
        rejected.append("stale-build")

        # A real expected-failure example must fail by default, rather than being accepted silently.
        command("unexpected-failure", [sys.executable, "-B", "scripts/run_sim.py", "sw/examples/fail.c",
                "--isa", "i", "--out-dir", OUT / "unexpected-failure"], expected=1, contains="FAIL run 1")
        rejected.append("unexpected-failure")
        invalid = [("phase-m", ["--phase", "2", "--isa", "im"]),
                   ("phase-core", ["--phase", "1", "--core", "pipe"]),
                   ("overlap", ["--dmem-base", "0"]), ("overflow", ["--xlen", "32", "--imem-base", "0x100000000"]),
                   ("bad-size", ["--dmem-bytes", "12"]), ("bad-runs", ["--runs", "0"]),
                   ("bad-uart", ["--uart-clks", "1"]), ("missing-tool", ["--tool-prefix", "missing-riscv-"]),
                   ("timeout", ["--max-cycles", "2"])]
        for name, options in invalid:
            command(name, [sys.executable, "-B", "scripts/run_sim.py", "sw/examples/add.S",
                    "--out-dir", OUT / name, *options], expected=2, contains="ERROR:", absent="PASS run")
            if (OUT / name / "result.json").exists():
                raise ValueError(f"{name}: left a success result after failure")
            rejected.append(name)
        if "execution timeout" not in (OUT / "timeout/simulation.log").read_text():
            raise ValueError("timeout case failed for a different reason")

        oversized = OUT / "oversized.c"
        oversized.write_text("volatile unsigned char too_big[20000];\nint main(void) { too_big[0]=1; return 0; }\n")
        command("oversized", [sys.executable, "-B", "scripts/build_sw.py", oversized,
                "--out-dir", OUT / "oversized"], expected=2, contains="ERROR:")
        rejected.append("oversized")
        for name, body in (("csr", ".word 0x30011073"), ("compressed", ".option rvc\nc.nop")):
            source = OUT / (name + ".S")
            source.write_text(".text\n.globl main\nmain:\n" + body + "\nli a0,0\nret\n")
            command(name, [sys.executable, "-B", "scripts/build_sw.py", source,
                    "--out-dir", OUT / name], expected=2, contains="ERROR:")
            if (OUT / name / "build.json").exists():
                raise ValueError(f"{name}: left a success manifest")
            rejected.append(name)

        # Corrupt real simulator output: each change must be rejected by the same public checker.
        width = args.xlen or 32
        directory = OUT / f"rv{width}i-pipe-hello"
        output = (directory / "simulation.log").read_text()
        trace = directory / "pipe.trace"
        expected = f"Hello from RISC-V\n0x{42:0{width // 4}X}\n".encode()
        corruptions = {"missing-done": re.sub(r"^CPU_DONE.*\n", "", output, flags=re.M),
                       "missing-byte": re.sub(r"^CPU_UART.*\n", "", output, count=1, flags=re.M),
                       "wrong-byte": output.replace("BYTE=48", "BYTE=49", 1),
                       "diagnostic": output.replace("ILLEGAL=0", "ILLEGAL=1", 1),
                       "missing-register": re.sub(r"^CPU_REG RUN=1 INDEX=0.*\n", "", output, flags=re.M),
                       "wrong-status": output.replace("STATUS=00000001", "STATUS=00000003", 1)}
        for name, corrupted in corruptions.items():
            try:
                check_output(corrupted, trace, MemoryMap(width), 2, expected)
            except ValueError:
                rejected.append(name)
            else:
                raise ValueError(f"checker accepted {name}")
        damaged_trace = OUT / "truncated.trace"
        damaged_trace.write_text("\n".join(trace.read_text().splitlines()[:-1]) + "\n")
        try:
            check_output(output, damaged_trace, MemoryMap(width), 2, expected)
        except ValueError:
            rejected.append("truncated-trace")
        else:
            raise ValueError("checker accepted a truncated trace")

        sources = [*RTL, "rtl/core/rv_defs.vh", "sim/tb/tb_soc.v", "sim/tb/test_sw_tools.py",
                   "scripts/sw_common.py", "scripts/elf2hex.py", "scripts/build_sw.py", "scripts/run_sim.py",
                   "scripts/compare_traces.py", "scripts/test_software.py"]
        paths = [*(ROOT / name for name in sources), *sorted((ROOT / "sw").rglob("*"))]
        hashes = {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest() for path in paths if path.is_file()}
        total = sum(row["runs"] for row in results)
        write_json(OUT / "results.json", {"result": "PASS", "runs": total, "cases": results,
                   "rejected": rejected, "source_sha256": hashes})
        print(f"PASS software flow: {total} program runs, {len(rejected)} rejected failures/corruptions, ELF unit tests")
        return 0
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
