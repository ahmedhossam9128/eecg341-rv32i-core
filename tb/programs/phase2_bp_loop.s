# ============================================================
# phase2_bp_loop.s — Phase 2 (Part 2) Tight Loop Benchmark
# ------------------------------------------------------------
# Sums 1..20 (= 210) in x3 using a 20-iteration BNE loop.
# Exercises:
#   - 2-bit BHT warm-up (01 -> 10 -> 11) and steady-state ST
#   - BTB hit redirecting IF with 0 taken-branch penalty
#   - Static NT (19/20 = 95% mispred) vs. Dynamic (2/20 = 10%)
# ============================================================
    addi x1, x0, 1          # i = 1
    addi x2, x0, 21         # limit = 21
    addi x3, x0, 0          # sum = 0
loop:
    add  x3, x3, x1         # sum += i
    addi x1, x1, 1          # i++
    bne  x1, x2, loop       # 19x Taken, 1x Not-Taken
    sw   x3, 0(x0)          # mem[0] = 210 (0xD2)
    ebreak
