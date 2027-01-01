// Firmware downloads from Main into the ROM sockets, the APB card and the
// speech chip.
//
//   index        file                 region
//   0x00         boot0.rom, FC0       ROM 2.x slot, combined image
//   0x40         boot1.rom            ROM 1.x slot, combined image
//   0x80         boot2.rom            APB ROM (0000-3FFF), microcode (4000-47FF)
//   0xC0         boot3.rom            SP0256-AL2 ROM
//   FC1          ROM 1.x image        ROM 1.x slot, combined image
//   FC2 / FC3    ROM 2.x H / L        ROM 2.x slot, even / odd bytes
//   FC4 / FC5    ROM 1.x H / L        ROM 1.x slot, even / odd bytes
//   FC6          extension ROM        extension sockets
//   FC7          APB ROM              as boot2.rom: 16 KB, or 18 KB with microcode
//   FC8          8086 microcode       hex text, one word per line
//   FC9          SP0256-AL2 ROM
//
// An FC pick index is (extension << 6) | n.  A one-chip dump of 4 KB (2732)
// or 8 KB (2764) fills its byte lane of the slot.  A slot picked as one
// chip is bad until the other chip is picked.
//
// Main loads remembered picks before the boot files.  A region written by a
// pick ignores boot file writes until the core is loaded again; the rest of
// that boot file loads.  Index 0x00 is a boot file only in the start-up
// phase: later it is an FC0 pick.
//
// Main sends the legacy boot.rom last, also at 0x00.  A start-up 0x00
// download after another boot index download is dropped.  A boot.rom with
// no boot0-3.rom can't be told from boot0.rom and loads into the ROM 2.x
// slot.
`default_nettype none
module m20_rom_load #(
  parameter bit MASK = 1'b1           // 0: boot files overwrite picks
) (
  input  logic        clk,
  input  logic        boot_phase,     // Main's start-up downloads still running
  input  logic        ioctl_download,
  input  logic        ioctl_wr,
  input  logic [15:0] ioctl_index,
  input  logic [26:0] ioctl_addr,
  input  logic [7:0]  ioctl_dout,
  output logic        busy,           // hold the machine in reset
  output logic [1:0]  bad,            // boot slot with an unmatched chip pick
  input  logic        boot_sel,       // slot the next reset selects
  input  logic        quiet,          // reset pressed or OSD open
  output logic        bad_info,       // OSD message request, rises after each reset
  // boot and extension sockets
  output logic        rom_wr,
  output logic [15:0] rom_addr,
  output logic [7:0]  rom_data,
  output logic        rom_ext,
  output logic        rom_slot,
  output logic        rom_start,
  // APB image
  output logic        apb_we,
  output logic [14:0] apb_addr,
  output logic [7:0]  apb_data,
  // SP0256-AL2 ROM download selected
  output logic        spk_sel
);
  logic [5:0] fc;
  logic       b0, b1, b2, b3, boot;
  assign fc   = ioctl_index[5:0];
  assign b0   = ioctl_index[7:0] == 8'h00;
  assign b1   = ioctl_index[7:0] == 8'h40;
  assign b2   = ioctl_index[7:0] == 8'h80;
  assign b3   = ioctl_index[7:0] == 8'hC0;
  assign boot = boot_phase && (b0 || b1 || b2 || b3);

  // Regions written by a pick.  Power-up value 0; never cleared.
  logic [1:0] pk_slot = 2'b00;
  logic       pk_apb  = 1'b0, pk_uc = 1'b0, pk_spk = 1'b0;

  // ---- boot and extension sockets --------------------------------------------
  logic whole, split, lane, slot, ext, slot_dl, slot_drop, legacy;
  assign whole   = b0 || b1 || fc == 6'd1;
  assign split   = fc >= 6'd2 && fc <= 6'd5;
  assign lane    = fc == 6'd3 || fc == 6'd5;
  assign ext     = fc == 6'd6;
  assign slot    = split ? fc >= 6'd4 : !b0;
  assign slot_dl = whole || split || ext;
  assign slot_drop = (MASK && boot && pk_slot[slot]) || legacy;

  logic dl_q = 1'b0;
  always_ff @(posedge clk) dl_q <= ioctl_download;

  // A boot index download has ended.  Power-up value 0; never cleared.
  logic boot_seen = 1'b0;
  always_ff @(posedge clk)
    if (dl_q && !ioctl_download && boot) boot_seen <= 1'b1;
  assign legacy = boot && b0 && boot_seen;

  logic slot_ok;
  always_comb begin
    if (split)    slot_ok = ioctl_addr[26:13] == 14'd0;
    else if (ext) slot_ok = ioctl_addr[26:16] == 11'd0;
    else          slot_ok = ioctl_addr[26:14] == 13'd0;
  end

  assign rom_wr    = ioctl_download && ioctl_wr && slot_dl && slot_ok && !slot_drop;
  assign rom_addr  = split ? {ioctl_addr[14:0], lane} : ioctl_addr[15:0];
  assign rom_data  = ioctl_dout;
  assign rom_ext   = ext;
  assign rom_slot  = slot;
  assign rom_start = ioctl_download && !dl_q && slot_dl && !slot_drop;

  always_ff @(posedge clk)
    if (rom_wr && !boot && !ext) pk_slot[slot] <= 1'b1;

  // Per slot and lane: written by a pick.  A combined image counts as both
  // lanes.
  logic [1:0] pk_h = 2'b00, pk_l = 2'b00;
  logic       pk_go, pk_lh, pk_ll;
  assign pk_go = !boot && !ext;
  assign pk_lh = !split || !lane;
  assign pk_ll = !split || lane;
  always_ff @(posedge clk)
    if (rom_wr && pk_go) begin
      if (pk_lh) pk_h[slot] <= 1'b1;
      if (pk_ll) pk_l[slot] <= 1'b1;
    end
  assign bad = pk_h ^ pk_l;
  assign bad_info = bad[boot_sel] && !quiet && !busy;

  // ---- APB image ---------------------------------------------------------------
  logic apb_dl, apb_wr;
  assign apb_dl = b2 || fc == 6'd7;
  assign apb_wr = ioctl_download && ioctl_wr && apb_dl && ioctl_addr[26:15] == 12'd0 &&
                  !(MASK && boot && (ioctl_addr[14] ? pk_uc : pk_apb));

  // Microcode as text: hex digits accumulate, a line end writes the word as
  // four bytes at 4000 + 4n (low 21 bits, little endian).  The last line may
  // lack its line end.
  logic        hex_dl, hex_wr, hex_d, hex_nl, hex_end;
  logic [3:0]  nib;
  assign hex_dl = fc == 6'd8;
  assign hex_wr = ioctl_download && ioctl_wr && hex_dl;
  always_comb begin
    hex_d = 1'b1;
    nib   = ioctl_dout[3:0];
    if (ioctl_dout >= "0" && ioctl_dout <= "9")      nib = ioctl_dout[3:0];
    else if (ioctl_dout >= "A" && ioctl_dout <= "F") nib = ioctl_dout[3:0] + 4'd9;
    else if (ioctl_dout >= "a" && ioctl_dout <= "f") nib = ioctl_dout[3:0] + 4'd9;
    else                                             hex_d = 1'b0;
  end
  assign hex_nl = hex_wr && ioctl_dout == 8'h0A;

  logic        hex_mode = 1'b0;
  logic        uc_have = 1'b0;      // digits since the last line end
  logic [20:0] uc_acc;
  logic [20:0] uc_word;
  logic [9:0]  uc_n;                // words written; 512 ends the table
  logic [8:0]  uc_wi;
  logic        uc_out = 1'b0;       // writing uc_word, byte uc_bi
  logic [1:0]  uc_bi = 2'd0;
  always_ff @(posedge clk) if (ioctl_download && !dl_q) hex_mode <= hex_dl;
  assign hex_end = dl_q && !ioctl_download && hex_mode;

  always_ff @(posedge clk) begin
    if (ioctl_download && !dl_q) begin
      uc_have <= 1'b0;
      uc_n    <= 10'd0;
    end else if (hex_wr && hex_d) begin
      uc_acc  <= uc_have ? {uc_acc[16:0], nib} : {17'd0, nib};
      uc_have <= 1'b1;
    end else if ((hex_nl || hex_end) && uc_have) begin
      uc_have <= 1'b0;
      if (!uc_n[9]) begin
        uc_word <= uc_acc;
        uc_wi   <= uc_n[8:0];
        uc_n    <= uc_n + 10'd1;
      end
    end
  end

  always_ff @(posedge clk) begin
    if ((hex_nl || hex_end) && uc_have && !uc_n[9]) begin
      uc_out <= 1'b1;
      uc_bi  <= 2'd0;
    end else if (uc_out) begin
      uc_out <= uc_bi != 2'd3;
      uc_bi  <= uc_bi + 2'd1;
    end
  end

  always_comb begin
    apb_we   = apb_wr;
    apb_addr = ioctl_addr[14:0];
    apb_data = ioctl_dout;
    if (uc_out) begin
      apb_we   = 1'b1;
      apb_addr = {4'b1000, uc_wi, uc_bi};
      unique case (uc_bi)
        2'd0:    apb_data = uc_word[7:0];
        2'd1:    apb_data = uc_word[15:8];
        2'd2:    apb_data = {3'b000, uc_word[20:16]};
        default: apb_data = 8'h00;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (apb_wr && !boot && !ioctl_addr[14]) pk_apb <= 1'b1;
    if ((apb_wr && !boot && ioctl_addr[14]) || uc_out) pk_uc <= 1'b1;
  end

  // ---- SP0256-AL2 ----------------------------------------------------------------
  assign spk_sel = (b3 && !(MASK && boot && pk_spk)) || fc == 6'd9;
  always_ff @(posedge clk)
    if (ioctl_download && ioctl_wr && fc == 6'd9) pk_spk <= 1'b1;

  assign busy = ioctl_download || dl_q || uc_out;

  logic unused;
  assign unused = &{1'b0, ioctl_index[15:8]};
endmodule
`default_nettype wire
