# ============================================================
# phase1_load_use.s — Phase 1 Directed Test: Load-Use Stalls
# ------------------------------------------------------------
# Exercises 1-cycle load-use stall (stall_if, stall_id, bubble_ex)
# followed by MEM/WB forwarding for:
#   - Consumer reading loaded register on rs1
#   - Consumer reading loaded register on rs2
#   - Consumer reading loaded register on both rs1 and rs2
#   - Load -> immediate SW (store data & store base address)
# ============================================================

    addi x1, x0, 100        # x1 = 100
    addi x2, x0, 16         # x2 = 16 (word-aligned address)
    sw   x1, 0(x0)          # mem[0] = 100
    sw   x2, 4(x0)          # mem[4] = 16

    # 1. Load-use on rs1
    lw   x3, 0(x0)          # x3 = 100
    addi x4, x3, 1          # Load-use stall on rs1 -> x4 = 101

    # 2. Load-use on rs2
    lw   x5, 4(x0)          # x5 = 16
    sub  x6, x1, x5         # Load-use stall on rs2 -> x6 = 84

    # 3. Load-use on both rs1 and rs2
    lw   x7, 4(x0)          # x7 = 16
    add  x8, x7, x7         # Load-use stall on rs1 & rs2 -> x8 = 32

    # 4. Load -> immediate SW (store data)
    lw   x9, 0(x0)          # x9 = 100
    sw   x9, 8(x0)          # Load-use stall on rs2 -> mem[8] = 100

    # 5. Load -> immediate SW (base address)
    lw   x10, 4(x0)         # x10 = 16
    sw   x4, 0(x10)         # Load-use stall on rs1 -> mem[16] = 101

    ebreak
