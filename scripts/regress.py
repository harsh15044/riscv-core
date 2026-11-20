#!/usr/bin/env python3
"""Run the required module, program, official ISA and independent-reference checks."""
import argparse
from collections import Counter
from dataclasses import replace
import json
from pathlib import Path
import shutil
import subprocess
import sys

from check_reference import run_cases as reference_cases
from compare_traces import compare_traces
from reference_common import CASES
from sw_common import ROOT, MemoryMap, compiler_tools, dispatch_wsl, run_tool, tool_environment, write_json
from verification import build_program, digest, execute, simulator
from external_tools import ensure_official, official_location
from run_sim import check_output

MANIFEST = ROOT / "docs/test_manifest.json"
GATES = {"test_imm_gen", "test_branch_unit", "test_regfile", "test_decoder", "test_lsu_align",
         "test_memories", "test_core_single", "test_cpu", "test_uart_tx", "test_mmio", "test_soc",
         "test_forward_unit", "test_hazard_unit", "test_core_pipe", "test_muldiv", "test_m_core",
         "test_soc_pipe", "test_software", "test_verification"}
PROGRAMS = {"fibonacci", "factorial", "bubble_sort", "matrix", "primes", "gcd", "reverse", "t18_reset"}


def load_manifest(path):
    manifest = json.loads(Path(path).read_text(encoding="utf-8"))
    if manifest.get("schema") != 1 or not manifest.get("reference", {}).get("required"):
        raise ValueError("manifest schema/reference requirement is missing")
    gates = manifest["gates"]
    if len(gates) != len(GATES) or {Path(row["script"]).stem for row in gates} != GATES:
        raise ValueError("manifest omits or duplicates required module/checker gates")
    cases = manifest["cases"]
    ids = [row["id"] for row in cases]
    if len(ids) != len(set(ids)) or not {f"t{i:02d}" for i in range(1, 19)} <= set(ids):
        raise ValueError("manifest omits or duplicates a required t01-t18 case")
    if {Path(row["source"]).stem for row in cases if row["kind"] == "c"} != PROGRAMS:
        raise ValueError("manifest omits a required C program")
    references = manifest.get("references", [])
    if len(references) != len(CASES) or {(Path(row["source"]).stem, row["xlen"], row["isa"], row["phase"]) for row in references} != set(CASES):
        raise ValueError("manifest omits/changes a required independent-reference case")
    for row in references:
        if row["evidence"] != "docs/reference/expected.json" or row["cores"] != ["single", "pipe"] or row["profile"] != "state" or row["reason"] != 2 or row["illegal"] != 0 or row["error"] != 0:
            raise ValueError("invalid independent-reference configuration")
    for row in [*gates, *cases, *manifest["official"]]:
        if row["phase"] not in range(1, 5):
            raise ValueError("invalid manifest phase")
        path = Path(row.get("source", row.get("script", row.get("file", ""))))
        if path.is_absolute() or ".." in path.parts:
            raise ValueError("manifest path must stay inside the project")
    for row in [*cases, *manifest["official"]]:
        if len(row["cores"]) != 2 or set(row["cores"]) != {"single", "pipe"} or row["isa"] not in ("i", "im") or row["profile"] not in ("trace", "output"):
            raise ValueError("invalid program configuration/profile")
        if row["reason"] != 1 or row["exit"] != 0 or row["illegal"] not in (0, 1) or row["error"] not in (0, 1):
            raise ValueError("invalid expected completion/diagnostic contract")
    for row in cases:
        widths = [64] if row["id"] == "t12" else [32, 64]
        if sorted(row["widths"]) != widths or row["runs"] < 2 or row["kind"] not in ("assembly", "c"):
            raise ValueError("missing required width/reset configuration")
        for key in ("error_by_width", "illegal_by_width"):
            if any(width not in ("32", "64") or value not in (0, 1) for width, value in row.get(key, {}).items()):
                raise ValueError("invalid width-specific diagnostics")
    upstream = official_location()
    actual_files = {"third_party/riscv-tests/" + str(path.relative_to(upstream)).replace("\\", "/")
                    for suite in ("rv32ui", "rv32um", "rv64ui", "rv64um") for path in (upstream / "isa" / suite).glob("*.S")}
    declared = [row["file"] for row in manifest["official"]]
    if len(declared) != len(set(declared)) or not declared or (actual_files and set(declared) != actual_files):
        raise ValueError("official file inventory differs from the manifest")
    for row in manifest["official"]:
        suite = Path(row["file"]).parent.name
        isa = "im" if suite.endswith("um") else "i"
        required_isas = ["im"] if isa == "im" else ["i", "im"]
        if row["suite"] != suite or row["xlen"] != int(suite[2:4]) or row["isa"] != isa or row["hardware_isas"] != required_isas:
            raise ValueError("missing/wrong official ISA/width execution matrix")
        if row["status"] not in ("REQUIRED", "EXCLUDED", "FAIL"):
            raise ValueError("invalid official selection status")
        basename = Path(row["file"]).name
        if row["status"] == "EXCLUDED" and (basename != "fence_i.S" or not row.get("exclusion")):
            raise ValueError("unexplained or unsupported official exclusion")
        if (basename == "ma_data.S") != (row["status"] == "FAIL") or (row["status"] == "FAIL" and not row.get("failure")):
            raise ValueError("misaligned-access limitation must be reported as FAIL/not implemented")
    if set(manifest["edge_evidence"]) != {"t14", "t15", "t16", "t17"}:
        raise ValueError("missing directed edge-case evidence mapping")
    gate_scripts = {row["script"] for row in gates}
    for paths in manifest["edge_evidence"].values():
        if not paths or any(not (ROOT / path).is_file() for path in paths):
            raise ValueError("missing edge-case evidence source")
        if any(path.endswith(".py") and path.startswith("scripts/") and path not in gate_scripts for path in paths):
            raise ValueError("edge-case evidence gate is not required")
    return manifest


def check_upstream(manifest):
    upstream = official_location()
    for directory, key in ((upstream, "commit"), (upstream / "env", "env_commit")):
        process = subprocess.run(["git", "-C", str(directory), "rev-parse", "HEAD"], capture_output=True, text=True, timeout=30)
        if process.returncode or process.stdout.strip() != manifest["upstream"][key]:
            raise ValueError("official suite/environment revision differs from the tested pin")
        dirty = subprocess.run(["git", "-c", "core.autocrlf=true", "-C", str(directory), "status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=all"],
                               capture_output=True, text=True, timeout=120)
        if dirty.returncode or dirty.stdout.strip():
            raise ValueError("official suite/environment has local changes")


def input_hashes(manifest_path):
    paths = [*sorted((ROOT / "rtl").rglob("*.v*")), *sorted((ROOT / "sim/tb").glob("*.v")),
             *sorted((ROOT / "sim/tb").glob("test_*.py")), *sorted((ROOT / "scripts").glob("*.py")),
             *sorted((ROOT / "sw").rglob("*")), *sorted((ROOT / "docs/reference").glob("*.json")),
             *sorted((ROOT / "docs/reference").glob("*.txt")), manifest_path]
    return {str(path.relative_to(ROOT)): digest(path) for path in paths if path.is_file() and path.is_relative_to(ROOT)}


def write_report(out, phase, group, rows, failures, inputs, tools):
    counts = dict(Counter(row["status"] for row in rows))
    result = {"result": "FAIL" if failures else "PASS", "phase": phase, "scope": group,
              "full_phase_check": group == "all", "counts": counts, "rows": rows, "source_sha256": inputs, "tools": tools}
    write_json(out / "results.json", result)
    lines = [f"# Phase {phase} verification ({group})", "", f"Result: {result['result']}", "",
             "| Check | Result | Details |", "|---|---|---|"]
    lines += [f"| {row['id']} | {row['status']} | {row.get('detail', '').replace('|', '/').replace(chr(10), ' ')} |" for row in rows]
    (out / "regress.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    if out == ROOT / "build/regress":
        (ROOT / "build/regress.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return result


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--phase", type=int, choices=range(1, 5), default=4)
    parser.add_argument("--group", choices=("all", "units", "programs", "official", "reference"), default="all")
    parser.add_argument("--manifest", type=Path, default=MANIFEST)
    parser.add_argument("--out-dir", type=Path, default=ROOT / "build/regress")
    parser.add_argument("--ripes", action="store_true", help="regenerate independent reference results; obtain verified Ripes if needed")
    args = parser.parse_args()
    if args.ripes and args.group not in ("all", "reference"):
        parser.error("--ripes requires --group reference or --group all")
    args.manifest = args.manifest.resolve()
    out = args.out_dir.resolve()
    out.mkdir(parents=True, exist_ok=True)
    (out / "results.json").unlink(missing_ok=True)
    rows, failures = [], []
    inputs = input_hashes(args.manifest)
    tools = {"python": sys.version.split()[0]}
    manifest = None

    def report(status, name, detail=""):
        row = {"id": name, "status": status, "detail": detail}
        rows.append(row)
        if status in ("FAIL", "NOT-YET-IMPLEMENTED"):
            failures.append(row)
        print(f"{status} {name}" + (f": {detail}" if detail else ""), flush=True)

    try:
        env = tool_environment()
        gcc, objdump = compiler_tools(None, env)
        commands = {"gcc": (gcc, "--version"), "objdump": (objdump, "--version"),
                    "iverilog": ("iverilog", "-V"), "vvp": ("vvp", "-V")}
        for optional in ("cc", "verilator"):
            if shutil.which(optional):
                commands[optional] = (optional, "--version")
        for name, argv in commands.items():
            tools[name] = run_tool(argv, out / (name + "-version.log"), env).splitlines()[0]
        if args.group in ("all", "official") and args.phase >= 4:
            ensure_official(json.loads(args.manifest.read_text())["upstream"])
        manifest = load_manifest(args.manifest)
        if (official_location() / ".git").exists():
            check_upstream(manifest)
        if args.group in ("all", "units"):
            for gate in manifest["gates"]:
                name = Path(gate["script"]).stem
                if gate["phase"] > args.phase:
                    report("NOT-APPLICABLE", name, f"requires phase {gate['phase']}")
                    continue
                if not (ROOT / gate["script"]).is_file():
                    report("NOT-YET-IMPLEMENTED", name, "required gate is missing")
                    continue
                try:
                    run_tool([sys.executable, "-B", ROOT / gate["script"]], out / (name + ".log"), timeout=1200)
                    report("PASS", name)
                except ValueError as error:
                    report("FAIL", name, str(error))

        if args.group in ("all", "programs"):
            for case in manifest["cases"]:
                if case["phase"] > args.phase:
                    report("NOT-APPLICABLE", case["id"], f"requires phase {case['phase']}")
                    continue
                if not (ROOT / case["source"]).is_file():
                    report("NOT-YET-IMPLEMENTED", case["id"], "required source is missing")
                    continue
                if case["kind"] == "c":
                    try:
                        cc = shutil.which("cc") or shutil.which("gcc")
                        if not cc:
                            raise ValueError("host C compiler required for independent C output check")
                        host = out / (case["id"] + "-host")
                        run_tool([cc, "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-DHOST_TEST",
                                  ROOT / case["source"], "-o", host], out / (case["id"] + "-host-build.log"))
                        observed = run_tool([host], out / (case["id"] + "-host.log"))
                        if observed != case["uart"]:
                            raise ValueError("host C output disagrees with separately specified expected output")
                        report("PASS", case["id"] + "/host")
                    except ValueError as error:
                        report("FAIL", case["id"] + "/host", str(error))
                for width in (32, 64):
                    label = case["id"] + f"/rv{width}"
                    if width not in case["widths"]:
                        report("NOT-APPLICABLE", label, "RV64-only program")
                        continue
                    try:
                        memory = replace(MemoryMap(width), **case.get("map", {})).validate()
                        program = build_program(ROOT / case["source"], out / label / "program", width, case["isa"],
                                                memory=memory, bare=case.get("bare", False), illegal_words=case.get("illegal_words", ()), phase=args.phase)
                        traces = []
                        for core in case["cores"]:
                            if args.phase == 1 and core == "pipe":
                                report("NOT-APPLICABLE", label + "/pipe", "pipeline starts in phase 2")
                                continue
                            directory = out / label / core
                            execute(program, directory, simulator(out / "cache", memory, case["isa"], core), memory,
                                    runs=case["runs"], reason=case["reason"], expected_exit=case["exit"],
                                    illegal=case.get("illegal_by_width", {}).get(str(width), case["illegal"]),
                                    error=case.get("error_by_width", {}).get(str(width), case["error"]), serial=case["uart"].encode(),
                                    vcd=case["id"] in ("t08", "t09", "t14"))
                            traces.append(directory / "retire.trace")
                            report("PASS", label + "/" + core, f"{case['runs']} reset-only runs")
                        if case["profile"] == "trace" and len(traces) == 2:
                            compare_traces(*traces)
                            report("PASS", label + "/trace")
                    except (OSError, ValueError) as error:
                        report("FAIL", label, str(error))

        if args.group in ("all", "official"):
            upstream = official_location()
            include = [ROOT / "sw/riscv-tests-env", upstream / "isa/macros/scalar"]
            for case in manifest["official"]:
                label = case["suite"] + "/" + Path(case["file"]).stem
                if case["phase"] > args.phase:
                    report("NOT-APPLICABLE", label, "official campaign starts in phase 4")
                    continue
                if case["status"] == "EXCLUDED":
                    report("EXCLUDED", label, case["exclusion"])
                    continue
                try:
                    memory = MemoryMap(case["xlen"])
                    source = upstream / Path(case["file"]).relative_to("third_party/riscv-tests")
                    program = build_program(source, out / "official" / label / "program", memory.xlen,
                                            case["isa"], bare=True, include=include)
                    if case["status"] == "FAIL":
                        observations = []
                        for isa in case["hardware_isas"]:
                            for core in case["cores"]:
                                directory = out / "official" / label / isa / core
                                try:
                                    execute(program, directory, simulator(out / "cache", memory, isa, core), memory, error=1)
                                    observations.append(f"{isa}/{core}: unexpected program success; review limitation")
                                except ValueError:
                                    # Verify that this is a completed program failure, not a build/timeout error.
                                    failed_runs = check_output((directory / "simulation.log").read_text(), directory / "retire.trace",
                                                              memory, 1, b"", expected_error=1)
                                    if any(row["outcome"] != "FAIL" or row["exit_code"] == 0 for row in failed_runs):
                                        raise ValueError("missing-feature test did not report the expected program failure")
                                    write_json(directory / "result.json", {"result": "FAIL", "limitation": case["failure"], "runs": failed_runs})
                                    observations.append(f"{isa}/{core}: FAIL (test {failed_runs[0]['exit_code']}, access_error=1)")
                        report("FAIL", label, case["failure"] + " " + "; ".join(observations))
                        continue
                    for isa in case["hardware_isas"]:
                        traces = []
                        for core in case["cores"]:
                            directory = out / "official" / label / isa / core
                            execute(program, directory, simulator(out / "cache", memory, isa, core), memory)
                            traces.append(directory / "retire.trace")
                            report("PASS", label + "/" + isa + "/" + core)
                        compare_traces(*traces)
                        report("PASS", label + "/" + isa + "/trace")
                except (OSError, ValueError) as error:
                    report("FAIL", label, str(error))

        if args.group in ("all", "reference"):
            try:
                results = reference_cases(out / "reference", args.phase, ripes=args.ripes)
                for row in results:
                    report("PASS", "reference/" + row["case"] + "/" + row["core"], "registers and physical RAM match Ripes")
            except (OSError, ValueError, KeyError) as error:
                report("FAIL", "independent-reference", str(error))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        report("FAIL", "configuration", str(error))
    if manifest is not None and (official_location() / ".git").exists():
        try:
            check_upstream(manifest)
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            report("FAIL", "upstream-changed", str(error))
    if input_hashes(args.manifest) != inputs:
        report("FAIL", "source-changed", "runtime inputs changed while checks were running; rerun the selected scope")
    result = write_report(out, args.phase, args.group, rows, failures, inputs, tools)
    print(f"{result['result']} regression: phase {args.phase}, scope {args.group}, {result['counts']}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
