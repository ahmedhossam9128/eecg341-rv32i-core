// ============================================================
// if_stage.sv — Program counter + instruction fetch + I-Cache/I-TLB.
//
// Phase 2: Priority-ordered PC redirects (trap > EX redirect > stall > pred/PC+4).
// Phase 3: Inserts rtl/tlb.sv (stub/hook) and rtl/cache.sv (I-Cache) in front
//          of imem_inst (keeping imem_inst path intact for tb_core $readmemh).
// ============================================================
module if_stage #(
    parameter int ICACHE_SETS       = 16,
    parameter int ICACHE_BLOCK_SIZE = 16,
    parameter int ICACHE_ASSOC      = 2,
    parameter int MEM_LATENCY       = 1,
    parameter bit CACHE_EN          = 1'b1,
    parameter int TLB_ENTRIES       = 8,
    parameter bit TLB_EN            = 1'b1,
    parameter int TLB_WALK_LATENCY  = 2,
    parameter int TLB_POLICY        = 1
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        stall,              // External hold (hazard_unit or mem_stall)
    input  logic        pc_sel_trap,        // 1 = redirect PC to trap handler (from MEM)
    input  logic [31:0] pc_trap_target,
    input  logic        pc_sel_redirect,    // 1 = redirect PC on mispredict/jump (from EX)
    input  logic [31:0] pc_redirect_target,
    input  logic        pred_taken,         // 1 = branch predictor predicts taken
    input  logic [31:0] pred_target,
    output logic [31:0] pc_out,
    output logic [31:0] instr_out,
    output logic        if_ready,           // 0 while stalled on I-TLB or I-Cache miss
    output logic [31:0] icache_hits,
    output logic [31:0] icache_misses,
    output logic        itlb_stall,
    output logic [31:0] itlb_hits,
    output logic [31:0] itlb_misses
);

  logic [31:0] pc_q, pc_d;
  logic        if_misaligned;
  logic        if_redirect;
  logic        fetch_req_valid;

  assign if_misaligned   = (pc_q[1:0] != 2'b00);
  assign if_redirect     = pc_sel_trap || pc_sel_redirect;
  assign fetch_req_valid = !if_misaligned && !if_redirect;

  // ---------------- I-TLB + Single-Level Page Walker (PIPT) ----------------
  logic        itlb_hit;
  logic [31:0] itlb_paddr;
  logic        itlb_accept;
  logic        itlb_refill_en;
  logic [19:0] itlb_refill_vpn, itlb_refill_ppn;
  logic [2:0]  itlb_refill_perm;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [2:0]  itlb_hit_perm_unused;
  logic        itlb_walk_busy_unused;
  logic        itlb_pte_fault_unused;
  /* verilator lint_on UNUSEDSIGNAL */

  tlb #(
      .ENTRIES       (TLB_ENTRIES),
      .PAGE_BITS     (12),
      .REPLACE_POLICY(TLB_POLICY),
      .TLB_EN        (TLB_EN)
  ) itlb_inst (
      .clk         (clk),
      .rst_n       (rst_n),
      .lookup_valid(fetch_req_valid),
      .vaddr       (pc_q),
      .resp_accept (itlb_accept),
      .req_abort   (if_redirect),
      .flush       (1'b0),
      .tlb_hit     (itlb_hit),
      .paddr       (itlb_paddr),
      .hit_perm    (itlb_hit_perm_unused),
      .refill_en   (itlb_refill_en),
      .refill_vpn  (itlb_refill_vpn),
      .refill_ppn  (itlb_refill_ppn),
      .refill_perm (itlb_refill_perm),
      .hit_count   (itlb_hits),
      .miss_count  (itlb_misses)
  );

  page_walker #(
      .PAGE_BITS   (12),
      .WALK_LATENCY(TLB_WALK_LATENCY),
      .PT_ENTRIES  (64)
  ) ipw_inst (
      .clk        (clk),
      .rst_n      (rst_n),
      .miss_valid (itlb_stall),
      .miss_vaddr (pc_q),
      .req_abort  (if_redirect),
      .walk_busy  (itlb_walk_busy_unused),
      .refill_en  (itlb_refill_en),
      .refill_vpn (itlb_refill_vpn),
      .refill_ppn (itlb_refill_ppn),
      .refill_perm(itlb_refill_perm),
      .pte_fault  (itlb_pte_fault_unused)
  );

  assign itlb_stall = fetch_req_valid && !itlb_hit;

  // ---------------- I-Cache in front of imem ----------------
  logic        icache_req_valid;
  logic        icache_resp_accept;
  logic        icache_ready;
  logic [31:0] instr;

  /* verilator lint_off UNUSEDSIGNAL */
  logic        imem_req_valid;
  logic        imem_req_we;
  logic [31:0] imem_req_wdata;
  logic [31:0] icache_wbs_unused;
  /* verilator lint_on UNUSEDSIGNAL */

  logic [31:0] imem_req_addr;
  logic [31:0] imem_rdata;

  assign icache_req_valid   = fetch_req_valid && itlb_hit;
  assign icache_resp_accept = !stall && !if_redirect && !itlb_stall;
  assign itlb_accept        = icache_resp_accept && icache_ready;

  cache #(
      .NUM_SETS   (ICACHE_SETS),
      .BLOCK_SIZE (ICACHE_BLOCK_SIZE),
      .ASSOC      (ICACHE_ASSOC),
      .MEM_LATENCY(MEM_LATENCY),
      .CACHE_EN   (CACHE_EN)
  ) icache_inst (
      .clk            (clk),
      .rst_n          (rst_n),
      .req_valid      (icache_req_valid),
      .req_we         (1'b0),
      .req_addr       (itlb_paddr),
      .req_wdata      (32'd0),
      .req_size       (2'b10),
      .resp_accept    (icache_resp_accept),
      .req_abort      (if_redirect),
      .resp_rdata     (instr),
      .resp_ready     (icache_ready),
      .mem_req_valid  (imem_req_valid),
      .mem_req_we     (imem_req_we),
      .mem_req_addr   (imem_req_addr),
      .mem_req_wdata  (imem_req_wdata),
      .mem_resp_rdata (imem_rdata),
      .mem_resp_ready (1'b1),
      .hit_count      (icache_hits),
      .miss_count     (icache_misses),
      .writeback_count(icache_wbs_unused)
  );

  // Backing instruction memory (loaded by tb_core via dut.if_stage_inst.imem_inst.mem)
  imem #(.DEPTH(4096)) imem_inst (
      .addr (imem_req_addr),
      .rdata(imem_rdata)
  );

  assign if_ready = !itlb_stall && icache_ready;

  always_comb begin
    if (pc_sel_trap)          pc_d = pc_trap_target;
    else if (pc_sel_redirect) pc_d = pc_redirect_target;
    else if (pred_taken)      pc_d = pred_target;
    else                      pc_d = pc_q + 32'd4;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)                  pc_q <= 32'd0;
    else if (pc_sel_trap)        pc_q <= pc_trap_target;     // Trap overrides everything
    else if (pc_sel_redirect)    pc_q <= pc_redirect_target; // EX redirect overrides stall
    else if (!stall && if_ready) pc_q <= pc_d;
  end

  assign pc_out    = pc_q;
  assign instr_out = instr;

endmodule : if_stage
