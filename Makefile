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
           rtl/core_top.sv

TB_SRCS  = tb/tb_core.sv

# Verilator 5 flags
VFLAGS = --binary --timing --trace --assert -Wall \
         --timescale 1ns/1ps \
         -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
         -GBP_EN=$(BP_EN) -GBP_ENTRIES=$(BP_ENTRIES) \
         -GCACHE_EN=$(CACHE_EN) \
         -GICACHE_SETS=$(ICACHE_SETS) -GICACHE_ASSOC=$(ICACHE_ASSOC) \
         -GDCACHE_SETS=$(DCACHE_SETS) -GDCACHE_ASSOC=$(DCACHE_ASSOC) \
         -GMEM_LATENCY=$(MEM_LATENCY) \
         --top-module $(TOP_MODULE) \
         --Mdir $(BUILD_DIR)

.PHONY: all build test assemble clean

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
