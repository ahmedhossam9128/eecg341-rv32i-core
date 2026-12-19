# ============================================================
# phase3_spatial.s — Phase 3 Locality Trace: Spatial Locality
# ------------------------------------------------------------
# Streams sequentially across 16 contiguous words (64 bytes =
# 4 cache lines of 16 bytes each):
#   Pass 1: Store 1..16 sequentially -> 4 cold misses + 12 hits (75% spatial)
#   Pass 2: Load & sum all 16 words  -> 16 hits (100%)
#   Pass 3: Load & sum again         -> 16 hits (100%)
# Total D-cache accesses: 48 (4 misses, 44 hits -> 91.67% hit rate).
# Expected final sum in x6 = 2 * (16*17/2) = 272 (0x110).
# ============================================================
    addi x1, x0, 0          # base ptr = 0x000
    addi x2, x0, 1          # val = 1
    addi x3, x0, 64         # end ptr = 64 bytes (16 words)

init_loop:
    sw   x2, 0(x1)          # sequential store (4 words per 16B cache line)
    addi x1, x1, 4
    addi x2, x2, 1
    bne  x1, x3, init_loop

    addi x6, x0, 0          # total sum = 0
    addi x7, x0, 2          # outer passes = 2

outer_pass:
    addi x1, x0, 0          # ptr = 0
sum_loop:
    lw   x5, 0(x1)          # sequential load (spatial hits within each line)
    add  x6, x6, x5
    addi x1, x1, 4
    bne  x1, x3, sum_loop

    addi x7, x7, -1
    bne  x7, x0, outer_pass

    sw   x6, 0(x0)          # store final sum (272) into cached line 0 (hit)
    ebreak
