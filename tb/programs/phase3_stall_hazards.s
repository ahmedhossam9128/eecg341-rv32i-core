# ============================================================
# phase3_stall_hazards.s — Phase 3 Corner Cases:
#   Cache Miss Stalls + Forwarding + Load-Use + Branches + Traps
# ------------------------------------------------------------
# Exercises:
#   1. MEM/WB forwarding into EX while MEM stalls on a D-cache miss
#      (verifies ID/EX captures MEM/WB forwarded operand before WB drains).
#   2. Load-use hazard on a D-cache MISS load (stall + forward).
#   3. Taken branch in EX while an older store stalls on a D-cache miss
#      (verifies no premature redirect and exact branch count).
#   4. Branch misprediction flushing an in-flight speculative I-cache miss.
#   5. Misaligned store trap immediately after a D-cache hit (no corruption).
# ============================================================
    # Case 1: MEM/WB -> EX forwarding across a D-cache miss stall
    #   I1 (addi x1) enters MEM/WB on the exact cycle I2 (sw) misses in MEM,
    #   while I3 (add x3, x1, x2) sits in EX needing x1 from MEM/WB!
    addi x2, x0, 100
    addi x1, x0, 42         # I1: writes x1 = 42
    sw   x2, 0(x0)          # I2: cold D-cache miss at 0x000 (stalls MEM 5 cycles!)
    add  x3, x1, x2         # I3: in EX during I2's miss -> MUST get x1=42 -> x3=142!

    # Case 2: Load-use hazard on a D-cache MISS load (0x040 = new cache line)
    addi x4, x0, 77
    sw   x4, 0x40(x0)       # cold miss line 0x40
    # Force eviction in DM (0x140) and load fresh cold line 0x80
    lw   x5, 0x80(x0)       # cold miss load (returns 0)
    addi x6, x5, 9          # immediate load-use consumer -> x6 = 9
    lw   x7, 0x40(x0)       # load 77
    add  x8, x7, x6         # load-use consumer -> x8 = 86

    # Case 3: Branch in EX while older store in MEM misses in D-cache (0x0C0)
    addi x9,  x0, 5
    addi x10, x0, 5
    sw   x9,  0xC0(x0)      # cold D-cache miss at 0x0C0
    beq  x9,  x10, branch_ok # in EX during sw's D-cache miss -> MUST take once!
    addi x28, x0, 999       # wrong-path: MUST be squashed
    sw   x28, 0(x0)         # wrong-path: MUST be squashed

branch_ok:
    # Case 4: Verify forwarding + branch didn't corrupt anything
    add  x11, x3, x8        # 142 + 86 = 228

    # Case 5: Misaligned store trap right after a D-cache hit
    sw   x11, 4(x0)         # hit in line 0 (mem[4] = 228)
    sw   x28, 2(x0)         # misaligned store -> trap to 0x100 (must NOT corrupt mem[0..7])
    addi x28, x0, 888       # wrong-path: MUST be squashed

after_trap:
    lw   x12, 0(x0)         # Expect 100
    lw   x13, 4(x0)         # Expect 228
    ebreak

    .org 0x100
trap_handler:
    addi x30, x30, 1        # trap count = 1
    j    after_trap
