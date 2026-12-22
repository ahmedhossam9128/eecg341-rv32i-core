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

`ifndef SYNTHESIS
  // ============================================================
  // Bonus: Verilator-Compatible Assertions & Functional Coverage
  // ------------------------------------------------------------
  // Invariants checked every clock edge after reset:
  //   A1: No double-retirement (bubble after mem_stall/trap; strictly
  //       monotonic per-instruction UID at retirement, safe for 0-cycle loops)
  //   A2: Legal forwarding only (no forwarding from invalid,
  //       trapping, or x0 slots; EX/MEM beats MEM/WB)
  //   A3: Bounded 1-cycle precise exception redirect, full flush,
  //       EX redirect/BP-update suppression, legal mcause
  //   A4: x0 reads are always zero
  //   A5: Inert bubble invariant (invalid stage => ctrl == '0)
  //   A6: EX redirect flushes IF/ID + ID/EX and updates PC in 1
  //       cycle; BP updates gated to valid, non-trapping branches
  //   A7: Load-use stall lockstep, x0/fault guard, IF/ID hold &
  //       ID/EX bubble injection
  //   A8: Memory hierarchy invariants (TLB stall implies stage
  //       stall; D-TLB/D-Cache access difference within [-1, +1])
  //
  // Functional coverage tracked via both native Verilator
  // `cover (...)` statements (--coverage) and custom counters
  // printed by tb/tb_core.sv.
  // ============================================================

  // Previous-cycle shadow registers & simulation-only instruction UID pipeline
  logic        prev_mem_stall_or_trap_q;
  logic [31:0] next_uid_q, ifid_uid_q, idex_uid_q, exmem_uid_q, memwb_uid_q;
  logic [31:0] prev_retire_uid_q;
  logic        prev_trap_taken_q;
  logic [31:0] prev_trap_count_q;
  logic        prev_redirect_ex_q;
  logic [31:0] prev_redirect_target_q;
  logic        prev_load_use_active_q;
  logic        prev_ifid_valid_q;
  logic [31:0] prev_ifid_pc_q;
  logic [31:0] prev_icache_hits_q, prev_icache_misses_q;
  logic [31:0] prev_dcache_hits_q, prev_dcache_misses_q, prev_dcache_wb_q;
  logic [31:0] prev_itlb_hits_q, prev_itlb_misses_q;
  logic [31:0] prev_dtlb_hits_q, prev_dtlb_misses_q;

  // Assertion evaluation counter (reported by tb_core)
  logic [31:0] assert_cycles_q;

  // Custom functional coverage counters (41 coverpoints across 4 groups)
  // Group 1: Hazards & Forwarding (8)
  logic [31:0] cov_fwd_a_exmem_q, cov_fwd_a_memwb_q;
  logic [31:0] cov_fwd_b_exmem_q, cov_fwd_b_memwb_q;
  logic [31:0] cov_fwd_prio_q, cov_load_use_stall_q;
  logic [31:0] cov_wb_id_bypass_q, cov_stall_memwb_cap_q;

  // Group 2: Branches, Jumps & Predictor (11)
  logic [31:0] cov_br_taken_q, cov_br_not_taken_q;
  logic [31:0] cov_br_mispred_q, cov_br_correct_q;
  logic [31:0] cov_br_pred_t_hit_q, cov_br_pred_t_miss_q;
  logic [31:0] cov_br_beq_q, cov_br_bne_q, cov_br_blt_q;
  logic [31:0] cov_br_bge_q, cov_br_bltu_q, cov_br_bgeu_q;
  logic [31:0] cov_jal_jalr_q;

  // Group 3: Precise Exceptions & Squashing (7)
  logic [31:0] cov_exc_instr_mis_q, cov_exc_illegal_q;
  logic [31:0] cov_exc_load_mis_q, cov_exc_store_mis_q;
  logic [31:0] cov_exc_ecall_q;
  logic [31:0] cov_trap_ovr_redirect_q, cov_exc_in_shadow_q;

  // Group 4: Memory Hierarchy — Cache & TLB (13)
  logic [31:0] cov_ic_hit_q, cov_ic_miss_q;
  logic [31:0] cov_dc_hit_q, cov_dc_miss_q, cov_dc_wb_q;
  logic [31:0] cov_itlb_hit_q, cov_itlb_miss_q;
  logic [31:0] cov_dtlb_hit_q, cov_dtlb_miss_q;
  logic [31:0] cov_ic_stall_q, cov_dc_stall_q;
  logic [31:0] cov_itlb_stall_q, cov_dtlb_stall_q;

  // Helper combinational predicates for assertions and coverage
  logic exmem_fwd_ok, memwb_fwd_ok;
  logic fwd_prio_a, fwd_prio_b;
  logic signed [32:0] d_acc_diff;
  logic load_use_active;
  logic ex_is_valid_ctrl;

  assign exmem_fwd_ok     = exmem_valid_q && !trap_taken_mem &&
                            exmem_ctrl_q.reg_write && (exmem_rd_addr_q != 5'd0);
  assign memwb_fwd_ok     = memwb_valid_q &&
                            memwb_ctrl_q.reg_write && (memwb_rd_addr_q != 5'd0);
  assign fwd_prio_a       = exmem_fwd_ok && memwb_fwd_ok &&
                            (exmem_rd_addr_q == idex_rs1_addr_q) &&
                            (memwb_rd_addr_q == idex_rs1_addr_q);
  assign fwd_prio_b       = exmem_fwd_ok && memwb_fwd_ok &&
                            (exmem_rd_addr_q == idex_rs2_addr_q) &&
                            (memwb_rd_addr_q == idex_rs2_addr_q);
  assign d_acc_diff       = $signed({1'b0, dtlb_hits} + {1'b0, dtlb_misses}) -
                            $signed({1'b0, dcache_hits} + {1'b0, dcache_misses});
  assign load_use_active  = stall_id && !mem_stall && !trap_taken_mem && !redirect_ex;
  assign ex_is_valid_ctrl = idex_valid_q && !idex_exc_valid_q && !mem_stall && !trap_taken_mem;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      prev_mem_stall_or_trap_q <= 1'b0;
      next_uid_q               <= 32'd1;
      ifid_uid_q               <= 32'd0;
      idex_uid_q               <= 32'd0;
      exmem_uid_q              <= 32'd0;
      memwb_uid_q              <= 32'd0;
      prev_retire_uid_q        <= 32'd0;
      prev_trap_taken_q        <= 1'b0;
      prev_trap_count_q        <= 32'd0;
      prev_redirect_ex_q       <= 1'b0;
      prev_redirect_target_q   <= 32'd0;
      prev_load_use_active_q   <= 1'b0;
      prev_ifid_valid_q        <= 1'b0;
      prev_ifid_pc_q           <= 32'd0;
      prev_icache_hits_q       <= 32'd0;
      prev_icache_misses_q     <= 32'd0;
      prev_dcache_hits_q       <= 32'd0;
      prev_dcache_misses_q     <= 32'd0;
      prev_dcache_wb_q         <= 32'd0;
      prev_itlb_hits_q         <= 32'd0;
      prev_itlb_misses_q       <= 32'd0;
      prev_dtlb_hits_q         <= 32'd0;
      prev_dtlb_misses_q       <= 32'd0;

      assert_cycles_q          <= 32'd0;

      cov_fwd_a_exmem_q        <= 32'd0;
      cov_fwd_a_memwb_q        <= 32'd0;
      cov_fwd_b_exmem_q        <= 32'd0;
      cov_fwd_b_memwb_q        <= 32'd0;
      cov_fwd_prio_q           <= 32'd0;
      cov_load_use_stall_q     <= 32'd0;
      cov_wb_id_bypass_q       <= 32'd0;
      cov_stall_memwb_cap_q    <= 32'd0;

      cov_br_taken_q           <= 32'd0;
      cov_br_not_taken_q       <= 32'd0;
      cov_br_mispred_q         <= 32'd0;
      cov_br_correct_q         <= 32'd0;
      cov_br_pred_t_hit_q      <= 32'd0;
      cov_br_pred_t_miss_q     <= 32'd0;
      cov_br_beq_q             <= 32'd0;
      cov_br_bne_q             <= 32'd0;
      cov_br_blt_q             <= 32'd0;
      cov_br_bge_q             <= 32'd0;
      cov_br_bltu_q            <= 32'd0;
      cov_br_bgeu_q            <= 32'd0;
      cov_jal_jalr_q           <= 32'd0;

      cov_exc_instr_mis_q      <= 32'd0;
      cov_exc_illegal_q        <= 32'd0;
      cov_exc_load_mis_q       <= 32'd0;
      cov_exc_store_mis_q      <= 32'd0;
      cov_exc_ecall_q          <= 32'd0;
      cov_trap_ovr_redirect_q  <= 32'd0;
      cov_exc_in_shadow_q      <= 32'd0;

      cov_ic_hit_q             <= 32'd0;
      cov_ic_miss_q            <= 32'd0;
      cov_dc_hit_q             <= 32'd0;
      cov_dc_miss_q            <= 32'd0;
      cov_dc_wb_q              <= 32'd0;
      cov_itlb_hit_q           <= 32'd0;
      cov_itlb_miss_q          <= 32'd0;
      cov_dtlb_hit_q           <= 32'd0;
      cov_dtlb_miss_q          <= 32'd0;
      cov_ic_stall_q           <= 32'd0;
      cov_dc_stall_q           <= 32'd0;
      cov_itlb_stall_q         <= 32'd0;
      cov_dtlb_stall_q         <= 32'd0;
    end else begin
      assert_cycles_q <= assert_cycles_q + 32'd1;

      // ---------- Pipeline Invariant Assertions ----------
      // A1a: Bubble injected into MEM/WB after mem_stall or trap_taken_mem
      if (prev_mem_stall_or_trap_q) begin
        assert (!memwb_valid_q)
          else $fatal(1, "ASSERT FAIL [A1a]: MEM/WB valid after mem_stall/trap (double-retirement risk)");
      end

      // A1b: Strictly monotonic retiring instruction UID (prevents double- and
      //      out-of-order retirement while allowing 1-instruction BTB self-loops)
      if (memwb_valid_q) begin
        assert ((memwb_uid_q != 32'd0) && (memwb_uid_q > prev_retire_uid_q))
          else $fatal(1, "ASSERT FAIL [A1b]: Double/out-of-order retirement (uid=%0d prev=%0d PC=0x%08h)",
                      memwb_uid_q, prev_retire_uid_q, memwb_pc4_q - 32'd4);
      end

      // A2a/b: Never forward from invalid, trapping, or x0 slots
      if (fwd_a_sel == 2'b01) begin
        assert (exmem_fwd_ok && (exmem_rd_addr_q == idex_rs1_addr_q))
          else $fatal(1, "ASSERT FAIL [A2a]: Illegal EX/MEM->EX fwd_a (valid=%0b trap=%0b we=%0b rd=%0d rs1=%0d)",
                      exmem_valid_q, trap_taken_mem, exmem_ctrl_q.reg_write,
                      exmem_rd_addr_q, idex_rs1_addr_q);
      end
      if (fwd_b_sel == 2'b01) begin
        assert (exmem_fwd_ok && (exmem_rd_addr_q == idex_rs2_addr_q))
          else $fatal(1, "ASSERT FAIL [A2a]: Illegal EX/MEM->EX fwd_b (valid=%0b trap=%0b we=%0b rd=%0d rs2=%0d)",
                      exmem_valid_q, trap_taken_mem, exmem_ctrl_q.reg_write,
                      exmem_rd_addr_q, idex_rs2_addr_q);
      end
      if (fwd_a_sel == 2'b10) begin
        assert (memwb_fwd_ok && (memwb_rd_addr_q == idex_rs1_addr_q))
          else $fatal(1, "ASSERT FAIL [A2b]: Illegal MEM/WB->EX fwd_a (valid=%0b we=%0b rd=%0d rs1=%0d)",
                      memwb_valid_q, memwb_ctrl_q.reg_write, memwb_rd_addr_q, idex_rs1_addr_q);
      end
      if (fwd_b_sel == 2'b10) begin
        assert (memwb_fwd_ok && (memwb_rd_addr_q == idex_rs2_addr_q))
          else $fatal(1, "ASSERT FAIL [A2b]: Illegal MEM/WB->EX fwd_b (valid=%0b we=%0b rd=%0d rs2=%0d)",
                      memwb_valid_q, memwb_ctrl_q.reg_write, memwb_rd_addr_q, idex_rs2_addr_q);
      end

      // A2c: Valid forwarding encodings and EX/MEM priority over MEM/WB
      assert ((fwd_a_sel != 2'b11) && (fwd_b_sel != 2'b11))
        else $fatal(1, "ASSERT FAIL [A2c]: Reserved forwarding select 2'b11 (a=%0b b=%0b)",
                    fwd_a_sel, fwd_b_sel);
      if (exmem_fwd_ok && (exmem_rd_addr_q == idex_rs1_addr_q)) begin
        assert (fwd_a_sel == 2'b01)
          else $fatal(1, "ASSERT FAIL [A2c]: EX/MEM priority violated on fwd_a (got %0b)", fwd_a_sel);
      end
      if (exmem_fwd_ok && (exmem_rd_addr_q == idex_rs2_addr_q)) begin
        assert (fwd_b_sel == 2'b01)
          else $fatal(1, "ASSERT FAIL [A2c]: EX/MEM priority violated on fwd_b (got %0b)", fwd_b_sel);
      end

      // A3a: Bounded 1-cycle trap redirect & complete pipeline flush
      if (prev_trap_taken_q) begin
        assert ((if_pc == TRAP_VECTOR) &&
                !ifid_valid_q && !idex_valid_q && !exmem_valid_q && !memwb_valid_q &&
                (trap_count_q == prev_trap_count_q + 32'd1))
          else $fatal(1, "ASSERT FAIL [A3a]: Trap redirect/flush failed (pc=0x%08h v=%0b%0b%0b%0b traps=%0d/%0d)",
                      if_pc, ifid_valid_q, idex_valid_q, exmem_valid_q, memwb_valid_q,
                      trap_count_q, prev_trap_count_q);
      end

      // A3b: Older MEM trap suppresses younger EX redirect, BP update, and mem_stall
      if (trap_taken_mem) begin
        assert (!redirect_ex && !bp_update_en && !mem_stall)
          else $fatal(1, "ASSERT FAIL [A3b]: Trap did not suppress redirect=%0b bp_upd=%0b mem_stall=%0b",
                      redirect_ex, bp_update_en, mem_stall);
      end

      // A3c: Exception cause is a valid RV32I code
      if (trap_taken_mem) begin
        assert ((trap_cause_mem == EXC_INSTR_MISALIGNED) ||
                (trap_cause_mem == EXC_ILLEGAL_INSTR)    ||
                (trap_cause_mem == EXC_LOAD_MISALIGNED)  ||
                (trap_cause_mem == EXC_STORE_MISALIGNED) ||
                (trap_cause_mem == EXC_ECALL))
          else $fatal(1, "ASSERT FAIL [A3c]: Invalid mcause=%0d", trap_cause_mem);
      end

      // A4: Register x0 always reads as zero
      if (id_rs1_addr == 5'd0) begin
        assert (id_rs1_data == 32'd0)
          else $fatal(1, "ASSERT FAIL [A4]: x0 rs1 read non-zero (0x%08h)", id_rs1_data);
      end
      if (id_rs2_addr == 5'd0) begin
        assert (id_rs2_data == 32'd0)
          else $fatal(1, "ASSERT FAIL [A4]: x0 rs2 read non-zero (0x%08h)", id_rs2_data);
      end

      // A5: Invalid pipeline slots carry inert all-zero control
      if (!idex_valid_q) begin
        assert (idex_ctrl_q == '0)
          else $fatal(1, "ASSERT FAIL [A5]: Non-zero ctrl in invalid ID/EX slot");
      end
      if (!exmem_valid_q) begin
        assert (exmem_ctrl_q == '0)
          else $fatal(1, "ASSERT FAIL [A5]: Non-zero ctrl in invalid EX/MEM slot");
      end
      if (!memwb_valid_q) begin
        assert (memwb_ctrl_q == '0)
          else $fatal(1, "ASSERT FAIL [A5]: Non-zero ctrl in invalid MEM/WB slot");
      end

      // A6a: EX redirect redirects PC and flushes IF/ID + ID/EX within 1 cycle
      if (prev_redirect_ex_q) begin
        assert ((if_pc == prev_redirect_target_q) && !ifid_valid_q && !idex_valid_q)
          else $fatal(1, "ASSERT FAIL [A6a]: EX redirect mismatch (pc=0x%08h exp=0x%08h ifid_v=%0b idex_v=%0b)",
                      if_pc, prev_redirect_target_q, ifid_valid_q, idex_valid_q);
      end

      // A6b: Branch predictor updates only on valid, non-trapping, non-stalled branches
      if (bp_update_en) begin
        assert (idex_valid_q && !idex_exc_valid_q && idex_ctrl_q.is_branch &&
                !trap_taken_mem && !mem_stall)
          else $fatal(1, "ASSERT FAIL [A6b]: Illegal branch predictor update");
      end

      // A7a: Load-use stall outputs lockstep and guarded against x0/bubbles/faults
      if (stall_id) begin
        assert (stall_if && bubble_ex && idex_valid_q && !idex_exc_valid_q &&
                idex_ctrl_q.mem_read && (idex_rd_addr_q != 5'd0) &&
                ((idex_rd_addr_q == id_rs1_addr) || (idex_rd_addr_q == id_rs2_addr)))
          else $fatal(1, "ASSERT FAIL [A7a]: Illegal load-use stall (rd=%0d rs1=%0d rs2=%0d)",
                      idex_rd_addr_q, id_rs1_addr, id_rs2_addr);
      end

      // A7b: Load-use stall holds IF/ID and injects a bubble into ID/EX
      if (prev_load_use_active_q) begin
        assert (!idex_valid_q && (ifid_valid_q == prev_ifid_valid_q) &&
                (ifid_pc_q == prev_ifid_pc_q))
          else $fatal(1, "ASSERT FAIL [A7b]: Load-use stall failed to hold IF/ID or bubble ID/EX");
      end

      // A8: Memory hierarchy invariants (TLB stalls propagate; D-access delta bounded)
      if (itlb_stall) begin
        assert (if_stall)
          else $fatal(1, "ASSERT FAIL [A8a]: itlb_stall without if_stall");
      end
      if (dtlb_stall) begin
        assert (mem_stall)
          else $fatal(1, "ASSERT FAIL [A8b]: dtlb_stall without mem_stall");
      end
      if (TLB_EN && CACHE_EN) begin
        assert ((d_acc_diff >= -33'sd1) && (d_acc_diff <= 33'sd1))
          else $fatal(1, "ASSERT FAIL [A8c]: D-TLB/D-Cache access skew out of bounds (diff=%0d)",
                      d_acc_diff);
      end

      // ---------- Functional Coverage (cover + counters) ----------
      // Group 1: Hazards & Forwarding
      cover (ex_is_valid_ctrl && (fwd_a_sel == 2'b01));
      if (ex_is_valid_ctrl && (fwd_a_sel == 2'b01)) cov_fwd_a_exmem_q <= cov_fwd_a_exmem_q + 32'd1;

      cover (ex_is_valid_ctrl && (fwd_a_sel == 2'b10));
      if (ex_is_valid_ctrl && (fwd_a_sel == 2'b10)) cov_fwd_a_memwb_q <= cov_fwd_a_memwb_q + 32'd1;

      cover (ex_is_valid_ctrl && (fwd_b_sel == 2'b01));
      if (ex_is_valid_ctrl && (fwd_b_sel == 2'b01)) cov_fwd_b_exmem_q <= cov_fwd_b_exmem_q + 32'd1;

      cover (ex_is_valid_ctrl && (fwd_b_sel == 2'b10));
      if (ex_is_valid_ctrl && (fwd_b_sel == 2'b10)) cov_fwd_b_memwb_q <= cov_fwd_b_memwb_q + 32'd1;

      cover (ex_is_valid_ctrl && (fwd_prio_a || fwd_prio_b));
      if (ex_is_valid_ctrl && (fwd_prio_a || fwd_prio_b)) cov_fwd_prio_q <= cov_fwd_prio_q + 32'd1;

      cover (load_use_active);
      if (load_use_active) cov_load_use_stall_q <= cov_load_use_stall_q + 32'd1;

      cover (wb_rd_we && (wb_rd_addr != 5'd0) && ifid_valid_q &&
             !mem_stall && !trap_taken_mem && !redirect_ex &&
             ((wb_rd_addr == id_rs1_addr) || (wb_rd_addr == id_rs2_addr)));
      if (wb_rd_we && (wb_rd_addr != 5'd0) && ifid_valid_q &&
          !mem_stall && !trap_taken_mem && !redirect_ex &&
          ((wb_rd_addr == id_rs1_addr) || (wb_rd_addr == id_rs2_addr)))
        cov_wb_id_bypass_q <= cov_wb_id_bypass_q + 32'd1;

      cover (mem_stall && idex_valid_q && ((fwd_a_sel == 2'b10) || (fwd_b_sel == 2'b10)));
      if (mem_stall && idex_valid_q && ((fwd_a_sel == 2'b10) || (fwd_b_sel == 2'b10)))
        cov_stall_memwb_cap_q <= cov_stall_memwb_cap_q + 32'd1;

      // Group 2: Branches, Jumps & Predictor
      cover (bp_update_en && ex_branch_taken);
      if (bp_update_en && ex_branch_taken) cov_br_taken_q <= cov_br_taken_q + 32'd1;

      cover (bp_update_en && !ex_branch_taken);
      if (bp_update_en && !ex_branch_taken) cov_br_not_taken_q <= cov_br_not_taken_q + 32'd1;

      cover (ex_branch_mispred);
      if (ex_branch_mispred) cov_br_mispred_q <= cov_br_mispred_q + 32'd1;

      cover (bp_update_en && !ex_redirect_valid);
      if (bp_update_en && !ex_redirect_valid) cov_br_correct_q <= cov_br_correct_q + 32'd1;

      cover (bp_update_en && idex_pred_taken_q && ex_branch_taken && !ex_redirect_valid);
      if (bp_update_en && idex_pred_taken_q && ex_branch_taken && !ex_redirect_valid)
        cov_br_pred_t_hit_q <= cov_br_pred_t_hit_q + 32'd1;

      cover (bp_update_en && idex_pred_taken_q && ex_redirect_valid);
      if (bp_update_en && idex_pred_taken_q && ex_redirect_valid)
        cov_br_pred_t_miss_q <= cov_br_pred_t_miss_q + 32'd1;

      cover (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b000));
      if (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b000)) cov_br_beq_q <= cov_br_beq_q + 32'd1;
      cover (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b001));
      if (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b001)) cov_br_bne_q <= cov_br_bne_q + 32'd1;
      cover (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b100));
      if (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b100)) cov_br_blt_q <= cov_br_blt_q + 32'd1;
      cover (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b101));
      if (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b101)) cov_br_bge_q <= cov_br_bge_q + 32'd1;
      cover (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b110));
      if (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b110)) cov_br_bltu_q <= cov_br_bltu_q + 32'd1;
      cover (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b111));
      if (bp_update_en && (idex_ctrl_q.branch_funct3 == 3'b111)) cov_br_bgeu_q <= cov_br_bgeu_q + 32'd1;

      cover (ex_is_valid_ctrl && idex_ctrl_q.is_jump);
      if (ex_is_valid_ctrl && idex_ctrl_q.is_jump) cov_jal_jalr_q <= cov_jal_jalr_q + 32'd1;

      // Group 3: Precise Exceptions & Squashing
      cover (trap_taken_mem && (trap_cause_mem == EXC_INSTR_MISALIGNED));
      if (trap_taken_mem && (trap_cause_mem == EXC_INSTR_MISALIGNED))
        cov_exc_instr_mis_q <= cov_exc_instr_mis_q + 32'd1;

      cover (trap_taken_mem && (trap_cause_mem == EXC_ILLEGAL_INSTR));
      if (trap_taken_mem && (trap_cause_mem == EXC_ILLEGAL_INSTR))
        cov_exc_illegal_q <= cov_exc_illegal_q + 32'd1;

      cover (trap_taken_mem && (trap_cause_mem == EXC_LOAD_MISALIGNED));
      if (trap_taken_mem && (trap_cause_mem == EXC_LOAD_MISALIGNED))
        cov_exc_load_mis_q <= cov_exc_load_mis_q + 32'd1;

      cover (trap_taken_mem && (trap_cause_mem == EXC_STORE_MISALIGNED));
      if (trap_taken_mem && (trap_cause_mem == EXC_STORE_MISALIGNED))
        cov_exc_store_mis_q <= cov_exc_store_mis_q + 32'd1;

      cover (trap_taken_mem && (trap_cause_mem == EXC_ECALL));
      if (trap_taken_mem && (trap_cause_mem == EXC_ECALL))
        cov_exc_ecall_q <= cov_exc_ecall_q + 32'd1;

      cover (trap_taken_mem && idex_valid_q && !idex_exc_valid_q && ex_redirect_valid);
      if (trap_taken_mem && idex_valid_q && !idex_exc_valid_q && ex_redirect_valid)
        cov_trap_ovr_redirect_q <= cov_trap_ovr_redirect_q + 32'd1;

      cover (redirect_ex && ifid_valid_q && id_exc_valid);
      if (redirect_ex && ifid_valid_q && id_exc_valid)
        cov_exc_in_shadow_q <= cov_exc_in_shadow_q + 32'd1;

      // Group 4: Memory Hierarchy — Cache & TLB
      cover (icache_hits > prev_icache_hits_q);
      if (icache_hits > prev_icache_hits_q) cov_ic_hit_q <= cov_ic_hit_q + 32'd1;
      cover (icache_misses > prev_icache_misses_q);
      if (icache_misses > prev_icache_misses_q) cov_ic_miss_q <= cov_ic_miss_q + 32'd1;

      cover (dcache_hits > prev_dcache_hits_q);
      if (dcache_hits > prev_dcache_hits_q) cov_dc_hit_q <= cov_dc_hit_q + 32'd1;
      cover (dcache_misses > prev_dcache_misses_q);
      if (dcache_misses > prev_dcache_misses_q) cov_dc_miss_q <= cov_dc_miss_q + 32'd1;
      cover (dcache_writebacks > prev_dcache_wb_q);
      if (dcache_writebacks > prev_dcache_wb_q) cov_dc_wb_q <= cov_dc_wb_q + 32'd1;

      cover (itlb_hits > prev_itlb_hits_q);
      if (itlb_hits > prev_itlb_hits_q) cov_itlb_hit_q <= cov_itlb_hit_q + 32'd1;
      cover (itlb_misses > prev_itlb_misses_q);
      if (itlb_misses > prev_itlb_misses_q) cov_itlb_miss_q <= cov_itlb_miss_q + 32'd1;

      cover (dtlb_hits > prev_dtlb_hits_q);
      if (dtlb_hits > prev_dtlb_hits_q) cov_dtlb_hit_q <= cov_dtlb_hit_q + 32'd1;
      cover (dtlb_misses > prev_dtlb_misses_q);
      if (dtlb_misses > prev_dtlb_misses_q) cov_dtlb_miss_q <= cov_dtlb_miss_q + 32'd1;

      cover (if_stall && !itlb_stall && !mem_stall && !stall_id && !trap_taken_mem && !redirect_ex);
      if (if_stall && !itlb_stall && !mem_stall && !stall_id && !trap_taken_mem && !redirect_ex)
        cov_ic_stall_q <= cov_ic_stall_q + 32'd1;
      cover (mem_stall && !dtlb_stall);
      if (mem_stall && !dtlb_stall)
        cov_dc_stall_q <= cov_dc_stall_q + 32'd1;
      cover (itlb_stall && !mem_stall && !stall_id && !trap_taken_mem && !redirect_ex);
      if (itlb_stall && !mem_stall && !stall_id && !trap_taken_mem && !redirect_ex)
        cov_itlb_stall_q <= cov_itlb_stall_q + 32'd1;
      cover (dtlb_stall);
      if (dtlb_stall)
        cov_dtlb_stall_q <= cov_dtlb_stall_q + 32'd1;

      // Advance simulation-only UID shadow pipeline in lockstep with core_top
      if (trap_taken_mem || redirect_ex)
        ifid_uid_q <= 32'd0;
      else if (mem_stall || stall_id)
        ifid_uid_q <= ifid_uid_q;
      else if (if_stall)
        ifid_uid_q <= 32'd0;
      else begin
        ifid_uid_q <= next_uid_q;
        next_uid_q <= next_uid_q + 32'd1;
      end

      if (trap_taken_mem)
        idex_uid_q <= 32'd0;
      else if (mem_stall)
        idex_uid_q <= idex_uid_q;
      else if (redirect_ex || bubble_ex)
        idex_uid_q <= 32'd0;
      else
        idex_uid_q <= ifid_uid_q;

      if (trap_taken_mem)
        exmem_uid_q <= 32'd0;
      else if (!mem_stall)
        exmem_uid_q <= idex_uid_q;

      if (trap_taken_mem || mem_stall)
        memwb_uid_q <= 32'd0;
      else
        memwb_uid_q <= exmem_uid_q;

      // Update previous-cycle shadow registers
      prev_mem_stall_or_trap_q <= mem_stall || trap_taken_mem;
      if (memwb_valid_q)
        prev_retire_uid_q <= memwb_uid_q;
      prev_trap_taken_q        <= trap_taken_mem;
      prev_trap_count_q        <= trap_count_q;
      prev_redirect_ex_q       <= redirect_ex;
      prev_redirect_target_q   <= ex_redirect_target;
      prev_load_use_active_q   <= load_use_active;
      prev_ifid_valid_q        <= ifid_valid_q;
      prev_ifid_pc_q           <= ifid_pc_q;
      prev_icache_hits_q       <= icache_hits;
      prev_icache_misses_q     <= icache_misses;
      prev_dcache_hits_q       <= dcache_hits;
      prev_dcache_misses_q     <= dcache_misses;
      prev_dcache_wb_q         <= dcache_writebacks;
      prev_itlb_hits_q         <= itlb_hits;
      prev_itlb_misses_q       <= itlb_misses;
      prev_dtlb_hits_q         <= dtlb_hits;
      prev_dtlb_misses_q       <= dtlb_misses;
    end
  end
`endif

endmodule : core_top
