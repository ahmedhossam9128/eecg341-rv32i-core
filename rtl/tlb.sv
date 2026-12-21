// ============================================================
// tlb.sv — Phase 3 Fully-Associative TLB (FIFO / True-LRU)
// ------------------------------------------------------------
// Features:
//   - Parameterized ENTRIES (e.g., 4 or 8), PAGE_BITS (12 = 4 KB),
//     REPLACE_POLICY (0 = FIFO, 1 = True-LRU), TLB_EN (1 = active,
//     0 = identity bypass pass-through).
//   - Parallel CAM lookup with 0-cycle hit latency and permission
//     bit storage ({X, W, R}).
//   - Duplicate-VPN-safe refill (updates matching entry in place
//     without creating duplicates or advancing FIFO pointer).
//   - Compile-time generated replacement logic (no unused LRU FFs
//     when REPLACE_POLICY == 0).
//   - Flush support (invalidates all entries and resets policy).
//   - Exact performance counters (hit_count, miss_count) with
//     miss-refill suppression (miss_pending_q + miss_vpn_q) so a
//     refilled miss is never double-counted as a hit on re-lookup.
// ============================================================
module tlb #(
    parameter int ENTRIES        = 8,
    parameter int PAGE_BITS      = 12,   // 4 KB pages
    parameter int REPLACE_POLICY = 1,    // 0 = FIFO, 1 = True-LRU
    parameter bit TLB_EN         = 1'b1  // 1 = active TLB, 0 = bypass
) (
    input  logic                   clk,
    input  logic                   rst_n,

    // Translation lookup interface
    input  logic                   lookup_valid,
    input  logic [31:0]            vaddr,
    input  logic                   resp_accept,
    input  logic                   req_abort,
    input  logic                   flush,
    output logic                   tlb_hit,
    output logic [31:0]            paddr,
    output logic [2:0]             hit_perm,    // {X, W, R}

    // Refill interface (from hardware page walker or unit TB)
    input  logic                   refill_en,
    input  logic [31-PAGE_BITS:0]  refill_vpn,
    input  logic [31-PAGE_BITS:0]  refill_ppn,
    input  logic [2:0]             refill_perm,

    // Exact telemetry counters
    output logic [31:0]            hit_count,
    output logic [31:0]            miss_count
);

  generate
    if (!TLB_EN) begin : gen_bypass
      /* verilator lint_off UNUSEDSIGNAL */
      logic unused_inputs;
      assign unused_inputs = clk ^ rst_n ^ resp_accept ^ req_abort ^ flush ^
                             refill_en ^ (^refill_vpn) ^ (^refill_ppn) ^ (^refill_perm);
      /* verilator lint_on UNUSEDSIGNAL */

      assign tlb_hit    = lookup_valid;
      assign paddr      = vaddr;
      assign hit_perm   = 3'b111;
      assign hit_count  = 32'd0;
      assign miss_count = 32'd0;
    end else begin : gen_tlb
      localparam int VPN_W = 32 - PAGE_BITS;
      localparam int IDX_W = (ENTRIES > 1) ? $clog2(ENTRIES) : 1;

      // TLB entry arrays
      logic             valid_q [0:ENTRIES-1];
      logic [VPN_W-1:0] vpn_q   [0:ENTRIES-1];
      logic [VPN_W-1:0] ppn_q   [0:ENTRIES-1];
      logic [2:0]       perm_q  [0:ENTRIES-1];

      // Counters and refill-hit suppression state
      logic             miss_pending_q;
      logic [VPN_W-1:0] miss_vpn_q;
      logic [31:0]      hit_count_q;
      logic [31:0]      miss_count_q;

      logic [VPN_W-1:0] req_vpn;
      assign req_vpn = vaddr[31:PAGE_BITS];

      // Parallel CAM lookup + duplicate-VPN / free-slot scan
      logic             hit_match;
      logic [IDX_W-1:0] hit_idx;
      logic             refill_dup;
      logic [IDX_W-1:0] refill_dup_idx;
      logic             have_free;
      logic [IDX_W-1:0] free_idx;

      always_comb begin
        hit_match      = 1'b0;
        hit_idx        = '0;
        refill_dup     = 1'b0;
        refill_dup_idx = '0;
        have_free      = 1'b0;
        free_idx       = '0;

        // Scan high-to-low so lowest matching/free index wins deterministically
        for (int i = ENTRIES - 1; i >= 0; i--) begin
          if (valid_q[i] && (vpn_q[i] == req_vpn)) begin
            hit_match = 1'b1;
            hit_idx   = IDX_W'(i);
          end
          if (valid_q[i] && (vpn_q[i] == refill_vpn)) begin
            refill_dup     = 1'b1;
            refill_dup_idx = IDX_W'(i);
          end
          if (!valid_q[i]) begin
            have_free = 1'b1;
            free_idx  = IDX_W'(i);
          end
        end
      end

      assign tlb_hit  = lookup_valid && hit_match;
      assign paddr    = {ppn_q[hit_idx], vaddr[PAGE_BITS-1:0]};
      assign hit_perm = hit_match ? perm_q[hit_idx] : 3'b000;

      // Replacement victim index (compiled cleanly per REPLACE_POLICY)
      logic [IDX_W-1:0] evict_idx;
      logic [IDX_W-1:0] install_idx;
      assign install_idx = refill_dup ? refill_dup_idx : (have_free ? free_idx : evict_idx);

      if (REPLACE_POLICY == 0) begin : gen_fifo
        logic [IDX_W-1:0] fifo_ptr_q;
        assign evict_idx = fifo_ptr_q;

        always_ff @(posedge clk or negedge rst_n) begin
          if (!rst_n) begin
            fifo_ptr_q <= '0;
          end else if (flush) begin
            fifo_ptr_q <= '0;
          end else if (refill_en && !refill_dup && !have_free) begin
            fifo_ptr_q <= (fifo_ptr_q == IDX_W'(ENTRIES - 1)) ? '0
                                                              : (fifo_ptr_q + IDX_W'(1));
          end
        end
      end else begin : gen_lru
        // True-LRU age rank: 0 = least recently used, ENTRIES-1 = most recently used
        logic [IDX_W-1:0] rank_q [0:ENTRIES-1];
        logic             touch_en;
        logic [IDX_W-1:0] touch_idx;

        always_comb begin
          evict_idx = '0;
          for (int i = 0; i < ENTRIES; i++) begin
            if (rank_q[i] == '0)
              evict_idx = IDX_W'(i);
          end
        end

        assign touch_en  = refill_en || (tlb_hit && resp_accept);
        assign touch_idx = refill_en ? install_idx : hit_idx;

        always_ff @(posedge clk or negedge rst_n) begin
          if (!rst_n) begin
            for (int i = 0; i < ENTRIES; i++)
              rank_q[i] <= IDX_W'(i);
          end else if (flush) begin
            for (int i = 0; i < ENTRIES; i++)
              rank_q[i] <= IDX_W'(i);
          end else if (touch_en) begin
            for (int j = 0; j < ENTRIES; j++) begin
              if (IDX_W'(j) == touch_idx)
                rank_q[j] <= IDX_W'(ENTRIES - 1);
              else if (rank_q[j] > rank_q[touch_idx])
                rank_q[j] <= rank_q[j] - IDX_W'(1);
            end
          end
        end
      end

      // Entry updates and exact hit/miss accounting
      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          for (int i = 0; i < ENTRIES; i++) begin
            valid_q[i] <= 1'b0;
            vpn_q[i]   <= '0;
            ppn_q[i]   <= '0;
            perm_q[i]  <= 3'b000;
          end
          miss_pending_q <= 1'b0;
          miss_vpn_q     <= '0;
          hit_count_q    <= 32'd0;
          miss_count_q   <= 32'd0;
        end else if (flush) begin
          for (int i = 0; i < ENTRIES; i++) begin
            valid_q[i] <= 1'b0;
          end
          miss_pending_q <= 1'b0;
        end else begin
          if (refill_en) begin
            valid_q[install_idx] <= 1'b1;
            vpn_q[install_idx]   <= refill_vpn;
            ppn_q[install_idx]   <= refill_ppn;
            perm_q[install_idx]  <= refill_perm;
            miss_count_q         <= miss_count_q + 32'd1;
            miss_pending_q       <= 1'b1;
            miss_vpn_q           <= refill_vpn;
          end else if (req_abort) begin
            miss_pending_q <= 1'b0;
          end else if (tlb_hit && resp_accept) begin
            if (miss_pending_q && (req_vpn == miss_vpn_q)) begin
              miss_pending_q <= 1'b0;
            end else begin
              miss_pending_q <= 1'b0;
              hit_count_q    <= hit_count_q + 32'd1;
            end
          end else if (lookup_valid && (req_vpn != miss_vpn_q)) begin
            miss_pending_q <= 1'b0;
          end
        end
      end

      assign hit_count  = hit_count_q;
      assign miss_count = miss_count_q;
    end
  endgenerate

endmodule : tlb
