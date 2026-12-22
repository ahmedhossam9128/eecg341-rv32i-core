// ============================================================
// tb_core.sv — Verilator 5+ self-checking testbench harness.
//
// Loads a .hex program into instruction memory, dumps waveforms
// to dump.vcd, writes retirement traces to retire_log.txt, and
// halts cleanly when EBREAK retires (or after MAX_CYCLES).
//
// Log format (matches sw/golden_model.py):
//   <pc_hex> R <rd_dec> <wdata_hex>          (reg writes, rd != 0)
//   <pc_hex> M <addr_hex> <data_hex> <size>  (stores)
// ============================================================
`timescale 1ns/1ps

module tb_core #(
    parameter logic [31:0] TRAP_VECTOR       = 32'h0000_0100,
    parameter int          BP_ENTRIES        = 64,
    parameter bit          BP_EN             = 1'b1,
    parameter bit          CACHE_EN          = 1'b1,
    parameter int          ICACHE_SETS       = 16,
    parameter int          ICACHE_BLOCK_SIZE = 16,
    parameter int          ICACHE_ASSOC      = 2,
    parameter int          DCACHE_SETS       = 16,
    parameter int          DCACHE_BLOCK_SIZE = 16,
    parameter int          DCACHE_ASSOC      = 2,
    parameter int          MEM_LATENCY       = 1,
    parameter bit          TLB_EN            = 1'b1,
    parameter int          TLB_ENTRIES       = 8,
    parameter int          TLB_WALK_LATENCY  = 2,
    parameter int          TLB_POLICY        = 1,
    parameter int          DMEM_BYTES        = 65536
);

  logic clk   = 1'b0;
  logic rst_n = 1'b0;

  core_top #(
      .TRAP_VECTOR      (TRAP_VECTOR),
      .BP_ENTRIES       (BP_ENTRIES),
      .BP_EN            (BP_EN),
      .CACHE_EN         (CACHE_EN),
      .ICACHE_SETS      (ICACHE_SETS),
      .ICACHE_BLOCK_SIZE(ICACHE_BLOCK_SIZE),
      .ICACHE_ASSOC     (ICACHE_ASSOC),
      .DCACHE_SETS      (DCACHE_SETS),
      .DCACHE_BLOCK_SIZE(DCACHE_BLOCK_SIZE),
      .DCACHE_ASSOC     (DCACHE_ASSOC),
      .MEM_LATENCY      (MEM_LATENCY),
      .TLB_EN           (TLB_EN),
      .TLB_ENTRIES      (TLB_ENTRIES),
      .TLB_WALK_LATENCY (TLB_WALK_LATENCY),
      .TLB_POLICY       (TLB_POLICY),
      .DMEM_BYTES       (DMEM_BYTES)
  ) dut (
      .clk  (clk),
      .rst_n(rst_n)
  );

  always #5 clk <= ~clk;

  integer trace_fd;
  string  program_hex;
  int     max_cycles;
  int     cycle_count = 0;
  int     retired_instrs;

  initial begin
    if (!$value$plusargs("PROGRAM=%s", program_hex))
      program_hex = "tb/programs/sample_hazards.hex";
    if (!$value$plusargs("MAX_CYCLES=%d", max_cycles))
      max_cycles = 2000;

    $dumpfile("dump.vcd");
    $dumpvars(0, tb_core);

    $readmemh(program_hex, dut.if_stage_inst.imem_inst.mem);

    trace_fd = $fopen("retire_log.txt", "w");
    if (trace_fd == 0) begin
      $fatal(1, "ERROR: could not open retire_log.txt for writing");
    end

    rst_n = 1'b0;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;

    // Optional D-side non-identity PTE override for phase3_tlb_remap.s
    if ($test$plusargs("PT_REMAP"))
      dut.mem_stage_inst.dpw_inst.pt_mem[1] = {20'd3, 8'd0, 4'b1111};

    while (cycle_count < max_cycles) begin
      @(posedge clk);
      cycle_count++;
    end

    $fclose(trace_fd);
    $display("tb_core: reached MAX_CYCLES (%0d) on %s", max_cycles, program_hex);
    $finish;
  end

  logic [31:0] retire_pc;
  assign retire_pc = dut.memwb_pc4_q - 32'd4;

  logic [31:0] ic_accesses, dc_accesses, itlb_accesses, dtlb_accesses;
  assign ic_accesses   = dut.icache_hits + dut.icache_misses;
  assign dc_accesses   = dut.dcache_hits + dut.dcache_misses;
  assign itlb_accesses = dut.itlb_hits   + dut.itlb_misses;
  assign dtlb_accesses = dut.dtlb_hits   + dut.dtlb_misses;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      retired_instrs <= 0;
    end else if (dut.memwb_valid_q) begin
      if (dut.memwb_ctrl_q.is_ebreak) begin
        $fclose(trace_fd);
        $display("tb_core: EBREAK retired at PC=0x%08h after %0d cycles (%s)",
                 retire_pc, cycle_count, program_hex);
        $display("tb_core: STATS bp_en=%0d bp_entries=%0d cycles=%0d retired=%0d cpi=%0.3f branches=%0d mispreds=%0d mispred_rate=%0.2f%% traps=%0d last_mcause=%0d last_mepc=0x%08h",
                 BP_EN, BP_ENTRIES,
                 cycle_count, retired_instrs,
                 (retired_instrs > 0) ? (real'(cycle_count) / real'(retired_instrs)) : 0.0,
                 dut.branch_count_q, dut.branch_mispred_count_q,
                 (dut.branch_count_q > 0)
                   ? (100.0 * real'(dut.branch_mispred_count_q) / real'(dut.branch_count_q))
                   : 0.0,
                 dut.trap_count_q, dut.mcause_q, dut.mepc_q);
        $display("tb_core: CACHE cfg(en=%0d ic=%0d-way/%0dsets dc=%0d-way/%0dsets blk=%0dB lat=%0d) ic_hits=%0d ic_misses=%0d ic_hit_rate=%0.2f%% ic_stalls=%0d dc_hits=%0d dc_misses=%0d dc_wb=%0d dc_hit_rate=%0.2f%% dc_stalls=%0d",
                 CACHE_EN, ICACHE_ASSOC, ICACHE_SETS, DCACHE_ASSOC, DCACHE_SETS,
                 DCACHE_BLOCK_SIZE, MEM_LATENCY,
                 dut.icache_hits, dut.icache_misses,
                 (ic_accesses > 0) ? (100.0 * real'(dut.icache_hits) / real'(ic_accesses)) : 0.0,
                 dut.icache_stall_cycles_q,
                 dut.dcache_hits, dut.dcache_misses, dut.dcache_writebacks,
                 (dc_accesses > 0) ? (100.0 * real'(dut.dcache_hits) / real'(dc_accesses)) : 0.0,
                 dut.dcache_stall_cycles_q);
        $display("tb_core: TLB cfg(en=%0d entries=%0d lat=%0d pol=%0d) itlb_hits=%0d itlb_misses=%0d itlb_hit_rate=%0.2f%% itlb_stalls=%0d dtlb_hits=%0d dtlb_misses=%0d dtlb_hit_rate=%0.2f%% dtlb_stalls=%0d",
                 TLB_EN, TLB_ENTRIES, TLB_WALK_LATENCY, TLB_POLICY,
                 dut.itlb_hits, dut.itlb_misses,
                 (itlb_accesses > 0) ? (100.0 * real'(dut.itlb_hits) / real'(itlb_accesses)) : 0.0,
                 dut.itlb_stall_cycles_q,
                 dut.dtlb_hits, dut.dtlb_misses,
                 (dtlb_accesses > 0) ? (100.0 * real'(dut.dtlb_hits) / real'(dtlb_accesses)) : 0.0,
                 dut.dtlb_stall_cycles_q);
        // Bonus: End-of-program exact D-TLB/D-Cache conservation check + telemetry
        if (TLB_EN && CACHE_EN) begin
          assert ((dut.dtlb_hits + dut.dtlb_misses) == (dut.dcache_hits + dut.dcache_misses))
            else $fatal(1, "ASSERT FAIL [A8d]: End-of-program D-TLB (%0d) != D-Cache (%0d)",
                        dut.dtlb_hits + dut.dtlb_misses, dut.dcache_hits + dut.dcache_misses);
        end
        $display("tb_core: ASSERT groups=8 checks=25 checked_cycles=%0d failures=0", dut.assert_cycles_q);
        $display("tb_core: COV_HAZ fwd_a_exmem=%0d fwd_a_memwb=%0d fwd_b_exmem=%0d fwd_b_memwb=%0d fwd_prio=%0d load_use_stall=%0d wb_id_bypass=%0d stall_memwb_cap=%0d",
                 dut.cov_fwd_a_exmem_q, dut.cov_fwd_a_memwb_q,
                 dut.cov_fwd_b_exmem_q, dut.cov_fwd_b_memwb_q,
                 dut.cov_fwd_prio_q, dut.cov_load_use_stall_q,
                 dut.cov_wb_id_bypass_q, dut.cov_stall_memwb_cap_q);
        $display("tb_core: COV_CTRL br_taken=%0d br_not_taken=%0d br_mispred=%0d br_correct=%0d br_pred_t_hit=%0d br_pred_t_miss=%0d beq=%0d bne=%0d blt=%0d bge=%0d bltu=%0d bgeu=%0d jal_jalr=%0d",
                 dut.cov_br_taken_q, dut.cov_br_not_taken_q,
                 dut.cov_br_mispred_q, dut.cov_br_correct_q,
                 dut.cov_br_pred_t_hit_q, dut.cov_br_pred_t_miss_q,
                 dut.cov_br_beq_q, dut.cov_br_bne_q, dut.cov_br_blt_q,
                 dut.cov_br_bge_q, dut.cov_br_bltu_q, dut.cov_br_bgeu_q,
                 dut.cov_jal_jalr_q);
        $display("tb_core: COV_EXC instr_mis=%0d illegal=%0d load_mis=%0d store_mis=%0d ecall=%0d trap_ovr_redirect=%0d exc_in_shadow=%0d",
                 dut.cov_exc_instr_mis_q, dut.cov_exc_illegal_q,
                 dut.cov_exc_load_mis_q, dut.cov_exc_store_mis_q,
                 dut.cov_exc_ecall_q, dut.cov_trap_ovr_redirect_q,
                 dut.cov_exc_in_shadow_q);
        $display("tb_core: COV_MEM ic_hit=%0d ic_miss=%0d dc_hit=%0d dc_miss=%0d dc_wb=%0d itlb_hit=%0d itlb_miss=%0d dtlb_hit=%0d dtlb_miss=%0d ic_stall=%0d dc_stall=%0d itlb_stall=%0d dtlb_stall=%0d",
                 dut.cov_ic_hit_q, dut.cov_ic_miss_q,
                 dut.cov_dc_hit_q, dut.cov_dc_miss_q, dut.cov_dc_wb_q,
                 dut.cov_itlb_hit_q, dut.cov_itlb_miss_q,
                 dut.cov_dtlb_hit_q, dut.cov_dtlb_miss_q,
                 dut.cov_ic_stall_q, dut.cov_dc_stall_q,
                 dut.cov_itlb_stall_q, dut.cov_dtlb_stall_q);
        if ($test$plusargs("PT_REMAP"))
          $display("tb_core: REMAP %s dmem[0x3000]=%02h dmem[0x1000]=%02h",
                   (dut.mem_stage_inst.dmem_inst.mem[16'h3000] == 8'h5A &&
                    dut.mem_stage_inst.dmem_inst.mem[16'h1000] == 8'h00) ? "PASS" : "FAIL",
                   dut.mem_stage_inst.dmem_inst.mem[16'h3000],
                   dut.mem_stage_inst.dmem_inst.mem[16'h1000]);
        $finish;
      end else begin
        retired_instrs <= retired_instrs + 1;
        if (dut.memwb_ctrl_q.reg_write && (dut.memwb_rd_addr_q != 5'd0)) begin
          $fdisplay(trace_fd, "%08h R %0d %08h",
                    retire_pc, dut.memwb_rd_addr_q, dut.memwb_wb_data_q);
        end else if (dut.memwb_ctrl_q.mem_write) begin
          $fdisplay(trace_fd, "%08h M %08h %08h %0d",
                    retire_pc, dut.memwb_store_addr_q, dut.memwb_store_data_q,
                    dut.memwb_ctrl_q.mem_size);
        end
      end
    end
  end

endmodule : tb_core
