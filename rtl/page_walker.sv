// ============================================================
// page_walker.sv — Phase 3 Single-Level Page Table Walker
// ------------------------------------------------------------
// 2-state FSM (PW_IDLE, PW_WALK):
//   - On TLB miss (miss_valid && !req_abort), latches VPN and
//     models a single-level PTE lookup taking WALK_LATENCY cycles.
//   - Pulses refill_en combinationally on the final walk cycle
//     (gated by !req_abort) and returns to PW_IDLE, yielding an
//     exact miss penalty of WALK_LATENCY + 1 stall cycles.
//   - PTE layout (32-bit): [31:12] PPN, [11:4] reserved,
//     [3:1] {X, W, R}, [0] V.
//   - Bounds-checked against PT_ENTRIES; unmapped or invalid PTEs
//     assert pte_fault and fall back to identity mapping so the
//     core never deadlocks while page-fault traps are disabled.
// ============================================================
module page_walker #(
    parameter int PAGE_BITS    = 12,
    parameter int WALK_LATENCY = 2,   // cycles spent walking (>= 1)
    parameter int PT_ENTRIES   = 64   // single-level page table size
) (
    input  logic                  clk,
    input  logic                  rst_n,

    // TLB miss request
    input  logic                  miss_valid,
    input  logic [31:0]           miss_vaddr,
    input  logic                  req_abort,

    // Status & TLB refill interface
    output logic                  walk_busy,
    output logic                  refill_en,
    output logic [31-PAGE_BITS:0] refill_vpn,
    output logic [31-PAGE_BITS:0] refill_ppn,
    output logic [2:0]            refill_perm,
    output logic                  pte_fault
);

  localparam int VPN_W = 32 - PAGE_BITS;
  localparam int PTI_W = (PT_ENTRIES > 1) ? $clog2(PT_ENTRIES) : 1;
  localparam int LAT_W = (WALK_LATENCY > 1) ? $clog2(WALK_LATENCY) : 1;

  typedef enum logic {
    PW_IDLE = 1'b0,
    PW_WALK = 1'b1
  } pw_state_e;

  // Modeled single-level page table (identity mapped by default)
  logic [31:0] pt_mem [0:PT_ENTRIES-1];
  initial begin
    for (int i = 0; i < PT_ENTRIES; i++) begin
      pt_mem[i] = {VPN_W'(i), {(PAGE_BITS-4){1'b0}}, 4'b1111};
    end
  end

  pw_state_e        state_q;
  logic [VPN_W-1:0] vpn_q;
  logic [LAT_W-1:0] lat_cnt_q;

  logic        lat_done;
  logic        vpn_in_range;
  logic [31:0] pte;
  logic        pte_valid;

  assign lat_done     = (WALK_LATENCY <= 1) ? 1'b1
                                            : (lat_cnt_q == LAT_W'(WALK_LATENCY - 1));
  assign vpn_in_range = (vpn_q < VPN_W'(PT_ENTRIES));
  assign pte          = pt_mem[vpn_q[PTI_W-1:0]];
  assign pte_valid    = vpn_in_range && pte[0];

  assign walk_busy   = (state_q == PW_WALK);
  assign refill_en   = (state_q == PW_WALK) && lat_done && !req_abort;
  assign refill_vpn  = vpn_q;
  assign refill_ppn  = pte_valid ? pte[31:PAGE_BITS] : vpn_q;
  assign refill_perm = pte_valid ? pte[3:1]          : 3'b111;
  assign pte_fault   = refill_en && !pte_valid;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q   <= PW_IDLE;
      vpn_q     <= '0;
      lat_cnt_q <= '0;
    end else begin
      unique case (state_q)
        PW_IDLE: begin
          if (miss_valid && !req_abort) begin
            state_q   <= PW_WALK;
            vpn_q     <= miss_vaddr[31:PAGE_BITS];
            lat_cnt_q <= '0;
          end
        end

        PW_WALK: begin
          if (req_abort || lat_done) begin
            state_q   <= PW_IDLE;
            lat_cnt_q <= '0;
          end else begin
            lat_cnt_q <= lat_cnt_q + LAT_W'(1);
          end
        end
      endcase
    end
  end

endmodule : page_walker
