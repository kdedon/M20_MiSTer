// Speech card (S. Baker): an SP0256-AL2 on port 0x41.
//
// Decode (22V10): A15-A0 = 0x0041, every bit.  A write strobes /ALD with
// D7-D0 on A8-A1.  A read drives D0 = LRQ asserted (1 = ready for the
// next allophone) and D1 = 0; D7-D2 float high.  The chip runs from its
// own 3.12 MHz crystal; its output goes to the card's amplifier, here
// into the core's audio.  No interrupt is wired.
//
// cs covers the strobe and its end clock (mainboard read mux).
`default_nettype none
module m20_speech (
  input  logic               clk,
  input  logic               rst_n,
  input  logic               en,          // card fitted
  input  logic               io_rd,
  input  logic               io_wr,
  input  logic               io_rd_end,
  input  logic               io_wr_end,
  input  logic [15:0]        io_addr,
  input  logic [15:0]        io_wdata,
  output logic               cs,
  output logic [7:0]         rdata,
  input  logic               rom_we,      // SP0256 mask ROM download
  input  logic [10:0]        rom_waddr,
  input  logic [7:0]         rom_wdata,
  output logic signed [15:0] audio
);

  assign cs = en && (io_rd || io_wr || io_rd_end || io_wr_end) && io_addr == 16'h0041;

  logic lrq, sby, stb;
  logic signed [15:0] sample;
  m20_sp0256 u_sp0256 (
    .clk, .rst_n, .ald(cs && io_wr_end), .ald_data(io_wdata[7:0]), .lrq, .sby,
    .rom_we, .rom_waddr, .rom_wdata, .sample, .sample_stb(stb)
  );

  assign rdata = {6'h3F, 1'b0, lrq};
  assign audio = en ? sample : 16'sd0;

  logic unused;
  assign unused = &{1'b0, sby, stb, io_wdata[15:8]};

endmodule
`default_nettype wire
