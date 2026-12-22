# ============================================================
# Makefile — RV32I Pipelined Core (Verilator 5+)
# ============================================================
VERILATOR  = verilator
PYTHON     ?= python3
TOP_MODULE ?= tb_core
BUILD_DIR  = obj_dir
SIM_BIN    = $(BUILD_DIR)/V$(TOP_MODULE)

PROGRAM      ?= tb/programs/sample_hazards.s
MAX_CYCLES   ?= 5000
TRAP_VECTOR  ?= 0x100

# Phase 2 branch predictor overrides (BP_EN=0 static NT, BP_EN=1 dynamic 2-bit BHT+BTB)
BP_EN        ?= 1
BP_ENTRIES   ?= 64

# Phase 3 cache configuration overrides (pass on command line, e.g. DCACHE_ASSOC=1)
CACHE_EN     ?= 1
ICACHE_SETS  ?= 16
ICACHE_ASSOC ?= 2
DCACHE_SETS  ?= 16
DCACHE_ASSOC ?= 2
MEM_LATENCY  ?= 1

# Phase 3 TLB configuration (TLB_POLICY: 0=FIFO, 1=True-LRU)
TLB_EN           ?= 1
TLB_ENTRIES      ?= 8
TLB_WALK_LATENCY ?= 2
TLB_POLICY       ?= 1
DMEM_BYTES       ?= 65536

# List rv32i_pkg.sv first so all modules see shared types
RTL_SRCS = rtl/rv32i_pkg.sv \
           rtl/regfile.sv \
           rtl/alu.sv \
           rtl/imem.sv \
           rtl/dmem.sv \
           rtl/if_stage.sv \
           rtl/id_stage.sv \
           rtl/ex_stage.sv \
           rtl/mem_stage.sv \
           rtl/wb_stage.sv \
           rtl/hazard_unit.sv \
           rtl/branch_predictor.sv \
           rtl/cache.sv \
           rtl/tlb.sv \
           rtl/page_walker.sv \
           rtl/core_top.sv

TB_SRCS  = tb/tb_core.sv

# Verilator 5 flags
VFLAGS = --binary --timing --trace --assert -Wall \
         --timescale 1ns/1ps \
         -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
         -GBP_EN="1'b$(BP_EN)" -GBP_ENTRIES=$(BP_ENTRIES) \
         -GCACHE_EN="1'b$(CACHE_EN)" \
         -GICACHE_SETS=$(ICACHE_SETS) -GICACHE_ASSOC=$(ICACHE_ASSOC) \
         -GDCACHE_SETS=$(DCACHE_SETS) -GDCACHE_ASSOC=$(DCACHE_ASSOC) \
         -GMEM_LATENCY=$(MEM_LATENCY) \
         -GTLB_EN="1'b$(TLB_EN)" -GTLB_ENTRIES=$(TLB_ENTRIES) \
         -GTLB_WALK_LATENCY=$(TLB_WALK_LATENCY) -GTLB_POLICY=$(TLB_POLICY) \
         -GDMEM_BYTES=$(DMEM_BYTES) \
         --top-module $(TOP_MODULE) \
         --Mdir $(BUILD_DIR)

.PHONY: all build test assemble clean regress test-tlb coverage

all: test

build: $(SIM_BIN)

$(SIM_BIN): $(RTL_SRCS) $(TB_SRCS)
	$(VERILATOR) $(VFLAGS) $(RTL_SRCS) $(TB_SRCS)

test: build
	$(PYTHON) sw/run_test.py $(PROGRAM) --sim $(SIM_BIN) --max-cycles $(MAX_CYCLES) --trap-vector $(TRAP_VECTOR)

assemble:
	$(PYTHON) sw/asm.py $(PROGRAM)

clean:
	rm -rf $(BUILD_DIR) *.vcd retire_log.txt golden_log.txt

# Phase 3: run every program against the golden model, stop at the first failure
regress: build
	@for f in tb/programs/*.s; do \
	  $(PYTHON) sw/run_test.py $$f --sim $(SIM_BIN) --max-cycles $(MAX_CYCLES) --trap-vector $(TRAP_VECTOR) > $(BUILD_DIR)/regress.log 2>&1 \
	    || { cat $(BUILD_DIR)/regress.log; echo "FAIL $$f"; exit 1; }; \
	  echo "PASS $$f"; \
	done

# Phase 3: TLB unit testbench + non-identity (VPN 1 -> PPN 3) check
test-tlb: build
	$(VERILATOR) --binary --timing --assert -Wall --timescale 1ns/1ps \
	  -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
	  --top-module tb_tlb rtl/tlb.sv rtl/page_walker.sv tb/tb_tlb.sv --Mdir $(BUILD_DIR)/tlb_unit
	$(BUILD_DIR)/tlb_unit/Vtb_tlb
	$(PYTHON) sw/asm.py tb/programs/phase3_tlb_remap.s -o $(BUILD_DIR)/remap.hex
	$(SIM_BIN) +PROGRAM=$(BUILD_DIR)/remap.hex +PT_REMAP > $(BUILD_DIR)/remap.log
	@grep "REMAP" $(BUILD_DIR)/remap.log
	@grep -q "REMAP PASS" $(BUILD_DIR)/remap.log

# Bonus: build with Verilator --coverage, run all programs, merge coverage.dat
coverage:
	$(VERILATOR) $(VFLAGS) --coverage --Mdir $(BUILD_DIR)/cov $(RTL_SRCS) $(TB_SRCS)
	$(PYTHON) sw/run_coverage.py --sim $(BUILD_DIR)/cov/V$(TOP_MODULE) \
	  --max-cycles $(MAX_CYCLES) --trap-vector $(TRAP_VECTOR) \
	  --cov-dir $(BUILD_DIR)/cov/per_test
	@if command -v verilator_coverage >/dev/null 2>&1 && ls $(BUILD_DIR)/cov/per_test/*.dat >/dev/null 2>&1; then \
	  verilator_coverage --write $(BUILD_DIR)/cov/merged.dat $(BUILD_DIR)/cov/per_test/*.dat; \
	  verilator_coverage --annotate $(BUILD_DIR)/cov/annotated $(BUILD_DIR)/cov/merged.dat; \
	  echo "Verilator coverage report written to $(BUILD_DIR)/cov/merged.dat"; \
	else \
	  echo "Note: No native Verilator .dat files produced (Verilator <= 5.020 --binary requires >= 5.022 for auto coverage.dat); custom functional coverage summary printed above."; \
	fi
