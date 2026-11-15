#!/usr/bin/env python3
"""Compile, simulate and strictly lint the register file for both widths and bypass settings."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "regfile"
SOURCES = ("rtl/core/regfile.v", "sim/tb/tb_regfile.v",
           "scripts/test_regfile.py")
EXPECTED_CHECKS = {32: 20741, 64: 26693}
BYPASS_SETTINGS = (0, 1)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    # Windows uses the same Ubuntu WSL tool path as the existing unit runners.
    if os.name == "nt":
        try:
            path = subprocess.check_output(
                ["wsl.exe", "-d", "Ubuntu", "--exec", "wslpath", "-a", str(ROOT)],
                text=True, timeout=30).strip()
            return subprocess.call(
                ["wsl.exe", "-d", "Ubuntu", "--cd", path, "--exec",
                 "python3", "-B", "scripts/test_regfile.py"], timeout=240)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"FAIL: {error}", file=sys.stderr)
            return 1

    def run(stage, argv):
        try:
            result = subprocess.run(argv, cwd=ROOT, capture_output=True,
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
        versions = {}
        for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version")):
            versions[tool] = run(tool + "-version", [tool, flag]).splitlines()[0]
        # Help may report missing optional Perl docs; only detect the supported flag.
        help_result = subprocess.run(["verilator", "--help"], cwd=ROOT,
                                     capture_output=True, text=True, timeout=60)
        help_output = help_result.stdout + help_result.stderr
        lint_options = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_output, re.MULTILINE) else []

        results = []
        for width in (32, 64):
            for bypass in BYPASS_SETTINGS:
                name = f"xlen{width}-bypass{bypass}"
                image = f"build/regfile/tb_regfile{width}_bypass{bypass}.vvp"
                run(name + "-compile", [
                    "iverilog", "-g2005", "-Wall", "-s", "tb_regfile",
                    f"-Ptb_regfile.XLEN={width}", f"-Ptb_regfile.WB_BYPASS={bypass}",
                    "-o", image, "rtl/core/regfile.v", "sim/tb/tb_regfile.v",
                ])
                output = run(name + "-simulation", ["vvp", image])
                matches = re.findall(
                    r"^REGFILE_RESULT XLEN=(\d+) WB_BYPASS=(\d+) CHECKS=(\d+) PASS=(\d+) FAIL=(\d+)$",
                    output, re.MULTILINE)
                expected = EXPECTED_CHECKS[width]
                if (len(matches) != 1
                        or tuple(map(int, matches[0])) != (width, bypass, expected, expected, 0)
                        or re.search(r"^FAIL\b", output, re.MULTILINE)):
                    raise RuntimeError(f"{name}: failed or incomplete simulation\n{output}")
                lint = run(name + "-lint", [
                    "verilator", *lint_options, "--lint-only", "--language", "1364-2005", "-Wall",
                    "--top-module", "regfile", f"-GXLEN={width}", f"-GWB_BYPASS={bypass}",
                    "rtl/core/regfile.v",
                ])
                if lint.strip():
                    raise RuntimeError(f"{name}: unexpected lint output\n{lint}")
                results.append({"xlen": width, "wb_bypass": bypass, "passed": expected,
                                "failed": 0, "lint": "PASS"})
                print(f"PASS regfile XLEN={width} WB_BYPASS={bypass}: {expected} checks, lint clean",
                      flush=True)

        summary = {
            "tools": versions, "results": results,
            "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                       for name in SOURCES},
        }
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print("Logs and results: build/regfile/")
        return 0
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
