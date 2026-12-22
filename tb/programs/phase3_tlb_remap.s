# phase3_tlb_remap.s — Run with +PT_REMAP (D-side PTE: VPN 1 -> PPN 3).
# Writes 0x5A to vaddr 0x1000, evicts the dirty Set-0 cache line using
# 0x100 and 0x200, then reads back vaddr 0x1000. tb_core verifies dmem[0x3000]==0x5A.
    li   x1, 0x1000
    addi x2, x0, 0x5A
    sw   x2, 0(x1)
    lw   x3, 0x100(x0)
    lw   x4, 0x200(x0)
    lw   x5, 0(x1)
    ebreak
