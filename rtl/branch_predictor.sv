// ============================================================
// branch_predictor.sv — PHASE 2 (Part 2): 2-Bit BHT + Tagged BTB
// ------------------------------------------------------------
// Configurable dynamic branch predictor:
//   - BP_EN = 0: Static "always not-taken" baseline (for CPI comparison)
//   - BP_EN = 1: ENTRIES-entry 2-bit saturating-counter Branch History
//                Table (BHT) paired with a direct-mapped tagged Branch
//                Target Buffer (BTB), indexed by PC[IDX_W+1:2].
//
// 2-bit saturating counter states (reset to 2'b01 — Weakly Not-Taken):
//   2'b00 = Strongly Not-Taken (SNT) -> predict NT
//   2'b01 = Weakly   Not-Taken (WNT) -> predict NT
//   2'b10 = Weakly   Taken     (WT)  -> predict T
//   2'b11 = Strongly Taken     (ST)  -> predict T
//
// Prediction (combinational on fetch_pc):
//   Predict taken only when BP_EN == 1, the BTB entry is valid with a
//   matching tag (eliminating false-taken aliasing on non-branches or
//   colliding branches), and BHT MSB == 1.
//
// Update (synchronous on update_en from EX stage):
//   - Updates the 2-bit saturating counter on every resolved branch.
//   - Allocates/updates the BTB entry (valid, tag, target) on taken
//     branches, clearing stale entries only when a colliding tag resolves
//     taken (preserving hysteresis across nested/short loops).
//   - Note: Gated in core_top.sv by (!trap_taken_mem && !mem_stall) so
//     squashed or stalled branches never corrupt predictor state.
// ============================================================
module branch_predictor #(
    parameter int ENTRIES = 64,
    parameter bit BP_EN   = 1
) (
    input  logic        clk,
    input  logic        rst_n,

    // Fetch-stage prediction query
    input  logic [31:0] fetch_pc,
    output logic        pred_taken,
    output logic [31:0] pred_target,

    // Execute-stage resolution update
    input  logic        update_en,
    input  logic [31:0] update_pc,
    input  logic        update_taken,
    input  logic [31:0] update_target
);

  localparam int IDX_W = $clog2(ENTRIES);
  localparam int TAG_W = 32 - IDX_W - 2;

  // BHT (2-bit saturating counters) & direct-mapped tagged BTB
  logic [1:0]       bht        [0:ENTRIES-1];
  logic             btb_valid  [0:ENTRIES-1];
  logic [TAG_W-1:0] btb_tag    [0:ENTRIES-1];
  logic [31:0]      btb_target [0:ENTRIES-1];

  // Fetch index & tag
  logic [IDX_W-1:0] f_idx;
  logic [TAG_W-1:0] f_tag;
  logic             f_btb_hit;

  assign f_idx     = fetch_pc[IDX_W+1:2];
  assign f_tag     = fetch_pc[31:IDX_W+2];
  assign f_btb_hit = btb_valid[f_idx] && (btb_tag[f_idx] == f_tag);

  // Update index & tag
  logic [IDX_W-1:0] u_idx;
  logic [TAG_W-1:0] u_tag;
  logic [1:0]       u_bht_next;

  assign u_idx = update_pc[IDX_W+1:2];
  assign u_tag = update_pc[31:IDX_W+2];

  // 2-bit saturating counter next-state logic
  always_comb begin
    if (update_taken) begin
      unique case (bht[u_idx])
        2'b00:   u_bht_next = 2'b01;
        2'b01:   u_bht_next = 2'b10;
        default: u_bht_next = 2'b11;
      endcase
    end else begin
      unique case (bht[u_idx])
        2'b11:   u_bht_next = 2'b10;
        2'b10:   u_bht_next = 2'b01;
        default: u_bht_next = 2'b00;
      endcase
    end
  end

  // Combinational prediction output
  always_comb begin
    if (BP_EN && f_btb_hit && bht[f_idx][1]) begin
      pred_taken  = 1'b1;
      pred_target = btb_target[f_idx];
    end else begin
      pred_taken  = 1'b0;
      pred_target = fetch_pc + 32'd4;
    end
  end

  // Synchronous predictor state update
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 0; i < ENTRIES; i++) begin
        bht[i]        <= 2'b01; // Weakly Not-Taken (2'b01)
        btb_valid[i]  <= 1'b0;
        btb_tag[i]    <= '0;
        btb_target[i] <= 32'd0;
      end
    end else if (BP_EN && update_en) begin
      // On matching tag or unallocated slot, apply 2-bit saturating update.
      // On colliding tag, only overwrite if the new branch resolves taken
      // (protecting hot loop entries from cold not-taken aliasing).
      if (btb_valid[u_idx] && (btb_tag[u_idx] != u_tag)) begin
        if (update_taken) begin
          bht[u_idx]        <= 2'b10; // Weakly Taken for new taken branch
          btb_valid[u_idx]  <= 1'b1;
          btb_tag[u_idx]    <= u_tag;
          btb_target[u_idx] <= update_target;
        end
      end else begin
        bht[u_idx] <= u_bht_next;
        if (update_taken) begin
          btb_valid[u_idx]  <= 1'b1;
          btb_tag[u_idx]    <= u_tag;
          btb_target[u_idx] <= update_target;
        end
      end
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic [1:0]  fetch_pc_lsb_unused, update_pc_lsb_unused;
  logic [31:0] update_target_unused;
  assign fetch_pc_lsb_unused  = fetch_pc[1:0];
  assign update_pc_lsb_unused = update_pc[1:0];
  assign update_target_unused = update_target;
  /* verilator lint_on UNUSEDSIGNAL */

endmodule : branch_predictor
