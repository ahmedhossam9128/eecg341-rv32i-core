# ============================================================
# phase3_subword_wb.s — Phase 3 Test: Sub-Word Ops, Dirty WB & LRU
# ------------------------------------------------------------
# 1. Exercises SB/SH/SW merging and LB/LBU/LH/LHU/LW sign/zero
#    extension on both cache misses and cache hits.
# 2. Writes dirty data to 3 lines that all map to set 0:
#      A = 0x000 (set 0, tag 0)
#      B = 0x100 (set 0, tag 1)
#      C = 0x200 (set 0, tag 2)
#    Touches A before loading C so 2-way LRU evicts dirty B (writing
#    it back to dmem), then reads back A, B, and C to verify full
#    data integrity after dirty write-backs and refills!
# ============================================================
    addi x1, x0, 0x000      # A = set 0, tag 0
    addi x2, x0, 0x100      # B = set 0, tag 1
    addi x3, x0, 0x200      # C = set 0, tag 2

    # --- Sub-word stores into line A (0x000..0x007) ---
    li   x4, 0x11223344
    sw   x4, 0(x1)          # A[0] = 0x11223344 (cold miss, dirty)
    addi x5, x0, 0x8F       # negative signed byte (-113)
    sb   x5, 1(x1)          # A[0] -> 0x11228F44 (write hit, byte 1)
    addi x6, x0, 0xAA
    sb   x6, 3(x1)          # A[0] -> 0xAA228F44 (write hit, byte 3)
    li   x7, 0x0000BEEF
    sh   x7, 6(x1)          # A[1] -> 0xBEEF0000 (write hit, upper half)

    # Verify sub-word loads directly from cache (hits)
    lb   x8,  1(x1)         # 0xFFFFFF8F
    lbu  x9,  1(x1)         # 0x0000008F
    lh   x10, 6(x1)         # 0xFFFFBEEF
    lhu  x11, 6(x1)         # 0x0000BEEF
    lw   x12, 0(x1)         # 0xAA228F44

    # --- Write dirty data to line B (0x100) ---
    li   x13, 0xCAFEBABE
    sw   x13, 0(x2)         # B[0] = 0xCAFEBABE (way 1 in 2-way, evicts A in DM)
    addi x14, x0, 0x5A
    sb   x14, 2(x2)         # B[0] -> 0xCA5ABABE (dirty)

    # Touch A so A is MRU and B is LRU in 2-way cache
    lw   x15, 0(x1)         # 0xAA228F44 (hit in 2-way; refills A in DM)

    # --- Access line C (0x200) -> forces dirty eviction of B in 2-way! ---
    li   x16, 0x55667788
    sw   x16, 0(x3)         # C[0] = 0x55667788 (triggers dirty WB!)
    li   x17, 0x00001234
    sh   x17, 0(x3)         # C[0] -> 0x55661234

    # --- Reload all 3 lines (forcing further dirty WBs & refills) ---
    lw   x18, 0(x2)         # Expect 0xCA5ABABE (proves B's dirty WB succeeded!)
    lw   x19, 0(x1)         # Expect 0xAA228F44 (proves A's dirty WB succeeded!)
    lw   x20, 4(x1)         # Expect 0xBEEF0000 (word 1 of A preserved!)
    lw   x21, 0(x3)         # Expect 0x55661234 (proves C's dirty WB succeeded!)
    lb   x22, 2(x2)         # Expect 0x0000005A
    lh   x23, 0(x3)         # Expect 0x00001234
    ebreak
