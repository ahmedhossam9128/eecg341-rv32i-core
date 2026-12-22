// ============================================================
// core_top.sv — 5-stage in-order RV32I pipeline top level.
//
// Phase 1: Forwarding (EX/MEM & MEM/WB -> EX) & load-use stall.
// Phase 2 (Part 1 — Branches & Exceptions):
//   RV32I conditional branches, branch misprediction flush,
//   branch_predictor hookup (static not-taken stub until Part 2),
//   and precise MEM-stage exceptions (ECALL, illegal, misaligned
//   instr/load/store).
// Phase 2 (Part 2 — Branch Predictor):
//   2-bit saturating-counter BHT + tagged BTB (BP_EN=1 default,
//   BP_EN=0 for static always not-taken CPI comparison).
// Phase 3 (Part 1 — Memory Hierarchy: Caches):
//   Configurable direct-mapped / 2-way set-associative I-Cache
//   and D-Cache (with TLB stub hooks in IF and MEM stages),
//   cache-miss pipeline stalling with safe MEM/WB draining and
//   forwarding capture, and cache performance counters.
//
// Retirement is observed by tb/tb_core.sv via hierarchical
// references into the MEM/WB registers (memwb_*_q). Do not
// rename those signals without updating tb/tb_core.sv.
// ============================================================
module core_top import rv32i_pkg::*; #(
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
) (
    input logic clk,
    input logic rst_n
);

  // ================= Forward declarations =================
  logic        stall_if, stall_id, bubble_ex;
  logic        if_ready, mem_ready;
  logic        if_stall, mem_stall;
  logic        redirect_ex;
  logic [31:0] ex_redirect_target;
  logic        trap_taken_mem;
  logic        bp_update_en;
  logic        ex_branch_taken;
  logic [31:0] ex_branch_target;
  logic        ex_branch_mispred;

  // Phase 3 cache & TLB telemetry (read by tb_core & waveforms)
  logic [31:0] icache_hits, icache_misses;
  logic [31:0] dcache_hits, dcache_misses, dcache_writebacks;
  logic [31:0] icache_stall_cycles_q, dcache_stall_cycles_q;
  logic        itlb_stall, dtlb_stall;
  logic [31:0] itlb_hits, itlb_misses, dtlb_hits, dtlb_misses;
  logic [31:0] itlb_stall_cycles_q, dtlb_stall_cycles_q;

  assign if_stall  = !if_ready;
  assign mem_stall = !mem_ready;

  // ================= IF + Branch Predictor + I-Cache Hookup =================
  logic [31:0] if_pc, if_instr;
  logic        bp_pred_taken;
  logic [31:0] bp_pred_target;
  logic        if_exc_misaligned;
  logic        if_pred_taken;
  logic [31:0] if_pred_target;
  logic [31:0] idex_pc_q;

  assign if_exc_misaligned = (if_pc[1:0] != 2'b00);

  // 2-bit saturating-counter BHT + tagged BTB (BP_EN=0 -> static not-taken)
  branch_predictor #(
      .ENTRIES(BP_ENTRIES),
      .BP_EN  (BP_EN)
  ) bp_inst (
      .clk          (clk),
      .rst_n        (rst_n),
      .fetch_pc     (if_pc),
      .pred_taken   (bp_pred_taken),
      .pred_target  (bp_pred_target),
      .update_en    (bp_update_en),
      .update_pc    (idex_pc_q),
      .update_taken (ex_branch_taken),
      .update_target(ex_branch_target)
  );

  assign if_pred_taken  = bp_pred_taken && !if_exc_misaligned;
  assign if_pred_target = if_pred_taken ? bp_pred_target : (if_pc + 32'd4);

  if_stage #(
      .ICACHE_SETS      (ICACHE_SETS),
      .ICACHE_BLOCK_SIZE(ICACHE_BLOCK_SIZE),
      .ICACHE_ASSOC     (ICACHE_ASSOC),
      .MEM_LATENCY      (MEM_LATENCY),
      .CACHE_EN         (CACHE_EN),
      .TLB_ENTRIES      (TLB_ENTRIES),
      .TLB_EN           (TLB_EN),
      .TLB_WALK_LATENCY (TLB_WALK_LATENCY),
      .TLB_POLICY       (TLB_POLICY)
  ) if_stage_inst (
      .clk               (clk),
      .rst_n             (rst_n),
      .stall             (stall_if || mem_stall),
      .pc_sel_trap       (trap_taken_mem),
      .pc_trap_target    (TRAP_VECTOR),
      .pc_sel_redirect   (redirect_ex),
      .pc_redirect_target(ex_redirect_target),
      .pred_taken        (if_pred_taken),
      .pred_target       (if_pred_target),
      .pc_out            (if_pc),
      .instr_out         (if_instr),
      .if_ready          (if_ready),
      .icache_hits       (icache_hits),
      .icache_misses     (icache_misses),
      .itlb_stall        (itlb_stall),
      .itlb_hits         (itlb_hits),
      .itlb_misses       (itlb_misses)
  );

  // ============== IF/ID register ==============
  logic        ifid_valid_q;
  logic [31:0] ifid_pc_q, ifid_instr_q;
  logic        ifid_pred_taken_q;
  logic [31:0] ifid_pred_target_q;
  logic        ifid_exc_valid_q;
  logic [31:0] ifid_exc_cause_q, ifid_exc_tval_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ifid_valid_q       <= 1'b0;
      ifid_pc_q          <= 32'd0;
      ifid_instr_q       <= 32'h0000_0013; // NOP
      ifid_pred_taken_q  <= 1'b0;
      ifid_pred_target_q <= 32'd0;
      ifid_exc_valid_q   <= 1'b0;
      ifid_exc_cause_q   <= 32'd0;
      ifid_exc_tval_q    <= 32'd0;
    end else if (trap_taken_mem || redirect_ex) begin
      ifid_valid_q       <= 1'b0;
      ifid_pc_q          <= 32'd0;
      ifid_instr_q       <= 32'h0000_0013;
      ifid_pred_taken_q  <= 1'b0;
      ifid_pred_target_q <= 32'd0;
      ifid_exc_valid_q   <= 1'b0;
      ifid_exc_cause_q   <= 32'd0;
      ifid_exc_tval_q    <= 32'd0;
    end else if (mem_stall || stall_id) begin
      // Hold IF/ID across D-cache miss stall or load-use stall
    end else if (if_stall) begin
      // I-cache miss: older stages keep draining while IF injects a bubble
      ifid_valid_q       <= 1'b0;
      ifid_pc_q          <= 32'd0;
      ifid_instr_q       <= 32'h0000_0013;
      ifid_pred_taken_q  <= 1'b0;
      ifid_pred_target_q <= 32'd0;
      ifid_exc_valid_q   <= 1'b0;
      ifid_exc_cause_q   <= 32'd0;
      ifid_exc_tval_q    <= 32'd0;
    end else begin
      ifid_valid_q       <= 1'b1;
      ifid_pc_q          <= if_pc;
      ifid_instr_q       <= if_exc_misaligned ? 32'h0000_0013 : if_instr;
      ifid_pred_taken_q  <= if_pred_taken;
      ifid_pred_target_q <= if_pred_target;
      ifid_exc_valid_q   <= if_exc_misaligned;
      ifid_exc_cause_q   <= if_exc_misaligned ? EXC_INSTR_MISALIGNED : 32'd0;
      ifid_exc_tval_q    <= if_exc_misaligned ? if_pc : 32'd0;
    end
  end

  // ================= ID =================
  logic [4:0]  id_rs1_addr, id_rs2_addr, id_rd_addr;
  logic [31:0] id_rs1_data, id_rs2_data, id_imm;
  ctrl_t       id_ctrl;

  logic [4:0]  wb_rd_addr;
  logic [31:0] wb_rd_data;
  logic        wb_rd_we;

  id_stage id_stage_inst (
      .clk       (clk),
      .instr     (ifid_instr_q),
      .wb_rd_addr(wb_rd_addr),
      .wb_rd_data(wb_rd_data),
      .wb_rd_we  (wb_rd_we),
      .rs1_addr  (id_rs1_addr),
      .rs2_addr  (id_rs2_addr),
      .rd_addr   (id_rd_addr),
      .rs1_data  (id_rs1_data),
      .rs2_data  (id_rs2_data),
      .imm       (id_imm),
      .ctrl      (id_ctrl)
  );

  // Combine IF-stage and ID-stage exception info (taken precisely in MEM)
  logic        id_exc_valid;
  logic [31:0] id_exc_cause, id_exc_tval;
  ctrl_t       id_ctrl_eff;

  always_comb begin
    id_exc_valid = 1'b0;
    id_exc_cause = 32'd0;
    id_exc_tval  = 32'd0;
    id_ctrl_eff  = '0;

    if (ifid_valid_q) begin
      if (ifid_exc_valid_q) begin
        id_exc_valid = 1'b1;
        id_exc_cause = ifid_exc_cause_q;
        id_exc_tval  = ifid_exc_tval_q;
      end else if (id_ctrl.illegal) begin
        id_exc_valid        = 1'b1;
        id_exc_cause        = EXC_ILLEGAL_INSTR;
        id_exc_tval         = ifid_instr_q;
        id_ctrl_eff.illegal = 1'b1;
      end else if (id_ctrl.is_ecall) begin
        id_exc_valid         = 1'b1;
        id_exc_cause         = EXC_ECALL;
        id_exc_tval          = 32'd0;
        id_ctrl_eff.is_ecall = 1'b1;
      end else begin
        id_ctrl_eff = id_ctrl;
      end
    end
  end

  // Forward declarations for EX forwarding capture during MEM stalls
  logic [1:0]  fwd_a_sel, fwd_b_sel;
  logic [31:0] memwb_wb_data_q;

  // ============== ID/EX register ==============
  logic        idex_valid_q;
  logic [31:0] idex_rs1_q, idex_rs2_q, idex_imm_q;
  logic [4:0]  idex_rs1_addr_q, idex_rs2_addr_q, idex_rd_addr_q;
  ctrl_t       idex_ctrl_q;
  logic        idex_pred_taken_q;
  logic [31:0] idex_pred_target_q;
  logic        idex_exc_valid_q;
  logic [31:0] idex_exc_cause_q, idex_exc_tval_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      idex_valid_q       <= 1'b0;
      idex_ctrl_q        <= '0;
      idex_pc_q          <= 32'd0;
      idex_rs1_q         <= 32'd0;
      idex_rs2_q         <= 32'd0;
      idex_imm_q         <= 32'd0;
      idex_rs1_addr_q    <= 5'd0;
      idex_rs2_addr_q    <= 5'd0;
      idex_rd_addr_q     <= 5'd0;
      idex_pred_taken_q  <= 1'b0;
      idex_pred_target_q <= 32'd0;
      idex_exc_valid_q   <= 1'b0;
      idex_exc_cause_q   <= 32'd0;
      idex_exc_tval_q    <= 32'd0;
    end else if (trap_taken_mem) begin
      idex_valid_q       <= 1'b0;
      idex_ctrl_q        <= '0;
      idex_pc_q          <= 32'd0;
      idex_rs1_q         <= 32'd0;
      idex_rs2_q         <= 32'd0;
      idex_imm_q         <= 32'd0;
      idex_rs1_addr_q    <= 5'd0;
      idex_rs2_addr_q    <= 5'd0;
      idex_rd_addr_q     <= 5'd0;
      idex_pred_taken_q  <= 1'b0;
      idex_pred_target_q <= 32'd0;
      idex_exc_valid_q   <= 1'b0;
      idex_exc_cause_q   <= 32'd0;
      idex_exc_tval_q    <= 32'd0;
    end else if (mem_stall) begin
      // Hold ID/EX across D-cache miss, but capture any MEM/WB forwarded
      // operand before MEM/WB drains into a bubble on this clock edge.
      if (idex_valid_q) begin
        if (fwd_a_sel == 2'b10) idex_rs1_q <= memwb_wb_data_q;
        if (fwd_b_sel == 2'b10) idex_rs2_q <= memwb_wb_data_q;
      end
    end else if (redirect_ex || bubble_ex) begin
      idex_valid_q       <= 1'b0;
      idex_ctrl_q        <= '0;
      idex_pc_q          <= 32'd0;
      idex_rs1_q         <= 32'd0;
      idex_rs2_q         <= 32'd0;
      idex_imm_q         <= 32'd0;
      idex_rs1_addr_q    <= 5'd0;
      idex_rs2_addr_q    <= 5'd0;
      idex_rd_addr_q     <= 5'd0;
      idex_pred_taken_q  <= 1'b0;
      idex_pred_target_q <= 32'd0;
      idex_exc_valid_q   <= 1'b0;
      idex_exc_cause_q   <= 32'd0;
      idex_exc_tval_q    <= 32'd0;
    end else begin
      idex_valid_q       <= ifid_valid_q;
      idex_ctrl_q        <= id_ctrl_eff;
      idex_pc_q          <= ifid_pc_q;
      idex_rs1_q         <= id_rs1_data;
      idex_rs2_q         <= id_rs2_data;
      idex_imm_q         <= id_imm;
      idex_rs1_addr_q    <= id_rs1_addr;
      idex_rs2_addr_q    <= id_rs2_addr;
      idex_rd_addr_q     <= id_rd_addr;
      idex_pred_taken_q  <= ifid_pred_taken_q;
      idex_pred_target_q <= ifid_pred_target_q;
      idex_exc_valid_q   <= id_exc_valid;
      idex_exc_cause_q   <= id_exc_cause;
      idex_exc_tval_q    <= id_exc_tval;
    end
  end

  // ================= EX =================
  logic [31:0] ex_alu_result, ex_store_data;
  logic        ex_redirect_valid;
  logic [31:0] exmem_alu_result_q, exmem_pc4_q, exmem_fwd_data;
  ctrl_t       exmem_ctrl_q;

  // Forward PC+4 for JAL/JALR, otherwise ALU result
  assign exmem_fwd_data = (exmem_ctrl_q.wb_sel == WB_PC4) ? exmem_pc4_q : exmem_alu_result_q;

  ex_stage ex_stage_inst (
      .ctrl           (idex_ctrl_q),
      .pc             (idex_pc_q),
      .rs1_data       (idex_rs1_q),
      .rs2_data       (idex_rs2_q),
      .imm            (idex_imm_q),
      .fwd_a_sel      (fwd_a_sel),
      .fwd_b_sel      (fwd_b_sel),
      .fwd_exmem_data (exmem_fwd_data),
      .fwd_memwb_data (memwb_wb_data_q),
      .pred_taken     (idex_pred_taken_q),
      .pred_target    (idex_pred_target_q),
      .alu_result     (ex_alu_result),
      .store_data     (ex_store_data),
      .branch_taken   (ex_branch_taken),
      .branch_target  (ex_branch_target),
      .redirect_valid (ex_redirect_valid),
      .redirect_target(ex_redirect_target)
  );

  // Older MEM trap or MEM stall suppresses younger EX redirect and BHT/BTB updates
  assign redirect_ex       = idex_valid_q && !idex_exc_valid_q && ex_redirect_valid &&
                             !trap_taken_mem && !mem_stall;
  assign bp_update_en      = idex_valid_q && !idex_exc_valid_q && idex_ctrl_q.is_branch &&
                             !trap_taken_mem && !mem_stall;
  assign ex_branch_mispred = bp_update_en && ex_redirect_valid;

  // ============== EX/MEM register ==============
  logic        exmem_valid_q;
  logic [31:0] exmem_store_data_q;
  logic [4:0]  exmem_rd_addr_q;
  logic        exmem_exc_valid_q;
  logic [31:0] exmem_exc_cause_q, exmem_exc_tval_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      exmem_valid_q      <= 1'b0;
      exmem_ctrl_q       <= '0;
      exmem_alu_result_q <= 32'd0;
      exmem_store_data_q <= 32'd0;
      exmem_pc4_q        <= 32'd0;
      exmem_rd_addr_q    <= 5'd0;
      exmem_exc_valid_q  <= 1'b0;
      exmem_exc_cause_q  <= 32'd0;
      exmem_exc_tval_q   <= 32'd0;
    end else if (trap_taken_mem) begin
      exmem_valid_q      <= 1'b0;
      exmem_ctrl_q       <= '0;
      exmem_alu_result_q <= 32'd0;
      exmem_store_data_q <= 32'd0;
      exmem_pc4_q        <= 32'd0;
      exmem_rd_addr_q    <= 5'd0;
      exmem_exc_valid_q  <= 1'b0;
      exmem_exc_cause_q  <= 32'd0;
      exmem_exc_tval_q   <= 32'd0;
    end else if (!mem_stall) begin
      exmem_valid_q      <= idex_valid_q;
      exmem_ctrl_q       <= idex_ctrl_q;
      exmem_alu_result_q <= ex_alu_result;
      exmem_store_data_q <= ex_store_data;
      exmem_pc4_q        <= idex_pc_q + 32'd4;
      exmem_rd_addr_q    <= idex_rd_addr_q;
      exmem_exc_valid_q  <= idex_exc_valid_q;
      exmem_exc_cause_q  <= idex_exc_cause_q;
      exmem_exc_tval_q   <= idex_exc_tval_q;
    end
  end

  // ================= MEM & Precise Exception Resolution =================
  logic mem_addr_misaligned;
  always_comb begin
    unique case (exmem_ctrl_q.mem_size)
      2'b01:   mem_addr_misaligned = exmem_alu_result_q[0];
      2'b10:   mem_addr_misaligned = (exmem_alu_result_q[1:0] != 2'b00);
      default: mem_addr_misaligned = 1'b0;
    endcase
  end

  logic load_misaligned_mem, store_misaligned_mem;
  assign load_misaligned_mem  = exmem_valid_q && !exmem_exc_valid_q &&
                                exmem_ctrl_q.mem_read && mem_addr_misaligned;
  assign store_misaligned_mem = exmem_valid_q && !exmem_exc_valid_q &&
                                exmem_ctrl_q.mem_write && mem_addr_misaligned;

  assign trap_taken_mem = exmem_valid_q &&
                          (exmem_exc_valid_q || load_misaligned_mem || store_misaligned_mem);

  logic [31:0] trap_pc_mem, trap_cause_mem, trap_tval_mem;
  assign trap_pc_mem = exmem_pc4_q - 32'd4;

  always_comb begin
    if (exmem_exc_valid_q) begin
      trap_cause_mem = exmem_exc_cause_q;
      trap_tval_mem  = exmem_exc_tval_q;
    end else if (load_misaligned_mem) begin
      trap_cause_mem = EXC_LOAD_MISALIGNED;
      trap_tval_mem  = exmem_alu_result_q;
    end else if (store_misaligned_mem) begin
      trap_cause_mem = EXC_STORE_MISALIGNED;
      trap_tval_mem  = exmem_alu_result_q;
    end else begin
      trap_cause_mem = 32'd0;
      trap_tval_mem  = 32'd0;
    end
  end

  // Trap metadata CSRs and Phase 2/3 performance counters (for waveforms & TB)
  logic [31:0] mepc_q, mcause_q, mtval_q;
  logic [31:0] branch_count_q, branch_mispred_count_q, trap_count_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mepc_q                 <= 32'd0;
      mcause_q               <= 32'd0;
      mtval_q                <= 32'd0;
      branch_count_q         <= 32'd0;
      branch_mispred_count_q <= 32'd0;
      trap_count_q           <= 32'd0;
      icache_stall_cycles_q  <= 32'd0;
      dcache_stall_cycles_q  <= 32'd0;
      itlb_stall_cycles_q    <= 32'd0;
      dtlb_stall_cycles_q    <= 32'd0;
    end else begin
      if (trap_taken_mem) begin
        mepc_q       <= trap_pc_mem;
        mcause_q     <= trap_cause_mem;
        mtval_q      <= trap_tval_mem;
        trap_count_q <= trap_count_q + 32'd1;
      end
      if (bp_update_en) begin
        branch_count_q <= branch_count_q + 32'd1;
        if (ex_branch_mispred)
          branch_mispred_count_q <= branch_mispred_count_q + 32'd1;
      end
      if (dtlb_stall)
        dtlb_stall_cycles_q <= dtlb_stall_cycles_q + 32'd1;
      else if (mem_stall)
        dcache_stall_cycles_q <= dcache_stall_cycles_q + 32'd1;
      else if (itlb_stall && !stall_id && !trap_taken_mem && !redirect_ex)
        itlb_stall_cycles_q <= itlb_stall_cycles_q + 32'd1;
      else if (if_stall && !stall_id && !trap_taken_mem && !redirect_ex)
        icache_stall_cycles_q <= icache_stall_cycles_q + 32'd1;
    end
  end

  logic [31:0] mem_rdata;

  // Suppress D-Cache/dmem access when MEM-stage instruction traps (e.g., misaligned load/store)
  mem_stage #(
      .DCACHE_SETS      (DCACHE_SETS),
      .DCACHE_BLOCK_SIZE(DCACHE_BLOCK_SIZE),
      .DCACHE_ASSOC     (DCACHE_ASSOC),
      .MEM_LATENCY      (MEM_LATENCY),
      .CACHE_EN         (CACHE_EN),
      .TLB_ENTRIES      (TLB_ENTRIES),
      .TLB_EN           (TLB_EN),
      .TLB_WALK_LATENCY (TLB_WALK_LATENCY),
      .TLB_POLICY       (TLB_POLICY),
      .DMEM_BYTES       (DMEM_BYTES)
  ) mem_stage_inst (
      .clk              (clk),
      .rst_n            (rst_n),
      .valid            (exmem_valid_q && !trap_taken_mem),
      .ctrl             (exmem_ctrl_q),
      .alu_result       (exmem_alu_result_q),
      .store_data       (exmem_store_data_q),
      .mem_rdata        (mem_rdata),
      .mem_ready        (mem_ready),
      .dcache_hits      (dcache_hits),
      .dcache_misses    (dcache_misses),
      .dcache_writebacks(dcache_writebacks),
      .dtlb_stall       (dtlb_stall),
      .dtlb_hits        (dtlb_hits),
      .dtlb_misses      (dtlb_misses)
  );

  // ============== MEM/WB register ==============
  logic        memwb_valid_q;
  ctrl_t       memwb_ctrl_q;
  logic [31:0] memwb_alu_result_q, memwb_mem_rdata_q, memwb_pc4_q;
  logic [31:0] memwb_store_addr_q, memwb_store_data_q;
  logic [4:0]  memwb_rd_addr_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      memwb_valid_q       <= 1'b0;
      memwb_ctrl_q        <= '0;
      memwb_alu_result_q  <= 32'd0;
      memwb_mem_rdata_q   <= 32'd0;
      memwb_pc4_q         <= 32'd0;
      memwb_rd_addr_q     <= 5'd0;
      memwb_store_addr_q  <= 32'd0;
      memwb_store_data_q  <= 32'd0;
    end else if (trap_taken_mem || mem_stall) begin
      // Older MEM/WB instruction commits on this edge; inject a bubble while
      // MEM traps or waits on D-cache refill so no instruction retires twice.
      memwb_valid_q       <= 1'b0;
      memwb_ctrl_q        <= '0;
      memwb_alu_result_q  <= 32'd0;
      memwb_mem_rdata_q   <= 32'd0;
      memwb_pc4_q         <= 32'd0;
      memwb_rd_addr_q     <= 5'd0;
      memwb_store_addr_q  <= 32'd0;
      memwb_store_data_q  <= 32'd0;
    end else begin
      memwb_valid_q       <= exmem_valid_q;
      memwb_ctrl_q        <= exmem_ctrl_q;
      memwb_alu_result_q  <= exmem_alu_result_q;
      memwb_mem_rdata_q   <= mem_rdata;
      memwb_pc4_q         <= exmem_pc4_q;
      memwb_rd_addr_q     <= exmem_rd_addr_q;
      memwb_store_addr_q  <= exmem_alu_result_q;
      memwb_store_data_q  <= exmem_store_data_q;
    end
  end

  // ================= WB =================
  wb_stage wb_stage_inst (
      .ctrl      (memwb_ctrl_q),
      .alu_result(memwb_alu_result_q),
      .mem_rdata (memwb_mem_rdata_q),
      .pc_plus4  (memwb_pc4_q),
      .wb_data   (memwb_wb_data_q)
  );

  assign wb_rd_addr = memwb_rd_addr_q;
  assign wb_rd_data = memwb_wb_data_q;
  assign wb_rd_we   = memwb_valid_q && memwb_ctrl_q.reg_write;

  // ================= Hazard Unit =================
  hazard_unit hazard_unit_inst (
      .id_rs1_addr    (id_rs1_addr),
      .id_rs2_addr    (id_rs2_addr),
      .idex_rs1_addr  (idex_rs1_addr_q),
      .idex_rs2_addr  (idex_rs2_addr_q),
      .idex_rd_addr   (idex_rd_addr_q),
      .idex_mem_read  (idex_valid_q && !idex_exc_valid_q && idex_ctrl_q.mem_read),
      .exmem_rd_addr  (exmem_rd_addr_q),
      .exmem_reg_write(exmem_valid_q && !trap_taken_mem && exmem_ctrl_q.reg_write),
      .memwb_rd_addr  (memwb_rd_addr_q),
      .memwb_reg_write(memwb_valid_q && memwb_ctrl_q.reg_write),
      .fwd_a_sel      (fwd_a_sel),
      .fwd_b_sel      (fwd_b_sel),
      .stall_if       (stall_if),
      .stall_id       (stall_id),
      .bubble_ex      (bubble_ex)
  );

endmodule : core_top
