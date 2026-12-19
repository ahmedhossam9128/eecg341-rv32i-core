# ============================================================
# phase3_conflict.s — Phase 3 Trace: Conflict Misses (DM vs 2-Way)
# ------------------------------------------------------------
# For NUM_SETS=16, BLOCK_SIZE=16 (set stride = 256B = 0x100):
#   addr A = 0x000 (set 0, tag 0)
#   addr B = 0x100 (set 0, tag 1)
# Both map to set 0! Inside the 12-iteration loop, we alternate
# A -> B -> A -> B (lw A, lw B, sw A, sw B):
#   - Direct-mapped (ASSOC=1): every access evicts the other line
#     -> severe conflict thrashing + dirty writebacks + high CPI!
#   - 2-way (ASSOC=2): A stays in way 0 and B stays in way 1
#     -> only 2 cold misses total, 0 writebacks, ~96% hit rate!
# ============================================================
    addi x1, x0, 0x000      # addr A = 0x000 (set 0, tag 0)
    addi x2, x0, 0x100      # addr B = 0x100 (set 0, tag 1)

    addi x3, x0, 10
    addi x4, x0, 3
    sw   x3, 0(x1)          # mem[0x000] = 10 (cold miss)
    sw   x4, 0(x2)          # mem[0x100] = 3  (cold miss; evicts A in DM!)

    addi x10, x0, 12        # 12 iterations
conflict_loop:
    lw   x5, 0(x1)          # load A  (DM miss+WB, 2-way hit)
    lw   x6, 0(x2)          # load B  (DM miss,    2-way hit)
    add  x5, x5, x6         # A_new = A + B
    addi x6, x6, 1          # B_new = B + 1
    sw   x5, 0(x1)          # store A (DM miss,    2-way hit)
    sw   x6, 0(x2)          # store B (DM miss+WB, 2-way hit)
    addi x10, x10, -1
    bne  x10, x0, conflict_loop

    lw   x11, 0(x1)         # verify final A
    lw   x12, 0(x2)         # verify final B
    ebreak
