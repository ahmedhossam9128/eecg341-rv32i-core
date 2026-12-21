# phase3_tlb_locality.s — All data accesses within virtual page 0 (0x000..0xFFC).
# Expect: D-TLB misses = 1 (cold miss), all remaining data accesses hit.
    addi x1, x0, 0
    addi x2, x0, 1
    addi x3, x0, 64
fill:
    sw   x2, 0(x1)
    addi x1, x1, 4
    addi x2, x2, 1
    bne  x1, x3, fill
    addi x1, x0, 0
    addi x6, x0, 0
sum:
    lw   x5, 0(x1)
    add  x6, x6, x5
    addi x1, x1, 4
    bne  x1, x3, sum
    li   x4, 0xFFC          # last word of page 0
    sw   x6, 0(x4)
    lw   x7, 0(x4)
    ebreak
