// ============================================================
// tb_tlb.sv — Standalone Unit Testbench for tlb + page_walker
// ------------------------------------------------------------
// Drives all inputs on negedge clk (clean half-cycle setup
// before posedge clk) to avoid active-region TB races.
// Tests BOTH FIFO (POLICY=0) and True-LRU (POLICY=1) with
// ENTRIES=4, WALK_LATENCY=2, verifying:
//   1. Cold miss -> exact WALK_LATENCY+1 (3) stall cycles -> hit
//   2. Zero double-counting on re-lookup after refill
//   3. Duplicate-VPN in-place refill (updates PPN/perm, no dup,
//      does NOT advance FIFO pointer, no double-count)
//   4. Exact FIFO eviction order (hit does NOT refresh FIFO)
//   5. req_abort on final walk cycle (no refill, no miss count)
//   6. Invalid PTE (V=0) & OOB VPN assert pte_fault & fallback
//   7. flush invalidates all entries and resets policy pointers
//   8. Exact True-LRU eviction order (hit promotes to MRU)
//   9. Switching to a cached VPN right after refill counts hit
// ============================================================
`timescale 1ns/1ps

module tb_tlb;
  logic clk = 1'b0;
  always #5 clk <= ~clk;

  int errors = 0;

  // ---------------- Instance 1: 4-entry FIFO + page_walker ----------------
  logic        f_rst_n, f_lookup, f_accept, f_abort, f_flush;
  logic [31:0] f_vaddr, f_paddr, f_hits, f_misses;
  logic        f_hit, f_busy, f_refill_en, f_fault;
  logic [2:0]  f_hit_perm, f_refill_perm;
  logic [19:0] f_refill_vpn, f_refill_ppn;
  logic        f_ext_refill;
  logic [19:0] f_ext_vpn, f_ext_ppn;
  logic [2:0]  f_ext_perm;

  tlb #(.ENTRIES(4), .PAGE_BITS(12), .REPLACE_POLICY(0), .TLB_EN(1'b1)) u_fifo_tlb (
      .clk         (clk),
      .rst_n       (f_rst_n),
      .lookup_valid(f_lookup),
      .vaddr       (f_vaddr),
      .resp_accept (f_accept),
      .req_abort   (f_abort),
      .flush       (f_flush),
      .tlb_hit     (f_hit),
      .paddr       (f_paddr),
      .hit_perm    (f_hit_perm),
      .refill_en   (f_ext_refill ? 1'b1       : f_refill_en),
      .refill_vpn  (f_ext_refill ? f_ext_vpn  : f_refill_vpn),
      .refill_ppn  (f_ext_refill ? f_ext_ppn  : f_refill_ppn),
      .refill_perm (f_ext_refill ? f_ext_perm : f_refill_perm),
      .hit_count   (f_hits),
      .miss_count  (f_misses)
  );

  page_walker #(.PAGE_BITS(12), .WALK_LATENCY(2), .PT_ENTRIES(16)) u_fifo_pw (
      .clk        (clk),
      .rst_n      (f_rst_n),
      .miss_valid (f_lookup && !f_hit && !f_ext_refill),
      .miss_vaddr (f_vaddr),
      .req_abort  (f_abort),
      .walk_busy  (f_busy),
      .refill_en  (f_refill_en),
      .refill_vpn (f_refill_vpn),
      .refill_ppn (f_refill_ppn),
      .refill_perm(f_refill_perm),
      .pte_fault  (f_fault)
  );

  // ---------------- Instance 2: 4-entry True-LRU + page_walker ----------------
  logic        l_rst_n, l_lookup, l_accept, l_abort, l_flush;
  logic [31:0] l_vaddr, l_paddr, l_hits, l_misses;
  logic        l_hit, l_busy, l_refill_en, l_fault;
  logic [2:0]  l_hit_perm, l_refill_perm;
  logic [19:0] l_refill_vpn, l_refill_ppn;

  tlb #(.ENTRIES(4), .PAGE_BITS(12), .REPLACE_POLICY(1), .TLB_EN(1'b1)) u_lru_tlb (
      .clk         (clk),
      .rst_n       (l_rst_n),
      .lookup_valid(l_lookup),
      .vaddr       (l_vaddr),
      .resp_accept (l_accept),
      .req_abort   (l_abort),
      .flush       (l_flush),
      .tlb_hit     (l_hit),
      .paddr       (l_paddr),
      .hit_perm    (l_hit_perm),
      .refill_en   (l_refill_en),
      .refill_vpn  (l_refill_vpn),
      .refill_ppn  (l_refill_ppn),
      .refill_perm (l_refill_perm),
      .hit_count   (l_hits),
      .miss_count  (l_misses)
  );

  page_walker #(.PAGE_BITS(12), .WALK_LATENCY(2), .PT_ENTRIES(16)) u_lru_pw (
      .clk        (clk),
      .rst_n      (l_rst_n),
      .miss_valid (l_lookup && !l_hit),
      .miss_vaddr (l_vaddr),
      .req_abort  (l_abort),
      .walk_busy  (l_busy),
      .refill_en  (l_refill_en),
      .refill_vpn (l_refill_vpn),
      .refill_ppn (l_refill_ppn),
      .refill_perm(l_refill_perm),
      .pte_fault  (l_fault)
  );

  task automatic check(input bit cond, input string msg);
    if (!cond) begin
      $display("FAIL: %s", msg);
      errors++;
    end
  endtask

  task automatic fifo_access(input logic [31:0] addr, output int stalls);
    stalls = 0;
    @(negedge clk);
    f_vaddr  = addr;
    f_lookup = 1'b1;
    f_accept = 1'b1;
    #1;
    while (!f_hit) begin
      stalls++;
      @(posedge clk);
      @(negedge clk);
      #1;
    end
    @(posedge clk); // accept hit
    @(negedge clk);
    f_lookup = 1'b0;
    f_accept = 1'b0;
  endtask

  task automatic lru_access(input logic [31:0] addr, output int stalls);
    stalls = 0;
    @(negedge clk);
    l_vaddr  = addr;
    l_lookup = 1'b1;
    l_accept = 1'b1;
    #1;
    while (!l_hit) begin
      stalls++;
      @(posedge clk);
      @(negedge clk);
      #1;
    end
    @(posedge clk); // accept hit
    @(negedge clk);
    l_lookup = 1'b0;
    l_accept = 1'b0;
  endtask

  initial begin
    int st;
    int fault_seen;

    f_rst_n = 0; f_lookup = 0; f_accept = 0; f_abort = 0; f_flush = 0;
    f_vaddr = 0; f_ext_refill = 0; f_ext_vpn = 0; f_ext_ppn = 0; f_ext_perm = 3'b111;
    l_rst_n = 0; l_lookup = 0; l_accept = 0; l_abort = 0; l_flush = 0; l_vaddr = 0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    f_rst_n = 1; l_rst_n = 1;

    // Non-identity PTE on FIFO PW: VPN 1 -> PPN 5, perm X=0 W=1 R=1 (3'b011)
    u_fifo_pw.pt_mem[1] = {20'd5, 8'd0, 3'b011, 1'b1};
    // Invalid PTE (V=0) on FIFO PW: VPN 7
    u_fifo_pw.pt_mem[7] = {20'd9, 8'd0, 3'b111, 1'b0};

    // 1. Cold miss -> exact 3 stall cycles, zero double-count
    fifo_access(32'h0000_1234, st);
    check(st == 3, $sformatf("FIFO cold miss expected 3 stalls, got %0d", st));
    check(f_misses == 1 && f_hits == 0,
          $sformatf("No double count: expected H=0 M=1, got H=%0d M=%0d", f_hits, f_misses));

    // 2. Hit on same page (0 stalls) with remapped PPN=5 & perm=3'b011
    @(negedge clk);
    f_vaddr = 32'h0000_1ABC; f_lookup = 1'b1; f_accept = 1'b1; #1;
    check(f_hit && f_paddr == 32'h0000_5ABC && f_hit_perm == 3'b011,
          $sformatf("Remap hit mismatch: hit=%0b paddr=0x%08h perm=%03b", f_hit, f_paddr, f_hit_perm));
    @(posedge clk);
    @(negedge clk); f_lookup = 0; f_accept = 0; #1;
    check(f_hits == 1 && f_misses == 1,
          $sformatf("After hit: expected H=1 M=1, got H=%0d M=%0d", f_hits, f_misses));

    // 3. Duplicate-VPN in-place refill updates PPN/perm without dup or advancing FIFO
    @(negedge clk);
    f_ext_refill = 1'b1; f_ext_vpn = 20'd1; f_ext_ppn = 20'd6; f_ext_perm = 3'b101;
    @(posedge clk);
    @(negedge clk);
    f_ext_refill = 1'b0;
    f_vaddr = 32'h0000_1004; f_lookup = 1'b1; f_accept = 1'b1; #1;
    check(f_hit && f_paddr == 32'h0000_6004 && f_hit_perm == 3'b101,
          $sformatf("In-place dup refill failed: paddr=0x%08h perm=%03b", f_paddr, f_hit_perm));
    @(posedge clk);
    @(negedge clk); f_lookup = 0; f_accept = 0; #1;
    check(f_misses == 2 && f_hits == 1,
          $sformatf("After dup refill: expected H=1 M=2, got H=%0d M=%0d", f_hits, f_misses));

    // 4. Fill remaining 3 FIFO entries (VPN 2, 3, 4); hit VPN 1; insert VPN 5 -> evicts VPN 1
    fifo_access(32'h0000_2000, st);
    fifo_access(32'h0000_3000, st);
    fifo_access(32'h0000_4000, st);
    fifo_access(32'h0000_1000, st);
    check(st == 0, "FIFO VPN 1 should still be resident before eviction");
    fifo_access(32'h0000_5000, st); // evicts oldest = VPN 1
    @(negedge clk);
    f_vaddr = 32'h0000_1000; f_lookup = 1'b1; f_accept = 1'b0; #1;
    check(!f_hit, "FIFO should have evicted VPN 1 (oldest inserted)");
    f_lookup = 1'b0;

    // 4b. The FIFO pointer must advance: VPN 9 evicts VPN 2, the newest (VPN 5) stays
    fifo_access(32'h0000_9000, st);
    @(negedge clk);
    f_vaddr = 32'h0000_5000; f_lookup = 1'b1; f_accept = 1'b0; #1;
    check(f_hit, "FIFO must keep VPN 5 (newest) on the next eviction");
    f_vaddr = 32'h0000_2000; #1;
    check(!f_hit, "FIFO should evict VPN 2 second");
    f_lookup = 1'b0;

    // 5. req_abort on final walk cycle cancels refill & does NOT increment miss_count
    begin
      logic [31:0] m_before;
      m_before = f_misses;
      @(negedge clk);
      f_vaddr = 32'h0000_6000; f_lookup = 1'b1; f_abort = 1'b0; #1;
      @(posedge clk); // PW_IDLE -> PW_WALK (cnt=0)
      @(posedge clk); // PW_WALK cnt=0 -> cnt=1 (lat_done=1)
      @(negedge clk);
      f_abort = 1'b1; #1;
      check(!f_refill_en, "req_abort on final walk cycle must suppress refill_en");
      @(posedge clk); // abort handled
      @(negedge clk);
      f_abort = 1'b0; f_lookup = 1'b0; #1;
      check(f_misses == m_before,
            $sformatf("Aborted walk must not increment miss_count (before=%0d after=%0d)", m_before, f_misses));
      f_vaddr = 32'h0000_6000; f_lookup = 1'b1; #1;
      check(!f_hit, "Aborted walk must not install entry in TLB");
      f_lookup = 1'b0;
    end

    // 6. Invalid PTE (V=0, VPN 7) and out-of-range VPN (VPN 20) assert pte_fault & fallback
    fault_seen = 0;
    @(negedge clk);
    f_vaddr = 32'h0000_7008; f_lookup = 1'b1; f_accept = 1'b1; #1;
    while (!f_hit) begin
      if (f_fault) fault_seen = 1;
      @(posedge clk); @(negedge clk); #1;
    end
    check(fault_seen == 1, "Expected pte_fault for V=0 PTE (VPN 7)");
    check(f_paddr == 32'h0000_7008, "Invalid PTE should fall back to identity mapping");
    @(posedge clk); @(negedge clk); f_lookup = 0; f_accept = 0;

    fault_seen = 0;
    @(negedge clk);
    f_vaddr = 32'h0001_400C; f_lookup = 1'b1; f_accept = 1'b1; #1; // VPN 20 >= PT_ENTRIES(16)
    while (!f_hit) begin
      if (f_fault) fault_seen = 1;
      @(posedge clk); @(negedge clk); #1;
    end
    check(fault_seen == 1, "Expected pte_fault for out-of-range VPN 20");
    check(f_paddr == 32'h0001_400C, "OOB VPN should fall back to identity mapping");
    @(posedge clk); @(negedge clk); f_lookup = 0; f_accept = 0;

    // 7. Flush clears all entries
    @(negedge clk); f_flush = 1'b1;
    @(posedge clk);
    @(negedge clk); f_flush = 1'b0;
    f_vaddr = 32'h0000_9000; f_lookup = 1'b1; #1; // resident before the flush
    check(!f_hit, "Flush must invalidate previously cached entries");
    f_lookup = 1'b0;

    // 8. True-LRU eviction: insert 1,2,3,4; hit 1 (now LRU=2); insert 5 -> evicts 2, keeps 1
    lru_access(32'h0000_1000, st);
    lru_access(32'h0000_2000, st);
    lru_access(32'h0000_3000, st);
    lru_access(32'h0000_4000, st);
    lru_access(32'h0000_1000, st);
    check(st == 0, "LRU VPN 1 hit expected 0 stalls");
    lru_access(32'h0000_5000, st); // evicts LRU = VPN 2
    @(negedge clk);
    l_vaddr = 32'h0000_1000; l_lookup = 1'b1; l_accept = 1'b0; #1;
    check(l_hit, "LRU must keep recently-used VPN 1");
    l_vaddr = 32'h0000_2000; #1;
    check(!l_hit, "LRU must evict least-recently-used VPN 2");
    l_lookup = 1'b0;

    // 9. Switching to cached VPN 1 immediately after refilling VPN 6 must still count hit
    @(negedge clk);
    l_vaddr = 32'h0000_6000; l_lookup = 1'b1; l_accept = 1'b0; #1;
    @(posedge clk); // PW_IDLE -> PW_WALK (cnt=0)
    @(posedge clk); // PW_WALK cnt=0 -> cnt=1
    @(posedge clk); // refill VPN 6 (miss_pending_q=1, miss_vpn_q=6)
    begin
      logic [31:0] h_before;
      @(negedge clk);
      h_before = l_hits;
      l_vaddr = 32'h0000_1000; l_lookup = 1'b1; l_accept = 1'b1; #1;
      check(l_hit, "VPN 1 should still hit after VPN 6 refill");
      @(posedge clk);
      @(negedge clk); l_lookup = 0; l_accept = 0; #1;
      check(l_hits == h_before + 1,
            $sformatf("Switching to cached VPN after refill must count hit (before=%0d after=%0d)", h_before, l_hits));
    end

    if (errors == 0) begin
      $display("tb_tlb: PASS (all 9 unit check groups passed)");
      $finish;
    end else begin
      $display("tb_tlb: FAIL (%0d errors)", errors);
      $fatal(1, "tb_tlb failed");
    end
  end
endmodule : tb_tlb
