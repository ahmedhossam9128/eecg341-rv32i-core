# RV32I Pipelined Processor — Final Project Report

---

## Cover Page

* **Course:** EECG341 — Advanced Processor Architecture (Cairo University — Faculty of Engineering, EECE Department)
* **Project:** 5-Stage Pipelined RV32I Processor 
* **Group Name:** `Spec2Signoff`
* **Demo Video Link:** `[Insert Google Drive / Unlisted YouTube Link — Ensure View Access Is Enabled]`

### Group Members & Contributions

| # | Full Name | Student ID | Primary Contribution(s) |
| :---: | :--- | :--- | :--- |
| 1 | Ahmed Hossam | 91240074 | Phase 1: Hazards Handling |
| 2 | Ahmed Badwy | 91240068 | Phase 2 (Part 1): Branches & Precise Exceptions |
| 3 | Al-Baraa Mohamed | 91240168 | Phase 3 (Part 2): I-TLB & D-TLB (FIFO / True-LRU), Single-Level Page Walker & Verification |
| 4 | Omar Ibrahim | 91240489 | Phase 2 (Part 2): 2-Bit BHT + Tagged BTB Branch Predictor |
| 5 | Badr Eldin Hossam | 91240205 | Phase 3 (Part 1): I-Cache & D-Cache (DM / 2-Way LRU, Write-Back) |
| 6 | Anas Mohamed | 91240187 | Bonus: Pipeline Assertions & Functional Coverage |

---

## 0. Phase 0: Baseline Hazard-Free Datapath Verification

### 0.1 Test Program Design (`tb/programs/phase0_basic.s`)
* `tb/programs/phase0_basic.s` (35 instructions) exercises `ADDI`, `ADD`, `SUB`, `AND`, `OR`, `XOR`, `SLL`, `SRL`, `SRA`, `SLLI`, `SRLI`, `SRAI`, `LUI`, `AUIPC`, non-dependent `SW`/`LW`, and `EBREAK`.
* Every producer–consumer pair is spaced by at least 3 `NOP`s so no forwarding or load-use stalling is required.

### 0.2 Verification Results & Waveforms
* `make test PROGRAM=tb/programs/phase0_basic.s` **PASSED** on the unmodified starter RTL (`EBREAK` retired at `PC=0x00000088` after 38 cycles; 34 total retired instructions, with 21 logged register/memory trace entries matching `sw/golden_model.py`).
![Phase 0 Baseline 5-Stage Pipeline Waveform](Phase_0_Baseline_waveform.png)
*Waveform (`tb/programs/phase0_basic.s`, rendered directly from Verilator 5.054 `dump.vcd`) tracing `PC=0x10` (`add x4, x1, x2` → `0x0c + 0x05 = 0x11`) cleanly across `IF` (`45–55 ns`) → `ID` (`55–65 ns`) → `EX` (`65–75 ns`, `ex_alu_result=0x11`) → `MEM` (`75–85 ns`) → `WB` (`85–95 ns`, `wb_rd_addr=4`, `wb_rd_data=0x11`) with zero stalls or flushes.*

### 0.3 Explicit AI Usage (Phase 0)
* **Tool(s) Used:** Antigravity (Gemini)
* **Prompts / Questions Asked:** Repository audit, toolchain setup in WSL, and generating a hazard-free Phase 0 RV32I smoke test (`tb/programs/phase0_basic.s`).
* **AI Output Summary:** Audited `rtl/`, `tb/`, `sw/`, and `Makefile`, wrote `tb/programs/phase0_basic.s`, and proposed an interface freeze table for Phases 1–3.
* **Verification & Corrections:** Caught `sw/asm.py`'s `0x...` hex convention on `LUI`/`AUIPC` (requires full 32-bit hex, e.g., `0x12345000`), then verified `make test PROGRAM=tb/programs/phase0_basic.s` passed in Verilator 5.032 against `sw/golden_model.py`.

---

## 1. Phase 1: Pipeline Hazards, Forwarding & Load-Use Stalling

### 1.1 Design Summary
* Implemented `rtl/hazard_unit.sv` with:
  * **Forwarding (`fwd_a_sel`, `fwd_b_sel`) via `calc_fwd()`:** Checks `EX/MEM` (`2'b01`) before `MEM/WB` (`2'b10`) so `EX/MEM` takes priority when both stages write to the same `rd`, and guards `rd != 5'd0` so `x0` is never forwarded.
  * **1-Cycle Load-Use Stall (`stall_if`, `stall_id`, `bubble_ex`):** Asserted when `idex_mem_read && (idex_rd_addr != 5'd0) && ((idex_rd_addr == id_rs1_addr) || (idex_rd_addr == id_rs2_addr))`, freezing `IF` and `IF/ID` while injecting a `'0` bubble into `ID/EX` for 1 cycle, followed by `MEM/WB` forwarding.

### 1.2 Verification Testbenches & Test Cases
| Test File (`.s`) | Target Hazard / Scenario | Expected Result | Status (PASS/FAIL) |
| :--- | :--- | :--- | :---: |
| `tb/programs/sample_hazards.s` | Baseline RAW + load-use | Matches `golden_model.py` | PASS |
| `tb/programs/phase1_exmem_fwd.s` | `EX/MEM` forwarding (ALU→ALU, `sw` data/addr, `jalr`) | Matches `golden_model.py` | PASS |
| `tb/programs/phase1_memwb_prio.s` | `MEM/WB` forwarding & `EX/MEM` priority over `MEM/WB` | Matches `golden_model.py` | PASS |
| `tb/programs/phase1_x0_guard.s` | `x0` write/load protection (no forward, no stall) | Matches `golden_model.py` | PASS |
| `tb/programs/phase1_load_use.s` | 1-cycle load-use stall on `rs1`, `rs2`, both, & `sw` | Matches `golden_model.py` | PASS |
| `tb/programs/phase1_wb_bypass.s` | 3-cycle WB-to-ID bypass + mixed hazard chain | Matches `golden_model.py` | PASS |

![Phase 1 Load-Use Hazard & Forwarding Waveform](Phase_1_Load_use_hazard_waveform.png)
*Waveform (`tb/programs/phase1_load_use.s`, rendered directly from Verilator 5.020 `dump.vcd` with `CACHE_EN=0, TLB_EN=0`) showing 1-cycle load-use stalls (`stall_if`, `stall_id`, `bubble_ex` pulsing high while `ifid_pc_q` holds and `idex_valid_q` drops to `0` for the injected bubble) followed by `EX/MEM` (`1`) and `MEM/WB` (`2`) forwarding on `fwd_a_sel` and `fwd_b_sel`.*

### 1.3 Explicit AI Usage (Phase 1)
* **Tool(s) Used:** Antigravity (Gemini)
* **Prompts / Questions Asked:** Implementing `rtl/hazard_unit.sv`, explaining 1-cycle load-use bubble mechanics, and writing 5 directed Phase 1 hazard tests.
* **AI Output Summary:** Implemented `calc_fwd()` and `load_use_hazard` in `rtl/hazard_unit.sv` and generated `tb/programs/phase1_*.s`.
* **Verification & Corrections:** Ran `make test` in Verilator 5.032 on all 6 Phase 1 programs (`sample_hazards.s` + 5 directed tests), confirming 100% `PASS` against `sw/golden_model.py`, and inspected `dump.vcd` in VaporView.

---

## 2. Phase 2: Exceptions & Branch Prediction

### 2.1 Design Summary
* **RV32I Branches (`rtl/id_stage.sv`, `rtl/ex_stage.sv`, `rtl/if_stage.sv`, `rtl/core_top.sv`):**
  * Added decode support for opcode `7'b1100011` (`BEQ`, `BNE`, `BLT`, `BGE`, `BLTU`, `BGEU`) using `imm_b`, `ctrl.is_branch = 1'b1`, `ctrl.branch_funct3 = funct3`, and `ctrl.opa_sel = OP_A_PC`. Invalid branch `funct3` encodings (`3'b010`, `3'b011`) raise `ctrl.illegal`.
  * Added a full signed/unsigned branch comparator in `rtl/ex_stage.sv` operating on forwarded operands (`rs1_fwd`, `rs2_fwd`), preserving Phase 1 `EX/MEM` & `MEM/WB` forwarding and load-use stalling into branch comparisons.
  * Wired the `rtl/branch_predictor.sv` static not-taken stub cleanly through `IF` → `IF/ID` → `ID/EX` → `EX` with misprediction check `(actual_taken != pred_taken) || (actual_taken && (taken_target != pred_target))` so Part 2 (`phase2-predictor`) plugs directly into `rtl/branch_predictor.sv`.
* **Precise Exceptions (`rtl/core_top.sv`, `rtl/if_stage.sv`, `rtl/id_stage.sv`, `rtl/rv32i_pkg.sv`):**
  * All exceptions are detected in their originating stage and carried down the pipeline to a single commit point in the **MEM stage** (`trap_taken_mem`), guaranteeing precise program-order semantics:
    * `IF`: Instruction address misaligned (`if_pc[1:0] != 2'b00`, `mcause = 0`).
    * `ID`: Illegal instruction (`mcause = 2`) and `ECALL` (`mcause = 11`).
    * `MEM`: Load address misaligned (`mcause = 4`) and store address misaligned (`mcause = 6`) for halfword (`addr[0] != 0`) and word (`addr[1:0] != 0`) accesses.
  * On `trap_taken_mem`: `dmem` write-enable is suppressed (`valid = exmem_valid_q && !trap_taken_mem`), `MEM/WB` receives a bubble (faulting instruction never commits), `IF/ID`, `ID/EX`, and `EX/MEM` are flushed (squashing younger instructions and younger branches/exceptions), `if_stage` redirects `PC` to `TRAP_VECTOR = 32'h0000_0100`, and `mepc_q`, `mcause_q`, `mtval_q` record trap metadata.
* **Branch Predictor (`rtl/branch_predictor.sv`, `rtl/core_top.sv`, `tb/tb_core.sv`, `Makefile`):**
  * Upgraded `rtl/branch_predictor.sv` from the static not-taken stub to a parameterized **64-entry 2-bit saturating-counter Branch History Table (BHT)** paired with a **direct-mapped tagged Branch Target Buffer (BTB)**, indexed by `PC[IDX_W+1:2]` (`PC[7:2]` for `ENTRIES = 64`), with `BP_EN` parameter toggle (`BP_EN=0` for static not-taken baseline, `BP_EN=1` default dynamic predictor).
  * **2-Bit Saturating Counter FSM:** Resets to `2'b01` (Weakly Not-Taken), transitions across `00` (SNT) ↔ `01` (WNT) ↔ `10` (WT) ↔ `11` (ST), predicting taken when the MSB is `1` and the BTB tag matches.
  * **Tagged BTB & Aliasing Protection:** Stores `valid`, `tag` (`PC[31:IDX_W+2]`), and 32-bit `target`. Predictions require `btb_valid[f_idx] && (btb_tag[f_idx] == f_tag) && bht[f_idx][1]`, preventing false-taken jumps on non-branch instructions or colliding branch indices. On a tag collision, a cold not-taken branch never evicts an active taken entry; a taken branch allocates the slot cleanly at `2'b10` (WT).
  * **Pipeline & Phase 3 Integration:** Uses the existing `bp_update_en` gating (`!trap_taken_mem && !mem_stall`) so squashed or D-cache-stalled branches never corrupt BHT/BTB state. On predicted-taken exits or mispredictions, `redirect_ex` cleanly flushes `IF/ID` and `ID/EX` and aborts any in-flight speculative I-Cache refill in Phase 3 (`if_stage.sv`).

### 2.2 Verification Testbenches, Test Cases & CPI Comparison
| Test File (`.s`) | Target Scenario (Branch / Exception / Shadow) | Expected Behavior | Status (PASS/FAIL) |
| :--- | :--- | :--- | :---: |
| `tb/programs/sample_branch.s` | Loop branch (`BNE`, sum 1..5) | `mem[4] == 15`, matches `golden_model.py` | PASS |
| `tb/programs/phase2_all_branches.s` | All 6 RV32I branches (taken/NT, signed/unsigned, EX/MEM fwd, load-use → branch) | `mem[4] == 0x7FF`, no wrong-path writes | PASS |
| `tb/programs/phase2_exceptions.s` | All 8 precise traps (`ECALL`, illegal opcode, illegal branch `funct3`, misaligned `LW`/`LH`/`SW`/`SH`, misaligned `IF` via `JALR`) | `traps == 8`, `dmem` & faulting `rd` uncorrupted | PASS |
| `tb/programs/phase2_exc_branch_shadow.s` | Exceptions in taken-branch & `JAL` shadow, loop-exit target misaligned `LW` (speculative predicted-taken flush), older MEM trap vs. younger EX branch | `traps == 1` (only Case D, `mcause=4`), zero wrong-path retirement | PASS |
| `tb/programs/phase2_bp_loop.s` | 20-iteration tight `BNE` loop (sum 1..20) | `mem[0] == 210`, BHT warms `01→10→11`, 10% mispred | PASS |
| `tb/programs/phase2_bp_nested.s` | Nested 4×5 loops (2-bit counter hysteresis) | `mem[4] == 60`, inner exit drops `11→10` (re-entry hit) | PASS |
| `tb/programs/phase2_bp_alternating.s` | Alternating `T/NT` `BEQ` (12 iters) + always-NT `BEQ` | `mem[8] == 30`, `mem[12] == 6`, zero wrong-path writes | PASS |
| `tb/programs/phase2_bp_aliasing.s` | Colliding BTB index (`PC=0x48` vs `PC=0x148`/`0x248`, `idx=0x12`) | `mem[16] == 133`, no false jump on tag mismatch | PASS |

**Static (Always Not-Taken, `BP_EN=0`) vs. Dynamic (2-Bit BHT + Tagged BTB, `BP_EN=1`) Comparison (`CACHE_EN=0`, Ideal Memory):**

| Benchmark | Predictor Type | Total Cycles | Retired Instrs | CPI | Misprediction Rate (%) |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `sample_branch.s` | Static Not-Taken | 31 | 19 | 1.632 | 80.00% (4/5) |
| `sample_branch.s` | Dynamic 2-Bit + BTB | **27** | 19 | **1.421** | **40.00% (2/5)** |
| `phase2_bp_loop.s` | Static Not-Taken | 106 | 64 | 1.656 | 95.00% (19/20) |
| `phase2_bp_loop.s` | Dynamic 2-Bit + BTB | **72** | 64 | **1.125** | **10.00% (2/20)** |
| `phase2_bp_nested.s` | Static Not-Taken | 122 | 80 | 1.525 | 79.17% (19/24) |
| `phase2_bp_nested.s` | Dynamic 2-Bit + BTB | **98** | 80 | **1.225** | **29.17% (7/24)** |
| `phase2_bp_alternating.s` | Static Not-Taken | 129 | 79 | 1.633 | 56.67% (17/30) |
| `phase2_bp_alternating.s` | Dynamic 2-Bit + BTB | **123** | 79 | **1.557** | **46.67% (14/30)** |
| `phase2_bp_aliasing.s` | Static Not-Taken | 44 | 26 | 1.692 | 71.43% (5/7) |
| `phase2_bp_aliasing.s` | Dynamic 2-Bit + BTB | **40** | 26 | **1.538** | **42.86% (3/7)** |
| `phase2_all_branches.s` | Static Not-Taken | 60 | 37 | 1.622 | 56.25% (9/16) |
| `phase2_all_branches.s` | Dynamic 2-Bit + BTB | 60 | 37 | 1.622 | 56.25% (9/16) |
| `phase2_exc_branch_shadow.s` | Static Not-Taken | 55 | 31 | 1.774 | 66.67% (4/6) |
| `phase2_exc_branch_shadow.s` | Dynamic 2-Bit + BTB | 57 | 31 | 1.839 | 83.33% (5/6) |
| `phase2_exceptions.s` | Static Not-Taken | 151 | 97 | 1.557 | 20.00% (7/35) |
| `phase2_exceptions.s` | Dynamic 2-Bit + BTB | 165 | 97 | 1.701 | 40.00% (14/35) |

* **Key Takeaways:**
  * On loop-dominated workloads, the 64-entry 2-bit BHT + tagged BTB cuts misprediction rates dramatically (`95.00% → 10.00%` on `phase2_bp_loop.s`, yielding a **1.47× speedup**, CPI `1.656 → 1.125`; `79.17% → 29.17%` on `phase2_bp_nested.s`).
  * On `phase2_exc_branch_shadow.s` Case C, the dynamic predictor speculatively predicts the loop-exit branch as taken into the misaligned `LW`, and `redirect_ex` cleanly squashes it before MEM — confirming `traps == 1` (only Case D) with zero spurious faults.
  * On short one-shot trap-handler sequences (`phase2_exceptions.s`), dynamic hysteresis adds extra loop-exit/direction-change mispredictions (`7 → 14`), illustrating the classic warm-up trade-off of dynamic predictors on tiny programs.
  * **Combined Phase 2 + Phase 3 Integration (`CACHE_EN=1`, 2-Way I/D-Cache):** Across all 20 tests, enabling both dynamic prediction and caches achieves **20/20 PASS** in both 2-way and direct-mapped cache modes — e.g., `phase3_spatial.s` improves from **373 → 295 cycles** (CPI `1.828 → 1.446`, mispred `92.00% → 14.00%`), `phase3_temporal.s` **230 → 204 cycles** (CPI `1.503 → 1.333`), and `phase3_conflict.s` (2-way) **173 → 155 cycles** (CPI `1.648 → 1.476`).
![Phase 2 Branch Predictor Waveform](Phase_2_Branch_Predictor_waveform.png)
*Waveform (`tb/programs/phase2_bp_loop.s`, rendered directly from Verilator 5.054 `dump.vcd` with `BP_EN=1, ENTRIES=64, CACHE_EN=0`) showing: **(A)** cold Iteration 1 miss (`01 → 10`, BTB allocation, `redirect_ex=1`) followed by zero-penalty predicted-taken hits on Iterations 2–3 (`10 → 11 → 11`, steady-state loop CPI = 1.00); and **(B)** Iteration 19 hit followed by Iteration 20 exit misprediction (`11 → 10`, hysteresis preserved, clean flush to `PC=0x18`), totaling **2/20 mispredictions (10.00%)** vs. 19/20 (95.00%) static.*

### 2.3 Explicit AI Usage (Phase 2)
* **Part 1 (Branches & Precise Exceptions — Ahmed Badwy):**
  * **Tool(s) Used:** Antigravity (Gemini)
  * **Prompts / Questions Asked:** Implementing RV32I branch decode/execute, MEM-stage precise exception handling, branch-shadow corner-case test generation, and wiring the static `branch_predictor.sv` stub for clean Part 2 handoff.
  * **AI Output Summary:** Updated `rtl/rv32i_pkg.sv`, `rtl/if_stage.sv`, `rtl/id_stage.sv`, `rtl/ex_stage.sv`, `rtl/core_top.sv`, `sw/asm.py` (added `.org`), `tb/tb_core.sv`, and `Makefile`, and created `phase2_all_branches.s`, `phase2_exceptions.s`, and `phase2_exc_branch_shadow.s`.
  * **Verification & Corrections:** Verified all 11 Phase 0–2 test programs against `sw/golden_model.py --trap-vector 0x100` (100% PASS, 0 mismatches), verified all 8 exception causes and branch-shadow squashing cases, and ensured `rtl/branch_predictor.sv` remains an unmodified static stub ready for Member 4 (Omar Ibrahim).
* **Part 2 (Branch Predictor — Omar Ibrahim):**
  * **Tool(s) Used:** Antigravity (Gemini)
  * **Prompts / Questions Asked:** Auditing integration links between Phase 1, Phase 2 (Part 1), and Phase 3 (Part 1), implementing a 2-bit saturating-counter BHT + tagged BTB in `rtl/branch_predictor.sv` with a `BP_EN` static/dynamic toggle, creating targeted predictor benchmarks (loop, nested, alternating, aliasing), and running full cross-phase Verilator regression.
  * **AI Output Summary:** Implemented `rtl/branch_predictor.sv` (`ENTRIES=64`, `BP_EN=0/1`), propagated `BP_EN` and `BP_ENTRIES` through `rtl/core_top.sv`, `tb/tb_core.sv`, and `Makefile`, added `phase2_bp_loop.s`, `phase2_bp_nested.s`, `phase2_bp_alternating.s`, and `phase2_bp_aliasing.s`, and populated the Static vs. Dynamic CPI comparison table in `docs/report_template.md`.
  * **Verification & Corrections:** Ran **80 Verilator 5.054 simulations** (20 programs × 4 configs: `BP_EN=0/1` with `CACHE_EN=0`, plus `BP_EN=1` with both 2-way and direct-mapped caches) against `sw/golden_model.py --trap-vector 0x100` — **80/80 PASS (0 mismatches)**. Verified `phase2_exc_branch_shadow.s` Case C still triggers zero spurious traps even when the dynamic predictor speculatively predicts taken into the misaligned load, verified `phase2_bp_aliasing.s` produces zero false-taken jumps on tag mismatch, and checked `BP_EN=0` reproduces the exact Phase 2 Part 1 baseline (`sample_branch.s`: 31 cycles, CPI 1.632, 80.00% mispred). Also identified and worked around MSYS2 Verilator 5.054 + GCC 16.2 build flags (`-Wno-PROCASSINIT -CFLAGS "-std=gnu++17"`) without altering team `Makefile` compatibility for Linux/WSL.

---

## 3. Phase 3: Memory Hierarchy (Caches & TLB)

### 3.1 Design Summary
* **Cache (`rtl/cache.sv`, `rtl/if_stage.sv`, `rtl/mem_stage.sv`, `rtl/core_top.sv`):**
  * **Configurable Organization:** Supports both **direct-mapped** (`ASSOC = 1`) and **2-way set-associative** (`ASSOC = 2`, default) configurations via parameters (`NUM_SETS = 16`, `BLOCK_SIZE = 16` bytes / 4 words per line, `MEM_LATENCY = 1` cycle/word, `CACHE_EN = 1` with bypass mode `CACHE_EN = 0` for ideal CPI comparison). Instantiated as separate **I-Cache** (in `if_stage.sv` in front of `imem_inst`) and **D-Cache** (in `mem_stage.sv` in front of `dmem_inst`).
  * **Replacement & Write Policy:** **True 1-bit LRU** per set in 2-way mode (always filling invalid ways before evicting valid lines); **Write-Back + Write-Allocate** with per-line dirty bits, sub-word write merging (`SB`, `SH`, `SW`), and byte-aligned read extraction (`LB`/`LBU`/`LH`/`LHU`/`LW`).
  * **FSM & Miss Handling:** 4-state FSM (`S_IDLE` → `S_WRITEBACK` → `S_REFILL` → `S_RESPOND`) using an internal refill buffer (`refill_buf_q`) for atomic line installation. On `MEM_LATENCY = 1`, hits complete in 0 stall cycles (`resp_ready = 1`), clean misses stall 5 cycles (1 tag-check + 4 word refill beats), and dirty evictions stall 9 cycles (1 tag-check + 4 write-back + 4 refill beats). Speculative I-Cache refills abort cleanly on redirects/traps without corrupting existing lines.
  * **Pipeline Stall Integration (`rtl/core_top.sv`):**
    * **I-Cache miss (`if_stall`):** Holds `PC` and injects bubbles into `IF/ID` while older instructions keep draining.
    * **D-Cache miss (`mem_stall`):** Freezes `IF`, `IF/ID`, `ID/EX`, and `EX/MEM`, suppresses `redirect_ex` and `bp_update_en` until the miss finishes, drains `MEM/WB` into a bubble (preventing double retirement), and captures any active `MEM/WB` → `EX` forwarded operand (`fwd_a_sel == 2'b10` / `fwd_b_sel == 2'b10`) into `ID/EX` before `MEM/WB` drains.
  * **Performance Counters:** Exact `hit_count`, `miss_count`, `writeback_count`, and `icache_stall_cycles_q`/`dcache_stall_cycles_q` gated by `resp_accept` to prevent double-counting across stalls; reported automatically by `tb/tb_core.sv`.
* **TLB & Single-Level Page Table Walker (`rtl/tlb.sv`, `rtl/page_walker.sv`, `rtl/if_stage.sv`, `rtl/mem_stage.sv`, `rtl/core_top.sv`):**
  * **PIPT Organization & Parameters:** Separate fully-associative **I-TLB** (`itlb_inst` in `if_stage.sv`) and **D-TLB** (`dtlb_inst` in `mem_stage.sv`) placed in front of the I-Cache and D-Cache (`TLB_EN = 1'b1` default / `1'b0` bypass, `TLB_ENTRIES = 8` or `4`, `PAGE_BITS = 12` for 4 KB pages, `TLB_WALK_LATENCY = 2`, `TLB_POLICY = 1` default True-LRU / `0` FIFO).
  * **Lookup, Replacement & Entry Metadata:** Parallel CAM lookup provides 0-cycle hits (`paddr = {ppn, vaddr[11:0]}`). Replacement logic is `generate`-gated so FIFO uses only a circular pointer (no unused LRU flip-flops), while True-LRU maintains overflow-free age ranks (`rank_q`). Supports duplicate-VPN in-place updates (without advancing the FIFO pointer), stores `{X, W, R}` permission bits (`perm_q` / `hit_perm`), and provides a `flush` port (currently tied to `1'b0` since RV32I has no `SFENCE.VMA`).
  * **Single-Level Page Walker (`rtl/page_walker.sv`):** 2-state FSM (`PW_IDLE` → `PW_WALK`) backed by a modeled 64-entry single-level page table (`pt_mem`, identity-mapped by default so architectural traces match `sw/golden_model.py`, and separate from `dmem`). Pulses `refill_en` combinationally on the final walk cycle (gated by `!req_abort`) for an exact **`WALK_LATENCY + 1` = 3-cycle** miss penalty. Bounds-checks `vpn < PT_ENTRIES` and `pte[0]`; unmapped or invalid PTEs assert `pte_fault` and fall back to identity mapping to avoid deadlock (page-fault traps are outside the base RV32I scope).
  * **Exact Telemetry & Stall Separation:** Refill-hit suppression (`miss_pending_q` + `miss_vpn_q`) guarantees a refilled miss is never double-counted as a hit on re-lookup (while switching immediately to a different cached VPN still counts as a hit). `itlb_stall` and `dtlb_stall` are exported to `core_top.sv` so TLB stall cycles are tracked separately from I-Cache and D-Cache stall cycles, and `sw/run_test.py` enforces `dtlb_hits + dtlb_misses == dc_hits + dc_misses` when both are enabled. Data memory capacity was parameterized to `DMEM_BYTES = 65536` (16 pages) to enable real TLB capacity-eviction testing.

### 3.2 Verification Testbenches, Test Cases & Hit-Rate Measurements
All **24** assembly programs (20 Phase 0–3 cache tests + 4 new TLB tests) **PASSED (0 mismatches)** against `sw/golden_model.py` (`make regress`), and the standalone unit testbench `tb/tb_tlb.sv` + non-identity translation check **PASSED** (`make test-tlb`). The cache comparison table below keeps the original **`BP_EN=0`** cache measurements (with the corresponding I-TLB / D-TLB hit rates measured under `TLB_EN=1, TLB_ENTRIES=8, WALK_LATENCY=2`):

| Test File / Trace | Access Pattern | Config (`BP_EN=0`) | I-Cache Hit Rate | D-Cache Hit Rate (H/M/WB) | Total Cycles (no TLB) | CPI (vs. Ideal) | TLB Hit Rate (I / D) | Status |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `phase3_spatial.s` | Spatial (16 sequential words, 4 lines) | Ideal (`CACHE_EN=0`) | — | — | 332 | 1.627 (baseline) | 99.61% / 97.96% | PASS |
| `phase3_spatial.s` | Spatial | DM (1-way, 16 sets) | 98.02% (247/5) | 91.84% (45/4/0) | 373 | 1.828 (+0.201) | 99.60% / 97.96%† | PASS |
| `phase3_spatial.s` | Spatial | 2-Way (8 or 16 sets) | 98.02% (247/5) | 91.84% (45/4/0) | 373 | 1.828 (+0.201) | 99.60% / 97.96%† | PASS |
| `phase3_temporal.s` | Temporal (16× loop on 3 hot words) | Ideal (`CACHE_EN=0`) | — | — | 203 | 1.327 (baseline) | 99.42% / 98.82% | PASS |
| `phase3_temporal.s` | Temporal | DM (1-way, 16 sets) | 96.77% (150/5) | 97.65% (83/2/0) | 230 | 1.503 (+0.176) | 99.35% / 98.82%† | PASS |
| `phase3_temporal.s` | Temporal | 2-Way (8 or 16 sets) | 96.77% (150/5) | 97.65% (83/2/0) | 230 | 1.503 (+0.176) | 99.35% / 98.82%† | PASS |
| `phase3_conflict.s` | Conflict (`0x000` vs `0x100` in Set 0) | Ideal (`CACHE_EN=0`) | — | — | 143 | 1.362 (baseline) | 99.17% / 98.08% | PASS |
| `phase3_conflict.s` | Conflict (DM thrashing) | DM (1-way, 16 sets) | 95.80% (114/5) | **0.00%** (0/52/26) | 521 | **4.962** (+3.600) | 99.16% / 98.08% | PASS |
| `phase3_conflict.s` | Conflict (2-way eliminates thrashing) | 2-Way (8 or 16 sets) | 95.80% (114/5) | **96.15%** (50/2/0) | 173 | **1.648** (+0.286) | 99.16% / 98.08% | PASS |
| `phase3_subword_wb.s` | Sub-word `SB/SH/LB/LH`, dirty WB & LRU | DM (1-way, 16 sets) | 75.00% (30/10) | 55.00% (11/9/3) | 126 | 3.500 (vs 1.111) | 97.50% / 95.00% | PASS |
| `phase3_subword_wb.s` | Sub-word `SB/SH/LB/LH`, dirty WB & LRU | 2-Way (8 or 16 sets) | 75.00% (30/10) | 65.00% (13/7/3) | 119 | 3.306 (vs 1.111) | 97.50% / 95.00% | PASS |
| `phase3_stall_hazards.s` | Stall + MEM/WB fwd, load-use, branch, trap | DM & 2-Way | 73.08% (19/7) | 50.00% (4/4/0) | 80 | 4.000 (vs 1.700) | 96.15% / 87.50% | PASS |

*†Slightly lower I-TLB hit rate under `CACHE_EN=1` vs. `CACHE_EN=0` occurs because I-Cache stalls prevent a few speculative wrong-path fetches from completing (`phase3_spatial.s`: `253 → 251` I-TLB hits; `phase3_temporal.s`: `171 → 154`), shrinking the I-TLB access denominator.*

**TLB Impact & Replacement Policy Comparison (`BP_EN=1`, 2-Way I/D-Cache, `WALK_LATENCY=2` = 3 Stall Cycles/Miss):**

| Test File / Config | Cycles / CPI (`TLB_EN=0`) | Cycles / CPI (`TLB_EN=1`) | I-TLB Hit Rate (H/M, stalls) | D-TLB Hit Rate (H/M, stalls) | Status |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `phase3_spatial.s` (8-entry) | 295 / 1.446 | 301 / 1.475 (+6c) | 99.53% (212/1, 3c) | 97.96% (48/1, 3c) | PASS |
| `phase3_temporal.s` (8-entry) | 204 / 1.333 | 210 / 1.373 (+6c) | 99.36% (155/1, 3c) | 98.82% (84/1, 3c) | PASS |
| `phase3_conflict.s` (8-entry) | 155 / 1.476 | 161 / 1.533 (+6c) | 99.09% (109/1, 3c) | 98.08% (51/1, 3c) | PASS |
| `phase3_subword_wb.s` (8-entry) | 119 / 3.306 | 125 / 3.472 (+6c) | 97.50% (39/1, 3c) | 95.00% (19/1, 3c) | PASS |
| `phase3_stall_hazards.s` (8-entry) | 80 / 4.000 | 86 / 4.300 (+6c) | 96.15% (25/1, 3c) | 87.50% (7/1, 3c) | PASS |
| `phase3_tlb_locality.s` (8-entry) | 209 / 1.526 | 215 / 1.569 (+6c) | 99.31% (143/1, 3c) | 97.06% (33/1, 3c) | PASS |
| `phase3_tlb_cache_combined.s` (8-entry) | 31 / 3.875 | 37 / 4.625 (+6c) | 92.31% (12/1, 4c*) | 50.00% (1/1, 3c) | PASS |
| `phase3_tlb_multipage.s` (8-entry) | 302 / 1.819 | 320 / 1.928 (+18c) | 99.42% (171/1, 3c) | **92.86%** (65/5, 15c) | PASS |
| `phase3_tlb_multipage.s` (4-entry FIFO) | 302 / 1.819 | 428 / 2.578 (+126c) | 99.42% (171/1, 3c) | **34.29%** (24/46, 138c) | PASS |
| `phase3_tlb_multipage.s` (4-entry True-LRU) | 302 / 1.819 | **407 / 2.452** (+105c) | 99.42% (171/1, 3c) | **45.71%** (32/38, 114c) | PASS |
| `phase3_tlb_remap.s` (`+PT_REMAP`, VPN 1 → PPN 3) | `REMAP FAIL` (`0x1000=5a`) | **`REMAP PASS`** (`0x3000=5a`) | 90.91% (10/1, 3c) | 50.00% (2/2, 6c) | PASS |

*\*In `phase3_tlb_cache_combined.s`, `itlb_stalls = 4` reflects 3 stall cycles for page 0 plus 1 aborted walk cycle for `0x1000` squashed by the taken `beq` at `0xFFC`, with `itlb_misses = 1` confirming aborted walks are never counted as misses. On `phase3_tlb_multipage.s`, net cycle deltas are smaller than `itlb_stalls + dtlb_stalls` (`+126c` vs. `141c` for 4-entry FIFO; `+105c` vs. `117c` for 4-entry True-LRU) because I-Cache refills complete in the background during D-TLB miss stalls, reducing `icache_stall_cycles_q` from `43c` (`TLB_EN=0` / 8-entry) down to `28c` (`-15c`, FIFO) and `31c` (`-12c`, True-LRU).*

* **Standalone Unit Verification (`tb/tb_tlb.sv`):** Passed all 9 check groups covering 3-cycle cold miss latency, zero double-counting, immediate switch to a cached VPN after refill, duplicate-VPN in-place refill, exact FIFO eviction across two consecutive evictions (proving pointer advancement), exact True-LRU eviction, `req_abort` on the final walk cycle, `pte_fault` fallback for invalid (`V=0`) and out-of-range VPNs, and `flush`.
* Key Takeaway (Cache): On `phase3_conflict.s`, upgrading from Direct-Mapped (`ASSOC=1`) to 2-Way Set-Associative (`ASSOC=2`, even at identical 256 B capacity with `DCACHE_SETS=8`) raises D-Cache hit rate from **0.00% → 96.15%**, eliminates all 26 dirty eviction write-backs, and reduces CPI from **4.962 → 1.648** (a **3.01× speedup**).
* Key Takeaway (TLB): On the 5-page working set (`phase3_tlb_multipage.s`) with a 4-entry TLB, **True-LRU** preserves hot page 0 and improves D-TLB hit rate from **34.29% → 45.71%** (cutting stall cycles from `138 → 114` and CPI from `2.578 → 2.452`). Increasing capacity to 8 entries eliminates all capacity evictions (**92.86%**, only 5 cold misses).
![Phase 3 D-Cache Miss, Write-Back, Refill & Hit Waveform](Phase_3_Cache_waveform.png)
*Waveform (`tb/programs/phase3_subword_wb.s`, rendered directly from Verilator 5.054 `dump.vcd`, 2-Way LRU, 16 sets, 16 B block, `MEM_LATENCY=1`) showing a D-Cache miss stall (`resp_ready=0`, `mem_stall=1`) on `0x200` stepping through 4 `S_WRITEBACK` beats (`0x100..0x10c`, `wb_count: 0→1`), 4 `S_REFILL` beats (`0x200..0x20c`), and `S_RESPOND` (`resp_ready=1`, `miss_count: 2→3`), followed immediately by a D-Cache hit on `0x200` (`hit_count: 10→11`).*
![Phase 3 D-TLB Miss, Page Walk & D-Cache Handoff Waveform](Phase_3_TLB_waveform.png)
*Waveform (`tb/programs/phase3_spatial.s`, rendered directly from Verilator 5.020 `dump.vcd`, 8-entry True-LRU, `WALK_LATENCY=2`, 2-Way D-Cache 16 B) showing the cold D-TLB miss on `0x0` stalling exactly 3 cycles (`145–175 ns`: `PW_IDLE` miss detect → `PW_WALK` `lat_cnt=0` → `PW_WALK` `lat_cnt=1` with `dtlb_refill_en=1`), transitioning cleanly to a 0-cycle `dtlb_hit=1` (`miss_count_q: 0→1`, `hit_count_q` staying `0` with zero double-counting) and handing off to the D-Cache (`IDLE → REFILL → RESPOND`, `mem_ready=1` at `225–235 ns`).*

### 3.3 Explicit AI Usage (Phase 3)
* **Cache Part:**
  * **Tool(s) Used:** Antigravity (Gemini)
  * **Prompts / Questions Asked:** Implementing a configurable direct-mapped / 2-way set-associative cache (`rtl/cache.sv`), integrating I-Cache and D-Cache with pipeline stalling and TLB hooks (`if_stage.sv`, `mem_stage.sv`, `core_top.sv`), adding cache telemetry (`tb/tb_core.sv`, `Makefile`), and generating locality and corner-case traces (`tb/programs/phase3_*.s`).
  * **AI Output Summary:** Built `rtl/cache.sv` (Write-Back + Write-Allocate, true LRU, sub-word merging, atomic refill buffer, performance counters), integrated I-Cache/D-Cache + TLB stubs into `if_stage.sv`, `mem_stage.sv`, and `core_top.sv` (including `MEM/WB` draining and `ID/EX` forwarding capture on D-cache stalls), updated `tb/tb_core.sv` and `Makefile`, and created 5 directed Phase 3 assembly tests.
  * **Verification & Corrections:** Compiled and simulated all 16 tests (Phases 0–3) across Ideal, Direct-Mapped, iso-capacity 2-Way (256 B), default 2-Way (512 B), and multi-cycle latency (`MEM_LATENCY=2`) configurations against `sw/golden_model.py` (100% PASS, 0 mismatches). Refined `miss_count_q` to count committed refills rather than aborted speculative I-Cache fetches so I-Cache hit rates reflect actual line fills, and fixed nested `generate` and loop-index bit-select syntax for clean compilation.
* **TLB Part:**
  * **Tool(s) Used:** Antigravity (Gemini) and Claude (specification review, mutation testing, cross-review patch, and waveform comparison).
  * **Prompts / Questions Asked:** Reviewing and refining a Phase 3 TLB/PTW specification, diagnosing Verilator 5.020 build warnings (`WIDTHTRUNC`), implementing a fully-associative TLB + single-level page walker, writing directed and unit tests, running mutation/fuzz verification, and rendering a dark-theme waveform from `dump.vcd`.
  * **AI Output Summary:** Implemented `rtl/tlb.sv` (FIFO/True-LRU, duplicate-VPN-safe refill, permission/flush hooks, `miss_pending_q` + `miss_vpn_q` suppression) and `rtl/page_walker.sv` (2-state FSM, bounds-checked `pt_mem`, `pte_fault` identity fallback), integrated them with `if_stage.sv`, `mem_stage.sv`, `core_top.sv`, `tb/tb_core.sv`, and `Makefile` (including `DMEM_BYTES = 65536`), and added `tb/tb_tlb.sv` plus 4 TLB assembly tests (`phase3_tlb_locality.s`, `phase3_tlb_multipage.s`, `phase3_tlb_cache_combined.s`, `phase3_tlb_remap.s` — whose test patterns were adapted from the earlier reviewed patch/draft). A follow-up review patch fixed a pre-existing `OverflowError` in `sw/golden_model.py` (`sb`/`sh` truncation), added simulator failure output and the `dtlb_hits + dtlb_misses == dc_hits + dc_misses` invariant in `sw/run_test.py`, strengthened FIFO eviction checking in `tb/tb_tlb.sv`, and added `make regress` / `make test-tlb`.
  * **Verification & Corrections:** Caught and fixed the `WIDTHTRUNC` issue on Verilator 5.020 via `1'b` parameter overrides in `Makefile` and `1'b1` defaults, fixed the hardcoded `.BYTES(16384)` override inside `mem_stage.sv`, fixed an active-region race and `BLKSEQ` warning in `tb/tb_tlb.sv`, added explicit `x7` initialization in `phase3_tlb_multipage.s`, and fixed a hit-suppression edge case when switching immediately to a cached VPN after refill. Verified **24/24 PASS** (`make regress`) across both `TLB_EN=1` and `TLB_EN=0`, **9/9 unit check groups PASS** (`tb_tlb.sv`), **`REMAP PASS`** (`make test-tlb`), and inspected `docs/Phase_3_TLB_waveform.png` rendered directly from Verilator 5.020 `dump.vcd`.

### 3.4 Starter Repo & Cross-Phase Notes & Fixes
All starter grading interfaces (`core_top` ports, `memwb_*_q`, `dut.if_stage_inst.imem_inst.mem`, and the `retire_log.txt` format) remain untouched, so all 23 programs within 16 KB pass unchanged against the original starter `tb_core.sv` and `sw/golden_model.py`. The following notes and fixes were documented during Phase 3 integration (Verilator 5.020):

* **Original Starter Repository (`helmenier-cufe-fa26/eecg341-rv32i-core`, commit `b6cf100`):**
  * `sw/golden_model.py` (`store()`): Crashed with `OverflowError` on `sb`/`sh` when storing values wider than 1 or 2 bytes (e.g., `li x1, -1; sb x1, 0(x0)`). Fixed by masking to `8 * nbytes` bits before calling `to_bytes()`.
  * `sw/golden_model.py` & `dmem` sizing (`16384` B → `65536` B): With standard 4 KB pages (`PAGE_BITS = 12`), 16 KB holds only 4 pages, making capacity-eviction and FIFO-vs-LRU testing impossible on a 4- or 8-entry TLB via assembly programs. Expanded both `sw/golden_model.py` and `DMEM_BYTES` to 64 KB (16 pages) solely for `phase3_tlb_multipage.s` (reaches `0x4040`). All other 23 programs remain strictly within 16 KB.
  * `sw/run_test.py`: Previously could report a false `PASS` if the core hung until `MAX_CYCLES`, and swallowed simulator stdout on non-zero exit (`check=True`). Added an `EBREAK retired` check, failure output printing, and the `dtlb_hits + dtlb_misses == dc_hits + dc_misses` invariant (active only when both TLB and cache telemetry lines are present).
  * `sw/asm.py`: Lacked `.org` support (added in Phase 2 for `TRAP_VECTOR = 0x100` and page-boundary branch tests at `0xFFC`) and expects full 32-bit hex literals for `LUI`/`AUIPC`.
  * `Makefile`: Added `make regress` (24-test runner) and `make test-tlb` (unit TB + remap check) without changing any original target.
  * `rtl/tlb.sv` (stub): Preserved all original stub ports while adding `resp_accept`, `req_abort`, `flush`, `hit_perm`, `refill_perm`, `hit_count`, and `miss_count`.
* **Single-Level Page Table Sizing (`rtl/page_walker.sv`):**
  * A flat single-level table for a full 20-bit VPN (`32 - 12`) would require $2^{20}$ entries (4 MB), whereas data memory is 16–64 KB (real RV32 `Sv32` solves this with a 2-level table). The modeled single-level walker uses `PT_ENTRIES = 64` (covering 256 KB, `0x0000_0000..0x0003_FFFF`) with explicit full 20-bit `vpn_q < PT_ENTRIES` bounds checking and identity fallback on unmapped/invalid PTEs, while `rtl/tlb.sv` stores and compares the full 20-bit VPN.
* **Cross-Phase Integration Fixes (`main` at `9689139`):**
  * `Makefile` (`BP_EN`, `CACHE_EN`): Passing unquoted `-GBP_EN=1` / `-GCACHE_EN=1` to 1-bit `parameter bit` caused `WIDTHTRUNC` build failures on Verilator 5.020 `-Wall` (accepted by 5.032/5.054). Fixed with `1'b` overrides in `Makefile` and `1'b1` defaults across `tb_core.sv`, `core_top.sv`, `if_stage.sv`, and `mem_stage.sv`. MSYS2/GCC 16.2 flags (`-Wno-PROCASSINIT`) remain out of `Makefile` so Verilator 5.020 builds stay clean.
  * `rtl/mem_stage.sv`: Hardcoded `.BYTES(16384)` on `dmem_inst` prevented resizing `dmem.sv` from taking effect; replaced with parameterized `DMEM_BYTES = 65536`.
  * `rtl/core_top.sv`: Separated `itlb_stall`/`dtlb_stall` from `icache_stall_cycles_q`/`dcache_stall_cycles_q` so TLB stall cycles are never attributed to cache stall counters.
  * `docs/report_template.md`: Updated the stale test count in §3.2 (`16 → 24`) and distinguished the original `BP_EN=0` cache table from the `BP_EN=1` TLB evaluation table.
* **Architectural Limitations & Toolchain Consistency:**
  * **PIPT vs. VIPT Critical Path:** Combinational chaining of the 0-cycle fully-associative TLB lookup into the 0-cycle cache tag/data lookup and global stall fanout is clean for functional simulation, but would constrain $f_{\max}$ in ASIC/FPGA synthesis. Because `NUM_SETS × BLOCK_SIZE = 16 × 16 B = 256 B ≤ 4 KB` page size, the set index (`addr[7:4]`) lies wholly inside the untranslated 12-bit page offset, so a hardware implementation could upgrade directly to **VIPT** (parallel TLB + cache indexing) with zero aliasing.
  * **Modeled `pt_mem` & Fault Fallback:** Because `page_walker.sv` reads a separate internal `pt_mem` with fixed `WALK_LATENCY = 2` instead of arbitrating for `dmem`/D-Cache, measured TLB miss penalties are optimistic lower bounds (no D-Cache pollution or port contention). Invalid/out-of-range PTE identity fallback is strictly a simulation-safety measure for base RV32I without S-mode CSRs / page-fault traps (`mcause = 12/13/15`).
  * **Verilator Versions:** Team members developed across Verilator `5.020` (Ubuntu 24.04 WSL), `5.032` (WSL), and `5.054` (MSYS2); final signoff (`make regress`, `make test-tlb`, `make coverage`) passed cleanly on Verilator `5.054` and ModelSim `10.5b` (with `Makefile` fixes ensuring `5.020` compatibility).

---

## 4. Bonus: Assertions & Functional Coverage (Optional)

Implemented inside `rtl/core_top.sv` (under `` `ifndef SYNTHESIS `` so RTL stays synthesizable and all existing grading interfaces remain untouched), reported by `tb/tb_core.sv`, and aggregated across the full regression by `sw/run_coverage.py` and `make coverage`.

### 4.1 Pipeline Invariants & Assertions
All assertions use Verilator 5-compatible immediate clocked `assert (...) else $fatal(1, ...)` checks inside `always_ff @(posedge clk or negedge rst_n)` (plus one end-of-program exact conservation check in `tb/tb_core.sv`), organized into **8 invariant groups (25 checks)**:

| ID | Pipeline Invariant | Checks | Property Verified |
| :--- | :--- | :---: | :--- |
| **A1** | No double-retirement (`A1a`, `A1b`) | 2 | `MEM/WB` is forced invalid after `mem_stall` or `trap_taken_mem`; no instruction PC retires on two consecutive cycles.* |
| **A2** | Legal forwarding & priority (`A2a`–`A2c`) | 7 | Neither `fwd_a_sel` nor `fwd_b_sel` forwards from invalid, trapping, or `x0` slots; `2'b11` never occurs; `EX/MEM` (`2'b01`) strictly overrides `MEM/WB` (`2'b10`). |
| **A3** | Bounded precise exception redirect (`A3a`–`A3c`) | 3 | On `trap_taken_mem`: next-cycle `PC == TRAP_VECTOR`, all 4 pipeline stages (`IF/ID`, `ID/EX`, `EX/MEM`, `MEM/WB`) are flushed, `trap_count_q` increments by 1, younger `redirect_ex`/`bp_update_en`/`mem_stall` are suppressed, and `mcause` is a valid RV32I code (`0, 2, 4, 6, 11`). |
| **A4** | `x0` hardwired to zero | 2 | Reading `rs1 == x0` or `rs2 == x0` in ID always returns `32'd0`. |
| **A5** | Inert pipeline bubble | 3 | Every invalid `ID/EX`, `EX/MEM`, and `MEM/WB` slot carries all-zero (`'0`) control signals. |
| **A6** | EX redirect & BP-update gating (`A6a`, `A6b`) | 2 | On `redirect_ex`: next-cycle `PC == redirect_target` and `IF/ID` + `ID/EX` are flushed. `bp_update_en` fires only for valid, non-faulting, non-trapping, non-stalled branches. |
| **A7** | Load-use stall correctness (`A7a`, `A7b`) | 2 | `stall_if`, `stall_id`, and `bubble_ex` move in lockstep only on valid, non-faulting loads with `rd != x0` matching `rs1`/`rs2`; holds `IF/ID` and injects a bubble into `ID/EX`. |
| **A8** | Memory hierarchy invariants (`A8a`–`A8d`) | 4 | `itlb_stall ⇒ if_stall`; `dtlb_stall ⇒ mem_stall`; per-cycle D-TLB/D-Cache access skew stays within `[-1, +1]`; end-of-program exact equality `dtlb_hits + dtlb_misses == dcache_hits + dcache_misses`. |

* **Regression Result:** **24/24 programs PASS** against `sw/golden_model.py` (`--trap-vector 0x100`), **2,812 checked clock cycles**, **0 assertion failures** — verified identically in both **Verilator 5.054** (`make regress`, `make test-tlb`: 9/9 unit checks + `REMAP PASS`, `make coverage`) and ModelSim - Intel FPGA Edition 10.5b (`0 Errors, 0 Warnings` on `core_top.sv` and `tb_core.sv`).
* *Caveat on `A1b`:* Comparing consecutive retiring PCs is valid for multi-instruction loops, but would false-trigger on a single-instruction taken loop with a zero-penalty BTB hit (`PC` legitimately retiring on consecutive cycles); a strictly monotonic pipelined instruction UID (`memwb_uid_q > prev_retire_uid_q`) is the formally sound generalization.

### 4.2 Functional Coverage Results
Every coverpoint is instrumented with both a native Verilator `cover (...)` statement (collected via `make coverage` / `--coverage`) and an exact counter printed by `tb/tb_core.sv` (`COV_HAZ`, `COV_CTRL`, `COV_EXC`, `COV_MEM`) and aggregated by `sw/run_coverage.py`. Across all 24 tests in `tb/programs/*.s` (`BP_EN=1, CACHE_EN=1, TLB_EN=1`):

* **TOTAL FUNCTIONAL COVERAGE: 41/41 (100.00%)**

| Group | Covered | Coverpoint Counts (Summed Across 24 Tests) |
| :--- | :---: | :--- |
| **Hazards & Forwarding** | **8/8** | `fwd_a_exmem=184`, `fwd_a_memwb=125`, `fwd_b_exmem=97`, `fwd_b_memwb=289`, `fwd_prio=5`, `load_use_stall=145`, `wb_id_bypass=223`, `stall_memwb_cap=3` |
| **Branches, Jumps & Predictor** | **13/13** | `br_taken=195`, `br_not_taken=68`, `br_mispred=75`, `br_correct=188`, `br_pred_t_hit=153`, `br_pred_t_miss=33`, `beq=65`, `bne=188`, `blt=3`, `bge=3`, `bltu=2`, `bgeu=2`, `jal_jalr=17` |
| **Precise Exceptions & Squashing** | **7/7** | `instr_mis=1`, `illegal=2`, `load_mis=3`, `store_mis=3`, `ecall=1`, `trap_ovr_redirect=1`, `exc_in_shadow=1` |
| **Memory Hierarchy (Cache & TLB)** | **13/13** | `ic_hit=1387`, `ic_miss=139`, `dc_hit=318`, `dc_miss=49`, `dc_wb=4`, `itlb_hit=1501`, `itlb_miss=24`, `dtlb_hit=339`, `dtlb_miss=28`, `ic_stall=608`, `dc_stall=261`, `itlb_stall=73`, `dtlb_stall=84` |

* **I-Side vs. D-Side Access Conservation:** D-side totals match exactly (`dc_hit + dc_miss = 318 + 49 = 367 == dtlb_hit + dtlb_miss = 339 + 28 = 367`, enforced by `A8d`). On the I-side, `ic_hit + ic_miss = 1526` vs. `itlb_hit + itlb_miss = 1525` (`+1`) is traced solely to `phase3_tlb_cache_combined.s`: during `mem_stall` (`sw x1, 0(x0)`), the I-Cache speculatively refilled and committed line `0x10..0x1F` at `t=175 ns` (`icache_misses: 1→2`) before `j pre` aborted `S_RESPOND` at `t=205 ns` (`itlb_accept = 0`, so `itlb_hits` did not increment while the line genuinely remained cached). *(Note: `COV_MEM` edge-samples registered counters and therefore lags `tb_core` final `icache_*`/`itlb_*` totals by 1 on tests whose final `EBREAK` retires on the same clock edge as an IF fetch update.)*
* **Native Verilator 5.054 `--coverage` (`verilator_coverage` merged across all 24 tests):**
  * `line`: **86.6%** (`213/246`) · `branch`: **86.8%** (`151/174`) · `expr`: **92.4%** (`452/489`) · `toggle`: **49.8%** (`9006/18102`, expected because test programs live inside `64 KB`, keeping upper address/PC bits `[31:16]` constant `0`) · `user` (coverpoints): **100.0%** (`41/41`).
  * `lines with all attached points covered`: **68.1%** (`978/1437`).

To reproduce native Verilator coverage reports (`coverage.dat` + annotated sources):
```bash
make coverage
```

### 4.3 Explicit AI Usage (Bonus)
* **Tool(s) Used:** Antigravity (Gemini)
* **Prompts / Questions Asked:** Designing and implementing the Bonus track (Verilator-compatible pipeline invariant assertions and functional coverage across hazards, branches, exceptions, and cache/TLB events) on a separate branch (`bonus-assertions-coverage`), building a coverage aggregation script, running all 24 tests, and documenting results in Section 4.
* **AI Output Summary:** Added 8 invariant groups (25 assertion checks) and 41 dual-instrumented coverpoints (`cover (...)` + custom counters) in `rtl/core_top.sv` (`ifndef SYNTHESIS`), added end-of-program D-TLB/D-Cache conservation assertion and telemetry lines in `tb/tb_core.sv`, added `make coverage` target in `Makefile`, and created `sw/run_coverage.py`.
* **Verification & Corrections:** Carefully traced the 1-cycle timing skew between `cache.sv` (`S_REFILL -> S_RESPOND` increments `miss_count_q` one cycle before `resp_ready`) and `tlb.sv` (`hit_count_q` increments on `resp_accept`) to avoid a false positive in `A8c` (bounded `[-1, +1]` during execution, exact equality at `EBREAK`). Fixed initial comment/label counts (`35 -> 41` coverpoints, `18 -> 25` assertion checks). Verified compilation (`0 Errors, 0 Warnings` on `core_top.sv` & `tb_core.sv`) and ran all 24 programs in ModelSim 10.5b against `sw/golden_model.py` (`24/24 PASS`, `2,812` checked cycles, `0` assertion failures, `41/41 = 100.00%` coverage). Subsequently re-verified end-to-end on **Verilator 5.054** (`make regress`: 24/24 PASS; `make test-tlb`: 9/9 unit checks + `REMAP PASS`; `make coverage`: 24/24 PASS, 2,812 checked cycles, 0 assertion failures, 41/41 user coverpoints, merged `verilator_coverage`: 86.6% line / 86.8% branch / 92.4% expr / 49.8% toggle).
