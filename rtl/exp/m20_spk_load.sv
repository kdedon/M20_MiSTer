// SP0256-AL2 mask ROM download: boot3.rom (index 0xC0) or the OSD slot
// (index 4), 2 KB.  The al2.bin published with Microchip's permission has
// every byte bit-reversed against the MAME dump: it starts 0x07, MAME's
// 0xE0.  Byte 0 picks the order for the whole file.
`default_nettype none
module m20_spk_load (
  input  logic        clk,
  input  logic        ioctl_download,
  input  logic        ioctl_wr,
  input  logic [15:0] ioctl_index,
  input  logic [26:0] ioctl_addr,
  input  logic [7:0]  ioctl_dout,
  output logic        we,
  output logic [10:0] addr,
  output logic [7:0]  data
);

  assign we   = ioctl_download && ioctl_wr && (ioctl_index[7:0] == 8'hC0 || ioctl_index[5:0] == 6'd4) &&
                ioctl_addr[26:11] == 16'd0;
  assign addr = ioctl_addr[10:0];

  logic rev_q = 1'b0;
  logic rev;
  assign rev = (ioctl_addr[10:0] == 11'd0) ? (ioctl_dout == 8'h07) : rev_q;
  always_ff @(posedge clk) if (we) rev_q <= rev;
  assign data = rev ? {ioctl_dout[0], ioctl_dout[1], ioctl_dout[2], ioctl_dout[3],
                       ioctl_dout[4], ioctl_dout[5], ioctl_dout[6], ioctl_dout[7]} : ioctl_dout;

  logic unused;
  assign unused = &{1'b0, ioctl_index[15:8]};

endmodule
`default_nettype wire
