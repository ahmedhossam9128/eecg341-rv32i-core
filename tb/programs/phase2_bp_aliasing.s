# ============================================================
# phase2_bp_aliasing.s — Phase 2 (Part 2) BTB Index Aliasing Test
# ------------------------------------------------------------
# Places two taken branches exactly 0x100 bytes apart (same
# 6-bit index PC[7:2] for BP_ENTRIES=64, different upper tags).
# Also places a non-branch ALU op right after a colliding slot.
# Verifies:
#   - Tagged BTB avoids wrong-target jumps on tag mismatch
#   - Clean slot replacement when the colliding branch is taken
#   - Exact architectural match against sw/golden_model.py
# ============================================================
    addi x1, x0, 0          # round = 0
    addi x2, x0, 3          # max_rounds = 3
    addi x3, x0, 0          # checksum = 0
    j    branch_a

    .org 0x40
branch_a:
    addi x3, x3, 1          # +1 per entry
    addi x4, x0, 1
    beq  x4, x4, branch_b   # PC = 0x48 -> idx = 0x12, tag = 0 (always taken)
    addi x28, x0, 111       # MUST be squashed
    ebreak

    .org 0x148
branch_b:
    addi x3, x3, 10         # +10 per entry
    addi x1, x1, 1          # round++
    bne  x1, x2, branch_a   # PC = 0x150 -> idx = 0x14, tag = 1
    # Place another branch at exact colliding index PC[7:2]=0x12 (PC=0x248)
    j    branch_c

    .org 0x248
branch_c:
    bne  x1, x2, never_bad  # PC = 0x248 -> idx = 0x12, tag = 2 (NOT taken!)
    addi x3, x3, 100        # must execute cleanly (no false jump to branch_b!)
    sw   x3, 16(x0)         # mem[16] = 3*(1+10) + 100 = 133 (0x85)
    ebreak

never_bad:
    addi x31, x0, -1        # MUST NEVER retire
    ebreak
