# RV32I Pipelined Processor — Final Project Report

---

## Cover Page

* **Course:** [EECG341] Advanced Processor Architecture (Cairo University — Faculty of Engineering - EECE Department)
* **Project:** 5-Stage Pipelined RV32I Processor 
* **Group Name:** `[Insert Group Name]`
* **Demo Video Link:** `[Insert Google Drive / Unlisted YouTube Link — Ensure View Access Is Enabled]`

### Group Members & Contributions

| # | Full Name | Student ID | Primary Contribution(s) |
| :---: | :--- | :--- | :--- |
| 1 | Ahmed Hossam | 91240074 | Phase 1: Hazards Handling |
| 2 | Ahmed Badwy | 91240068 | Phase 2 (Part 1): Branches & Precise Exceptions |
| 3 | Al-Baraa Mohamed | 91240168 | |
| 4 | Omar Ibrahim | 91240489 | Phase 2 (Part 2): 2-Bit BHT + Tagged BTB Branch Predictor |
| 5 | Badr Eldin Hossam | 91240205 | Phase 3 (Part 1): I-Cache & D-Cache (DM / 2-Way LRU, Write-Back) |
| 6 | Anas Mohamed | 91240187 | |

---

## 0. Phase 0: Baseline Hazard-Free Datapath Verification

### 0.1 Test Program Design (`tb/programs/phase0_basic.s`)
* `tb/programs/phase0_basic.s` (35 instructions) exercises `ADDI`, `ADD`, `SUB`, `AND`, `OR`, `XOR`, `SLL`, `SRL`, `SRA`, `SLLI`, `SRLI`, `SRAI`, `LUI`, `AUIPC`, non-dependent `SW`/`LW`, and `EBREAK`.
* Every producer–consumer pair is spaced by at least 3 `NOP`s so no forwarding or load-use stalling is required.

### 0.2 Verification Results & Waveforms
* `make test PROGRAM=tb/programs/phase0_basic.s` **PASSED** on the unmodified starter RTL (`EBREAK` retired at `PC=0x00000088` after 38 cycles; 21 retirements matched `sw/golden_model.py`).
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
*Waveform (`tb/programs/phase1_load_use.s` in VaporView) showing 1-cycle load-use stalls (`stall_if`, `stall_id`, `bubble_ex` pulsing high, `idex_valid_q` dropping to `0` for the injected bubble) and `EX/MEM` (`1`) / `MEM/WB` (`2`) forwarding on `fwd_a_sel` and `fwd_b_sel`.*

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
  * **Verification & Corrections:** Verified all 11 Phase 0–2 test programs against `sw/golden_model.py --trap-vector 0x100` (100% PASS, 0 mismatches), verified all 8 exception causes and branch-shadow squashing cases, and ensured `rtl/branch_predictor.sv` remains an unmodified static stub ready for Member 3.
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
* **TLB (`rtl/tlb.sv`):** *(To be completed in the TLB part — currently wired as identity-mapping PIPT hooks `itlb_inst` in `if_stage.sv` and `dtlb_inst` in `mem_stage.sv` in front of both caches.)*

### 3.2 Verification Testbenches, Test Cases & Hit-Rate Measurements
All 16 tests (Phases 0–2 + 5 new Phase 3 tests) **PASSED (0 mismatches)** against `sw/golden_model.py` across Ideal (`CACHE_EN=0`), Direct-Mapped (`ASSOC=1`), Iso-Capacity 2-Way (`8 sets × 2-way = 256 B`), and Default 2-Way (`16 sets × 2-way = 512 B`) configurations (`BLOCK_SIZE = 16 B`, `MEM_LATENCY = 1`):

| Test File / Trace | Access Pattern | Config | I-Cache Hit Rate | D-Cache Hit Rate (H/M/WB) | Total Cycles | CPI (vs. Ideal) | TLB Hit Rate | Status |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `phase3_spatial.s` | Spatial (16 sequential words, 4 lines) | Ideal (`CACHE_EN=0`) | — | — | 332 | 1.627 (baseline) | *(TLB Part)* | PASS |
| `phase3_spatial.s` | Spatial | DM (1-way, 16 sets) | 98.02% (247/5) | 91.84% (45/4/0) | 373 | 1.828 (+0.201) | *(TLB Part)* | PASS |
| `phase3_spatial.s` | Spatial | 2-Way (8 or 16 sets) | 98.02% (247/5) | 91.84% (45/4/0) | 373 | 1.828 (+0.201) | *(TLB Part)* | PASS |
| `phase3_temporal.s` | Temporal (16× loop on 3 hot words) | Ideal (`CACHE_EN=0`) | — | — | 203 | 1.327 (baseline) | *(TLB Part)* | PASS |
| `phase3_temporal.s` | Temporal | DM (1-way, 16 sets) | 96.77% (150/5) | 97.65% (83/2/0) | 230 | 1.503 (+0.176) | *(TLB Part)* | PASS |
| `phase3_temporal.s` | Temporal | 2-Way (8 or 16 sets) | 96.77% (150/5) | 97.65% (83/2/0) | 230 | 1.503 (+0.176) | *(TLB Part)* | PASS |
| `phase3_conflict.s` | Conflict (`0x000` vs `0x100` in Set 0) | Ideal (`CACHE_EN=0`) | — | — | 143 | 1.362 (baseline) | *(TLB Part)* | PASS |
| `phase3_conflict.s` | Conflict (DM thrashing) | DM (1-way, 16 sets) | 95.80% (114/5) | **0.00%** (0/52/26) | 521 | **4.962** (+3.600) | *(TLB Part)* | PASS |
| `phase3_conflict.s` | Conflict (2-way eliminates thrashing) | 2-Way (8 or 16 sets) | 95.80% (114/5) | **96.15%** (50/2/0) | 173 | **1.648** (+0.286) | *(TLB Part)* | PASS |
| `phase3_subword_wb.s` | Sub-word `SB/SH/LB/LH`, dirty WB & LRU | DM (1-way, 16 sets) | 75.00% (30/10) | 55.00% (11/9/3) | 126 | 3.500 (vs 1.111) | *(TLB Part)* | PASS |
| `phase3_subword_wb.s` | Sub-word `SB/SH/LB/LH`, dirty WB & LRU | 2-Way (8 or 16 sets) | 75.00% (30/10) | 65.00% (13/7/3) | 119 | 3.306 (vs 1.111) | *(TLB Part)* | PASS |
| `phase3_stall_hazards.s` | Stall + MEM/WB fwd, load-use, branch, trap | DM & 2-Way | 73.08% (19/7) | 50.00% (4/4/0) | 80 | 4.000 (vs 1.700) | *(TLB Part)* | PASS |

* Key Takeaway: On the conflict-miss trace (`phase3_conflict.s`), upgrading from Direct-Mapped (`ASSOC=1`) to 2-Way Set-Associative (`ASSOC=2`, even at identical 256 B capacity with `DCACHE_SETS=8`) raises D-Cache hit rate from **0.00% → 96.15%**, eliminates all 26 dirty eviction write-backs, and reduces CPI from **4.962 → 1.648** (a **3.01× speedup**).
![Phase 3 D-Cache Miss, Write-Back, Refill & Hit Waveform](Phase_3_Cache_waveform.png)
*Waveform (`tb/programs/phase3_subword_wb.s`, rendered directly from Verilator 5.054 `dump.vcd`, 2-Way LRU, 16 sets, 16 B block, `MEM_LATENCY=1`) showing a D-Cache miss stall (`resp_ready=0`, `mem_stall=1`) on `0x200` stepping through 4 `S_WRITEBACK` beats (`0x100..0x10c`, `wb_count: 0→1`), 4 `S_REFILL` beats (`0x200..0x20c`), and `S_RESPOND` (`resp_ready=1`, `miss_count: 2→3`), followed immediately by a D-Cache hit on `0x200` (`hit_count: 10→11`). (TLB hit/miss waveform to be added in the TLB part.)*

### 3.3 Explicit AI Usage (Phase 3)
* **Cache Part:**
  * **Tool(s) Used:** Antigravity (Gemini)
  * **Prompts / Questions Asked:** Implementing a configurable direct-mapped / 2-way set-associative cache (`rtl/cache.sv`), integrating I-Cache and D-Cache with pipeline stalling and TLB hooks (`if_stage.sv`, `mem_stage.sv`, `core_top.sv`), adding cache telemetry (`tb/tb_core.sv`, `Makefile`), and generating locality and corner-case traces (`tb/programs/phase3_*.s`).
  * **AI Output Summary:** Built `rtl/cache.sv` (Write-Back + Write-Allocate, true LRU, sub-word merging, atomic refill buffer, performance counters), integrated I-Cache/D-Cache + TLB stubs into `if_stage.sv`, `mem_stage.sv`, and `core_top.sv` (including `MEM/WB` draining and `ID/EX` forwarding capture on D-cache stalls), updated `tb/tb_core.sv` and `Makefile`, and created 5 directed Phase 3 assembly tests.
  * **Verification & Corrections:** Compiled and simulated all 16 tests (Phases 0–3) across Ideal, Direct-Mapped, iso-capacity 2-Way (256 B), default 2-Way (512 B), and multi-cycle latency (`MEM_LATENCY=2`) configurations against `sw/golden_model.py` (100% PASS, 0 mismatches). Refined `miss_count_q` to count committed refills rather than aborted speculative I-Cache fetches so I-Cache hit rates reflect actual line fills, and fixed nested `generate` and loop-index bit-select syntax for clean compilation.
* **TLB Part:** *(To be completed in the TLB part.)*

---

## 4. Bonus: Assertions & Functional Coverage (Optional)

*(Complete this section if your group attempted the Bonus track.)*

### 4.1 Pipeline Invariants & Assertions
List the Verilator-compatible assertions (`assert(...)` / clocked checks) added (e.g., no instruction retires twice, no forwarding from squashed instructions, PC redirect within $N$ cycles on exception).

### 4.2 Functional Coverage Results
Report the coverage points exercised (hazard types, exception causes, branch outcomes, cache/TLB hits and misses) using Verilator `--coverage` or custom cover counters.

### 4.3 Explicit AI Usage (Bonus)
* **Tool(s) Used / Prompts / Verification & Corrections:**
