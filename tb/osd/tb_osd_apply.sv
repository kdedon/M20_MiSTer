// Apply-and-reset marker bench, run with the RESET_MASK from M20.sv.
// RESET_BITS lists the options the RTL reads only at reset.
`timescale 1ns/1ps
module tb_osd_apply;
  parameter logic [127:0] MASK = 128'd0;
  localparam logic [127:0] RESET_BITS = 128'h73FFE;   // 1-13, 16-18

  logic clk = 1'b0, rst_n = 1'b0, pending;
  logic [127:0] status = 128'd0;
  int checks = 0, fails = 0;
  always #10 clk = ~clk;

  m20_osd_apply #(.MASK(MASK)) dut (.clk, .rst_n, .status, .pending);

  task automatic tick(int n = 2); repeat (n) @(posedge clk); #1; endtask
  task automatic expect_p(logic want, string what);
    checks++;
    if (pending !== want) begin fails++; $display("FAIL: %s: pending %b, want %b", what, pending, want); end
  endtask
  task automatic do_reset(); rst_n = 1'b0; tick(3); rst_n = 1'b1; tick(); endtask

  initial begin
    // Power-on: Main writes the CFG options while reset is held.
    tick(3);
    status = 128'h1800_0000_0000_0000_0000_0000_0005_A6B4;
    tick(3);
    rst_n = 1'b1; tick();
    expect_p(1'b0, "after power-on and first options");
    for (int b = 1; b < 128; b++) begin
      status[b] = ~status[b]; tick();
      if (RESET_BITS[b]) begin
        expect_p(1'b1, $sformatf("bit %0d changed", b));
        status[b] = ~status[b]; tick();
        expect_p(1'b0, $sformatf("bit %0d changed back", b));
        status[b] = ~status[b]; tick();
        do_reset();
        expect_p(1'b0, $sformatf("bit %0d applied by reset", b));
      end else begin
        expect_p(1'b0, $sformatf("live bit %0d changed", b));
        status[b] = ~status[b]; tick();
      end
    end
    $display("%0d checks, %0d FAIL", checks, fails);
    if (fails == 0) $display("PASS"); else $display("FAIL: %0d of %0d", fails, checks);
    $finish;
  end
endmodule
