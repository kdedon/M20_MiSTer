// AY-3-8910 sound card (S. Baker's M20 sound board).
//
// Decode: all of A15-A0, standard I/O, B/W ignored.
//   0x43  write: register address (BDIR BC1 = 11); read: 0xFD
//   0x45  write: register data (10); read: register data (01)
// The PSG clock is the bus 4 MHz halved: ce_usart, 16 MHz / 8.  The AY's
// own chip select needs DA7-DA4 = 0 in the address byte.  IOA/IOB are
// unconnected and read High.  No interrupt.
//
// Stereo jack: A through 1.6K to both sides, B through 1K to the left, C
// through 1K to the right: left = B + 5/8 A, right = C + 5/8 A.
`default_nettype none
module m20_sound (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       en,             // card fitted
  input  logic       ce_psg,         // 2 MHz
  input  logic       io_rd,
  input  logic       io_wr,
  input  logic       io_rd_end,
  input  logic       io_wr_end,
  input  logic [15:0] io_addr,
  input  logic [7:0] io_wdata,
  output logic       cs,
  output logic [7:0] rdata,
  output logic [9:0] snd_l,
  output logic [9:0] snd_r
);
  localparam logic [15:0] PORT_REG = 16'h0043;
  localparam logic [15:0] PORT_VAL = 16'h0045;
  // Board ID on a 0x43 read: D0 = 1, D1 = 0 from the decode PAL.
  localparam logic [7:0]  REG_ID   = 8'hFD;

  logic strobe, cs_reg, cs_val;
  assign strobe = io_rd || io_wr || io_rd_end || io_wr_end;
  assign cs_reg = en && strobe && io_addr == PORT_REG;
  assign cs_val = en && strobe && io_addr == PORT_VAL;
  assign cs     = cs_reg || cs_val;

  // Address latch: the AY ignores data writes and reads after an address
  // byte with DA7-DA4 set.
  logic [3:0] addr_q;
  logic       addr_ok_q;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      addr_q    <= 4'd0;
      addr_ok_q <= 1'b1;
    end else if (io_wr_end && cs_reg) begin
      addr_q    <= io_wdata[3:0];
      addr_ok_q <= io_wdata[7:4] == 4'd0;
    end
  end

  logic psg_wr;
  assign psg_wr = io_wr_end && cs_val && addr_ok_q;

  logic [7:0] psg_dout, a, b, c, ioa_out, iob_out;
  logic       ioa_oe, iob_oe, psg_sample;
  logic [9:0] psg_sum;

  jt49 #(.COMP(3'b000), .MUTE_NULL_PERIOD(0)) u_psg (
    .rst_n(rst_n), .clk(clk), .clk_en(ce_psg),
    .addr(addr_q), .cs_n(!psg_wr), .wr_n(!psg_wr), .din(io_wdata),
    .sel(1'b1), .dout(psg_dout), .sound(psg_sum), .A(a), .B(b), .C(c), .sample(psg_sample),
    .IOA_in(ioa_oe ? ioa_out : 8'hFF), .IOA_out(ioa_out), .IOA_oe(ioa_oe),
    .IOB_in(iob_oe ? iob_out : 8'hFF), .IOB_out(iob_out), .IOB_oe(iob_oe)
  );

  // dout follows addr_q every clock, so it holds through the end clock.
  always_comb begin
    rdata = 8'hFF;
    if (cs_reg)                   rdata = REG_ID;
    else if (cs_val && addr_ok_q) rdata = psg_dout;
  end

  logic [9:0] a58;
  assign a58 = {3'b000, a[7:1]} + {5'b00000, a[7:3]};
  always_ff @(posedge clk) begin
    if (!rst_n || !en) begin
      snd_l <= 10'd0;
      snd_r <= 10'd0;
    end else begin
      snd_l <= {2'b00, b} + a58;
      snd_r <= {2'b00, c} + a58;
    end
  end

  logic unused_ok;
  assign unused_ok = &{1'b0, psg_sum, psg_sample, a[0]};
endmodule
`default_nettype wire
