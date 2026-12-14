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
| 4 | Omar Ibrahim | 91240489 | |
| 5 | Badr Eldin Hossam | 91240205 | |
| 6 | Anas Mohamed | 91240187 | |

---

## 0. Phase 0: Baseline Hazard-Free Datapath Verification

### 0.1 Test Program Design (`tb/programs/phase0_basic.s`)
* `tb/programs/phase0_basic.s` (35 instructions) exercises `ADDI`, `ADD`, `SUB`, `AND`, `OR`, `XOR`, `SLL`, `SRL`, `SRA`, `SLLI`, `SRLI`, `SRAI`, `LUI`, `AUIPC`, non-dependent `SW`/`LW`, and `EBREAK`.
* Every producer–consumer pair is spaced by at least 3 `NOP`s so no forwarding or load-use stalling is required.

### 0.2 Verification Results & Waveforms
* `make test PROGRAM=tb/programs/phase0_basic.s` **PASSED** on the unmodified starter RTL (`EBREAK` retired at `PC=0x00000088` after 38 cycles; 21 retirements matched `sw/golden_model.py`).
* *(Insert Phase 0 `dump.vcd` waveform capture from `docs/` here.)*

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
* **Branch Predictor (`rtl/branch_predictor.sv`):** *(To be completed in `phase2-predictor` — currently uses the static always not-taken stub.)*

### 2.2 Verification Testbenches, Test Cases & CPI Comparison
| Test File (`.s`) | Target Scenario (Branch / Exception / Shadow) | Expected Behavior | Status (PASS/FAIL) |
| :--- | :--- | :--- | :---: |
| `tb/programs/sample_branch.s` | Loop branch (`BNE`, sum 1..5) | `mem[4] == 15`, matches `golden_model.py` | PASS |
| `tb/programs/phase2_all_branches.s` | All 6 RV32I branches (taken/NT, signed/unsigned, EX/MEM fwd, load-use → branch) | `mem[4] == 0x7FF`, no wrong-path writes | PASS |
| `tb/programs/phase2_exceptions.s` | All 8 precise traps (`ECALL`, illegal opcode, illegal branch `funct3`, misaligned `LW`/`LH`/`SW`/`SH`, misaligned `IF` via `JALR`) | `traps == 8`, `dmem` & faulting `rd` uncorrupted | PASS |
| `tb/programs/phase2_exc_branch_shadow.s` | Exceptions in taken-branch & `JAL` shadow, loop-exit target misaligned `LW`, older MEM trap vs. younger EX branch | `traps == 1` (only Case D, `mcause=4`), zero wrong-path retirement | PASS |

**Static (Always Not-Taken) vs. Dynamic (2-Bit Predictor) Comparison:**

| Benchmark | Predictor Type | Total Cycles | Retired Instrs | CPI | Misprediction Rate (%) |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `sample_branch.s` | Static Not-Taken | 31 | 19 | 1.632 | 80.00% (4/5) |
| `sample_branch.s` | Dynamic 2-Bit + BTB | *(Part 2)* | *(Part 2)* | *(Part 2)* | *(Part 2)* |

### 2.3 Explicit AI Usage (Phase 2)
* **Part 1 (Branches & Precise Exceptions — Ahmed Badwy):**
  * **Tool(s) Used:** Antigravity (Gemini)
  * **Prompts / Questions Asked:** Implementing RV32I branch decode/execute, MEM-stage precise exception handling, branch-shadow corner-case test generation, and wiring the static `branch_predictor.sv` stub for clean Part 2 handoff.
  * **AI Output Summary:** Updated `rtl/rv32i_pkg.sv`, `rtl/if_stage.sv`, `rtl/id_stage.sv`, `rtl/ex_stage.sv`, `rtl/core_top.sv`, `sw/asm.py` (added `.org`), `tb/tb_core.sv`, and `Makefile`, and created `phase2_all_branches.s`, `phase2_exceptions.s`, and `phase2_exc_branch_shadow.s`.
  * **Verification & Corrections:** Verified all 11 Phase 0–2 test programs against `sw/golden_model.py --trap-vector 0x100` (100% PASS, 0 mismatches), verified all 8 exception causes and branch-shadow squashing cases, and ensured `rtl/branch_predictor.sv` remains an unmodified static stub ready for Member 3.
* **Part 2 (Branch Predictor — Member 3):** *(To be completed in `phase2-predictor`.)*

---

## 3. Phase 3: Memory Hierarchy (Caches & TLB)

### 3.1 Design Summary
* **Cache (`rtl/cache.sv`):** Organization (direct-mapped vs. 2-way, block size, number of sets, replacement/write policy, backing memory latency).
* **TLB (`rtl/tlb.sv`):** Number of entries, page size, replacement policy, and page-table walk mechanism (hardware walker vs. software-managed).

### 3.2 Verification Testbenches, Test Cases & Hit-Rate Measurements
| Test File / Trace | Access Pattern (Spatial / Temporal / Conflict) | Cache Hit Rate (%) | TLB Hit Rate (%) | CPI Impact |
| :--- | :--- | :---: | :---: | :---: |
| | | | | |

* Include waveform screenshots showing a cache miss stall (`resp_ready == 0`) followed by line fill and hit, and a TLB hit vs. miss.

### 3.3 Explicit AI Usage (Phase 3)
* **Tool(s) Used:**
* **Prompts / Questions Asked:** (e.g., generating memory-access stimulus/traces or debugging cache FSMs)
* **AI Output Summary:**
* **Verification & Corrections:** How you verified the stimulus locality distribution and cache/TLB correctness.

---

## 4. Bonus: Assertions & Functional Coverage (Optional)

*(Complete this section if your group attempted the Bonus track.)*

### 4.1 Pipeline Invariants & Assertions
List the Verilator-compatible assertions (`assert(...)` / clocked checks) added (e.g., no instruction retires twice, no forwarding from squashed instructions, PC redirect within $N$ cycles on exception).

### 4.2 Functional Coverage Results
Report the coverage points exercised (hazard types, exception causes, branch outcomes, cache/TLB hits and misses) using Verilator `--coverage` or custom cover counters.

### 4.3 Explicit AI Usage (Bonus)
* **Tool(s) Used / Prompts / Verification & Corrections:**
