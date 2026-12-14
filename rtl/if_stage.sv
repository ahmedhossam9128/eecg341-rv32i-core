// ============================================================
// if_stage.sv — Program counter + instruction fetch.
//
// Phase 2: Supports priority-ordered PC redirects:
//   1. Trap handler redirect (MEM stage, highest priority)
//   2. Branch/jump misprediction redirect (EX stage)
//   3. Stall hold (hazard_unit)
//   4. Branch predictor next-PC (pred_taken ? pred_target : PC+4)
// ============================================================
module if_stage (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        stall,              // Hold PC (from hazard_unit)
    input  logic        pc_sel_trap,        // 1 = redirect PC to trap handler (from MEM)
    input  logic [31:0] pc_trap_target,
    input  logic        pc_sel_redirect,    // 1 = redirect PC on mispredict/jump (from EX)
    input  logic [31:0] pc_redirect_target,
    input  logic        pred_taken,         // 1 = branch predictor predicts taken
    input  logic [31:0] pred_target,
    output logic [31:0] pc_out,
    output logic [31:0] instr_out
);

  logic [31:0] pc_q, pc_d;
  logic [31:0] instr;

  imem #(.DEPTH(4096)) imem_inst (
      .addr (pc_q),
      .rdata(instr)
  );

  always_comb begin
    if (pc_sel_trap)          pc_d = pc_trap_target;
    else if (pc_sel_redirect) pc_d = pc_redirect_target;
    else if (pred_taken)      pc_d = pred_target;
    else                      pc_d = pc_q + 32'd4;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)               pc_q <= 32'd0;
    else if (pc_sel_trap)     pc_q <= pc_trap_target;     // Trap overrides everything
    else if (pc_sel_redirect) pc_q <= pc_redirect_target; // EX redirect overrides stall
    else if (!stall)          pc_q <= pc_d;
  end

  assign pc_out    = pc_q;
  assign instr_out = instr;

endmodule : if_stage
