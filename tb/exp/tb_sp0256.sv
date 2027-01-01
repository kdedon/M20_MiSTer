// m20_sp0256 on the real AL2 ROM (+al2=<file>, either bit order; passes as
// skipped without it) against the reference model, one command written
// before a sample once LRQ has been high for GAP samples:
//   "daisy bell", 177 allophones, GAP 0: every take time, and the hash of
//     173306 samples;
//   "scott was here", GAP 1000, so the chip halts between allophones and
//     rings on to a period boundary before each take.
// Hash h = h * 31 + sample[15:0] over every sample from reset.
`timescale 1ns/1ps
`default_nettype none
module tb_sp0256;
  `include "tb_io.svh"

  localparam int DIV = 400;            // clocks per sample, short for speed

  localparam int N_DAISY = 177;
  localparam logic [7:0] DAISY [N_DAISY] = '{
    8'h21, 8'h14, 8'h31, 8'h31, 8'h2B, 8'h13, 8'h31, 8'h02, 8'h21, 8'h14, 8'h31, 8'h31, 8'h2B, 8'h13, 8'h31, 8'h02,
    8'h3D, 8'h0C, 8'h0C, 8'h23, 8'h02, 8'h10, 8'h13, 8'h02, 8'h31, 8'h17, 8'h3A, 8'h02, 8'h1A, 8'h38, 8'h37, 8'h34,
    8'h02, 8'h21, 8'h21, 8'h16, 8'h04, 8'h06, 8'h31, 8'h10, 8'h02, 8'h1B, 8'h1A, 8'h28, 8'h02, 8'h29, 8'h27, 8'h14,
    8'h31, 8'h2B, 8'h13, 8'h02, 8'h17, 8'h2D, 8'h02, 8'h28, 8'h17, 8'h02, 8'h12, 8'h0F, 8'h02, 8'h2D, 8'h0F, 8'h23,
    8'h02, 8'h0F, 8'h28, 8'h02, 8'h31, 8'h16, 8'h03, 8'h0C, 8'h11, 8'h02, 8'h2E, 8'h35, 8'h0B, 8'h0D, 8'h02, 8'h3F,
    8'h13, 8'h02, 8'h14, 8'h02, 8'h37, 8'h37, 8'h02, 8'h11, 8'h06, 8'h2D, 8'h0C, 8'h25, 8'h02, 8'h10, 8'h07, 8'h27,
    8'h0C, 8'h1A, 8'h0A, 8'h03, 8'h06, 8'h31, 8'h02, 8'h2A, 8'h1A, 8'h0B, 8'h0D, 8'h02, 8'h1A, 8'h28, 8'h3A, 8'h0E,
    8'h21, 8'h02, 8'h14, 8'h02, 8'h2A, 8'h07, 8'h27, 8'h0C, 8'h1A, 8'h0A, 8'h03, 8'h1C, 8'h18, 8'h0D, 8'h02, 8'h19,
    8'h1F, 8'h2D, 8'h02, 8'h2D, 8'h1E, 8'h29, 8'h02, 8'h37, 8'h2E, 8'h13, 8'h0D, 8'h02, 8'h0F, 8'h02, 8'h09, 8'h18,
    8'h38, 8'h02, 8'h12, 8'h0F, 8'h02, 8'h37, 8'h13, 8'h0D, 8'h02, 8'h18, 8'h23, 8'h02, 8'h14, 8'h02, 8'h1C, 8'h06,
    8'h31, 8'h37, 8'h0C, 8'h29, 8'h2D, 8'h02, 8'h10, 8'h14, 8'h15, 8'h02, 8'h28, 8'h3A, 8'h27, 8'h02, 8'h0D, 8'h1F,
    8'h00};
  localparam int T_DAISY [N_DAISY] = '{
    0, 728, 2752, 3672, 4592, 6088, 7836, 8756, 9211, 9939, 11963, 12883, 13803, 15299, 17047, 17967,
    18422, 19122, 19582, 20042, 21330, 21785, 23625, 25373, 25828, 26748, 27484, 29876, 30331, 31159, 32539, 33179,
    35295, 35750, 36478, 37206, 37850, 39865, 41613, 42533, 44373, 44828, 45724, 46552, 47640, 48095, 49457, 50285,
    52309, 53229, 54725, 56473, 56928, 57664, 58492, 58947, 60035, 60771, 61226, 62606, 63158, 63613, 64441, 64993,
    66281, 66736, 67288, 68376, 68831, 69751, 70395, 71370, 71830, 72604, 73059, 74531, 76279, 78027, 78992, 79447,
    79955, 81703, 82158, 84182, 84637, 85277, 85917, 86372, 87146, 88894, 89722, 90182, 92166, 92621, 94461, 95013,
    95841, 96301, 97129, 98121, 99096, 100844, 101764, 102219, 103378, 104206, 105954, 106919, 107374, 108202, 109290, 111682,
    112970, 113698, 114153, 116177, 116632, 117791, 118343, 119171, 119631, 120459, 121451, 122426, 122794, 123438, 124403, 124858,
    126146, 127894, 128722, 129177, 130005, 130741, 132103, 132558, 133198, 134670, 136418, 137383, 137838, 138390, 138845, 140330,
    140974, 142354, 142809, 144189, 144741, 145196, 145836, 147584, 148549, 149004, 149648, 150936, 151391, 153415, 153870, 154238,
    155986, 156906, 157546, 158006, 159368, 160196, 160651, 162491, 164515, 164975, 165430, 166518, 168910, 169738, 170193, 171158,
    172906};

  localparam int N_SCOTT = 13;
  localparam logic [7:0] SCOTT [N_SCOTT] = '{
    8'h37, 8'h29, 8'h17, 8'h02, 8'h11, 8'h00, 8'h2E, 8'h1E, 8'h2B, 8'h00, 8'h1B, 8'h3C, 8'h00};

  logic        ald = 1'b0;
  logic [7:0]  ald_data = 8'd0;
  logic        lrq, sby, stb;
  logic        rom_we = 1'b0;
  logic [10:0] rom_waddr = 11'd0;
  logic [7:0]  rom_wdata = 8'd0;
  logic signed [15:0] sample;

  m20_sp0256 #(.SAMPLE_DIV(DIV)) dut (
    .clk, .rst_n, .ald, .ald_data, .lrq, .sby, .rom_we, .rom_waddr, .rom_wdata,
    .sample, .sample_stb(stb)
  );

  // A tick arriving while the last sample is still being made.
  int overrun = 0;
  always @(posedge clk) if (rst_n && dut.tick_q && dut.st != 5'd0) overrun++;

  int t_take [N_DAISY];
  logic [7:0] code [N_DAISY];
  int ns, nz;
  logic [31:0] h;

  // Sample t is preceded by the write of the next command when LRQ has
  // been high for gap samples.
  task automatic run(input int n, input int gap, input int nsamp);
    int ci, tl;
    logic low;
    reset_dut();
    ci = 0; tl = 0; low = 1'b0; ns = 0; nz = 0; h = 32'd0;
    for (int t = 0; t < nsamp; t++) begin
      if (!lrq) low = 1'b1;
      else if (low) begin
        tl  = t;
        low = 1'b0;
        t_take[ci - 1] = t - 1;
      end
      if (ci < n && lrq && t >= tl + gap) begin
        @(posedge clk);
        ald      <= 1'b1;
        ald_data <= code[ci];
        @(posedge clk);
        ald <= 1'b0;
        ci++;
      end
      do @(posedge clk); while (!stb);
      h = h * 32'd31 + {16'h0000, sample};
      ns++;
      if (sample != 16'sd0) nz++;
    end
    if (low) t_take[ci - 1] = -1;
  endtask

  string      path;
  int         fd, nr, nbad;
  logic [7:0] raw [0:2047];

  initial begin
    if (!$value$plusargs("al2=%s", path)) path = "al2.bin";
    fd = $fopen(path, "rb");
    if (fd == 0) begin
      $display("SKIP: no %s", path);
      $display("PASS");
      $finish;
    end else begin
      nr = $fread(raw, fd);
      $fclose(fd);
      check("ROM size", nr, 2048);
      for (int i = 0; i < 2048; i++) begin
        @(posedge clk);
        rom_we    <= 1'b1;
        rom_waddr <= 11'(i);
        rom_wdata <= raw[0] == 8'h07 ?
                     {raw[i][0], raw[i][1], raw[i][2], raw[i][3], raw[i][4], raw[i][5], raw[i][6], raw[i][7]} : raw[i];
      end
      @(posedge clk) rom_we <= 1'b0;

      for (int i = 0; i < N_DAISY; i++) code[i] = DAISY[i];
      run(N_DAISY, 0, 173306);
      nbad = 0;
      for (int i = 0; i < N_DAISY; i++)
        if (t_take[i] != T_DAISY[i]) begin
          if (nbad == 0) $display("daisy: allophone %0d taken at %0d, model %0d", i, t_take[i], T_DAISY[i]);
          nbad++;
        end
      check("daisy: take times off", nbad, 0);
      check("daisy: samples", ns, 173306);
      check("daisy: non-zero samples", nz, 139618);
      check("daisy: hash", h, 32'h9A450018);

      for (int i = 0; i < N_DAISY; i++) code[i] = i < N_SCOTT ? SCOTT[i] : 8'h00;
      run(N_SCOTT, 1000, 16387);
      check("scott, halting: last take", t_take[N_SCOTT - 1], 15987);
      check("scott, halting: non-zero samples", nz, 9750);
      check("scott, halting: hash", h, 32'h2FDEAAB0);
      check("no tick overrun", overrun, 0);
      finish();
    end
  end
endmodule
`default_nettype wire
