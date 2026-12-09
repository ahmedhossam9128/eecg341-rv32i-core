# ============================================================
# phase1_exmem_fwd.s — Phase 1 Directed Test: EX/MEM Forwarding
# ------------------------------------------------------------
# Exercises EX/MEM forwarding (fwd_a_sel / fwd_b_sel = 2'b01):
#   - Back-to-back ALU -> ALU (rs1 and rs2)
#   - Back-to-back ALU -> SW store data (rs2)
#   - Back-to-back ALU -> SW base address (rs1)
#   - Back-to-back ALU -> JALR target (rs1)
# ============================================================

    addi  x1, x0, 10        # x1 = 10
    addi  x2, x1, 5         # EX/MEM fwd on rs1 (x1) -> x2 = 15
    addi  x3, x0, 3         # x3 = 3
    sub   x4, x2, x3        # EX/MEM fwd on rs2 (x3), MEM/WB on rs1 (x2) -> x4 = 12
    add   x5, x4, x1        # EX/MEM fwd on rs1 (x4) -> x5 = 22
    sw    x5, 0(x0)         # EX/MEM fwd on store data (x5) -> mem[0] = 22
    addi  x6, x0, 4         # x6 = 4
    sw    x5, 0(x6)         # EX/MEM fwd on base addr (x6) -> mem[4] = 22

    # Back-to-back AUIPC -> ADDI -> JALR target forwarding
    auipc x7, 0             # x7 = PC
    addi  x7, x7, 16        # EX/MEM fwd on rs1 (x7) -> x7 = PC_auipc + 16 (ebreak)
    jalr  x8, 0(x7)         # EX/MEM fwd on rs1 (x7) -> jump to ebreak, x8 = PC+4
    addi  x9, x0, 99        # Should be flushed (must NOT retire)
    ebreak
