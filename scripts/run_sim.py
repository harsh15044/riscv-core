#!/usr/bin/env python3
"""Build a C/assembly program, run the real SoC and check completion and serial output."""
import argparse
from pathlib import Path
import re
import sys

from build_sw import build
from compare_traces import read_trace
from sw_common import ROOT, add_build_options, dispatch_wsl, run_tool, selected_isa, write_json

RTL = ("rtl/core/core_single.v", "rtl/core/core_pipe.v", "rtl/core/decoder.v", "rtl/core/alu.v",
       "rtl/core/imm_gen.v", "rtl/core/branch_unit.v", "rtl/core/regfile.v", "rtl/core/lsu_align.v",
       "rtl/core/forward_unit.v", "rtl/core/hazard_unit.v", "rtl/core/muldiv.v", "rtl/mem/imem.v",
       "rtl/mem/dmem.v", "rtl/soc/uart_tx.v", "rtl/soc/mmio.v", "rtl/soc/soc_top.v")


def check_output(output, trace, memory, runs, expected_uart=None, reason=1, expected_illegal=0, expected_error=0):
    """A simulator exit code alone is insufficient: require complete per-run evidence."""
    if re.search(r"^(FAIL\b|ERROR\b|FATAL\b|WARNING\b)", output, re.M):
        raise ValueError("simulation reported an error or warning")
    if re.findall(r"^CPU_DONE RUNS=(\d+)$", output, re.M) != [str(runs)]:
        raise ValueError("missing/duplicate simulation completion summary")
    pattern = (r"^CPU_RESULT RUN=(\d+) XLEN=(\d+) RETIRED=(\d+) REASON=(\d+) STATUS=([0-9a-f]+) "
               r"ILLEGAL=(\d+) ERROR=(\d+) LEDS=([0-9a-f]+) UART=(\d+) STORES=(\d+) WORDS=(\d+)$")
    summaries = re.findall(pattern, output, re.M)
    if len(summaries) != runs:
        raise ValueError("missing/duplicate run summaries")
    packets = read_trace(trace)
    if packets[-1][0] != runs:
        raise ValueError("trace is missing a reset-only run")
    uart_rows = re.findall(r"^CPU_UART RUN=(\d+) BYTE=([0-9a-f]{2})$", output, re.M)
    reg_rows = re.findall(r"^CPU_REG RUN=(\d+) INDEX=(\d+) VALUE=([0-9a-f]+)$", output, re.M)
    mem_rows = re.findall(r"^CPU_MEM RUN=(\d+) INDEX=(\d+) VALUE=([0-9a-f]+)$", output, re.M)
    for rows in (uart_rows, reg_rows, mem_rows):
        if any(not 1 <= int(row[0]) <= runs for row in rows):
            raise ValueError("output contains an unexpected run number")
    result = []
    for run, row in enumerate(summaries, 1):
        run_id, width, retired, actual_reason, status, illegal, error, leds, uart_count, stores, words = row
        status = int(status, 16)
        if (int(run_id), int(width), int(actual_reason), int(illegal), int(error), int(words)) != (
                run, memory.xlen, reason, expected_illegal, expected_error, memory.dmem_bytes // (memory.xlen // 8)):
            raise ValueError(f"run {run}: wrong configuration, completion or diagnostics")
        if (reason == 1 and (not status & 1 or status > 0xffffffff)) or (reason != 1 and status != 0):
            raise ValueError(f"run {run}: invalid TOHOST status")
        outcome = ("PASS" if status == 1 else "FAIL") if reason == 1 else "HALTED"
        if re.findall(rf"^CPU_OUTCOME RUN={run} (\S+)$", output, re.M) != [outcome]:
            raise ValueError(f"run {run}: missing/wrong outcome")
        serial = bytes(int(byte, 16) for n, byte in uart_rows if int(n) == run)
        if len(serial) != int(uart_count) or (expected_uart is not None and serial != expected_uart):
            raise ValueError(f"run {run}: serial output does not match its count or expected bytes")
        registers = [(int(index), int(value, 16)) for n, index, value in reg_rows if int(n) == run]
        if [index for index, _ in registers] != list(range(32)) or registers[0][1] != 0:
            raise ValueError(f"run {run}: missing/duplicate registers or nonzero x0")
        ram = [(int(index), int(value, 16)) for n, index, value in mem_rows if int(n) == run]
        if len(dict(ram)) != len(ram) or any(not 0 <= index < int(words) for index, _ in ram):
            raise ValueError(f"run {run}: invalid RAM dump")
        if any(value >= 1 << memory.xlen for _, value in registers + ram):
            raise ValueError(f"run {run}: state exceeds XLEN")
        records = [packet for packet in packets if packet[0] == run]
        if len(records) != int(retired) or sum(packet[8] for packet in records) != int(stores):
            raise ValueError(f"run {run}: trace and final counts disagree")
        last = records[-1]
        if reason == 1 and (last[8], last[9], last[10], last[12] & 0xffffffff, last[13]) != (
                1, memory.mmio_base + 16, 2, status, 1):
            raise ValueError(f"run {run}: final trace packet does not report the TOHOST store")
        if reason != 1 and (last[3], last[13]) != (0x73 if reason == 2 else 0x100073, reason):
            raise ValueError(f"run {run}: wrong halt instruction/packet")
        result.append({"run": run, "outcome": outcome, "exit_code": status >> 1 if reason == 1 else None, "status": status,
                       "uart_hex": serial.hex(), "registers": dict(registers), "memory": dict(ram)})
    if runs > 1 and len({row["uart_hex"] for row in result}) != 1:
        raise ValueError("reset-only reruns produced different UART output")
    return result


def simulate(args):
    selected_isa(args)
    if args.phase == 1 and args.core != "single":
        raise ValueError("phase 1 uses --core single")
    if not 1 <= args.runs <= 100 or not 1 <= args.max_cycles <= 0x7fffffff:
        raise ValueError("runs must be 1..100 and max-cycles must be 1..2147483647")
    if args.uart_clks < 2 or args.uart_clks % 2 or args.uart_clks > 100000:
        raise ValueError("uart-clks must be even, from 2 to 100000")
    if not 0 <= args.expect_exit <= 0x7fffffff:
        raise ValueError("expect-exit must be 0..2147483647")
    expected_uart = args.expect_uart.read_bytes() if args.expect_uart else None
    out, memory, isa = build(args)
    parameters = {"XLEN": memory.xlen, "PIPELINED": int(args.core == "pipe"), "M_EXT": int(isa == "im"),
                  "IMEM_BYTES": memory.imem_bytes, "DMEM_BYTES": memory.dmem_bytes,
                  "CYCLES_PER_BIT": args.uart_clks}
    for key in ("imem_base", "dmem_base", "mmio_base"):
        parameters[key.upper()] = f"{memory.xlen}'h{getattr(memory, key):x}"
    image, trace = out / f"soc-{args.core}.vvp", out / f"{args.core}.trace"
    trace.unlink(missing_ok=True)
    run_tool(["iverilog", "-g2005", "-Wall", "-I", ROOT / "rtl/core", "-s", "tb_soc",
              *(f"-Ptb_soc.{key}={value}" for key, value in parameters.items()), "-o", image,
              *(ROOT / path for path in RTL), ROOT / "sim/tb/tb_soc.v"], out / "iverilog.log")
    options = [f"+IMEM={out / 'imem.mem'}", f"+DMEM={out / 'dmem.mem'}", f"+TRACE={trace}",
               f"+RUNS={args.runs}", f"+MAX_CYCLES={args.max_cycles}", f"+SWITCHES={args.switches}",
               "+CHECK_STATUS=0"]
    if args.vcd:
        options.append(f"+VCD={out / (args.core + '.vcd')}")
    output = run_tool(["vvp", image, *options], out / "simulation.log", timeout=180)
    results = check_output(output, trace, memory, args.runs, expected_uart)
    matches = all(row["exit_code"] == args.expect_exit for row in results)
    for row in results:
        serial = bytes.fromhex(row["uart_hex"])
        (out / f"uart-run{row['run']}.txt").write_bytes(serial)
        if serial:
            print(f"UART run {row['run']}:\n{serial.decode('ascii', errors='backslashreplace')}", end="" if serial.endswith(b"\n") else "\n")
        suffix = " (expected failure)" if row["exit_code"] and matches else ""
        print(f"{row['outcome']} run {row['run']}: main returned {row['exit_code']}{suffix}")
    write_json(out / "result.json", {"core": args.core, "xlen": memory.xlen, "isa": isa,
               "expected_exit": args.expect_exit, "checks_passed": matches, "runs": results})
    print(f"Files: {out}")
    return 0 if matches else 1


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    parser = argparse.ArgumentParser(description=__doc__)
    add_build_options(parser)
    parser.add_argument("--core", choices=("single", "pipe"), default="pipe")
    parser.add_argument("--runs", type=int, default=1, help="repeat using CPU reset, without reloading RAM")
    parser.add_argument("--max-cycles", type=int, default=1000000)
    parser.add_argument("--uart-clks", type=int, default=4, help="simulated clocks per serial bit; 434 for board divider")
    parser.add_argument("--switches", type=int, choices=range(16), default=0)
    parser.add_argument("--expect-exit", type=int, default=0, help="expected main return; defaults to success")
    parser.add_argument("--expect-uart", type=Path, help="compare received bytes with this file, exactly")
    parser.add_argument("--vcd", action="store_true")
    args = parser.parse_args()
    # Clear an old result even when a new invocation fails before compilation.
    out = args.out_dir or ROOT / "build/sw" / f"{args.sources[0].stem}-rv{args.xlen}{args.isa or ('i' if args.phase < 3 else 'im')}"
    (out / "result.json").unlink(missing_ok=True)
    try:
        return simulate(args)
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
