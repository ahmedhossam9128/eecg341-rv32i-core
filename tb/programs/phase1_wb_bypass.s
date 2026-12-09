# ============================================================
# phase1_wb_bypass.s — Phase 1 Directed Test: WB-to-ID & Mixed
# ------------------------------------------------------------
# Exercises 3-cycle WB-to-ID register-file bypass combined with
# EX/MEM forwarding, MEM/WB forwarding, and load-use stalling.
# ============================================================

    addi x1, x0, 11         # Cycle 0: x1 = 11
    addi x2, x0, 22         # Cycle 1: x2 = 22
    addi x3, x0, 33         # Cycle 2: x3 = 33
    add  x4, x1, x2         # Cycle 3: x1 via WB-to-ID bypass, x2 via MEM/WB fwd -> 33
    sw   x4, 0(x0)          # EX/MEM fwd on x4 -> mem[0] = 33
    lw   x5, 0(x0)          # x5 = 33
    xor  x6, x5, x3         # Load-use stall + MEM/WB fwd on x5 -> 33 ^ 33 = 0
    addi x6, x6, 7          # EX/MEM fwd on x6 -> x6 = 7
    sw   x6, 4(x0)          # EX/MEM fwd on x6 -> mem[4] = 7

    ebreak
