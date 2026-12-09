# ============================================================
# phase1_x0_guard.s — Phase 1 Directed Test: x0 Protection
# ------------------------------------------------------------
# Verifies that writes to x0 never trigger forwarding and loads
# into x0 never trigger load-use stalls or forwarding.
# ============================================================

    addi x0, x0, 42         # Must NOT write or forward 42
    addi x1, x0, 5          # Reads x0 immediately -> must be 0 + 5 = 5
    sw   x1, 0(x0)          # mem[0] = 5
    nop
    nop
    nop

    lw   x0, 0(x0)          # Load into x0: must NOT stall or forward 5
    add  x2, x0, x1         # Reads x0 immediately -> must be 0 + 5 = 5
    addi x3, x0, 12         # Reads x0 -> 12
    lw   x0, 0(x0)          # Load into x0 again
    sub  x4, x3, x0         # Reads x0 on rs2 immediately -> 12 - 0 = 12

    ebreak
