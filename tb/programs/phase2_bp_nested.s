# ============================================================
# phase2_bp_nested.s — Phase 2 (Part 2) Nested Loop Benchmark
# ------------------------------------------------------------
# Computes outer (4) * sum(1..5) = 4 * 15 = 60 in x5.
# Exercises:
#   - 2-bit saturating-counter hysteresis on inner loop exit
#     (ST 11 -> WT 10 keeps predicting Taken on next re-entry)
#   - Distinct BHT/BTB entries for inner and outer branches
# ============================================================
    addi x1, x0, 0          # outer = 0
    addi x2, x0, 4          # outer_limit = 4
    addi x5, x0, 0          # total = 0
outer_loop:
    addi x3, x0, 1          # inner = 1
    addi x4, x0, 6          # inner_limit = 6
inner_loop:
    add  x5, x5, x3         # total += inner
    addi x3, x3, 1          # inner++
    bne  x3, x4, inner_loop # 4x T, 1x NT per outer iter (20 total)
    addi x1, x1, 1          # outer++
    bne  x1, x2, outer_loop # 3x T, 1x NT (4 total)
    sw   x5, 4(x0)          # mem[4] = 60 (0x3C)
    ebreak
