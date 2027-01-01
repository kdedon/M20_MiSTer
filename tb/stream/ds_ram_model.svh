  // Bench stand-in for mem.  With RWRAND, a read of an address written the
  // same clock (either port) returns a random byte, as no_rw_check allows.
  logic [7:0] mem [0:TOT*512-1];
  logic coll_a, coll_b;
  assign coll_a = a_we || (b_we && b_addr == a_addr);
  assign coll_b = b_we || (a_we && a_addr == b_addr);
  always_ff @(posedge clk) begin
`ifdef RWRAND
    a_q <= coll_a ? 8'($urandom) : mem[a_addr];
    b_q <= coll_b ? 8'($urandom) : mem[b_addr];
`else
    a_q <= mem[a_addr];
    b_q <= mem[b_addr];
`endif
    if (a_we) mem[a_addr] <= a_d;
    if (b_we) mem[b_addr] <= b_d;
  end
  // port B read hit by a port A write, counted by the bench
  logic xcoll_b_q;
  always_ff @(posedge clk) xcoll_b_q <= a_we && a_addr == b_addr;
