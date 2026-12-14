# ============================================================
# phase2_all_branches.s — Phase 2 Directed Test: All RV32I Branches
# ------------------------------------------------------------
# Exercises all 6 RV32I conditional branch instructions:
#   BEQ, BNE, BLT, BGE, BLTU, BGEU
# in both taken and not-taken directions, including:
#   - Signed vs. unsigned comparisons (-1 vs +1)
#   - EX/MEM forwarding into branch comparator
#   - Load-use stall + MEM/WB forwarding into branch comparator
#   - Squashing wrong-path instructions in the branch shadow
# ============================================================

    addi x1, x0, 5          # x1 =  5
    addi x2, x0, 5          # x2 =  5
    addi x3, x0, -1         # x3 = -1 (0xFFFFFFFF unsigned)
    addi x4, x0, 1          # x4 =  1
    addi x10, x0, 0         # x10 = pass bitmask

    # 1. BEQ taken (5 == 5)
    beq  x1, x2, beq_ok
    addi x28, x0, 1         # MUST be squashed
    addi x29, x0, 1         # MUST be squashed
beq_ok:
    ori  x10, x10, 1

    # 2. BEQ not-taken (5 != 1)
    beq  x1, x4, fail
    ori  x10, x10, 2

    # 3. BNE taken (5 != 1)
    bne  x1, x4, bne_ok
    addi x28, x0, 2         # MUST be squashed
bne_ok:
    ori  x10, x10, 4

    # 4. BNE not-taken (5 == 5)
    bne  x1, x2, fail
    ori  x10, x10, 8

    # 5. BLT signed taken (-1 < +1)
    blt  x3, x4, blt_ok
    addi x28, x0, 3         # MUST be squashed
blt_ok:
    ori  x10, x10, 16

    # 6. BLT signed not-taken (+1 < -1 is false; 5 < 5 is false)
    blt  x4, x3, fail
    blt  x1, x2, fail
    ori  x10, x10, 32

    # 7. BGE signed taken (+1 >= -1 and 5 >= 5)
    bge  x4, x3, bge_ok1
    addi x28, x0, 4         # MUST be squashed
bge_ok1:
    bge  x1, x2, bge_ok2
    addi x28, x0, 5         # MUST be squashed
bge_ok2:
    ori  x10, x10, 64

    # 8. BGE signed not-taken (-1 >= +1 is false)
    bge  x3, x4, fail
    ori  x10, x10, 128

    # 9. BLTU unsigned taken (+1 < 0xFFFFFFFF)
    bltu x4, x3, bltu_ok
    addi x28, x0, 6         # MUST be squashed
bltu_ok:
    ori  x10, x10, 256

    # 10. BLTU unsigned not-taken (0xFFFFFFFF < +1 is false)
    bltu x3, x4, fail
    ori  x10, x10, 512

    # 11. BGEU unsigned taken (0xFFFFFFFF >= +1)
    bgeu x3, x4, bgeu_ok
    addi x28, x0, 7         # MUST be squashed
bgeu_ok:
    ori  x10, x10, 1024

    # 12. BGEU unsigned not-taken (+1 >= 0xFFFFFFFF is false)
    bgeu x4, x3, fail

    # 13. Branch after ALU (EX/MEM forwarding) & after LW (load-use stall)
    addi x11, x0, 42
    sw   x11, 0(x0)         # mem[0] = 42
    addi x12, x0, 42
    beq  x11, x12, fwd_ok   # EX/MEM forwarding on rs2 (x12)
    addi x28, x0, 8         # MUST be squashed
fwd_ok:
    lw   x13, 0(x0)         # load x13 = 42
    beq  x13, x12, lu_ok    # load-use stall + MEM/WB fwd on rs1 (x13)
    addi x28, x0, 9         # MUST be squashed
lu_ok:
    sw   x10, 4(x0)         # mem[4] = 0x7FF (2047)
    ebreak

fail:
    addi x31, x0, -1        # Failure marker (must never retire)
    ebreak
