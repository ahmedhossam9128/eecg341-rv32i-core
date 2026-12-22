# phase3_tlb_cache_combined.s — Back-to-back TLB + cache misses, plus a taken
# branch at 0xFFC that aborts an in-flight I-TLB walk on sequential fetch 0x1000.
    addi x1, x0, 1
    sw   x1, 0(x0)          # D-TLB cold miss, followed by D-Cache cold miss
    j    pre
target:
    lw   x5, 0(x0)          # D-TLB hit + D-Cache hit
    ebreak
    .org 0xFF0
pre:
    addi x2, x0, 2
    addi x3, x0, 3
    addi x4, x0, 4
    beq  x1, x1, target     # at 0xFFC: sequential fetch of 0x1000 starts & aborts I-TLB walk
    ebreak
