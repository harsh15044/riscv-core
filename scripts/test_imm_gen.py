#!/usr/bin/env python3
"""Build instruction fixtures, test both immediate widths, then rerun the ALU."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "imm_gen"
# Keep this count in step with the assembly fixture so missing groups are caught.
FIXTURES = 125
SOURCES = ("rtl/core/imm_gen.v", "rtl/core/rv_defs.vh",
           "sim/tb/imm_cases.S", "sim/tb/tb_imm_gen.v", "scripts/test_imm_gen.py")


def main():
    # Run the toolchain in Ubuntu when launched from Windows/PowerShell.
    if os.name == "nt":
        OUT.mkdir(parents=True, exist_ok=True)
        (OUT / "results.json").unlink(missing_ok=True)
        try:
            path = subprocess.check_output(
                ["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)],
                text=True, timeout=30).strip()
            return subprocess.call(
                ["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec",
                 "python3", "-B", "scripts/test_imm_gen.py"], timeout=240)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    env = dict(os.environ)
    bins = sorted((ROOT / ".tools").glob("xpack-riscv-none-elf-gcc-*/bin"), reverse=True)
    tool_bin = env.get("RISCV_TOOLCHAIN_BIN") or (str(bins[0]) if bins else None)
    if tool_bin:
        env["PATH"] = tool_bin + os.pathsep + env.get("PATH", "")

    def run(stage, argv):
        try:
            result = subprocess.run(argv, cwd=ROOT, env=env, capture_output=True,
                                    text=True, timeout=60)
        except (OSError, subprocess.SubprocessError) as error:
            (OUT / (stage + ".log")).write_text(str(error), encoding="utf-8")
            raise RuntimeError(f"{stage}: {error}") from error
        output = result.stdout + result.stderr
        (OUT / (stage + ".log")).write_text(output, encoding="utf-8")
        if result.returncode:
            raise RuntimeError(f"{stage} failed:\n{output}")
        return output

    try:
        gcc = None
        for name in ("riscv-none-elf-gcc", "riscv64-unknown-elf-gcc"):
            gcc = shutil.which(name, path=env.get("PATH"))
            if gcc:
                break
        if not gcc:
            raise RuntimeError("RISC-V bare-metal GCC is not on PATH; set RISCV_TOOLCHAIN_BIN")
        objdump, objcopy = gcc[:-3] + "objdump", gcc[:-3] + "objcopy"
        versions = {}
        for name, command in (
            ("gcc", [gcc, "--version"]), ("objdump", [objdump, "--version"]),
            ("iverilog", ["iverilog", "-V"]), ("vvp", ["vvp", "-V"]),
            ("verilator", ["verilator", "--version"]),
        ):
            versions[name] = run(name + "-version", command).splitlines()[0]

        # Suppress only supported informational statistics, never lint warnings.
        # Optional Perl documentation is not required for capability detection.
        help_result = subprocess.run(["verilator", "--help"], cwd=ROOT, env=env,
                                     capture_output=True, text=True, timeout=60)
        help_output = help_result.stdout + help_result.stderr
        lint_options = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_output, re.MULTILINE) else []

        # This is an encoding fixture, not a program executed on a CPU.
        elf = "build/imm_gen/imm_cases.elf"
        run("assemble", [gcc, "-march=rv64i", "-mabi=lp64", "-nostdlib", "-nostartfiles",
                         "-Wl,-Ttext=0x200000,--no-relax,-e,_start,--build-id=none",
                         "sim/tb/imm_cases.S", "-o", elf])
        listing = run("objdump", [objdump, "-d", "-j", ".text", "-M", "no-aliases", elf])
        words = [int(word, 16) for word in
                 re.findall(r"^\s*[0-9a-f]+:\s+([0-9a-f]{8})\s", listing, re.MULTILINE)]
        run("expected", [objcopy, "--dump-section",
                         ".rodata=build/imm_gen/expected.bin", elf])
        golden = (OUT / "expected.bin").read_bytes()
        if len(words) != FIXTURES or len(golden) != FIXTURES * 16:
            raise RuntimeError("fixture instruction/expected counts changed or an instruction expanded")
        answers = list(struct.iter_unpack("<QQ", golden))
        if any(flag not in (0, 1) for _, flag in answers):
            raise RuntimeError("invalid RV64-only flag in fixture")
        vectors = "".join(f"{word:08x} {answer:016x} {flag}\n"
                          for word, (answer, flag) in zip(words, answers))
        (OUT / "vectors.txt").write_text(vectors, encoding="ascii")

        results = []
        for width in (32, 64):
            image = f"build/imm_gen/tb_imm_gen{width}.vvp"
            run(f"xlen{width}-compile", [
                "iverilog", "-g2005", "-Wall", "-I", "rtl/core", "-s", "tb_imm_gen",
                f"-Ptb_imm_gen.XLEN={width}", "-o", image,
                "rtl/core/imm_gen.v", "sim/tb/tb_imm_gen.v",
            ])
            output = run(f"xlen{width}-simulation", [
                "vvp", image, "+VECTORS=build/imm_gen/vectors.txt", f"+CASES={FIXTURES}",
            ])
            matches = re.findall(
                r"^IMM_RESULT XLEN=(\d+) FIXTURES=(\d+) CHECKS=(\d+) PASS=(\d+) FAIL=(\d+)$",
                output, re.MULTILINE)
            expected_checks = FIXTURES * 2 + 119 * 2
            if (len(matches) != 1 or
                tuple(map(int, matches[0])) != (width, FIXTURES, expected_checks, expected_checks, 0) or
                re.search(r"^FAIL\b", output, re.MULTILINE)):
                raise RuntimeError(f"XLEN={width}: failed or incomplete simulation\n{output}")
            lint = run(f"xlen{width}-lint", [
                "verilator", *lint_options, "--lint-only", "--language", "1364-2005", "-Wall",
                "--top-module", "imm_gen", f"-GXLEN={width}", "-Irtl/core", "rtl/core/imm_gen.v",
            ])
            if lint.strip():
                raise RuntimeError(f"XLEN={width}: unexpected lint output\n{lint}")
            results.append({"xlen": width, "fixtures": FIXTURES, "passed": expected_checks,
                            "failed": 0, "lint": "PASS"})
            print(f"PASS imm_gen XLEN={width}: {expected_checks} checks, lint clean", flush=True)

        output = run("alu-regression", [sys.executable, "-B", "scripts/test_alu.py"])
        print(output, end="", flush=True)
        summary = {
            "tools": versions, "results": results, "alu_regression": "PASS",
            "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                       for name in SOURCES},
        }
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print("Logs, objdump listing and vectors: build/imm_gen/")
        return 0
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
