// ============================================================
// mem_stage.sv — Data memory stage with D-TLB hook & D-Cache.
//
// Phase 3: Inserts rtl/tlb.sv (identity stub until TLB is filled in)
//          and rtl/cache.sv (configurable DM / 2-way write-back
//          D-Cache) in front of dmem_inst.
// ============================================================
module mem_stage import rv32i_pkg::*; #(
    parameter int DCACHE_SETS       = 16,
    parameter int DCACHE_BLOCK_SIZE = 16,
    parameter int DCACHE_ASSOC      = 2,
    parameter int MEM_LATENCY       = 1,
    parameter bit CACHE_EN          = 1,
    parameter int TLB_ENTRIES       = 8
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        valid,
    input  ctrl_t       ctrl,
    input  logic [31:0] alu_result,   // Byte virtual address
    input  logic [31:0] store_data,
    output logic [31:0] mem_rdata,
    output logic        mem_ready,    // 0 while stalled on D-TLB or D-Cache miss
    output logic [31:0] dcache_hits,
    output logic [31:0] dcache_misses,
    output logic [31:0] dcache_writebacks
);

  logic mem_op;
  assign mem_op = valid && (ctrl.mem_read || ctrl.mem_write);

  // ---------------- D-TLB hook (Phase 3 TLB stub until TLB is filled in) ----------------
  logic        dtlb_hit;
  logic [31:0] dtlb_paddr;
  logic        dtlb_stall;

  tlb #(
      .ENTRIES  (TLB_ENTRIES),
      .PAGE_BITS(12)
  ) dtlb_inst (
      .clk         (clk),
      .rst_n       (rst_n),
      .lookup_valid(mem_op),
      .vaddr       (alu_result),
      .tlb_hit     (dtlb_hit),
      .paddr       (dtlb_paddr),
      .refill_en   (1'b0),
      .refill_vpn  ('0),
      .refill_ppn  ('0)
  );

  assign dtlb_stall = mem_op && !dtlb_hit;

  // ---------------- D-Cache in front of dmem ----------------
  logic        dcache_req_valid;
  logic        dcache_ready;
  logic [31:0] cache_rdata;

  logic        dmem_req_valid;
  logic        dmem_req_we;
  logic [31:0] dmem_req_addr;
  logic [31:0] dmem_req_wdata;
  logic [31:0] dmem_rdata;

  assign dcache_req_valid = mem_op && dtlb_hit;

  cache #(
      .NUM_SETS   (DCACHE_SETS),
      .BLOCK_SIZE (DCACHE_BLOCK_SIZE),
      .ASSOC      (DCACHE_ASSOC),
      .MEM_LATENCY(MEM_LATENCY),
      .CACHE_EN   (CACHE_EN)
  ) dcache_inst (
      .clk            (clk),
      .rst_n          (rst_n),
      .req_valid      (dcache_req_valid),
      .req_we         (ctrl.mem_write),
      .req_addr       (dtlb_paddr),
      .req_wdata      (store_data),
      .req_size       (ctrl.mem_size),
      .resp_accept    (1'b1),
      .req_abort      (1'b0),
      .resp_rdata     (cache_rdata),
      .resp_ready     (dcache_ready),
      .mem_req_valid  (dmem_req_valid),
      .mem_req_we     (dmem_req_we),
      .mem_req_addr   (dmem_req_addr),
      .mem_req_wdata  (dmem_req_wdata),
      .mem_resp_rdata (dmem_rdata),
      .mem_resp_ready (1'b1),
      .hit_count      (dcache_hits),
      .miss_count     (dcache_misses),
      .writeback_count(dcache_writebacks)
  );

  // Backing data memory: 32-bit word accesses in cache mode; native size in bypass mode
  dmem #(.BYTES(16384)) dmem_inst (
      .clk        (clk),
      .addr       (dmem_req_addr),
      .wdata      (dmem_req_wdata),
      .we         (dmem_req_valid && dmem_req_we),
      .size       (CACHE_EN ? 2'b10 : ctrl.mem_size),
      .is_unsigned(CACHE_EN ? 1'b0  : ctrl.mem_unsigned),
      .rdata      (dmem_rdata)
  );

  // Sign-/zero-extend byte and halfword loads returned from the D-Cache
  always_comb begin
    if (!CACHE_EN) begin
      mem_rdata = cache_rdata;
    end else begin
      unique case (ctrl.mem_size)
        2'b00:   mem_rdata = ctrl.mem_unsigned ? {24'd0, cache_rdata[7:0]}
                                               : {{24{cache_rdata[7]}},  cache_rdata[7:0]};
        2'b01:   mem_rdata = ctrl.mem_unsigned ? {16'd0, cache_rdata[15:0]}
                                               : {{16{cache_rdata[15]}}, cache_rdata[15:0]};
        default: mem_rdata = cache_rdata;
      endcase
    end
  end

  assign mem_ready = !dtlb_stall && dcache_ready;

endmodule : mem_stage
