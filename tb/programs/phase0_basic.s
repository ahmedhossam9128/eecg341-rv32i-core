# ============================================================
# phase0_basic.s — Phase 0 Baseline Hazard-Free Smoke Test
# ------------------------------------------------------------
# Exercises ALU ops (ADD, SUB, AND, OR, XOR, SLL, SRL, SRA),
# LUI, AUIPC, and non-dependent SW/LW instructions on the
# unmodified starter pipeline.
#
# Every producer -> consumer pair is spaced by at least 3 NOPs
# so no EX/MEM forwarding, MEM/WB forwarding, or load-use
# stalling is required.
# ============================================================

    # --- 1. Initialize base registers with ADDI ---
    addi x1, x0, 12         # x1 = 12 (0x0000000c)
    addi x2, x0, 5          # x2 = 5  (0x00000005)
    addi x3, x0, -16        # x3 = -16 (0xfffffff0) for arithmetic shift test
    nop

    # --- 2. R-type ALU ops (x1, x2 ready by now) ---
    add  x4, x1, x2         # x4 = 12 + 5 = 17 (0x11)
    sub  x5, x1, x2         # x5 = 12 - 5 = 7  (0x07)
    and  x6, x1, x2         # x6 = 12 & 5 = 4  (0x04)
    or   x7, x1, x2         # x7 = 12 | 5 = 13 (0x0d)
    xor  x8, x1, x2         # x8 = 12 ^ 5 = 9  (0x09)

    # --- 3. Shift ops (R-type & I-type) ---
    sll  x9,  x2, x2        # x9  = 5 << 5 = 160 (0xa0)
    srl  x10, x1, x2        # x10 = 12 >> 5 = 0
    sra  x11, x3, x2        # x11 = -16 >>> 5 = -1 (0xffffffff)
    slli x12, x2, 2         # x12 = 5 << 2 = 20 (0x14)
    srli x13, x1, 1         # x13 = 12 >> 1 = 6
    srai x14, x3, 2         # x14 = -16 >>> 2 = -4 (0xfffffffc)

    # --- 4. Upper immediates: LUI & AUIPC ---
    lui   x15, 0x12345000   # x15 = 0x12345000 (asm.py expects full 32-bit hex for 0x...)
    auipc x16, 0x00001000   # x16 = PC + 0x1000
    nop
    nop
    nop

    # --- 5. Non-dependent SW / LW ---
    sw   x4, 0(x0)          # mem[0] = 17 (0x11) (x4 written >3 cycles ago)
    sw   x15, 4(x0)         # mem[4] = 0x12345000 (x15 written 4 cycles ago)
    nop
    nop
    nop

    lw   x17, 0(x0)         # x17 = 17 (0x11)
    lw   x18, 4(x0)         # x18 = 0x12345000
    nop
    nop
    nop

    # --- 6. Consume loaded values after 3-NOP spacing ---
    add  x19, x17, x5       # x19 = 17 + 7 = 24 (0x18)
    nop
    nop
    nop

    ebreak
