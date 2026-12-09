# ============================================================
# phase1_memwb_prio.s — Phase 1 Directed Test: MEM/WB & Priority
# ------------------------------------------------------------
# Exercises:
#   - EX/MEM (2'b01) priority over MEM/WB (2'b10) when both
#     stages write to the same destination register.
#   - Pure MEM/WB forwarding (1-instruction gap).
# ============================================================

    # Both EX/MEM and MEM/WB write x1; newer value (25) must win
    addi x1, x0, 10         # older write to x1 (will be in MEM/WB)
    addi x1, x0, 25         # newer write to x1 (will be in EX/MEM)
    add  x2, x1, x1         # must forward 25 from EX/MEM -> x2 = 50

    # Pure MEM/WB forwarding (1-cycle gap)
    addi x3, x0, 7          # x3 = 7
    nop
    addi x4, x3, 3          # MEM/WB fwd on rs1 (x3) -> x4 = 10
    nop
    sub  x5, x2, x4         # MEM/WB fwd on rs2 (x4) -> x5 = 40

    ebreak
