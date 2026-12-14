# ============================================================
# phase2_exc_branch_shadow.s — Phase 2 Corner-Case Test
# ------------------------------------------------------------
# Verifies precise exception ordering across control-flow edges:
#   Case A: Illegal instruction & ECALL in the fall-through
#           shadow of a taken branch (must NOT trap!).
#   Case B: Misaligned store & illegal instruction in the
#           fall-through shadow of a JAL (must NOT trap or
#           corrupt dmem!).
#   Case C: Misaligned load in the loop target path on loop exit
#           (verifies no trap on static NT now, and also verifies
#           predicted-taken flush once Phase 2 Part 2 adds BHT+BTB).
#   Case D: Older misaligned load in MEM vs. younger taken
#           branch in EX (older exception MUST win and squash
#           the younger branch!).
# ============================================================

    addi x1, x0, 10
    addi x2, x0, 10
    addi x30, x0, 0         # Trap counter (expect 1 total: only Case D)
    sw   x1, 0(x0)          # mem[0] = 10
    sw   x2, 4(x0)          # mem[4] = 10

    # --- Case A: Exceptions in taken-branch fall-through shadow ---
    beq  x1, x2, case_b     # Taken!
    .word 0xffffffff        # In branch shadow -> MUST be squashed, NO trap!
    ecall                   # In branch shadow -> MUST be squashed, NO trap!
    addi x28, x0, 1         # MUST be squashed

    # --- Case B: Misaligned store & illegal in JAL shadow ---
case_b:
    addi x3, x0, 100
    jal  x4, case_c         # Unconditional jump!
    sw   x3, 2(x0)          # In JAL shadow -> MUST be squashed, NO trap!
    .word 0xffffffff        # In JAL shadow -> MUST be squashed, NO trap!

    # --- Case C: Misaligned load in taken-target shadow on loop exit ---
case_c:
    addi x5, x0, 0          # Iter 1 address = 0 (aligned)
    addi x6, x0, 2          # Exit sentinel = 2 (misaligned if loaded!)
    addi x8, x0, 0          # Iteration counter
    j    spec_check

spec_body:
    lw   x7, 0(x5)          # Aligned when x5=0 or 4; MISALIGNED if x5=2!
    addi x8, x8, 1
    addi x9, x0, 1
    beq  x8, x9, set_iter2
    addi x5, x0, 2          # Prepare x5 = 2 for Iter 3 (exit)
    j    spec_check
set_iter2:
    addi x5, x0, 4          # Prepare x5 = 4 for Iter 2 (aligned)
spec_check:
    bne  x5, x6, spec_body  # Taken twice, then NT on x5 == 2

    # Verify Case A, B, C produced ZERO traps so far
    addi x10, x30, 0        # Must be 0

    # --- Case D: Older MEM exception beats younger EX taken branch ---
case_d:
    lw   x11, 2(x0)         # Misaligned LW -> faults in MEM (Trap #1)
    beq  x0, x0, bad_branch # Younger always-taken branch in EX -> MUST be squashed!
    addi x28, x0, 99        # MUST be squashed

bad_branch:
    addi x28, x0, 77        # MUST NEVER execute!
    ebreak

finish:
    lw   x12, 0(x0)         # Confirm mem[0] still 10
    sw   x30, 8(x0)         # mem[8] = 1 (exactly 1 trap from Case D)
    ebreak

# ============================================================
# Trap Handler at TRAP_VECTOR = 0x100
# ============================================================
    .org 0x100
trap_handler:
    addi x30, x30, 1        # Expect x30 == 1 (only Case D)
    j    finish
