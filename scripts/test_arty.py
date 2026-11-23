#!/usr/bin/env python3
"""Check Arty board wiring, reset, RGB status and real-SoC UART behaviour in simulation."""
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys

from run_sim import RTL
from sw_common import ROOT, dispatch_wsl, run_tool, write_json
from test_cpu import Program, ins_i
from test_core_pipe import ins_r
from test_soc import send

OUT = ROOT / "build/arty"
BOARD = ("fpga/arty_a7_100t/top_arty.v", "fpga/arty_a7_100t/clk_gen.v",
         "fpga/arty_a7_100t/reset_sync.v")
MODELS = "sim/tb/arty_clock_models.v"
LOADER_RTL = ("rtl/soc/uart_rx.v", "rtl/soc/uart_loader.v")
XDC = "fpga/arty_a7_100t/arty_a7_100t.xdc"
SOURCES = (*RTL, *LOADER_RTL, "rtl/core/rv_defs.vh", *BOARD, XDC, MODELS,
           "sim/tb/tb_top_arty.v", "sim/tb/tb_reset_sync.v", "scripts/test_arty.py",
           "scripts/test_cpu.py", "scripts/test_core_pipe.py", "scripts/test_soc.py",
           "scripts/run_sim.py", "scripts/sw_common.py")
PINS = {"CLK100MHZ": "E3", "btn_reset": "D9", "sw[0]": "A8", "sw[1]": "C11",
        "sw[2]": "C10", "sw[3]": "A10", "led[0]": "H5", "led[1]": "J5",
        "led[2]": "T9", "led[3]": "T10", "led0_r": "G6", "led0_g": "F6",
        "led0_b": "E1", "uart_rxd_out": "D10", "uart_txd_in": "A9"}


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def check_pins():
    text = (ROOT / XDC).read_text()
    commands = [line.strip() for line in text.splitlines() if line.strip() and not line.lstrip().startswith("#")]
    found = {}
    for line in commands:
        match = re.fullmatch(r"set_property -dict \{PACKAGE_PIN (\w+)\s+IOSTANDARD LVCMOS33\} "
                             r"\[get_ports (?:\{([^}]+)\}|(\w+))\]", line)
        if match:
            pin, braced, plain = match.groups()
            port = braced or plain
            if port in found or pin in found.values():
                raise ValueError("duplicate XDC port or package pin")
            found[port] = pin
        elif line != "create_clock -name board_clk -period 10.000 [get_ports CLK100MHZ]":
            raise ValueError(f"unexpected XDC command: {line}")
    if found != PINS or len(commands) != len(PINS) + 1:
        raise ValueError("XDC does not match the Arty A7-100 Rev D/E pin map and clock")
    # Match all top-level bits, so an added or renamed port cannot be left unconstrained.
    top = (ROOT / BOARD[0]).read_text().split(");", 1)[0]
    ports = set()
    for high, name in re.findall(r"(?:input|output)\s+wire\s*(?:\[(\d+):0\]\s*)?(\w+)", top):
        ports.update(f"{name}[{index}]" for index in range(int(high) + 1)) if high else ports.add(name)
    if ports != set(PINS):
        raise ValueError("top-level ports and constrained ports differ")


def fixture(width, m_ext, name):
    p = Program(width, 0, 0x10000, 0x10000000, seed=7)
    p.constant(1, p.dbase)
    p.constant(20, p.mbase)
    # Retained RAM increments on each reset-only execution.
    p.load(0, 1, 2, 2, 7)
    p.emit(ins_i(1, 2, 0, 2), rd=2, value=8)
    p.store(0, 1, 2, 2, p.dbase, 8)
    p.load(12, 20, 3, 2, 10)
    p.store(8, 20, 3, 2, p.mbase + 8, 10)
    if name in ("illegal", "halt-illegal"):
        p.words.append(0xffffffff)
    if name in ("access-error", "halt-access"):
        p.load(64, 20, 4, 2, 0)
    send(p, 65)
    if m_ext:
        p.constant(11, 195)
        p.constant(12, 3)
        p.emit(ins_r(1, 12, 11, 4, 7), rd=7, value=65)
    else:
        p.constant(7, 65)
    p.store(8, 1, 7, 2, p.dbase + 8, 65)
    send(p, 66)
    reason = {"ecall": 2, "ebreak": 3, "halt-illegal": 2, "halt-access": 3}.get(name, 1)
    status = {"fail": 3, "protocol": 2}.get(name, 1) if reason == 1 else 0
    p.finish(reason, status)
    colour = 2 if name in ("halt-illegal", "halt-access") else (
        3 if reason != 1 else (1 if name in ("pass", "button-uart", "button-div") else 2))
    # colour is {red, green}: PASS=01, failure=10, plain halt=11.
    return p, reason, status, colour


def main():
    result = dispatch_wsl(Path(__file__).resolve())
    if result is not None:
        return result
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "results.json").unlink(missing_ok=True)
    before = {name: digest(ROOT / name) for name in SOURCES}

    def run(name, argv, timeout=180):
        return run_tool(argv, OUT / (name + ".log"), timeout=timeout)

    try:
        check_pins()
        versions = {tool: run(tool + "-version", [tool, flag]).splitlines()[0]
                    for tool, flag in (("iverilog", "-V"), ("vvp", "-V"), ("verilator", "--version"))}
        run("reset-compile", ["iverilog", "-g2005", "-Wall", "-s", "tb_reset_sync", "-o", OUT / "reset.vvp",
                              ROOT / BOARD[2], ROOT / "sim/tb/tb_reset_sync.v"])
        reset = run("reset-simulation", ["vvp", OUT / "reset.vvp"])
        reset_rows = re.findall(r"^RESET_SYNC_RESULT CHECKS=(\d+) PASS=(\d+) FAIL=0$", reset, re.M)
        if len(reset_rows) != 1 or tuple(map(int, reset_rows[0])) != (75, 75) or "FAIL " in reset:
            raise ValueError(f"reset test failed/incomplete: {reset}")

        help_result = subprocess.run(["verilator", "--help"], capture_output=True, text=True, timeout=60)
        quiet = ["--quiet-stats"] if re.search(r"^\s+--quiet-stats\b", help_result.stdout + help_result.stderr, re.M) else []
        lint_base = ["verilator", *quiet, "--lint-only", "--language", "1364-2005", "-Wall", "-Irtl/core"]
        lint = run("reset-lint", [*lint_base, "--top-module", "reset_sync", ROOT / BOARD[2]])
        if lint.strip():
            raise ValueError(f"reset lint: {lint}")
        results = []
        for width in (32, 64):
            for m_ext in (0, 1):
                stem = f"rv{width}-m{m_ext}"
                image = OUT / (stem + ".vvp")
                run(stem + "-compile", ["iverilog", "-g2005", "-Wall", "-I", "rtl/core",
                    "-s", "tb_top_arty", f"-Ptb_top_arty.XLEN={width}", f"-Ptb_top_arty.M_EXT={m_ext}",
                    "-o", image, *RTL, *LOADER_RTL, *BOARD, MODELS, "sim/tb/tb_top_arty.v"])
                lint = run(stem + "-lint", [*lint_base, "--top-module", "top_arty", f"-GXLEN={width}",
                    f"-GM_EXT={m_ext}", *RTL, *LOADER_RTL, *BOARD, MODELS])
                if lint.strip():
                    raise ValueError(f"{stem} lint: {lint}")
                names = ["pass", "fail", "protocol", "ecall", "ebreak", "illegal", "access-error",
                         "halt-illegal", "halt-access", "button-uart"]
                if m_ext:
                    names.append("button-div")
                for name in names:
                    p, reason, status, colour = fixture(width, m_ext, name)
                    case = OUT / (stem + "-" + name)
                    case.mkdir(exist_ok=True)
                    (case / "imem.mem").write_text("".join(f"{word:08x}\n" for word in p.words + [0x13] * (4096 - len(p.words))))
                    (case / "dmem.mem").write_text(f"{7:0{width // 4}x}\n" + ("0" * (width // 4) + "\n") * (16384 // (width // 8) - 1))
                    for memory in ("imem.mem", "dmem.mem"):
                        shutil.copyfile(case / memory, OUT / memory)
                    output = run(stem + "-" + name, ["vvp", image,
                        f"+REASON={reason}", f"+STATUS={status}", f"+COLOUR={colour}",
                        f"+ILLEGAL={int(name in ('illegal', 'halt-illegal'))}",
                        f"+ACCESS={int(name in ('access-error', 'halt-access'))}",
                        f"+INTERRUPT={1 if name == 'button-uart' else 2 if name == 'button-div' else 0}"])
                    rows = re.findall(r"^ARTY_RESULT XLEN=(\d+) M_EXT=(\d+) RUNS=2 UART=4 CHECKS=(\d+) FAIL=0$", output, re.M)
                    if (len(rows) != 1 or tuple(map(int, rows[0][:2])) != (width, m_ext)
                            or int(rows[0][2]) < 10000 or re.search(r"^(FAIL|WARNING:|ERROR:|FATAL:)", output, re.M)):
                        raise ValueError(f"{stem}-{name}: failed/incomplete output: {output}")
                    results.append({"xlen": width, "m_ext": m_ext, "case": name, "runs": 2,
                        "uart_bytes": 4, "checks": int(rows[0][2]), "result": "PASS",
                        "image_sha256": {memory: digest(case / memory) for memory in ("imem.mem", "dmem.mem")}})
                    print(f"PASS {stem} {name}: two reset-only runs, UART/RGB/RAM/reset checks", flush=True)
        if before != {name: digest(ROOT / name) for name in SOURCES}:
            raise ValueError("test inputs changed during verification")
        write_json(OUT / "results.json", {"result": "PASS", "tools": versions, "reset_checks": 75,
            "pin_check": "PASS", "lint": "PASS", "results": results, "sha256": before,
            "limitation": "PLL/BUFG are simulation stand-ins; no Vivado timing or physical board result."})
        print(f"PASS Arty wiring: {len(results) * 2} full runs, {len(results) * 4} decoded bytes, 75 reset checks; lint clean")
        return 0
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
