// Firmware downloads through hps_io and m20_rom_load into the boot ROM
// sockets, the APB card and the speech ROM loader, in Main's order: FC
// picks, then boot0-3.rom while the start-up phase runs.  Synthetic images.
//   +scen=1  boot files only, checked cycle by cycle against a reference
//            decode of the boot indexes (boot0 slot 0, boot1 slot 1, boot2
//            APB, boot3 speech)
//   +scen=2  ROM 1.x image pick: boot1 dropped, the rest loads
//   +scen=3  split picks, 2732 into slot 0 and 2764 into slot 1, then an
//            FC0 pick and the extension ROM after the start-up phase
//   +scen=4  APB ROM, microcode (hex text) and SP0256 picks
//   +scen=5  APB ROM pick only: boot2's microcode still loads
//   +scen=6  ROM 2.x 2764 H pick alone, then a 2732 L: the slot is bad
//            until L arrives, whatever its size
//   +scen=7  boot0-3, then a legacy boot.rom at 0x00: dropped; an FC0
//            pick after start-up still loads
//   +scen=8  boot1-3 without boot0, then boot.rom: slot 0 stays empty
//   +scen=9  lone H pick: an OSD message request after each reset while
//            the boot slot is bad, none with a good boot slot
//   +scen=10 a remembered 2732 H pick, the board's boot files (boot1-3,
//            legacy boot.rom at index 0), then H and L picked again with
//            extension index 1: boot.rom stays off slot 0, which is bad
//            until L arrives
// MASK=0 builds the loader without the region mask (negative control).
`timescale 1ns/1ps
`default_nettype none
module tb_rom_load;
  parameter bit MASK = 1'b1;

  logic clk = 1'b0;
  always #10.4167 clk = ~clk;

  int errors = 0, checks = 0;
  task automatic check(input string what, input longint got, input longint exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $display("FAIL %s: got %0h expected %0h", what, got, exp);
    end
  endtask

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

  // ---- DUT ----
  logic        boot_phase = 1'b1, quiet = 1'b1;
  wire  [1:0]  bad;
  wire         bad_info, busy, rom_wr, rom_ext, rom_slot, rom_start, apb_we, spk_sel;
  wire  [15:0] rom_addr;
  wire  [7:0]  rom_data, apb_data;
  wire  [14:0] apb_addr;
  m20_rom_load #(.MASK(MASK)) u_load (
    .clk, .boot_phase, .ioctl_download, .ioctl_wr, .ioctl_index, .ioctl_addr, .ioctl_dout,
    .busy, .bad, .boot_sel(rom_boot), .quiet, .bad_info, .rom_wr, .rom_addr, .rom_data, .rom_ext, .rom_slot, .rom_start,
    .apb_we, .apb_addr, .apb_data, .spk_sel
  );

  logic        rom_rst_n = 1'b0, rom_pick = 1'b0;
  logic [2:0]  rom_blk = 3'd0;
  logic [13:1] rom_a = '0;
  wire  [15:0] rom_q;
  wire  [1:0]  rom_loaded;
  wire         rom_boot;
  m20_boot_rom u_rom (
    .clk, .rst_n(rom_rst_n), .pick(rom_pick), .loaded(rom_loaded), .boot(rom_boot),
    .blk(rom_blk), .addr(rom_a), .q(rom_q),
    .ld_start(rom_start), .ld_ext(rom_ext), .ld_slot(rom_slot), .ld_we(rom_wr),
    .ld_addr(rom_addr), .ld_data(rom_data)
  );

  wire        spk_we;
  wire [10:0] spk_addr;
  wire  [7:0] spk_data;
  m20_spk_load u_spk (
    .clk, .ioctl_download, .ioctl_wr, .sel(spk_sel), .ioctl_addr, .ioctl_dout,
    .we(spk_we), .addr(spk_addr), .data(spk_data)
  );

  wire [15:0] apb_ad;
  wire [6:0]  apb_sn;
  wire [3:0]  apb_st;
  m20_apb u_apb (
    .clk, .rst_n(1'b0), .fitted(1'b1), .halt(1'b0),
    .ld_we(apb_we), .ld_addr(apb_addr), .ld_data(apb_data),
    .busreq_n(), .nmi_n(), .busack_n(1'b1), .clk_rise(1'b0), .as_n(), .ds_n(), .ad(apb_ad),
    .ad_drive(), .sn(apb_sn), .st(apb_st), .r_w(), .b_w(), .rdata(16'h0000),
    .io_addr(16'h0000), .io_act(1'b0), .io_end(1'b0), .vi(1'b0), .nvi(1'b0), .run()
  );

  // ---- monitors ----
  logic [7:0]  spk_mem [0:2047];
  logic [20:0] uc_mem [0:511];
  int n_rom = 0, n_apb = 0, n_spk = 0, n_uc = 0, n_free = 0, n_busy = 0;
  logic busy_q = 1'b0, info_q = 1'b0;
  int n_info = 0;
  always @(posedge clk) begin
    busy_q <= busy;
    info_q <= bad_info;
    if (bad_info && !info_q) n_info++;
    if (busy && !busy_q) n_busy++;
    if (spk_we) begin spk_mem[spk_addr] <= spk_data; n_spk++; end
    if (u_apb.uc_we) begin uc_mem[u_apb.ld_addr[10:2]] <= {u_apb.ld_data[4:0], u_apb.uc_lo_q}; n_uc++; end
    if (rom_wr) n_rom++;
    if (apb_we) n_apb++;
    // every load lands while the machine is held in reset
    if ((rom_wr || apb_we || spk_we) && !busy) n_free++;
  end

  // A reference decode of the boot indexes, for the no-pick path.
  logic dl_q = 1'b0;
  always @(posedge clk) dl_q <= ioctl_download;
  wire o_ext   = ioctl_index[5:0] == 6'd2;
  wire o_fw    = ioctl_index[5:0] == 6'd1;
  wire o_slot  = o_fw ? rom_pick : ioctl_index[6];
  wire o_index = ioctl_index[7:0] == 8'h00 || ioctl_index[7:0] == 8'h40 || o_fw || o_ext;
  wire o_wr    = ioctl_download && ioctl_wr && o_index &&
                 (ioctl_addr[26:16] == 11'd0) && (o_ext || ioctl_addr[15:14] == 2'd0);
  wire o_start = ioctl_download && !dl_q && o_index;
  wire o_apb   = ioctl_download && ioctl_wr && (ioctl_index[7:0] == 8'h80 || ioctl_index[5:0] == 6'd3) &&
                 (ioctl_addr[26:15] == 12'd0);
  wire o_spk   = ioctl_index[7:0] == 8'hC0 || ioctl_index[5:0] == 6'd4;
  logic cmp = 1'b0;
  int n_cmp = 0, n_diff = 0;
  always @(posedge clk) if (cmp) begin
    if (o_wr || o_apb) n_cmp++;
    if (rom_wr !== o_wr || rom_start !== o_start || apb_we !== o_apb ||
        (ioctl_download && spk_sel !== o_spk) ||
        (o_wr && (rom_addr !== ioctl_addr[15:0] || rom_data !== ioctl_dout ||
                  rom_slot !== o_slot || rom_ext !== o_ext)) ||
        (o_apb && (apb_addr !== ioctl_addr[14:0] || apb_data !== ioctl_dout)))
      n_diff++;
  end

  // A reset press.
  task automatic press();
    quiet <= 1'b1; rom_rst_n <= 1'b0;
    repeat (8) @(posedge clk);
    quiet <= 1'b0; rom_rst_n <= 1'b1;
    repeat (8) @(posedge clk);
  endtask

  // ---- Main_MiSTer file transfer ----
  task automatic word(input logic [15:0] w);
    @(posedge clk) begin din <= w; strobe <= 1'b1; end
    @(posedge clk) strobe <= 1'b0;
    repeat (3) @(posedge clk);
  endtask
  task automatic cmd_begin(input logic [7:0] c);
    @(posedge clk) fp_en <= 1'b1;
    word({8'h00, c});
  endtask
  task automatic cmd_end();
    @(posedge clk) fp_en <= 1'b0;
    repeat (4) @(posedge clk);
  endtask

  // index, extension, download on, data, download off
  logic busy_seen;
  int   busy_n;
  task automatic download(input logic [15:0] index, input logic [7:0] img [$]);
    busy_seen = 1'b0;
    busy_n = n_busy;
    cmd_begin(8'h55); word(index); cmd_end();
    cmd_begin(8'h56); word(16'h524F); word(16'h4D00); cmd_end();
    cmd_begin(8'h53); word(16'h00FF); cmd_end();
    cmd_begin(8'h54);
    foreach (img[i]) begin
      word({8'h00, img[i]});
      if (i == 16) busy_seen = busy;
    end
    cmd_end();
    cmd_begin(8'h53); word(16'h0000); cmd_end();
    repeat (8) @(posedge clk);
    check($sformatf("index %0h: machine held during the download", index), busy_seen, 1);
    check($sformatf("index %0h: released after", index), busy, 0);
    check($sformatf("index %0h: held without a break", index), n_busy - busy_n, 1);
  endtask

  // ---- images ----
  function automatic logic [7:0] pat(input int i, input logic [7:0] seed);
    return 8'(i * 13 + (i >> 8) * 7) ^ seed;
  endfunction
  function automatic void mk(ref logic [7:0] q [$], input int n, input logic [7:0] seed);
    q.delete();
    for (int i = 0; i < n; i++) q.push_back(pat(i, seed));
  endfunction

  logic [7:0] b0_img [$], b1_img [$], b2_img [$], b3_img [$];
  logic [7:0] e_img [$], h4 [$], l4 [$], h8 [$], l8 [$], p_img [$], x_img [$];
  logic [7:0] f_img [$], hex [$], s_img [$];
  logic [20:0] g [0:511];

  task automatic boot_files();
    download(16'h0000, b0_img);
    download(16'h0040, b1_img);
    download(16'h0080, b2_img);
    download(16'h00C0, b3_img);
    boot_phase <= 1'b0;
    repeat (4) @(posedge clk);
  endtask

  // ---- checks ----
  task automatic check_whole(input string what, input int s, input logic [7:0] img [$]);
    int bad = 0;
    for (int k = 0; k < img.size() / 2; k++)
      if (u_rom.rom_h[s * 8192 + k] !== img[2 * k] || u_rom.rom_l[s * 8192 + k] !== img[2 * k + 1]) bad++;
    check({what, ": words differing"}, bad, 0);
    check({what, ": above 8 KB"}, u_rom.big_q[s], img.size() > 8192);
  endtask

  task automatic check_split(input string what, input int s, input logic [7:0] h [$], input logic [7:0] l [$]);
    int bad = 0;
    for (int k = 0; k < h.size(); k++)
      if (u_rom.rom_h[s * 8192 + k] !== h[k] || u_rom.rom_l[s * 8192 + k] !== l[k]) bad++;
    check({what, ": words differing"}, bad, 0);
    check({what, ": above 8 KB"}, u_rom.big_q[s], h.size() > 4096);
  endtask

  // CPU read of the boot socket: slot picked at reset, registered read.
  task automatic cpu_read(input int s, input int k, output logic [15:0] q);
    rom_pick <= s[0]; rom_rst_n <= 1'b0; rom_blk <= 3'd0;
    @(posedge clk) rom_rst_n <= 1'b1; rom_a <= 13'(k);
    repeat (2) @(posedge clk);
    q = rom_q;
  endtask

  task automatic check_apb_rom(input string what, input logic [7:0] img [$]);
    int bad = 0;
    for (int k = 0; k < 8192; k++)
      if (u_apb.rom_lo[k] !== img[2 * k] || u_apb.rom_hi[k] !== img[2 * k + 1]) bad++;
    check({what, ": APB ROM bytes differing"}, bad, 0);
  endtask

  task automatic check_uc(input string what, input logic [20:0] w [0:511]);
    int bad = 0;
    for (int k = 0; k < 512; k++) if (uc_mem[k] !== w[k]) bad++;
    check({what, ": microcode words differing"}, bad, 0);
  endtask

  task automatic check_spk(input string what, input logic [7:0] img [$], input bit rev);
    int bad = 0;
    logic [7:0] e;
    for (int k = 0; k < 2048; k++) begin
      e = rev ? {img[k][0], img[k][1], img[k][2], img[k][3], img[k][4], img[k][5], img[k][6], img[k][7]} : img[k];
      if (spk_mem[k] !== e) bad++;
    end
    check({what, ": speech ROM bytes differing"}, bad, 0);
  endtask

  function automatic void uc_of(input logic [7:0] img [$], output logic [20:0] w [0:511]);
    for (int k = 0; k < 512; k++)
      w[k] = {img[16'h4002 + 4 * k][4:0], img[16'h4001 + 4 * k], img[16'h4000 + 4 * k]};
  endfunction

  // ucode.hex style: one word per line, upper bits beyond 21 dropped; CR LF
  // and LF lines, lower and upper case, a short and a blank line, no final
  // line end.
  task automatic mk_hex();
    string line;
    logic [31:0] v;
    hex.delete();
    for (int k = 0; k < 512; k++) begin
      v = {11'(k * 37 + 5), 21'(k * 40503 + 77)};
      g[k] = v[20:0];
      line = (k % 3 == 0) ? $sformatf("%08x", v) : $sformatf("%08X", v);
      if (k == 5) begin                     // a short line after long ones
        line = $sformatf("%0X", v[3:0]);
        g[k] = 21'(v[3:0]);
      end
      for (int c = 0; c < line.len(); c++) hex.push_back(line[c]);
      if (k == 511) break;
      if (k % 2 == 0) hex.push_back(8'h0D);
      hex.push_back(8'h0A);
      if (k == 10) hex.push_back(8'h0A);
    end
  endtask

  int scen, r0, r1;
  logic [15:0] q0, q1;
  initial begin
    if (!$value$plusargs("scen=%d", scen)) scen = 1;
    mk(b0_img, 16384, 8'h11);
    mk(b1_img, 8192, 8'h22);
    mk(b2_img, 18432, 8'h33);
    mk(b3_img, 2048, 8'h44);
    b3_img[0] = 8'hE0;
    mk(e_img, 8192, 8'h55);
    mk(h4, 4096, 8'h66);
    mk(l4, 4096, 8'h77);
    mk(h8, 8192, 8'h88);
    mk(l8, 8192, 8'h99);
    mk(p_img, 16384, 8'hAA);
    mk(x_img, 20480, 8'hBB);
    mk(f_img, 16384, 8'hCC);
    mk(s_img, 2048, 8'hDD);
    s_img[0] = 8'h07;
    mk_hex();
    repeat (20) @(posedge clk);
    $display("tb_rom_load: scenario %0d, MASK %0d", scen, MASK);

    case (scen)
      1: begin
        cmp = 1'b1;
        boot_files();
        cmp = 1'b0;
        check("cycles with a write compared", n_cmp > 18432 + 16384 + 8192 - 1, 1);
        check("cycles differing from the reference decode", n_diff, 0);
        check_whole("boot0", 0, b0_img);
        check_whole("boot1", 1, b1_img);
        check("slots loaded", rom_loaded, 2'b11);
        check_apb_rom("boot2", b2_img);
        begin logic [20:0] w [0:511]; uc_of(b2_img, w); check_uc("boot2", w); end
        check("APB present", u_apb.present, 1);
        check_spk("boot3", b3_img, 0);
      end
      2: begin
        download(16'h0001, e_img);
        r0 = n_rom;
        download(16'h0000, b0_img);
        r1 = n_rom;
        download(16'h0040, b1_img);
        check("boot1 writes after the ROM 1.x pick", n_rom - r1, 0);
        check("boot0 writes", r1 - r0, 16384);
        download(16'h0080, b2_img);
        download(16'h00C0, b3_img);
        boot_phase <= 1'b0;
        check_whole("ROM 1.x pick", 1, e_img);
        check_whole("boot0", 0, b0_img);
        check_apb_rom("boot2", b2_img);
        check_spk("boot3", b3_img, 0);
        check("APB present", u_apb.present, 1);
      end
      3: begin
        download(16'h0002, h4);
        download(16'h0003, l4);
        download(16'h0004, h8);
        download(16'h0045, l8);              // .BIN: extension index 1
        boot_files();
        check_split("ROM 2.x 2732 pair", 0, h4, l4);
        check_split("ROM 1.x 2764 pair", 1, h8, l8);
        cpu_read(0, 100, q0);
        cpu_read(0, 4096 + 100, q1);
        check("2732 pair word 100", q0, {h4[100], l4[100]});
        check("2732 pair repeats above 8 KB", q1, q0);
        cpu_read(1, 4096 + 100, q1);
        check("2764 pair word 4196", q1, {h8[4196], l8[4196]});
        check_apb_rom("boot2 with slot picks", b2_img);
        check_spk("boot3 with slot picks", b3_img, 0);
        // after the start-up phase index 0 is an FC0 pick
        download(16'h0000, p_img);
        check_whole("FC0 pick after start-up", 0, p_img);
        download(16'h0006, x_img);
        begin
          int bad = 0;
          for (int k = 0; k < 10240; k++)
            if (u_rom.rom_h[2 * 8192 + k] !== x_img[2 * k] || u_rom.rom_l[2 * 8192 + k] !== x_img[2 * k + 1]) bad++;
          check("extension ROM words differing", bad, 0);
          check("extension sockets filled", u_rom.fitted_q, 3'b011);
        end
      end
      4: begin
        download(16'h0007, f_img);
        download(16'h0008, hex);
        download(16'h0009, s_img);
        check("microcode words from the hex file", n_uc, 512);
        boot_files();
        check_apb_rom("APB ROM pick", f_img);
        check_uc("microcode pick", g);
        check("APB present", u_apb.present, 1);
        check_spk("SP0256 pick, reversed order", s_img, 1);
        check_whole("boot0 with APB picks", 0, b0_img);
        check_whole("boot1 with APB picks", 1, b1_img);
      end
      5: begin
        download(16'h0007, f_img);
        check("APB absent without microcode", u_apb.present, 0);
        boot_files();
        check_apb_rom("APB ROM pick", f_img);
        begin logic [20:0] w [0:511]; uc_of(b2_img, w); check_uc("boot2 microcode", w); end
        check("APB present", u_apb.present, 1);
        check_spk("boot3", b3_img, 0);
      end
      6: begin
        download(16'h0002, h8);
        r0 = n_rom;
        boot_files();
        check("boot file writes after the H pick (boot1 only)", n_rom - r0, 8192);
        check("H alone: slot 0 bad", bad, 2'b01);
        rom_pick <= 1'b0;
        @(posedge clk);
        check("H alone: boot slot", rom_boot, 0);
        download(16'h0003, l4);
        check("H 8 KB, L 4 KB: no slot bad", bad, 2'b00);
        begin
          int bad_h = 0, bad_l = 0;
          for (int k = 0; k < 8192; k++) if (u_rom.rom_h[k] !== h8[k]) bad_h++;
          for (int k = 0; k < 4096; k++) if (u_rom.rom_l[k] !== l4[k]) bad_l++;
          check("H 8 KB: bytes differing", bad_h, 0);
          check("L 4 KB: bytes differing", bad_l, 0);
        end
        cpu_read(0, 100, q0);
        check("mixed pair word 100", q0, {h8[100], l4[100]});
        check_whole("boot1 with a slot 0 pick", 1, b1_img);
      end
      7: begin
        download(16'h0000, b0_img);
        download(16'h0040, b1_img);
        download(16'h0080, b2_img);
        download(16'h00C0, b3_img);
        r0 = n_rom;
        download(16'h0000, p_img);
        boot_phase <= 1'b0;
        repeat (4) @(posedge clk);
        check("boot.rom writes after boot0-3", n_rom - r0, 0);
        check_whole("boot0 kept over boot.rom", 0, b0_img);
        check_whole("boot1 with boot.rom", 1, b1_img);
        check("no slot bad", bad, 2'b00);
        download(16'h0000, f_img);
        check_whole("FC0 pick after start-up", 0, f_img);
      end
      8: begin
        download(16'h0040, b1_img);
        download(16'h0080, b2_img);
        download(16'h00C0, b3_img);
        r0 = n_rom;
        download(16'h0000, p_img);
        boot_phase <= 1'b0;
        repeat (4) @(posedge clk);
        check("boot.rom writes without boot0", n_rom - r0, 0);
        check("slots loaded", rom_loaded, 2'b10);
        check_whole("boot1 with boot.rom", 1, b1_img);
        check("no slot bad", bad, 2'b00);
      end
      9: begin
        download(16'h0002, h8);
        boot_files();
        check("message requests during the load", n_info, 0);
        quiet <= 1'b0;
        repeat (4) @(posedge clk);
        check("bad slot: request after the load", n_info, 1);
        press();
        check("bad slot: request after a reset", n_info, 2);
        quiet <= 1'b1;
        rom_pick <= 1'b1;
        repeat (4) @(posedge clk);
        check("boot slot", rom_boot, 1);
        quiet <= 1'b0;
        press();
        check("good boot slot: no request", n_info, 2);
        quiet <= 1'b1;
        rom_pick <= 1'b0;
        repeat (4) @(posedge clk);
        download(16'h0003, l8);
        quiet <= 1'b0;
        press();
        check("matching pair: no request", n_info, 2);
      end
      10: begin
        download(16'h0042, h4);
        download(16'h0040, b1_img);
        download(16'h0080, b2_img);
        download(16'h00C0, b3_img);
        download(16'h0000, e_img);
        boot_phase <= 1'b0;
        repeat (4) @(posedge clk);
        begin
          int bad_h = 0;
          for (int k = 0; k < 4096; k++) if (u_rom.rom_h[k] !== h4[k]) bad_h++;
          check("remembered H over boot.rom: H bytes differing", bad_h, 0);
        end
        check("remembered H alone: slot 0 bad", bad, 2'b01);
        download(16'h0042, h4);
        check("H picked again: slot 0 bad", bad, 2'b01);
        download(16'h0043, l4);
        check("H then L: no slot bad", bad, 2'b00);
        check_split("ROM 2.x 2732 pair", 0, h4, l4);
        check_whole("boot1 with a slot 0 pick", 1, b1_img);
        cpu_read(0, 100, q0);
        check("pair word 100", q0, {h4[100], l4[100]});
      end
      default: $fatal(1, "no scenario %0d", scen);
    endcase
    check("loads outside the reset", n_free, 0);
    check("ROM writes seen", n_rom > 0, 1);
    if (errors == 0) $display("%0d checks\nPASS", checks);
    else             $display("FAIL: %0d of %0d checks", errors, checks);
    $finish;
  end

  initial begin
    #200ms;
    $display("FAIL: timeout");
    $finish;
  end
endmodule
`default_nettype wire
