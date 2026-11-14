// m20_sound: decode, the AY registers through the I/O bus, tone period,
// envelope timing and shape, and the stereo mix.
// PSG clock 2 MHz = 24 clk: tone period TP is 16*TP*24 clk, an envelope
// step (32 per ramp) is 8*EP*24 clk.
`timescale 1ns/1ps
`default_nettype none
module tb_sound;
  `include "tb_io.svh"

  localparam logic [15:0] REG = 16'h0043, VAL = 16'h0045;
  localparam int PSG_CLK = 24;

  logic       en = 1'b1;
  logic       cs;
  logic [7:0] rdata;
  logic [9:0] snd_l, snd_r;

  m20_sound dut (
    .clk, .rst_n, .en, .ce_psg(ce_usart), .io_rd, .io_wr, .io_rd_end, .io_wr_end,
    .io_addr, .io_wdata(io_wdata[7:0]), .cs, .rdata, .snd_l, .snd_r
  );

  assign rd_mux = cs ? {8'hFF, rdata} : 16'hFFFF;

  int ncs = 0;
  always @(posedge clk) if (cs) ncs++;

  logic [7:0]  b;
  logic [15:0] w;

  task automatic probe(input logic [15:0] a, input bit exp, input string what);
    int s;
    s = ncs;
    io_read(a, w);
    check({what, " select"}, ncs != s, exp);
  endtask

  task automatic ay_wr(input logic [3:0] r, input logic [7:0] d);
    io_write(REG, {12'h000, r});
    io_write(VAL, {8'h00, d});
  endtask

  task automatic ay_rd(input logic [3:0] r, output logic [7:0] d);
    io_write(REG, {12'h000, r});
    io_read8(VAL, d);
  endtask

  // Clock of the next change of channel A's level away from `from`.
  task automatic next_a(input logic [7:0] from, output longint t);
    while (dut.a == from) @(posedge clk);
    t = cyc;
  endtask

  logic [4:0] env;
  assign env = dut.u_psg.envelope;

  task automatic next_env(input logic [4:0] from, output longint t);
    while (env == from) @(posedge clk);
    t = cyc;
  endtask

  // Clocks between rising edges of channel A's square wave.
  task automatic tone_period(output longint p);
    longint t0, t1;
    while (dut.a != 8'd0) @(posedge clk);
    next_a(8'd0, t0);
    while (dut.a != 8'd0) @(posedge clk);
    next_a(8'd0, t1);
    p = t1 - t0;
  endtask

  longint t, t0, p;

  initial begin
    reset_dut();

    // ---- decode ----
    probe(16'h0043, 1, "0x43");
    probe(16'h0045, 1, "0x45");
    probe(16'h0041, 0, "0x41 (speech board)");
    probe(16'h0047, 0, "0x47");
    probe(16'h0042, 0, "0x42");
    probe(16'h0243, 0, "0x243");
    probe(16'h8045, 0, "0x8045");
    probe(16'h0143, 0, "0x143");
    en = 1'b0;
    probe(16'h0043, 0, "0x43 card out");
    probe(16'h0045, 0, "0x45 card out");
    en = 1'b1;
    io_read8(REG, b); check("0x43 board ID", b, 8'hFD);

    // ---- registers ----
    for (int r = 0; r < 14; r++) ay_wr(4'(r), 8'hFF);
    begin
      logic [7:0] mask [14] = '{8'hFF, 8'h0F, 8'hFF, 8'h0F, 8'hFF, 8'h0F, 8'h1F,
                                8'hFF, 8'h1F, 8'h1F, 8'h1F, 8'hFF, 8'hFF, 8'h0F};
      for (int r = 0; r < 14; r++) begin
        ay_rd(4'(r), b);
        check($sformatf("R%0d read-back mask", r), b, mask[r]);
      end
    end
    ay_wr(4'd7, 8'h3F);                             // ports in
    ay_rd(4'd14, b); check("IOA input reads High", b, 8'hFF);
    ay_wr(4'd7, 8'h7F);                             // IOA out
    ay_wr(4'd14, 8'h5A);
    ay_rd(4'd14, b); check("IOA output reads back", b, 8'h5A);
    // An address byte with DA7-DA4 set deselects the chip.
    ay_wr(4'd2, 8'h12);
    io_write(REG, 16'h0012);
    io_write(VAL, 16'h0099);
    io_read8(VAL, b); check("deselected read", b, 8'hFF);
    ay_rd(4'd2, b); check("deselected write ignored", b, 8'h12);
    reset_dut();
    ay_rd(4'd0, b); check("reset clears R0", b, 8'h00);
    check("reset: no sound", {snd_l, snd_r}, 20'd0);

    // ---- tone period ----
    ay_wr(4'd7, 8'hFE);                             // tone A only
    ay_wr(4'd8, 8'h0F);
    ay_wr(4'd0, 8'hC8);                             // TP = 200: 625 Hz
    tone_period(p); check("tone TP=200", p, 16 * 200 * PSG_CLK);
    ay_wr(4'd0, 8'h34);
    ay_wr(4'd1, 8'h02);                             // TP = 0x234
    tone_period(p); check("tone TP=0x234", p, 16 * 'h234 * PSG_CLK);
    ay_wr(4'd1, 8'h00);
    ay_wr(4'd0, 8'h01);
    tone_period(p); check("tone TP=1", p, 16 * PSG_CLK);
    ay_wr(4'd0, 8'h00);
    tone_period(p); check("tone TP=0 acts as 1", p, 16 * PSG_CLK);
    ay_wr(4'd8, 8'h00);
    clocks(100);
    check("volume 0 silent", dut.a, 8'd0);

    // ---- envelope ----
    // Tones and noise off: A sits at its level.  Shape 0x0D rises once in
    // 32 steps and holds at the top.
    ay_wr(4'd7, 8'h3F);
    ay_wr(4'd8, 8'h10);
    ay_wr(4'd11, 8'h02);                            // EP = 2
    ay_wr(4'd12, 8'h00);
    ay_wr(4'd13, 8'h0D);
    clocks(4 * PSG_CLK);
    check("attack starts at 0", env, 5'd0);
    next_env(5'd0, t0);
    for (int i = 1; i < 32; i++) begin
      check($sformatf("attack level %0d", i), env, i);
      if (i == 31) break;
      next_env(5'(i), t);
      check($sformatf("attack step %0d spacing", i), t - t0, 8 * 2 * PSG_CLK);
      t0 = t;
    end
    clocks(8 * 2 * PSG_CLK * 40);
    check("hold at top", env, 5'd31);
    check("A at top", dut.a, 8'd255);

    // Shape 0x08 repeats a falling ramp every 256*EP PSG clocks.
    ay_wr(4'd13, 8'h08);
    while (env != 5'd0) @(posedge clk);
    next_env(5'd0, t0);
    check("sawtooth restarts at top", env, 5'd31);
    while (env != 5'd0) @(posedge clk);
    next_env(5'd0, t);
    check("sawtooth period", t - t0, 256 * 2 * PSG_CLK);

    // ---- mix ----
    ay_wr(4'd8, 8'h0F);                             // A full: 255
    ay_wr(4'd9, 8'h00);
    ay_wr(4'd10, 8'h00);
    clocks(200);
    check("A to left", snd_l, 10'd158);
    check("A to right", snd_r, 10'd158);
    ay_wr(4'd8, 8'h00);
    ay_wr(4'd9, 8'h0F);
    clocks(200);
    check("B left only", {snd_l, snd_r}, {10'd255, 10'd0});
    ay_wr(4'd9, 8'h00);
    ay_wr(4'd10, 8'h0F);
    clocks(200);
    check("C right only", {snd_l, snd_r}, {10'd0, 10'd255});
    ay_wr(4'd8, 8'h0F);
    ay_wr(4'd9, 8'h0F);
    clocks(200);
    check("all full left", snd_l, 10'd413);
    check("all full right", snd_r, 10'd413);
    en = 1'b0;
    clocks(2);
    check("card out: no sound", {snd_l, snd_r}, 20'd0);

    finish();
  end

  initial begin
    #500ms;
    $fatal(1, "timeout");
  end
endmodule
`default_nettype wire
