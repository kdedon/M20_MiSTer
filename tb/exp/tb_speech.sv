// m20_speech on the Z8001 I/O bus: decode (0x41 only, nothing with the
// card out), the LRQ handshake with and without a ROM, a write while
// busy dropped, and the samples of three allophones from a synthetic ROM
// against the reference model, written with the polling loop of the
// card's demo (wait for D0, OUTB).
`timescale 1ns/1ps
`default_nettype none
module tb_speech;
  `include "tb_io.svh"

  localparam int TICK = 4800;          // clocks per sample
  localparam int NEXP = 2100;

  logic        en = 1'b1;
  logic        cs8;
  logic [7:0]  rdata8;
  logic        rom_we = 1'b0;
  logic [10:0] rom_waddr = 11'd0;
  logic [7:0]  rom_wdata = 8'd0;
  logic signed [15:0] audio;

  m20_speech dut (
    .clk, .rst_n, .en, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .cs(cs8), .rdata(rdata8), .rom_we, .rom_waddr, .rom_wdata, .audio
  );

  assign rd_mux = cs8 ? {8'hFF, rdata8} : 16'hFFFF;

  localparam logic [15:0] PORT = 16'h0041;

  logic [7:0]  rom_img [0:2047];
  logic [15:0] exp_s [0:NEXP-1];
  logic [15:0] w;
  logic [7:0]  b;

  int n8 = 0;
  always @(posedge clk) if (cs8) n8++;

  task automatic probe(input logic [15:0] a, input bit exp8, input string what);
    int s8;
    s8 = n8;
    io_read(a, w);
    check({what, " select"}, n8 != s8, exp8);
    s8 = n8;
    io_write(a, 16'h0000);
    check({what, " write select"}, n8 != s8, exp8);
  endtask

  // Samples, from the clock after the first allophone write.
  logic        cap = 1'b0;
  int          ns = 0, nz = 0;
  logic [15:0] got [0:NEXP-1];
  always @(posedge clk)
    if (cap && dut.u_sp0256.sample_stb && ns < NEXP) begin
      got[ns] <= dut.u_sp0256.sample;
      ns <= ns + 1;
      if (dut.u_sp0256.sample != 16'sd0) nz <= nz + 1;
    end

  // Audio must follow the sample (card fitted) or stay 0.
  int bad_audio = 0;
  always @(posedge clk) if (audio !== (en ? dut.u_sp0256.sample : 16'sd0)) bad_audio++;

  // Clocks from a write until D0 reads 1 again.
  task automatic say(input logic [7:0] code, output longint wait_clk);
    longint t0;
    do io_read8(PORT, b); while (!b[0]);
    io_write(PORT, {8'h00, code});
    t0 = cyc;
    do io_read8(PORT, b); while (!b[0]);
    wait_clk = cyc - t0;
  endtask

  longint t;
  int     nbad;

  initial begin
    for (int i = 0; i < 2048; i++) rom_img[i] = 8'h00;
    $readmemh("sp0256_test.hex", rom_img);
    $readmemh("sp0256_test_exp.hex", exp_s);
    reset_dut();

    // ---- decode ----
    probe(16'h0041, 1, "0x41");
    probe(16'h0040, 0, "0x40");
    probe(16'h0043, 0, "0x43");
    probe(16'h0241, 0, "0x241");
    probe(16'h8041, 0, "0x8041");
    probe(16'h0141, 0, "0x141");
    clocks(2 * TICK);

    // ---- no ROM: LRQ handshake, silence ----
    io_read8(PORT, b);
    check("idle status", b, 8'hFD);
    io_write(PORT, 16'h0005);
    io_read8(PORT, b);
    check("busy after write", b, 8'hFC);
    io_write(PORT, 16'h0007);            // dropped: LRQ not asserted
    check("write while busy dropped", dut.u_sp0256.ald_q, 8'h05);
    t = cyc;
    do io_read8(PORT, b); while (!b[0]);
    // Halted, a command is taken at the next noise period boundary.
    check_range("ready within a noise period", cyc - t, 1, 65 * TICK + 100);
    clocks(3 * TICK);
    check("no ROM: silent", audio, 16'sd0);
    check("no ROM: halted", dut.u_sp0256.sby, 1'b1);

    // ---- card out ----
    en = 1'b0;
    probe(16'h0041, 0, "0x41, card out");
    en = 1'b1;

    // ---- ROM ----
    for (int i = 0; i < 2048; i++) begin
      @(posedge clk);
      rom_we    <= 1'b1;
      rom_waddr <= 11'(i);
      rom_wdata <= rom_img[i];
    end
    @(posedge clk) rom_we <= 1'b0;
    reset_dut();

    // First allophone: halted, so taken at the next sample.
    do io_read8(PORT, b); while (!b[0]);
    io_write(PORT, 16'h0000);
    cap = 1'b1;
    t = cyc;
    do io_read8(PORT, b); while (!b[0]);
    check_range("00 taken within a sample", cyc - t, 1, TICK + 100);
    // The next waits in the latch until 00 ends.
    say(8'h01, t);
    $display("01 waited %0d samples", t / TICK);
    check_range("01 waits for 00", t, 250 * TICK, 300 * TICK);
    say(8'h02, t);
    $display("02 waited %0d samples", t / TICK);
    check_range("02 waits for 01", t, 1700 * TICK, 1780 * TICK);
    wait (ns == NEXP);

    nbad = 0;
    for (int i = 0; i < NEXP; i++)
      if (got[i] !== exp_s[i]) begin
        if (nbad < 8) $display("sample %0d: got %h expected %h", i, got[i], exp_s[i]);
        nbad++;
      end
    check("samples matching the model", NEXP - nbad, NEXP);
    check_range("non-zero samples", nz, 1000, NEXP);
    check("audio follows the chip", bad_audio, 0);
    finish();
  end

  initial begin
    #400ms;
    $fatal(1, "timeout: %0d samples", ns);
  end
endmodule
`default_nettype wire
