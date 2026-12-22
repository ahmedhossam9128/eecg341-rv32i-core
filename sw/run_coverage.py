#!/usr/bin/env python3
"""
run_coverage.py — Bonus Assertions & Functional Coverage aggregator.

Runs every assembly test in tb/programs/*.s through the compiled Verilator
binary (optionally built with --coverage), verifies retirement traces against
sw/golden_model.py, confirms zero assertion failures, and aggregates all 41
functional coverage points printed by tb_core.sv.

Usage:
    python3 sw/run_coverage.py [--sim obj_dir/Vtb_core] [--max-cycles 5000]
                               [--trap-vector 0x100] [--cov-dir obj_dir/cov]
"""

import argparse
import glob
import os
import re
import subprocess
import sys


COV_GROUPS = [
    ("Hazards & Forwarding", "COV_HAZ", [
        "fwd_a_exmem", "fwd_a_memwb", "fwd_b_exmem", "fwd_b_memwb",
        "fwd_prio", "load_use_stall", "wb_id_bypass", "stall_memwb_cap",
    ]),
    ("Branches, Jumps & Predictor", "COV_CTRL", [
        "br_taken", "br_not_taken", "br_mispred", "br_correct",
        "br_pred_t_hit", "br_pred_t_miss",
        "beq", "bne", "blt", "bge", "bltu", "bgeu", "jal_jalr",
    ]),
    ("Precise Exceptions & Squashing", "COV_EXC", [
        "instr_mis", "illegal", "load_mis", "store_mis", "ecall",
        "trap_ovr_redirect", "exc_in_shadow",
    ]),
    ("Memory Hierarchy (Cache & TLB)", "COV_MEM", [
        "ic_hit", "ic_miss", "dc_hit", "dc_miss", "dc_wb",
        "itlb_hit", "itlb_miss", "dtlb_hit", "dtlb_miss",
        "ic_stall", "dc_stall", "itlb_stall", "dtlb_stall",
    ]),
]


def parse_kv(line):
    return {k: int(v) for k, v in re.findall(r"\b([a-z0-9_]+)=(\d+)", line)}


def main():
    parser = argparse.ArgumentParser(description="Aggregate Bonus assertions & coverage")
    parser.add_argument("--sim", default="obj_dir/Vtb_core")
    parser.add_argument("--max-cycles", type=int, default=5000)
    parser.add_argument("--trap-vector", default="0x100")
    parser.add_argument("--cov-dir", default=None,
                        help="If set, collects Verilator coverage.dat per test into this dir")
    args = parser.parse_args()

    programs = sorted(glob.glob("tb/programs/*.s"))
    if not programs:
        print("ERROR: No programs found in tb/programs/*.s", file=sys.stderr)
        sys.exit(1)

    sim_bin = args.sim
    if os.name == "nt" and not sim_bin.endswith(".exe") and os.path.exists(sim_bin + ".exe"):
        sim_bin += ".exe"
    if not os.path.exists(sim_bin):
        print(f"ERROR: Simulation binary '{sim_bin}' not found.", file=sys.stderr)
        sys.exit(1)

    if args.cov_dir:
        os.makedirs(args.cov_dir, exist_ok=True)

    totals = {}
    for _, tag, keys in COV_GROUPS:
        totals[tag] = {k: 0 for k in keys}

    total_cycles = 0
    total_failures = 0
    passed = 0
    cov_files = []

    print(f"== Running Bonus Assertions & Coverage across {len(programs)} programs ==")
    for prog in programs:
        cmd = [
            sys.executable, "sw/run_test.py", prog,
            "--sim", sim_bin,
            "--max-cycles", str(args.max_cycles),
            "--trap-vector", args.trap_vector,
        ]
        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if res.returncode != 0:
            print(res.stdout)
            print(f"FAIL: {prog}")
            sys.exit(1)

        if args.cov_dir:
            cov_src = "coverage.dat" if os.path.exists("coverage.dat") else (
                os.path.join("logs", "coverage.dat") if os.path.exists(os.path.join("logs", "coverage.dat")) else None
            )
            if cov_src:
                base = os.path.splitext(os.path.basename(prog))[0]
                dst = os.path.join(args.cov_dir, f"cov_{base}.dat")
                os.replace(cov_src, dst)
                cov_files.append(dst)

        for line in res.stdout.splitlines():
            if line.startswith("tb_core: ASSERT"):
                kv = parse_kv(line)
                total_cycles += kv.get("checked_cycles", 0)
                total_failures += kv.get("failures", 0)
            for _, tag, keys in COV_GROUPS:
                if line.startswith(f"tb_core: {tag} "):
                    kv = parse_kv(line)
                    for k in keys:
                        totals[tag][k] += kv.get(k, 0)

        passed += 1
        print(f"  PASS {prog}")

    print()
    print(f"== Assertions Summary ==")
    print(f"  Programs passed : {passed}/{len(programs)}")
    print(f"  Checked cycles  : {total_cycles}")
    print(f"  Assertion fails : {total_failures}")

    hit_points = 0
    total_points = 0
    print()
    print("== Functional Coverage Summary ==")
    for title, tag, keys in COV_GROUPS:
        group_hits = sum(1 for k in keys if totals[tag][k] > 0)
        hit_points += group_hits
        total_points += len(keys)
        print(f"\n[{title}] ({group_hits}/{len(keys)})")
        for k in keys:
            cnt = totals[tag][k]
            status = "HIT " if cnt > 0 else "MISS"
            print(f"  {status}  {k:<20} : {cnt}")

    pct = (100.0 * hit_points / total_points) if total_points else 0.0
    print(f"\nTOTAL FUNCTIONAL COVERAGE: {hit_points}/{total_points} ({pct:.2f}%)")

    if cov_files:
        print(f"Verilator coverage files collected: {len(cov_files)} in {args.cov_dir}")

    if total_failures != 0:
        sys.exit(1)


if __name__ == "__main__":
    main()
