#!/usr/bin/env python3
"""
run_test.py — Cross-platform test runner (WSL/Linux, Windows MSYS2, macOS).

Assembles .s programs automatically if needed, runs the compiled Verilator
simulation binary, runs sw/golden_model.py, and diffs the retirement traces.

Usage:
    python3 sw/run_test.py tb/programs/sample_hazards.s [--max-cycles 1000]
"""

import argparse
import difflib
import os
import re
import subprocess
import sys


def main():
    parser = argparse.ArgumentParser(description="Run RV32I RTL vs Golden Model")
    parser.add_argument("program", help="Path to .s or .hex test program")
    parser.add_argument("--sim", default="obj_dir/Vtb_core", help="Path to Verilator binary")
    parser.add_argument("--max-cycles", type=int, default=1000)
    parser.add_argument("--trap-vector", default=None, help="Optional Phase 2 trap handler PC")
    args = parser.parse_args()

    prog_path = args.program
    if prog_path.endswith(".s"):
        hex_path = prog_path[:-2] + ".hex"
        print(f"== Assembling {prog_path} -> {hex_path} ==")
        subprocess.run([sys.executable, "sw/asm.py", prog_path, "-o", hex_path], check=True)
    else:
        hex_path = prog_path

    sim_bin = args.sim
    if os.name == "nt" and not sim_bin.endswith(".exe") and os.path.exists(sim_bin + ".exe"):
        sim_bin += ".exe"

    if not os.path.exists(sim_bin):
        print(f"ERROR: Simulation binary '{sim_bin}' not found. Run 'make build' first.", file=sys.stderr)
        sys.exit(1)

    print(f"== Running RTL simulation on {hex_path} ==")
    sim = subprocess.run(
        [sim_bin, f"+PROGRAM={hex_path}", f"+MAX_CYCLES={args.max_cycles}"],
        stdout=subprocess.PIPE, text=True,
    )
    print(sim.stdout, end="", flush=True)
    if sim.returncode != 0:
        print(f"FAIL: simulator exited with code {sim.returncode} on {hex_path}.")
        sys.exit(1)
    if "EBREAK retired" not in sim.stdout:
        print(f"FAIL: {hex_path} did not retire EBREAK (hang or MAX_CYCLES too small).")
        sys.exit(1)

    # Every data access must be counted exactly once by both the D-TLB and the D-Cache.
    if "TLB cfg(en=1" in sim.stdout and "CACHE cfg(en=1" in sim.stdout:
        n = {k: int(v) for k, v in re.findall(r"\b(dtlb_hits|dtlb_misses|dc_hits|dc_misses)=(\d+)", sim.stdout)}
        if n["dtlb_hits"] + n["dtlb_misses"] != n["dc_hits"] + n["dc_misses"]:
            print(f"FAIL: D-TLB and D-Cache access counts differ: {n}")
            sys.exit(1)

    print(f"== Running golden model on {hex_path} ==")
    gm_cmd = [
        sys.executable, "sw/golden_model.py", hex_path,
        "--max-instrs", str(args.max_cycles),
        "--out", "golden_log.txt",
    ]
    if args.trap_vector is not None:
        gm_cmd += ["--trap-vector", args.trap_vector]
    subprocess.run(gm_cmd, check=True)

    with open("golden_log.txt", "r", encoding="utf-8") as f:
        golden_lines = f.readlines()
    with open("retire_log.txt", "r", encoding="utf-8") as f:
        rtl_lines = f.readlines()

    diff = list(difflib.unified_diff(
        golden_lines, rtl_lines,
        fromfile="golden_log.txt", tofile="retire_log.txt"
    ))

    if not diff:
        print(f"PASS: {hex_path} matches golden_model.py ({len(rtl_lines)} retirements).")
        sys.exit(0)
    else:
        print(f"FAIL: {hex_path} — RTL retirement trace does not match golden_model.py!")
        sys.stdout.writelines(diff)
        sys.exit(1)


if __name__ == "__main__":
    main()
