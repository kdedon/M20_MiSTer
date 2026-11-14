// ROM0: the boot EPROM pair U54 (H, D15-D8) / U65 (L, D7-D0) and the three
// extension pairs U55/U66, U56/U67, U57/U68, selected by U36 O0, O4, O5, O6
// (PROM blocks ROM0 0000, 10000, 14000, 18000).  CPU A1-A13 address a
// pair; each socket is a 16 KB block.  The sockets take 2732s or 2764s: an
// image of 8 KB or less ignores A13, so it appears twice in its block.
//
// Two boot images are held (slot 0 ROM 2.x, slot 1 ROM 1.x); U54/U65 reads
// the slot chosen at reset: pick, or the other slot when pick is empty.
//
// Loader (byte 2k = word k bits 15:8, byte 2k+1 = bits 7:0):
//   boot image ld_ext = 0, up to 16 KB into slot ld_slot
//   extension  ld_ext = 1, up to 48 KB, 16 KB per socket from U55/U66;
//              sockets past the image end read 0xFFFF
// ld_start (download begins) forgets the previous image's size.
// Read is registered.
`default_nettype none
module m20_boot_rom (
  input  logic        clk,
  input  logic        rst_n,      // boot slot sampled while low
  input  logic        pick,       // preferred boot slot
  output logic [1:0]  loaded,     // boot slots holding an image
  output logic        boot,       // slot the next reset selects
  input  logic [2:0]  blk,        // U36 select: 0 boot, 4-6 extension, others empty
  input  logic [13:1] addr,       // CPU word address A13-A1
  output logic [15:0] q,
  input  logic        ld_start,
  input  logic        ld_ext,
  input  logic        ld_slot,
  input  logic        ld_we,
  input  logic [15:0] ld_addr,
  input  logic [7:0]  ld_data
);
  // Sockets: 0-1 boot slots, 2-4 extension.
  (* ramstyle = "M10K" *) logic [7:0] rom_h [0:40959];
  (* ramstyle = "M10K" *) logic [7:0] rom_l [0:40959];
  logic [7:0] q_h, q_l;

  // Per socket: image loaded, image above 8 KB.  Kept across machine
  // resets; power-up value 0 (nothing loaded).
  logic [1:0] loaded_q = 2'b00;
  logic [4:2] fitted_q = 3'b000;
  logic [4:0] big_q    = 5'b00000;
  logic       slot_q   = 1'b0;

  logic [2:0] ld_sock;
  logic       ld_ok;
  assign ld_sock = ld_ext ? {1'b0, ld_addr[15:14]} + 3'd2 : {2'b00, ld_slot};
  assign ld_ok   = ld_ext ? (ld_addr[15:14] != 2'd3) : (ld_addr[15:14] == 2'd0);

  always_ff @(posedge clk)
    if (ld_we && ld_ok && !ld_ext) loaded_q[ld_slot] <= 1'b1;

  always_ff @(posedge clk) begin
    if (ld_start && ld_ext)            fitted_q <= 3'b000;
    else if (ld_we && ld_ok && ld_ext) fitted_q[ld_sock] <= 1'b1;
  end

  always_ff @(posedge clk) begin
    if (ld_start) begin
      if (ld_ext) big_q[4:2] <= 3'b000;
      else        big_q[ld_sock] <= 1'b0;
    end else if (ld_we && ld_ok && ld_addr[13]) begin
      big_q[ld_sock] <= 1'b1;
    end
  end

  assign loaded = loaded_q;
  assign boot   = (loaded_q[pick] || !loaded_q[!pick]) ? pick : !pick;

  always_ff @(posedge clk) if (!rst_n) slot_q <= boot;

  logic [2:0] sock;
  logic       sock_ok;
  always_comb begin
    sock    = {2'b00, slot_q};
    sock_ok = 1'b1;
    unique case (blk)
      3'd0:    sock = {2'b00, slot_q};
      3'd4:    sock = 3'd2;
      3'd5:    sock = 3'd3;
      3'd6:    sock = 3'd4;
      default: sock_ok = 1'b0;
    endcase
  end

  logic [15:0] ra, wa;
  assign ra = {sock, addr[13] & big_q[sock], addr[12:1]};
  assign wa = {ld_sock, ld_addr[13:1]};

  always_ff @(posedge clk) begin
    if (ld_we && ld_ok && !ld_addr[0]) rom_h[wa] <= ld_data;
    q_h <= rom_h[ra];
  end
  always_ff @(posedge clk) begin
    if (ld_we && ld_ok && ld_addr[0]) rom_l[wa] <= ld_data;
    q_l <= rom_l[ra];
  end

  // Empty socket: nothing drives the bus.
  logic empty_q;
  logic [4:0] fitted;
  assign fitted = {fitted_q, loaded_q};
  always_ff @(posedge clk) empty_q <= !sock_ok || !fitted[sock];

  assign q = empty_q ? 16'hFFFF : {q_h, q_l};
endmodule
`default_nettype wire
