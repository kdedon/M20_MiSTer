// A drive write to a block that the idle flush is sending to the HPS.
// Every byte the HPS reads must be the block's old or new byte; afterwards
// the re-dirtied block must reach the file whole.
`default_nettype none
module tb_stream;
  localparam int S = 5;                       // clocks between hps_io strobes
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  logic [3:0] img_mounted = 0; logic img_readonly = 0; logic [63:0] img_size = 0;
  logic [3:0][31:0] h_lba; logic [3:0][5:0] h_blk_cnt; logic [3:0] h_rd, h_wr;
  logic [3:0] h_ack = 0; logic [13:0] h_buff_addr = 0; logic [7:0] h_buff_dout = 0, h_buff_din;
  logic h_buff_wr = 0;
  logic [3:0] d_mounted; logic d_readonly; logic [63:0] d_size;
  logic [3:0][31:0] d_lba = 0; logic [3:0] d_scr = 0, d_rd = 0, d_wr = 0, d_ack;
  logic [8:0] d_buff_addr; logic [7:0] d_buff_dout; logic [3:0][7:0] d_buff_din; logic d_buff_wr;
  logic [3:0] resident; logic busy, wb_busy, fmt_full; logic [1:0][15:0] ld_min, ld_max;

  disk_stream #(.QUIET(200)) dut (.clk, .rst_n, .core_rst_n(1'b1), .bpc('0),
    .img_mounted, .img_readonly, .img_size, .h_lba, .h_blk_cnt, .h_rd, .h_wr, .h_ack,
    .h_buff_addr, .h_buff_dout, .h_buff_din, .h_buff_wr, .d_mounted, .d_readonly, .d_size,
    .d_lba, .d_scr, .d_rd, .d_wr, .d_ack, .d_buff_addr, .d_buff_dout, .d_buff_din, .d_buff_wr,
    .resident, .busy, .wb_busy, .fmt_full, .ld_min, .ld_max);

  function automatic logic [7:0] pat(input int k, input int a);
    return 8'(a + k * 37);
  endfunction

  int dpat = 0;
  always_comb begin d_buff_din = '0; d_buff_din[0] = pat(dpat, int'(d_buff_addr)); end

  // ---- HPS model ----
  typedef enum {M_IDLE, M_LOAD, M_WB} m_e;
  m_e m = M_IDLE;
  int n, tot, tick, nflush = 0, bad = 0, xhit = 0;
  int allow0 = 0, allow1 = 0;                  // patterns allowed in this flush
  logic [7:0] cap [512];
  logic flush_on = 0;
  always @(posedge clk) begin
    h_buff_wr <= 1'b0;
    case (m)
      M_IDLE: if (h_rd[0] && !h_ack[0]) begin
        h_ack[0] <= 1'b1; tot = (int'(h_blk_cnt[0]) + 1) * 512; n = 0; tick = 0; m = M_LOAD;
      end else if (h_wr[0] && !h_ack[0]) begin
        h_ack[0] <= 1'b1; h_buff_addr <= 0; tot = (int'(h_blk_cnt[0]) + 1) * 512; n = 0; tick = 0;
        flush_on <= 1'b1; m = M_WB;
      end
      M_LOAD: begin
        tick++;
        if (n == tot) begin h_ack[0] <= 1'b0; m = M_IDLE; end
        else if (tick % 3 == 0) begin
          h_buff_wr <= 1'b1; h_buff_addr <= 14'(n); h_buff_dout <= pat(0, n % 512); n++;
        end
      end
      M_WB: begin
        tick++;
        if (n == tot) begin
          h_ack[0] <= 1'b0; flush_on <= 1'b0; nflush++; m = M_IDLE;
        end else if (tick % S == 0) begin
          if (dut.xcoll_b_q) xhit++;
          cap[n % 512] = h_buff_din;
          if (h_buff_din != pat(allow0, n) && h_buff_din != pat(allow1, n)) begin
            if (bad < 5) $display("flush %0d byte %0d: got %02x, old %02x new %02x", nflush, n,
                                  h_buff_din, pat(allow0, n), pat(allow1, n));
            bad++;
          end
          h_buff_addr <= 14'(n + 1); n++;
        end
      end
      default: m = M_IDLE;
    endcase
  end

  task automatic drive_write(input int k);
    dpat = k;
    @(posedge clk) begin d_lba[0] <= 32'd0; d_wr[0] <= 1'b1; end
    while (!d_ack[0]) @(posedge clk);
    d_wr[0] <= 1'b0;
    while (d_ack[0]) @(posedge clk);
  endtask

  int last;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
    img_size <= 64'd32 * 512; img_mounted[0] <= 1'b1;
    repeat (5) @(posedge clk);
    drive_write(1);                              // miss: unit load, then the write
    last = 1;
    for (int off = 1; off <= 60; off++) begin
      allow0 = last; allow1 = last;
      while (!flush_on) @(posedge clk);
      repeat (off) @(posedge clk);
      allow1 = off + 1;
      drive_write(off + 1);                      // lands while the flush runs
      last = off + 1;
      while (flush_on) @(posedge clk);
    end
    allow0 = last; allow1 = last;
    while (!flush_on) @(posedge clk);            // the re-dirtied block
    while (flush_on) @(posedge clk);
    for (int a = 0; a < 512; a++) if (cap[a] != pat(last, a)) begin
      $display("final flush byte %0d: %02x, want %02x", a, cap[a], pat(last, a)); bad++;
    end
    $display("flushes %0d, strobes on a cross-port collision %0d, bad bytes %0d", nflush, xhit, bad);
    if (xhit == 0) $fatal(1, "FAIL: no collision exercised");
    if (bad != 0) $fatal(1, "FAIL");
    $display("PASS");
    $finish;
  end
  initial begin #50_000_000; $fatal(1, "timeout"); end
endmodule
`default_nettype wire
