#!/usr/bin/env python3
"""Compile, simulate and strictly lint byte-addressed instruction/data memories."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "memories"
SOURCES = ("rtl/mem/imem.v", "rtl/mem/dmem.v", "sim/tb/tb_memories.v",
           "scripts/test_memories.py")
# Name, XLEN, instruction depth, data depth, instruction base, data base.
CONFIGS = (
    ("small32", 32, 5, 5, 0x100, 0x10000),
    ("small64", 64, 5, 5, 0x100000100, 0x200010000),
    ("single32", 32, 1, 1, 0xfffffffc, 0xfffffffc),
    ("single64", 64, 1, 1, 0xfffffffffffffffc, 0xfffffffffffffff8),
    ("default32", 32, 4096, 4096, 0, 0x10000),
    ("default64", 64, 4096, 2048, 0, 0x10000),
)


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
                 "python3", "-B", "scripts/test_memories.py"], timeout=240)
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
        for name, width, idepth, ddepth, ibase, dbase in CONFIGS:
            lanes = width // 8
            if (width not in (32, 64) or min(idepth, ddepth) < 1 or ibase % 4
                    or dbase % lanes or min(ibase, dbase) < 0
                    or ibase + 4 * idepth > 1 << width
                    or dbase + lanes * ddepth > 1 << width):
                raise RuntimeError(f"{name}: invalid memory configuration")

            # Images are generated inputs; no build outputs or environment paths are source dependencies.
            ifile = f"build/memories/{name}-imem.mem"
            dfile = f"build/memories/{name}-dmem.mem"
            (ROOT / ifile).write_text(
                "".join(f"{0x12340003 + 4 * index:08x}\n" for index in range(idepth)),
                encoding="utf-8")
            values = [0 if index == 1 else
                      (0x8070605040302010 ^ (0x01010101 * index)) & ((1 << width) - 1)
                      for index in range(ddepth)]
            (ROOT / dfile).write_text(
                "".join(f"{value:0{width // 4}x}\n" for value in values), encoding="utf-8")

            image = f"build/memories/{name}.vvp"
            run(name + "-compile", [
                "iverilog", "-g2005", "-Wall", "-s", "tb_memories",
                f"-Ptb_memories.XLEN={width}", f"-Ptb_memories.IMEM_DEPTH={idepth}",
                f"-Ptb_memories.DMEM_DEPTH={ddepth}",
                f"-Ptb_memories.IMEM_BASE={width}'h{ibase:x}",
                f"-Ptb_memories.DMEM_BASE={width}'h{dbase:x}",
                f'-Ptb_memories.IMEM_INIT="{ifile}"', f'-Ptb_memories.DMEM_INIT="{dfile}"',
                "-o", image, "rtl/mem/imem.v", "rtl/mem/dmem.v", "sim/tb/tb_memories.v",
            ])
            output = run(name + "-simulation", ["vvp", image])
            matches = re.findall(
                r"^MEMORY_RESULT XLEN=(\d+) IDEPTH=(\d+) DDEPTH=(\d+) CHECKS=(\d+) PASS=(\d+) FAIL=(\d+)$",
                output, re.MULTILINE)
            expected = (5 * idepth + (3 + 4 * lanes) * ddepth + 10 * width
                        + 18 * lanes * (1 << lanes) + 33 + lanes)
            if (len(matches) != 1
                    or tuple(map(int, matches[0])) != (width, idepth, ddepth, expected, expected, 0)
                    or re.search(r"^(?:FAIL\b|ERROR:|WARNING:)", output, re.MULTILINE)):
                raise RuntimeError(f"{name}: failed or incomplete simulation\n{output}")

            for module, depth, base in (("imem", idepth, ibase), ("dmem", ddepth, dbase)):
                lint = run(name + "-" + module + "-lint", [
                    "verilator", *lint_options, "--lint-only", "--language", "1364-2005",
                    "-Wall", "--top-module", module, f"-GXLEN={width}", f"-GDEPTH={depth}",
                    f"-GBASE_ADDR={width}'h{base:x}", f"rtl/mem/{module}.v",
                ])
                if lint.strip():
                    raise RuntimeError(f"{name}/{module}: unexpected lint output\n{lint}")
            results.append({
                "name": name, "xlen": width, "idepth": idepth, "ddepth": ddepth,
                "ibase": hex(ibase), "dbase": hex(dbase), "passed": expected,
                "failed": 0, "lint": "PASS",
                "image_sha256": {file: hashlib.sha256((ROOT / file).read_bytes()).hexdigest()
                                 for file in (ifile, dfile)},
            })
            print(f"PASS memories {name}: {expected} checks, lint clean", flush=True)

        summary = {
            "tools": versions, "results": results,
            "sha256": {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                       for name in SOURCES},
        }
        (OUT / "results.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print("Logs, generated images and results: build/memories/")
        return 0
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
