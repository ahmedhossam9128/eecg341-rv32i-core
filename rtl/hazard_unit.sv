// ============================================================
// hazard_unit.sv — Phase 1 Forwarding & Load-Use Hazard Unit
// ------------------------------------------------------------
//   1. FORWARDING (fwd_a_sel, fwd_b_sel):
//      Compare idex_rs1_addr / idex_rs2_addr against:
//        - exmem_rd_addr (when exmem_reg_write && exmem_rd_addr != 0) -> 2'b01
//        - memwb_rd_addr (when memwb_reg_write && memwb_rd_addr != 0) -> 2'b10
//      EX/MEM (2'b01) takes priority over MEM/WB (2'b10).
//
//   2. LOAD-USE STALL (stall_if, stall_id, bubble_ex):
//      When idex_mem_read && (idex_rd_addr != 0) &&
//           (idex_rd_addr == id_rs1_addr || idex_rd_addr == id_rs2_addr):
//      Assert stall_if = 1, stall_id = 1, bubble_ex = 1 for 1 cycle.
// ============================================================
module hazard_unit import rv32i_pkg::*; (
    input  logic [4:0] id_rs1_addr,
    input  logic [4:0] id_rs2_addr,

    input  logic [4:0] idex_rs1_addr,
    input  logic [4:0] idex_rs2_addr,
    input  logic [4:0] idex_rd_addr,
    input  logic       idex_mem_read,

    input  logic [4:0] exmem_rd_addr,
    input  logic       exmem_reg_write,

    input  logic [4:0] memwb_rd_addr,
    input  logic       memwb_reg_write,

    output logic [1:0] fwd_a_sel,
    output logic [1:0] fwd_b_sel,
    output logic       stall_if,
    output logic       stall_id,
    output logic       bubble_ex
);

  // Resolve forwarding source for one EX-stage operand; EX/MEM beats MEM/WB.
  function automatic logic [1:0] calc_fwd(
      input logic [4:0] rs_addr,
      input logic [4:0] exmem_rd,
      input logic       exmem_we,
      input logic [4:0] memwb_rd,
      input logic       memwb_we
  );
    if (exmem_we && (exmem_rd != 5'd0) && (exmem_rd == rs_addr))
      return 2'b01;
    else if (memwb_we && (memwb_rd != 5'd0) && (memwb_rd == rs_addr))
      return 2'b10;
    else
      return 2'b00;
  endfunction

  logic load_use_hazard;

  always_comb begin
    fwd_a_sel = calc_fwd(idex_rs1_addr, exmem_rd_addr, exmem_reg_write,
                         memwb_rd_addr, memwb_reg_write);
    fwd_b_sel = calc_fwd(idex_rs2_addr, exmem_rd_addr, exmem_reg_write,
                         memwb_rd_addr, memwb_reg_write);

    load_use_hazard = idex_mem_read &&
                      (idex_rd_addr != 5'd0) &&
                      ((idex_rd_addr == id_rs1_addr) || (idex_rd_addr == id_rs2_addr));

    stall_if  = load_use_hazard;
    stall_id  = load_use_hazard;
    bubble_ex = load_use_hazard;
  end

endmodule : hazard_unit
