// OSD "Apply and reset" marker: pending while a setting the machine reads
// only at reset differs from the value it took at the last reset.
`default_nettype none
module m20_osd_apply #(
  parameter logic [127:0] MASK = 128'd0   // status bits read only at reset
) (
  input  logic         clk,
  input  logic         rst_n,     // options are taken while low
  input  logic [127:0] status,
  output logic         pending
);
  logic [127:0] applied_q = 128'd0;
  always_ff @(posedge clk) if (!rst_n) applied_q <= status & MASK;
  assign pending = (status & MASK) != applied_q;
endmodule
`default_nettype wire
