// ============================================================
// cache.sv — Phase 3 Configurable Direct-Mapped / 2-Way Cache
// ------------------------------------------------------------
// Features:
//   - Configurable NUM_SETS, BLOCK_SIZE (bytes), ASSOC (1 or 2),
//     MEM_LATENCY (cycles per backing-memory word transfer), and
//     CACHE_EN (1 = active cache, 0 = ideal pass-through bypass).
//   - Write-Back + Write-Allocate policy with dirty-bit tracking.
//   - True LRU replacement for 2-way set-associative mode (prefers
//     invalid ways before evicting a valid line).
//   - Sub-word write merging (SB, SH, SW) and byte-aligned read
//     extraction (LB/LBU, LH/LHU, LW).
//   - Atomic line refill via an internal refill buffer so aborted
//     speculative fetches (e.g., I-cache redirect/trap) never
//     corrupt an existing valid line.
//   - Exact performance counters (hit_count, miss_count,
//     writeback_count) gated by resp_accept so pipeline stalls
//     never double-count accesses.
// ============================================================
module cache #(
    parameter int NUM_SETS    = 16,
    parameter int BLOCK_SIZE  = 16, // bytes per cache line (power of 2, >= 8)
    parameter int ASSOC       = 1,  // 1 = direct-mapped, 2 = 2-way set-associative
    parameter int MEM_LATENCY = 1,  // cycles per 32-bit backing-memory transfer (>= 1)
    parameter bit CACHE_EN    = 1   // 1 = cache active, 0 = bypass pass-through
) (
    input  logic        clk,
    input  logic        rst_n,

    // CPU-side request interface
    input  logic        req_valid,
    input  logic        req_we,
    input  logic [31:0] req_addr,
    input  logic [31:0] req_wdata,
    input  logic [1:0]  req_size,
    input  logic        resp_accept,
    input  logic        req_abort,
    output logic [31:0] resp_rdata,
    output logic        resp_ready,

    // Backing-memory interface (32-bit word transfers when CACHE_EN == 1)
    output logic        mem_req_valid,
    output logic        mem_req_we,
    output logic [31:0] mem_req_addr,
    output logic [31:0] mem_req_wdata,
    input  logic [31:0] mem_resp_rdata,
    input  logic        mem_resp_ready,

    // Performance counters
    output logic [31:0] hit_count,
    output logic [31:0] miss_count,
    output logic [31:0] writeback_count
);

  // ============================================================
  // Helper functions for sub-word write merging & read shifting
  // ============================================================
  function automatic logic [31:0] merge_write_word(
      input logic [31:0] old_word,
      input logic [31:0] wdata,
      input logic [1:0]  size,
      input logic [1:0]  byte_off
  );
    logic [31:0] res;
    res = old_word;
    unique case (size)
      2'b00: begin // Byte (SB)
        unique case (byte_off)
          2'b00: res[7:0]   = wdata[7:0];
          2'b01: res[15:8]  = wdata[7:0];
          2'b10: res[23:16] = wdata[7:0];
          2'b11: res[31:24] = wdata[7:0];
        endcase
      end
      2'b01: begin // Halfword (SH, halfword-aligned)
        if (byte_off[1])
          res[31:16] = wdata[15:0];
        else
          res[15:0]  = wdata[15:0];
      end
      default: begin // Word (SW)
        res = wdata;
      end
    endcase
    return res;
  endfunction

  function automatic logic [31:0] extract_read_word(
      input logic [31:0] word_val,
      input logic [1:0]  byte_off
  );
    unique case (byte_off)
      2'b00: return word_val;
      2'b01: return {8'd0,  word_val[31:8]};
      2'b10: return {16'd0, word_val[31:16]};
      2'b11: return {24'd0, word_val[31:24]};
    endcase
  endfunction

  // ============================================================
  // Bypass mode (CACHE_EN == 0) vs Active Cache (CACHE_EN == 1)
  // ============================================================
  generate
    if (!CACHE_EN) begin : gen_bypass
      /* verilator lint_off UNUSEDSIGNAL */
      logic unused_ctrl;
      assign unused_ctrl = clk ^ rst_n ^ resp_accept ^ req_abort ^ (^req_size);
      /* verilator lint_on UNUSEDSIGNAL */

      assign mem_req_valid   = req_valid;
      assign mem_req_we      = req_we;
      assign mem_req_addr    = req_addr;
      assign mem_req_wdata   = req_wdata;
      assign resp_rdata      = mem_resp_rdata;
      assign resp_ready      = mem_resp_ready;
      assign hit_count       = 32'd0;
      assign miss_count      = 32'd0;
      assign writeback_count = 32'd0;
    end else begin : gen_cache

      localparam int WORDS_PER_LINE = BLOCK_SIZE / 4;
      localparam int OFFSET_BITS    = $clog2(BLOCK_SIZE);
      localparam int WORD_OFF_BITS  = $clog2(WORDS_PER_LINE);
      localparam int INDEX_BITS     = $clog2(NUM_SETS);
      localparam int TAG_LSB        = OFFSET_BITS + INDEX_BITS;
      localparam int TAG_BITS       = 32 - TAG_LSB;
      localparam int LAT_W          = (MEM_LATENCY > 1) ? $clog2(MEM_LATENCY) : 1;

      typedef enum logic [1:0] {
        S_IDLE      = 2'd0,
        S_WRITEBACK = 2'd1,
        S_REFILL    = 2'd2,
        S_RESPOND   = 2'd3
      } state_e;

      state_e state_q;

      // Cache storage arrays
      logic                valid_q [0:NUM_SETS-1][0:ASSOC-1];
      logic                dirty_q [0:NUM_SETS-1][0:ASSOC-1];
      logic [TAG_BITS-1:0] tag_q   [0:NUM_SETS-1][0:ASSOC-1];
      logic [31:0]         data_q  [0:NUM_SETS-1][0:ASSOC-1][0:WORDS_PER_LINE-1];
      logic                lru_q   [0:NUM_SETS-1]; // 0 = way 0 is LRU, 1 = way 1 is LRU

      // Latched miss transaction state
      logic [31:0]              miss_addr_q;
      logic                     miss_we_q;
      logic [31:0]              miss_wdata_q;
      logic [1:0]               miss_size_q;
      logic                     miss_way_q;
      logic [TAG_BITS-1:0]      wb_tag_q;
      logic [WORD_OFF_BITS-1:0] beat_q;
      logic [LAT_W-1:0]         lat_cnt_q;
      logic [31:0]              refill_buf_q [0:WORDS_PER_LINE-1];

      // Performance counters
      logic [31:0] hit_count_q;
      logic [31:0] miss_count_q;
      logic [31:0] wb_count_q;

      // Current request address fields
      logic [1:0]               req_byte_off;
      logic [WORD_OFF_BITS-1:0] req_word_off;
      logic [INDEX_BITS-1:0]    req_set;
      logic [TAG_BITS-1:0]      req_tag;

      assign req_byte_off = req_addr[1:0];
      assign req_word_off = req_addr[OFFSET_BITS-1:2];
      assign req_set      = req_addr[TAG_LSB-1:OFFSET_BITS];
      assign req_tag      = req_addr[31:TAG_LSB];

      // Latched miss address fields
      logic [1:0]               miss_byte_off;
      logic [WORD_OFF_BITS-1:0] miss_word_off;
      logic [INDEX_BITS-1:0]    miss_set;
      logic [TAG_BITS-1:0]      miss_tag;

      assign miss_byte_off = miss_addr_q[1:0];
      assign miss_word_off = miss_addr_q[OFFSET_BITS-1:2];
      assign miss_set      = miss_addr_q[TAG_LSB-1:OFFSET_BITS];
      assign miss_tag      = miss_addr_q[31:TAG_LSB];

      // Combinational tag lookup & victim selection
      logic [ASSOC-1:0]    way_hit;
      logic                cache_hit;
      logic                hit_way;
      logic                victim_way;
      logic                victim_dirty;
      logic [TAG_BITS-1:0] victim_tag;
      logic [31:0]         hit_word_raw;
      logic [31:0]         resp_word_raw;
      logic [31:0]         wb_word_raw;
      logic                lat_done;

      // Victim selection: direct-mapped uses way 0; 2-way prefers invalid then LRU
      if (ASSOC == 1) begin : gen_dm_victim
        assign victim_way = 1'b0;
      end else begin : gen_2way_victim
        always_comb begin
          if (!valid_q[req_set][0])
            victim_way = 1'b0;
          else if (!valid_q[req_set][1])
            victim_way = 1'b1;
          else
            victim_way = lru_q[req_set];
        end
      end

      always_comb begin
        for (int w = 0; w < ASSOC; w++) begin
          way_hit[w] = valid_q[req_set][w] && (tag_q[req_set][w] == req_tag);
        end

        cache_hit = |way_hit;
        hit_way   = 1'b0;
        for (int w = 0; w < ASSOC; w++) begin
          if (way_hit[w])
            hit_way = (w != 0);
        end

        victim_dirty = 1'b0;
        victim_tag   = '0;
        for (int w = 0; w < ASSOC; w++) begin
          if (w == int'(victim_way)) begin
            victim_dirty = valid_q[req_set][w] && dirty_q[req_set][w];
            victim_tag   = tag_q[req_set][w];
          end
        end

        hit_word_raw = 32'd0;
        for (int w = 0; w < ASSOC; w++) begin
          if (way_hit[w])
            hit_word_raw = data_q[req_set][w][req_word_off];
        end

        resp_word_raw = 32'd0;
        for (int w = 0; w < ASSOC; w++) begin
          if (w == int'(miss_way_q))
            resp_word_raw = data_q[miss_set][w][miss_word_off];
        end

        wb_word_raw = 32'd0;
        for (int w = 0; w < ASSOC; w++) begin
          if (w == int'(miss_way_q))
            wb_word_raw = data_q[miss_set][w][beat_q];
        end
      end

      assign lat_done = (MEM_LATENCY <= 1) ? 1'b1 : (lat_cnt_q == LAT_W'(MEM_LATENCY - 1));

      // Combinational CPU & backing-memory interface outputs
      always_comb begin
        resp_ready    = 1'b0;
        resp_rdata    = 32'd0;
        mem_req_valid = 1'b0;
        mem_req_we    = 1'b0;
        mem_req_addr  = 32'd0;
        mem_req_wdata = 32'd0;

        unique case (state_q)
          S_IDLE: begin
            resp_ready = (!req_valid) || cache_hit || req_abort;
            resp_rdata = extract_read_word(hit_word_raw, req_byte_off);
          end

          S_WRITEBACK: begin
            resp_ready    = 1'b0;
            mem_req_valid = 1'b1;
            mem_req_we    = lat_done;
            mem_req_addr  = {wb_tag_q, miss_set, beat_q, 2'b00};
            mem_req_wdata = wb_word_raw;
          end

          S_REFILL: begin
            resp_ready    = 1'b0;
            mem_req_valid = 1'b1;
            mem_req_we    = 1'b0;
            mem_req_addr  = {miss_tag, miss_set, beat_q, 2'b00};
          end

          S_RESPOND: begin
            resp_ready = 1'b1;
            resp_rdata = extract_read_word(resp_word_raw, miss_byte_off);
          end
        endcase
      end

      // Next refill word (merges pending store on the matching word beat)
      logic [31:0] refill_beat_word;
      always_comb begin
        if (miss_we_q && (beat_q == miss_word_off))
          refill_beat_word = merge_write_word(mem_resp_rdata, miss_wdata_q,
                                              miss_size_q, miss_byte_off);
        else
          refill_beat_word = mem_resp_rdata;
      end

      // Sequential FSM, array updates, LRU, and performance counters
      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          state_q      <= S_IDLE;
          miss_addr_q  <= 32'd0;
          miss_we_q    <= 1'b0;
          miss_wdata_q <= 32'd0;
          miss_size_q  <= 2'b10;
          miss_way_q   <= 1'b0;
          wb_tag_q     <= '0;
          beat_q       <= '0;
          lat_cnt_q    <= '0;
          hit_count_q  <= 32'd0;
          miss_count_q <= 32'd0;
          wb_count_q   <= 32'd0;

          for (int s = 0; s < NUM_SETS; s++) begin
            lru_q[s] <= 1'b0;
            for (int w = 0; w < ASSOC; w++) begin
              valid_q[s][w] <= 1'b0;
              dirty_q[s][w] <= 1'b0;
              tag_q[s][w]   <= '0;
              for (int k = 0; k < WORDS_PER_LINE; k++) begin
                data_q[s][w][k] <= 32'd0;
              end
            end
          end
          for (int k = 0; k < WORDS_PER_LINE; k++) begin
            refill_buf_q[k] <= 32'd0;
          end
        end else begin
          unique case (state_q)
            S_IDLE: begin
              if (req_valid && !req_abort) begin
                if (cache_hit) begin
                  if (resp_accept) begin
                    hit_count_q <= hit_count_q + 32'd1;
                    if (ASSOC > 1)
                      lru_q[req_set] <= ~hit_way;
                    if (req_we) begin
                      for (int w = 0; w < ASSOC; w++) begin
                        if (way_hit[w]) begin
                          data_q[req_set][w][req_word_off] <= merge_write_word(
                              data_q[req_set][w][req_word_off],
                              req_wdata, req_size, req_byte_off
                          );
                          dirty_q[req_set][w] <= 1'b1;
                        end
                      end
                    end
                  end
                end else begin
                  // Cache miss: latch transaction and begin writeback or refill
                  miss_addr_q  <= req_addr;
                  miss_we_q    <= req_we;
                  miss_wdata_q <= req_wdata;
                  miss_size_q  <= req_size;
                  miss_way_q   <= victim_way;
                  wb_tag_q     <= victim_tag;
                  beat_q       <= '0;
                  lat_cnt_q    <= '0;
                  if (victim_dirty) begin
                    wb_count_q <= wb_count_q + 32'd1;
                    state_q    <= S_WRITEBACK;
                  end else begin
                    state_q    <= S_REFILL;
                  end
                end
              end
            end

            S_WRITEBACK: begin
              if (mem_resp_ready) begin
                if (lat_done) begin
                  lat_cnt_q <= '0;
                  if (beat_q == WORD_OFF_BITS'(WORDS_PER_LINE - 1)) begin
                    beat_q  <= '0;
                    state_q <= S_REFILL;
                  end else begin
                    beat_q <= beat_q + WORD_OFF_BITS'(1);
                  end
                end else begin
                  lat_cnt_q <= lat_cnt_q + LAT_W'(1);
                end
              end
            end

            S_REFILL: begin
              // Allow read-only speculative misses (e.g. I-cache) to abort cleanly
              if (req_abort && !miss_we_q) begin
                beat_q    <= '0;
                lat_cnt_q <= '0;
                state_q   <= S_IDLE;
              end else if (mem_resp_ready) begin
                if (lat_done) begin
                  lat_cnt_q <= '0;
                  if (beat_q == WORD_OFF_BITS'(WORDS_PER_LINE - 1)) begin
                    // Atomically commit full refilled line into the chosen way
                    for (int w = 0; w < ASSOC; w++) begin
                      if (w == int'(miss_way_q)) begin
                        for (int k = 0; k < WORDS_PER_LINE - 1; k++) begin
                          data_q[miss_set][w][k] <= refill_buf_q[k];
                        end
                        data_q[miss_set][w][WORDS_PER_LINE - 1] <= refill_beat_word;
                        valid_q[miss_set][w] <= 1'b1;
                        tag_q[miss_set][w]   <= miss_tag;
                        dirty_q[miss_set][w] <= miss_we_q;
                      end
                    end
                    if (ASSOC > 1)
                      lru_q[miss_set] <= ~miss_way_q;
                    miss_count_q <= miss_count_q + 32'd1;
                    beat_q       <= '0;
                    state_q      <= S_RESPOND;
                  end else begin
                    refill_buf_q[beat_q] <= refill_beat_word;
                    beat_q               <= beat_q + WORD_OFF_BITS'(1);
                  end
                end else begin
                  lat_cnt_q <= lat_cnt_q + LAT_W'(1);
                end
              end
            end

            S_RESPOND: begin
              if (resp_accept || req_abort) begin
                state_q <= S_IDLE;
              end
            end
          endcase
        end
      end

      assign hit_count       = hit_count_q;
      assign miss_count      = miss_count_q;
      assign writeback_count = wb_count_q;
    end
  endgenerate

endmodule : cache
