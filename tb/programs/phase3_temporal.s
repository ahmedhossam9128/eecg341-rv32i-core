# ============================================================
# phase3_temporal.s — Phase 3 Locality Trace: Temporal Locality
# ------------------------------------------------------------
# Repeatedly accesses a small hot working set (3 words across
# 2 cache lines: 0x00, 0x04, 0x10) inside a 16-iteration loop.
# Demonstrates high temporal reuse in both I-Cache and D-Cache
# (~97% D-cache hit rate, ~95%+ I-cache hit rate).
# ============================================================
    addi x1, x0, 1
    addi x2, x0, 2
    addi x3, x0, 3
    sw   x1, 0(x0)          # cold miss (line 0)
    sw   x2, 4(x0)          # spatial hit (line 0)
    sw   x3, 16(x0)         # cold miss (line 1)

    addi x10, x0, 16        # loop iterations = 16
hot_loop:
    lw   x4, 0(x0)          # temporal hit (line 0)
    lw   x5, 4(x0)          # temporal hit (line 0)
    lw   x6, 16(x0)         # temporal hit (line 1)
    add  x4, x4, x5
    addi x6, x6, 1
    sw   x4, 0(x0)          # write hit (line 0)
    sw   x6, 16(x0)         # write hit (line 1)
    addi x10, x10, -1
    bne  x10, x0, hot_loop

    lw   x11, 0(x0)         # final check: 1 + 16*2 = 33
    lw   x12, 16(x0)        # final check: 3 + 16 = 19
    ebreak
