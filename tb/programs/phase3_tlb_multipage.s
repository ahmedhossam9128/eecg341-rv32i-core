# phase3_tlb_multipage.s — Hot page 0 interleaved with four cold pages (5 pages total).
# With 4-entry TLB, pages evict: True-LRU preserves hot page 0 while FIFO evicts it.
# With 8-entry TLB, all 5 pages stay resident (only 5 cold misses).
# Distinct page offsets avoid D-Cache set conflicts. Requires DMEM_BYTES >= 32768.
    li   x1, 0x0000
    li   x2, 0x1010
    li   x3, 0x2020
    li   x4, 0x3030
    li   x5, 0x4040
    addi x11, x0, 1
    sw   x11, 0(x1)
    addi x11, x0, 2
    sw   x11, 0(x2)
    addi x11, x0, 3
    sw   x11, 0(x3)
    addi x11, x0, 4
    sw   x11, 0(x4)
    addi x11, x0, 5
    sw   x11, 0(x5)
    addi x7, x0, 0
    addi x10, x0, 8
loop:
    lw   x6, 0(x1)
    add  x7, x7, x6
    lw   x6, 0(x2)
    add  x7, x7, x6
    lw   x6, 0(x1)
    add  x7, x7, x6
    lw   x6, 0(x3)
    add  x7, x7, x6
    lw   x6, 0(x1)
    add  x7, x7, x6
    lw   x6, 0(x4)
    add  x7, x7, x6
    lw   x6, 0(x1)
    add  x7, x7, x6
    lw   x6, 0(x5)
    add  x7, x7, x6
    addi x10, x10, -1
    bne  x10, x0, loop
    sw   x7, 4(x1)
    ebreak
