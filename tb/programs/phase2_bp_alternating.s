# ============================================================
# phase2_bp_alternating.s — Phase 2 (Part 2) Alternating Pattern
# ------------------------------------------------------------
# Runs 12 iterations where an inner BEQ alternates T, NT, T, NT...
# (using i & 1) alongside a predictable backward loop branch.
# Exercises:
#   - 2-bit counter resistance to single-outcome flips
#   - Always-NT branch never falsely predicted taken
#   - Zero wrong-path retirements across frequent flushes
# ============================================================
    addi x1, x0, 0          # i = 0
    addi x2, x0, 12         # limit = 12
    addi x3, x0, 0          # even_sum = 0
    addi x4, x0, 0          # odd_cnt  = 0
    addi x5, x0, 1          # mask = 1
loop:
    and  x6, x1, x5         # parity = i & 1
    beq  x6, x0, is_even    # alternates: T, NT, T, NT, ...
    addi x4, x4, 1          # odd path
    beq  x0, x5, never_hit  # always NT (0 != 1)
    jal  x0, step_next
is_even:
    add  x3, x3, x1         # even path: 0+2+4+6+8+10 = 30
step_next:
    addi x1, x1, 1          # i++
    bne  x1, x2, loop       # 11x T, 1x NT
    sw   x3, 8(x0)          # mem[8]  = 30 (0x1E)
    sw   x4, 12(x0)         # mem[12] = 6
    ebreak
never_hit:
    addi x31, x0, -1        # MUST NEVER retire
    ebreak
