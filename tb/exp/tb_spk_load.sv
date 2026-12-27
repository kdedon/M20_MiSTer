// SP0256-AL2 ROM download through hps_io and m20_spk_load into
// m20_speech, both bit orders (al2.bin and the MAME dump), then
// allophone 0x3C against the reference model: LRQ, busy time, samples.
// Needs the ROM (+al2=<al2.bin>); passes as skipped without it.
`timescale 1ns/1ps
`default_nettype none
module tb_spk_load;
  `include "tb_io.svh"

  localparam int TICK = 4800;
  // Reference model, allophone 0x3C: samples until halted, non-zero
  // samples, hash h = h * 31 + sample[15:0], first sample.
  localparam int          REF_N   = 2484;
  localparam int          REF_NZ  = 2463;
  localparam logic [31:0] REF_H   = 32'h252E67AC;
  localparam logic [15:0] REF_S0  = 16'd3584;

  // ---- hps_io, file transfer only ----
  logic        fp_en = 1'b0, strobe = 1'b0;
  logic [15:0] din = 16'h0000;
  wire  [45:0] hps_bus;
  assign hps_bus[45:38] = 8'h00;
  assign hps_bus[35:33] = {fp_en, 1'b0, strobe};
  assign hps_bus[31:16] = din;

  wire        ioctl_download, ioctl_wr;
  wire [15:0] ioctl_index;
  wire [26:0] ioctl_addr;
  wire  [7:0] ioctl_dout;
  hps_io #(.CONF_STR("M20;;")) u_hps (
    .clk_sys(clk), .HPS_BUS(hps_bus),
    .ioctl_download, .ioctl_index, .ioctl_wr, .ioctl_addr, .ioctl_dout, .ioctl_wait(1'b0)
  );

  wire        rom_we;
  wire [10:0] rom_waddr;
  wire  [7:0] rom_wdata;
  m20_spk_load u_load (
    .clk, .ioctl_download, .ioctl_wr, .sel(ioctl_index[7:0] == 8'hC0 || ioctl_index[5:0] == 6'd9), .ioctl_addr, .ioctl_dout,
    .we(rom_we), .addr(rom_waddr), .data(rom_wdata)
  );

  logic        cs8;
  logic [7:0]  rdata8;
  logic signed [15:0] audio;
  m20_speech dut (
    .clk, .rst_n, .en(1'b1), .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .cs(cs8), .rdata(rdata8), .rom_we, .rom_waddr, .rom_wdata, .audio
  );
  assign rd_mux = cs8 ? {8'hFF, rdata8} : 16'hFFFF;

  localparam logic [15:0] PORT = 16'h0041;

  task automatic word(input logic [15:0] w);
    @(posedge clk) begin din <= w; strobe <= 1'b1; end
    @(posedge clk) strobe <= 1'b0;
    clocks(3);
  endtask

  task automatic cmd_begin(input logic [7:0] c);
    @(posedge clk) fp_en <= 1'b1;
    word({8'h00, c});
  endtask

  task automatic cmd_end();
    @(posedge clk) fp_en <= 1'b0;
    clocks(4);
  endtask

  // Main_MiSTer: index, extension, download on, data, download off.
  // The core sits in reset while a download runs.
  task automatic download(input logic [7:0] index, input logic [7:0] img [0:2047]);
    rst_n <= 1'b0;
    cmd_begin(8'h55); word({8'h00, index}); cmd_end();
    cmd_begin(8'h56); word(16'h524F); word(16'h4D00); cmd_end();
    cmd_begin(8'h53); word(16'h00FF); cmd_end();
    cmd_begin(8'h54);
    for (int i = 0; i < 2048; i++) word({8'h00, img[i]});
    cmd_end();
    cmd_begin(8'h53); word(16'h0000); cmd_end();
  endtask

  int          ns, nz;
  logic [31:0] h;
  logic [15:0] s0;
  logic        cap = 1'b0;
  always @(posedge clk)
    if (cap && dut.u_sp0256.sample_stb) begin
      if (ns == 0) s0 <= dut.u_sp0256.sample;
      h  <= h * 32'd31 + {16'h0000, dut.u_sp0256.sample};
      ns <= ns + 1;
      if (dut.u_sp0256.sample != 16'sd0) nz <= nz + 1;
    end

  int nwe = 0, nbad = 0;
  logic [7:0] want [0:2047];
  always @(posedge clk) if (rom_we) begin
    nwe++;
    if (rom_wdata !== want[rom_waddr]) nbad++;
  end

  logic [7:0] b;
  longint     t;

  task automatic play(input string what);
    clocks(16);
    reset_dut();
    clocks(2 * TICK);
    io_read8(PORT, b);
    check({what, ": idle status"}, b, 8'hFD);
    ns = 0; nz = 0; h = 32'd0;
    io_write(PORT, 16'h003C);
    fork begin wait (dut.u_sp0256.lrq); cap = 1'b1; end join_none
    io_read8(PORT, b);
    check({what, ": busy after write"}, b, 8'hFC);
    t = cyc;
    do io_read8(PORT, b); while (!b[0]);
    // Halted, a command is taken at the next noise period boundary.
    check_range({what, ": 3C taken within a noise period"}, cyc - t, 1, 65 * TICK + 100);
    // A second command waits in the latch until 3C ends.
    io_write(PORT, 16'h0000);
    io_read8(PORT, b);
    check({what, ": second command waits"}, b, 8'hFC);
    while (!dut.u_sp0256.lrq) @(posedge clk);
    cap = 1'b0;
    check({what, ": samples of 3C"}, ns, REF_N);
    check({what, ": non-zero samples"}, nz, REF_NZ);
    check({what, ": sample hash"}, h, REF_H);
    check({what, ": first sample"}, s0, REF_S0);
  endtask

  string      path;
  int         fd, n;
  logic [7:0] raw [0:2047];
  logic [7:0] mame [0:2047];

  initial begin
    if (!$value$plusargs("al2=%s", path)) path = "al2.bin";
    fd = $fopen(path, "rb");
    if (fd == 0) begin
      $display("SKIP: no %s", path);
      $display("PASS");
      $finish;
    end else begin
      n = $fread(raw, fd);
      $fclose(fd);
      check("al2.bin size", n, 2048);
      check("al2.bin bit order", raw[0], 8'h07);
      for (int i = 0; i < 2048; i++)
        mame[i] = {raw[i][0], raw[i][1], raw[i][2], raw[i][3], raw[i][4], raw[i][5], raw[i][6], raw[i][7]};
      want = mame;
      reset_dut();

      download(8'hC0, raw);
      check("boot3.rom writes", nwe, 2048);
      check("boot3.rom bytes", nbad, 0);
      play("boot3.rom, al2.bin");

      nwe = 0;
      download(8'h09, mame);
      check("OSD writes", nwe, 2048);
      check("OSD bytes", nbad, 0);
      play("OSD, MAME dump");

      // Other downloads leave the ROM alone.
      nwe = 0;
      download(8'h07, raw);
      check("APB slot: no writes", nwe, 0);
      play("after APB download");
      finish();
    end
  end

  initial begin
    #2s;
    $fatal(1, "timeout");
  end
endmodule
`default_nettype wire
