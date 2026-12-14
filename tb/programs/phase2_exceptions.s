# ============================================================
# phase2_exceptions.s — Phase 2 Directed Test: Precise Exceptions
# ------------------------------------------------------------
# Tests all Phase 2 precise exceptions with handler at 0x100:
#   1. ECALL (mcause=11)
#   2. Illegal instruction opcode (mcause=2)
#   3. Illegal branch funct3 (mcause=2)
#   4. Misaligned word load LW (mcause=4)
#   5. Misaligned halfword load LH (mcause=4)
#   6. Misaligned word store SW (mcause=6) — verifies dmem intact
#   7. Misaligned halfword store SH (mcause=6) — verifies dmem intact
#   8. Misaligned instruction fetch via JALR (mcause=0)
#
# In every case, older instructions must retire cleanly while
# faulting and younger in-flight instructions must be squashed.
# ============================================================

    # Initialize memory sentinel and trap counter
    li   x1, 0x12345678
    sw   x1, 0(x0)          # mem[0..3] = 0x12345678
    sw   x1, 4(x0)          # mem[4..7] = 0x12345678
    addi x30, x0, 0         # x30 = traps handled so far

    # --- Test 1: ECALL ---
test1_ecall:
    addi x2, x0, 11         # Older instruction: MUST retire
    ecall                   # Trap #1 -> 0x100
    addi x28, x0, 1         # Younger: MUST be squashed
    sw   x28, 16(x0)        # Younger: MUST be squashed

    # --- Test 2: Illegal opcode (0xFFFFFFFF) ---
test2_illegal:
    addi x3, x0, 22         # Older: MUST retire
    .word 0xffffffff        # Trap #2 -> 0x100
    addi x28, x0, 2         # Younger: MUST be squashed
    sw   x28, 16(x0)        # Younger: MUST be squashed

    # --- Test 3: Illegal branch funct3 (opcode=1100011, funct3=010) ---
test3_ill_branch:
    addi x4, x0, 33         # Older: MUST retire
    .word 0x00002063        # Trap #3 -> 0x100
    addi x28, x0, 3         # Younger: MUST be squashed

    # --- Test 4: Misaligned LW (addr = 2) ---
test4_misaligned_lw:
    addi x5, x0, 44         # Initial value of x5 (must NOT be overwritten)
    lw   x5, 2(x0)          # Trap #4 -> 0x100
    addi x28, x0, 4         # Younger: MUST be squashed

    # --- Test 5: Misaligned LH (addr = 1) ---
test5_misaligned_lh:
    addi x6, x0, 55         # Initial value of x6 (must NOT be overwritten)
    lh   x6, 1(x0)          # Trap #5 -> 0x100
    addi x28, x0, 5         # Younger: MUST be squashed

    # --- Test 6: Misaligned SW (addr = 2) ---
test6_misaligned_sw:
    addi x7, x0, -1         # Data that must NOT corrupt mem[0..7]
    sw   x7, 2(x0)          # Trap #6 -> 0x100
    addi x28, x0, 6         # Younger: MUST be squashed

    # --- Test 7: Misaligned SH (addr = 3) ---
test7_misaligned_sh:
    addi x8, x0, -1
    sh   x8, 3(x0)          # Trap #7 -> 0x100
    addi x28, x0, 7         # Younger: MUST be squashed

    # --- Test 8: Misaligned instruction fetch (JALR to 0x00000082) ---
test8_misaligned_if:
    addi x9, x0, 0x82
    jalr x10, 0(x9)         # JALR commits x10=PC+4, next fetch at 0x82 traps (#8)
    addi x28, x0, 8         # Squashed by JALR

done:
    # Verify dmem[0] and dmem[4] were NEVER corrupted by misaligned stores
    lw   x11, 0(x0)         # Expect 0x12345678
    lw   x12, 4(x0)         # Expect 0x12345678
    # Verify x5 and x6 were NOT modified by misaligned loads
    add  x13, x5, x6        # Expect 44 + 55 = 99
    sw   x30, 8(x0)         # mem[8] = 8 (total traps handled)
    ebreak

# ============================================================
# Trap Handler at TRAP_VECTOR = 0x100
# Increments trap counter x30 and dispatches to next test case
# ============================================================
    .org 0x100
trap_handler:
    addi x30, x30, 1        # Increment trap count
    addi x29, x0, 1
    beq  x30, x29, test2_illegal
    addi x29, x0, 2
    beq  x30, x29, test3_ill_branch
    addi x29, x0, 3
    beq  x30, x29, test4_misaligned_lw
    addi x29, x0, 4
    beq  x30, x29, test5_misaligned_lh
    addi x29, x0, 5
    beq  x30, x29, test6_misaligned_sw
    addi x29, x0, 6
    beq  x30, x29, test7_misaligned_sh
    addi x29, x0, 7
    beq  x30, x29, test8_misaligned_if
    j    done
