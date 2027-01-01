// Whole machine: m20_core with a latency-modelled SDRAM (sdram_lat), the
// shell's disk_stream fed by an image-backed hps_io block server (PCOS on
// drive 0), boot.rom downloaded through the ioctl port, and a scripted PS/2
// key injector.  The real peripherals answer every boot ROM probe.
//
// Progress (boot ROM 1.0 labels): ordered milestones reset ->
// check_devices -> chk_intrs -> chk_disk -> pwrup_boot -> L148 (boot block
// read) -> jump to the loaded program; then PCOS runs from DRAM.  A ROM
// failure label or a ROM halt loop (jr t,.) ends the run.  Every new drive
// LBA is logged.  Frames are taken from the video outputs (active area,
// ce_pix) and written to <out>/frame_<n>.ppm when they change, at most
// every +fevery frames, and <out>/last.ppm at the end.
//
// Keys: +keys=<text> is typed once the disk has been quiet for +kquiet
// clocks after the ROM was left (US PC legends, shifted ones with Shift;
// '~' = RETURN, '`' = wait 1 s, then until the disks are quiet, '|' = plug
// in the IEEE-488 device; a RETURN is added at the end).  +keysfile=<file> reads
// the text from a file.  +layout=<n> sets the keyboard national code.  The run then continues for
// +kpost clocks after the last key, or until the disk is quiet again.
//
// Plusargs: +rom=<file> (8 or 16 KB, ROM 2.x slot) +rom1=<file> (ROM 1.x slot)
//   +pick=<n> (boot slot picked; the other when it is empty)
//   +romcheck (check the reset vector and the first 8 IF1 opcodes against
//   the slot expected, then end)  +img=<file> +out=<dir> +maxclk=<n> +cfg=<n> +za=<n> +spare1=<n>
//   +hd=<file> (hard disk 0 image)  +imgb=<file> (drive 1 image)
//   +guard=hd0|hd1 +guardoff +guardexp=<0|1> (disk swap guard test, needs +hd)
//   +ext=<file> (extension ROM, up to 48 KB)  +ieee +twin +sound (cards fitted; +sound logs PSG writes)
//   +gpibdev=<addr> (an IEEE-488 device on the card's bus; +gpibmsg=<text> its reply, +gpiblate)
//   +bootkey=<c> (key pressed when the ROM first reads the keyboard data port)
//   +stoppc=<hex> (end the run, passing, at the first IF1 of <seg>offset, e.g. 74010)
//   +dumpmem=<clk> (DRAM dump at the first /SEGT after clk) +dumpend (DRAM dump at the end)
//   +watchw=<hex> (log writes to one DRAM word)
//   +pctrace=<from> +pcto=<to> (IF1 and data read trace window, clocks)  +iolog=<from> (I/O log)
//   +ieeelog (I/O log of the IEEE-488 card's ports only)
//   +rom20 (labels off: ROM 2.0 has other addresses)
//   +apb=<file> (APB card fitted, apb.rom) +apbkeys=<text> (typed +apbkdelay clocks
//   after the first /NMI, the ROM's card probe); the 8086 start counts as leaving
//   the ROM.  With the card, key '^' is COMMAND+RESET (code 0x90).
//   +kgap=<clk> sets the gap after each key (default 80 ms).
//
// Serial host (9600 8N1): every byte on the UART (H) and on the three port
// transmitters (M mainboard, A and B twin card) is logged.  +sersel=<n>
// sets the OSD port.  +sertx=<text> is sent on the UART once the lines have
// been quiet for 200 ms after the first byte, one byte per 50 ms ('@n'
// switches the port, '~' is CR, '^' ESC); the run then ends 1 s after it.
// +serexpect=<s:text/...> fails the run unless stream s (H, M, A, B) holds
// each text.  Stream C is the bytes written to port 0x51 (unused on the
// board), the console of a test ROM; each line is logged at its CR, and
// a CR must be followed by LF.
`default_nettype none
module tb_core;
  import z8000_zbus_pkg::*;
  import "DPI-C" function int img_wr(input string path, input int off, input byte b);
  import "DPI-C" function void fb_set(input int x, input int y, input int rgb);
  import "DPI-C" function int fb_hash(input int w, input int h);
  import "DPI-C" function int fb_dump(input string path, input int w, input int h);

  localparam int IMG_MX = 655360;
  localparam int HD_MX  = 180 * 99 * 512;

  logic clk = 1'b0;
  always #10417 clk = ~clk;          // 48 MHz

  logic ds_rst_n = 1'b0;              // shell side (SDRAM, disk_stream): PLL lock
  logic rst_n = 1'b0;                 // machine reset
  logic [2:0] cfg = 3'd5;
  logic       za = 1'b1;
  logic       spare1 = 1'b1;
  logic [3:0] layout = 4'd0;
  logic        rom_wr = 1'b0;
  logic [15:0] rom_addr = 16'd0;
  logic [7:0]  rom_data = 8'd0;
  logic        rom_ext = 1'b0, rom_start = 1'b0, rom_slot = 1'b0, rom_pick = 1'b0;
  logic [1:0]  rom_loaded;
  logic        rom_boot;
  logic        cfg_ieee = 1'b0, cfg_twin = 1'b0, cfg_sound = 1'b0;
  logic [1:0]  ser_sel = 2'd0;
  logic        ser_rxd = 1'b1;
  logic [10:0] ps2_key = 11'd0;
  logic        apb_fitted = 1'b0, apb_ld_we = 1'b0, apb_run;
  logic [14:0] apb_ld_addr = '0;
  logic [7:0]  apb_ld_data = '0;

  // ---- SDRAM ----
  logic [23:1] mem_addr;
  logic mem_rd, mem_wr, mem_rvalid, mem_ack, mem_ready, mem_refresh_ok;
  logic [1:0] mem_be;
  logic [15:0] mem_wdata, mem_rdata;
  int n_rd, n_wr;
  sdram_lat u_sdram (
    .clk(clk), .rst_n(ds_rst_n), .addr(mem_addr), .rd(mem_rd), .wr(mem_wr), .be(mem_be),
    .wdata(mem_wdata), .refresh_ok(mem_refresh_ok), .rdata(mem_rdata), .rvalid(mem_rvalid),
    .ack(mem_ack), .ready(mem_ready), .n_rd(n_rd), .n_wr(n_wr)
  );

  // ---- disk_stream and the hps_io block server ----
  logic [3:0]        img_mounted = '0;
  logic              img_readonly = 1'b0;
  logic [63:0]       img_size = '0;
  logic [3:0][31:0]  h_lba;
  logic [3:0][5:0]   h_blk_cnt;
  logic [3:0]        h_rd, h_wr;
  logic [3:0]        h_ack = '0;
  logic [13:0]       h_buff_addr = '0;
  logic [7:0]        h_buff_dout = '0;
  logic [7:0]        h_buff_din;
  logic              h_buff_wr = 1'b0;
  logic [3:0]        d_mounted;
  logic              d_readonly;
  logic [63:0]       d_size;
  logic [3:0]        d_ack;
  logic [8:0]        d_buff_addr;
  logic [7:0]        d_buff_dout;
  logic              d_buff_wr;
  logic [3:0]        resident;
  logic              ds_busy, wb_busy, fmt_full;
  logic [1:0][15:0]  ld_min, ld_max;
  logic [1:0][31:0]  fd_lba;
  logic [1:0]        fd_rd, fd_wr;
  logic [1:0][7:0]   fd_din;
  logic [1:0][31:0]  hd_lba;
  logic [1:0]        hd_rd, hd_wr;
  logic [1:0][7:0]   hd_din;

  disk_stream #(.UMAX(99)) u_ds (
    .clk(clk), .rst_n(ds_rst_n), .core_rst_n(rst_n), .bpc({12'd99, 12'd99}),
    .img_mounted(img_mounted), .img_readonly(img_readonly), .img_size(img_size),
    .h_lba(h_lba), .h_blk_cnt(h_blk_cnt), .h_rd(h_rd), .h_wr(h_wr), .h_ack(h_ack),
    .h_buff_addr(h_buff_addr), .h_buff_dout(h_buff_dout), .h_buff_din(h_buff_din),
    .h_buff_wr(h_buff_wr),
    .d_mounted(d_mounted), .d_readonly(d_readonly), .d_size(d_size),
    .d_lba({hd_lba, fd_lba}), .d_scr(4'b0000),
    .d_rd({hd_rd, fd_rd}), .d_wr({hd_wr, fd_wr}), .d_ack(d_ack),
    .d_buff_addr(d_buff_addr), .d_buff_dout(d_buff_dout), .d_buff_din({hd_din, fd_din}),
    .d_buff_wr(d_buff_wr),
    .resident(resident), .busy(ds_busy), .wb_busy(wb_busy), .fmt_full(fmt_full),
    .ld_min(ld_min), .ld_max(ld_max)
  );

  // ---- machine ----
  logic ce_pix, hsync, vsync, hblank, vblank, beep, led_fdd, ser_txd, ser_rts_n, ser_dtr_n;
  logic [7:0] vid_r, vid_g, vid_b;
  logic [9:0] snd_l, snd_r;
  logic guard_on = 1'b1, disk_halt;
  logic gpib_atn, gpib_ifc, gpib_src, gpib_eoi, gpib_dac, gpib_lstn, gpib_dav, gpib_ein;
  logic [7:0] gpib_dout, gpib_din;
  m20_core dut (
    .clk(clk), .rst_n(rst_n), .cfg_code(cfg), .cfg_za(za), .cfg_spare1(spare1),
    .cfg_ieee(cfg_ieee), .cfg_twin(cfg_twin), .cfg_sound(cfg_sound), .ser_sel(ser_sel),
    .gpib_atn, .gpib_ifc, .gpib_src, .gpib_dout, .gpib_eoi, .gpib_lstn, .gpib_dav, .gpib_din,
    .gpib_ein, .gpib_dac,
    .rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data), .rom_ext(rom_ext), .rom_slot(rom_slot),
    .rom_start(rom_start), .rom_pick(rom_pick), .rom_loaded(rom_loaded), .rom_boot(rom_boot),
    .apb_fitted(apb_fitted), .apb_ld_we(apb_ld_we), .apb_ld_addr(apb_ld_addr),
    .apb_ld_data(apb_ld_data), .apb_run(apb_run),
    .cfg_speech(1'b0), .spk_rom_we(1'b0), .spk_rom_addr(11'd0), .spk_rom_data(8'd0), .speech(),
    .mem_addr(mem_addr), .mem_rd(mem_rd), .mem_wr(mem_wr), .mem_be(mem_be),
    .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_rvalid(mem_rvalid), .mem_ack(mem_ack),
    .mem_ready(mem_ready), .mem_refresh_ok(mem_refresh_ok),
    .fd_mounted(d_mounted[1:0]), .fd_readonly(d_readonly), .fd_size(d_size),
    .fd_lba(fd_lba), .fd_rd(fd_rd), .fd_wr(fd_wr), .fd_ack(d_ack[1:0]),
    .fd_buff_addr(d_buff_addr), .fd_buff_dout(d_buff_dout), .fd_buff_din(fd_din),
    .fd_buff_wr(d_buff_wr),
    .hd_mounted(d_mounted[3:2]), .hd_lba(hd_lba), .hd_rd(hd_rd), .hd_wr(hd_wr),
    .hd_ack(d_ack[3:2]), .hd_buff_din(hd_din), .cfg_guard(guard_on), .disk_halt(disk_halt),
    .ps2_key(ps2_key), .osd_active(1'b0), .kbd_layout(layout),
    .ser_rxd(ser_rxd), .ser_txd(ser_txd),
    .ser_rts_n(ser_rts_n), .ser_dtr_n(ser_dtr_n),
    .ce_pix(ce_pix), .vid_r(vid_r), .vid_g(vid_g), .vid_b(vid_b),
    .hsync(hsync), .vsync(vsync), .hblank(hblank), .vblank(vblank),
    .beep(beep), .snd_l(snd_l), .snd_r(snd_r), .led_fdd(led_fdd)
  );

  always @(posedge clk)
    if (dut.u_sound.psg_wr)
      $display("tb_core: PSG R%0d = %02h (clk %0d)", dut.u_sound.addr_q, dut.io_wdata[7:0], clk_n);

  // ---- run state ----
  string  img_file, out_dir, keys, keys_file, hd_file, imgb_file;
  int     img_sz = 0, hd_sz = 0, imgb_sz = 0;
  logic [7:0] img [IMG_MX];
  logic [7:0] imgb [IMG_MX];
  logic [7:0] hd_img [HD_MX];
  longint clk_n = 0, maxclk = 64'd1_500_000_000;
  longint last_disk = 0;
  longint kquiet;
  longint pctrace_from = -1, pctrace_to = -1;
  bit     labels = 1;
  longint iolog_from = -1;
  bit     ieeelog = 0;                       // +ieeelog: I/O to the IEEE-488 card only
  function automatic bit ieee_port(input logic [15:0] a);
    return a[15:11] == 5'd0 && a[8] && (a[7:5] == 3'b000 || a[7:5] == 3'b011 || a[7:5] == 3'b101);
  endfunction
  int     errors = 0;
  bit     done = 0;
  bit     stop_hit = 0;
  bit     romcheck = 0;
  int     boot_slot = 0, boot_n = 0;
  logic [7:0] boot_img [0:16383];
  string  end_reason = "maxclk";

  task automatic fail(input string msg);
    $display("FAIL clk=%0d: %s", clk_n, msg);
    errors++;
  endtask

  function automatic real ms();
    return real'(clk_n) / 48000.0;
  endfunction

  // ---- hps_io block server (slot 0 = drive 0 image, 1 = +imgb, 2 = +hd) ----
  int hps_reads = 0, hps_writes = 0;
  initial begin : server
    forever begin
      @(posedge clk);
      for (int s = 0; s < 4; s++) begin
        if (ds_rst_n && (h_rd[s] || h_wr[s])) begin
          automatic int base = int'(h_lba[s]) * 512;
          automatic int n    = (int'(h_blk_cnt[s]) + 1) * 512;
          automatic bit w    = h_wr[s];
          h_ack[s] <= 1'b1;
          repeat (3) @(posedge clk);
          for (int i = 0; i < n; i++) begin
            h_buff_addr <= 14'(i);
            if (!w) begin
              h_buff_dout <= (s == 0 && base + i < img_sz) ? img[base + i] :
                             (s == 1 && base + i < imgb_sz) ? imgb[base + i] :
                             (s == 2 && base + i < hd_sz) ? hd_img[base + i] : 8'h00;
              h_buff_wr <= 1'b1;
              @(posedge clk);
              h_buff_wr <= 1'b0;
              @(posedge clk);
            end else begin
              @(posedge clk);
              @(posedge clk);
              if (s == 0 && base + i < img_sz && img[base + i] != h_buff_din) begin
                img[base + i] = h_buff_din;
                void'(img_wr(img_file, base + i, h_buff_din));
              end
              if (s == 1 && base + i < imgb_sz && imgb[base + i] != h_buff_din) begin
                imgb[base + i] = h_buff_din;
                void'(img_wr(imgb_file, base + i, h_buff_din));
              end
              if (s == 2 && base + i < hd_sz && hd_img[base + i] != h_buff_din) begin
                hd_img[base + i] = h_buff_din;
                void'(img_wr(hd_file, base + i, h_buff_din));
              end
            end
          end
          if (w) hps_writes++; else hps_reads++;
          if (s == 2) last_disk = clk_n;
          $display("[%9.3f ms] hps %s slot %0d lba %0d x%0d", ms(), w ? "write" : "read", s,
                   h_lba[s], int'(h_blk_cnt[s]) + 1);
          h_ack[s] <= 1'b0;
          repeat (4) @(posedge clk);
        end
      end
    end
  end

  // ---- drive requests ----
  int     n_lba = 0, n_lba_wr = 0;
  logic [1:0] fd_rd_q = 2'b00, fd_wr_q = 2'b00;
  always @(posedge clk) begin
    for (int d = 0; d < 2; d++) begin
      if (fd_rd[d] && !fd_rd_q[d]) begin
        n_lba++;
        last_disk = clk_n;
        if (n_lba <= 400)
          $display("[%9.3f ms] drive %0d read  lba %0d (cyl %0d side %0d sec %0d-%0d)", ms(), d, fd_lba[d],
                   fd_lba[d] / 16, (fd_lba[d] / 8) % 2, (fd_lba[d] % 8) * 2 + 1, (fd_lba[d] % 8) * 2 + 2);
      end
      if (fd_wr[d] && !fd_wr_q[d]) begin
        n_lba_wr++;
        last_disk = clk_n;
        $display("[%9.3f ms] drive %0d write lba %0d", ms(), d, fd_lba[d]);
      end
    end
    fd_rd_q <= fd_rd;
    fd_wr_q <= fd_wr;
  end

  // ---- CPU monitor ----
  wire        as_n = dut.u_mb.cpu_as_n, ds_n = dut.u_mb.cpu_ds_n;
  wire [15:0] ad   = dut.u_mb.cpu_ad_out;
  wire [6:0]  sn   = dut.u_mb.cpu_sn;
  wire [3:0]  st   = dut.u_mb.cpu_st;
  wire        rw   = dut.u_mb.cpu_r_w;

  function automatic string label(input logic [15:0] pc);
    case (pc)
      16'h0150: return "reset";
      16'h0268: return "haltsys";
      16'h02E0: return "haltsys2";
      16'h0344: return "haltsys3";
      16'h044E: return "finish1";
      16'h0490: return "memtest";
      16'h0584: return "mt_eb_mismatch";
      16'h06A6: return "memtest_err";
      16'h06FC: return "haltsys4";
      16'h06FE: return "memtest_ok";
      16'h076E: return "segv";
      16'h077A: return "nmi_halt";
      16'h0800: return "check_devices";
      16'h095C: return "device_check_failed";
      16'h0966: return "chk_keyboard";
      16'h09C2: return "keyb_chk_failed";
      16'h09DC: return "chk_intrs";
      16'h09FA: return "nvi_test_ok";
      16'h0A10: return "intr_test_failed";
      16'h0A1C: return "vec_int4";
      16'h0A3C: return "chk_disk";
      16'h0A96: return "L70 (disk error)";
      16'h0AA6: return "L71 (boot drive found)";
      16'h0AE0: return "sub4 (error print)";
      16'h0AF8: return "sub9 halt";
      16'h0B76: return "disk_init";
      16'h0BAE: return "disk_io";
      16'h1070: return "pwrup_boot";
      16'h107A: return "cold_boot";
      16'h10B6: return "L145 (boot loader)";
      16'h1116: return "L148 (boot block read)";
      16'h1184: return "L156 (load loop)";
      16'h11F2: return "L152 (load done)";
      16'h121A: return "boot checks passed";
      16'h125C: return "jp @rr12 (enter loaded program)";
      16'h1430: return "L149";
      16'h145A: return "L147 (disk error)";
      16'h146E: return "L150 (boot error)";
      16'h14C0: return "L165 (wait for key)";
      16'h1BB0: return "screen_init";
      default:  return "";
    endcase
  endfunction
  function automatic bit is_fail_label(input logic [15:0] pc);
    return pc inside {16'h0268, 16'h02E0, 16'h0344, 16'h0584, 16'h06A6, 16'h06FC, 16'h077A,
                      16'h095C, 16'h09C2, 16'h0A10, 16'h0A96, 16'h0AF8, 16'h145A, 16'h146E};
  endfunction

  bit     visited [int];
  bit     seg_seen [int];
  bit     page_seen [int];
  int     n_pages = 0;
  logic   p_as = 1'b1, p_ds = 1'b1;
  logic [15:0] c_addr, c_wdata; logic [6:0] c_sn; logic [3:0] c_st; logic c_rw;
  logic [22:0] last_pc = '1;
  int     same_pc = 0;
  bit     left_rom = 0;
  longint t_left_rom = 0;
  string  con_line = "";
  string  ser_seen [5];                      // serial H, M, A, B; console C
  int     n_if1 = 0;

  always @(posedge clk) if (rst_n) begin
    clk_n++;
    if (p_ds && !ds_n && !c_rw) c_wdata = ad;
    if (!p_ds && ds_n && c_st == ST_IO && !c_rw && (iolog_from >= 0 && clk_n >= iolog_from || ieeelog && ieee_port(c_addr)))
      io_event($sformatf("OUT %04h <- %04h", c_addr, c_wdata));
    if (!p_ds && ds_n && c_st == ST_IO && !c_rw && c_addr == 16'h0051) begin
      ser_seen[4] = {ser_seen[4], string'(c_wdata[7:0])};
      if (c_wdata[7:0] == 8'h0D) begin
        $display("[%9.3f ms] con %s", ms(), con_line);
        con_line = "";
      end else if (c_wdata[7:0] != 8'h0A) con_line = {con_line, string'(c_wdata[7:0])};
    end
    if (!p_ds && ds_n && c_st == ST_IO && !c_rw && c_addr[15:11] == 5'd0 && c_addr[8:5] == 4'b0101)
      $display("[%9.3f ms] kbd 8251 %s <- %02h", ms(), c_addr[1] ? "ctl" : "data", c_wdata[7:0]);
    if (p_as && !as_n) begin
      c_addr = ad; c_sn = sn; c_st = st; c_rw = rw;
    end
    // read data at the T3 rise; ad_q holds through T3, so it equals the word
    // the CPU takes at the T3 fall
    if (dut.u_mb.cpu_clk_rise && dut.u_mb.u58.bus_done && c_rw) begin
      logic [15:0] got;
      got = dut.u_mb.ad_q;
      if (c_st == ST_IO && (iolog_from >= 0 && clk_n >= iolog_from || ieeelog && ieee_port(c_addr))) io_event($sformatf("IN  %04h -> %04h", c_addr, got));
      if (c_st == ST_IO && c_addr == 16'h00A1 && !kbd_read_seen) begin
        kbd_read_seen = 1;
        $display("[%9.3f ms] first keyboard data read", ms());
      end
      if (c_st == ST_INSTR_FETCH_FIRST) on_if1({c_sn, c_addr}, got);
      if (c_st == ST_DATA_MEM && clk_n >= pctrace_from && clk_n <= pctrace_to)
        $display("[%9.3f ms] RD  <%02h>%04h -> %04h", ms(), c_sn, c_addr, got);
    end
    p_as = as_n; p_ds = ds_n;
  end

  // ---- APB: 8086 runs and its I/O ----
  logic p_run = 1'b0, p_nmi = 1'b1;
  int   n_nmi = 0, n_runs = 0;
  longint t_nmi0 = -1;
  always @(posedge clk) if (rst_n) begin
    if (p_nmi && !dut.ext_nmi_n) begin
      n_nmi++;
      if (t_nmi0 < 0) t_nmi0 = clk_n;
      $display("[%9.3f ms] /NMI (card handshake) %0d", ms(), n_nmi);
    end
    if (apb_run != p_run) begin
      $display("[%9.3f ms] APB run %0d", ms(), apb_run);
      if (apb_run) begin
        n_runs++;
        if (!left_rom) begin
          left_rom = 1;
          t_left_rom = clk_n;
          $display("[%9.3f ms] milestone: 8086 started", ms());
        end
      end
    end
    p_nmi = dut.ext_nmi_n;
    p_run = apb_run;
  end

  // +apbring=<hex word>: when an 8086 read of the vector table returns this
  // word, print the last 4096 8086 requests (ROM fetches only where the flow jumps; the delay loop left out)
  int   apbring = -1;
  string ring [4096];
  int   ring_n = 0;
  bit   ring_done = 0;
  logic [19:0] ring_a;
  logic ring_rd, ring_io;
  logic [19:0] ring_f = '0;
  // +apbwa=<hex addr> +apbwd=<hex word>: the same on an 8086 write of that word there
  int   apbwa = -1, apbwd = 0;
  // +apbnone=<clk> +apbtop=<hex>: the same on the first 8086 read from apbtop-DFFFF from that clock
  longint apbnone = -1;
  int     apbtop = 'h1C000;
  initial void'($value$plusargs("apbtop=%h", apbtop));
  initial void'($value$plusargs("apbnone=%d", apbnone));
  initial void'($value$plusargs("apbring=%h", apbring));
  initial void'($value$plusargs("apbwa=%h", apbwa));
  initial void'($value$plusargs("apbwd=%h", apbwd));
  always @(posedge clk) if (apbring >= 0 && !ring_done) begin
    if (dut.u_apb.start && !(dut.u_apb.c_addr >= 20'hFE434 && dut.u_apb.c_addr < 20'hFE44A) &&
        !(dut.u_apb.c_rd && !dut.u_apb.c_io && dut.u_apb.c_addr[19:14] == 6'h3F &&
          (dut.u_apb.c_addr == ring_f + 20'd2 || dut.u_apb.c_addr == ring_f + 20'd1))) begin
      ring[ring_n++ % 4096] = $sformatf("[%9.3f ms] %s%s %05h w%0d d %04h", ms(),
        dut.u_apb.c_inta ? "inta" : dut.u_apb.c_wr ? "wr" : "rd", dut.u_apb.c_io ? " io" : "",
        dut.u_apb.c_addr, dut.u_apb.c_word, dut.u_apb.c_dout);
    end
    if (dut.u_apb.start) begin
      ring_a  = dut.u_apb.c_addr;
      ring_rd = dut.u_apb.c_rd && !dut.u_apb.c_io;
      ring_io = dut.u_apb.c_rd && dut.u_apb.c_io;
      if (dut.u_apb.c_rd && !dut.u_apb.c_io && dut.u_apb.c_addr[19:14] == 6'h3F) ring_f = dut.u_apb.c_addr;
    end
    if (dut.u_apb.start && dut.u_apb.c_rd && !dut.u_apb.c_io && dut.u_apb.c_addr >= 20'(apbtop) &&
        dut.u_apb.c_addr < 20'hE0000 && apbnone >= 0 && clk_n >= apbnone) begin
      for (int i = ring_n - 4096; i < ring_n; i++) if (i >= 0) $display("%s", ring[i % 4096]);
      $display("[%9.3f ms] read above the memory top %05h", ms(), dut.u_apb.c_addr);
      ring_done = 1;
    end
    if (dut.u_apb.start && dut.u_apb.c_wr && !dut.u_apb.c_io && apbwa >= 0 &&
        dut.u_apb.c_addr == 20'(apbwa) && dut.u_apb.c_dout == 16'(apbwd)) begin
      for (int i = ring_n - 4096; i < ring_n; i++) if (i >= 0) $display("%s", ring[i % 4096]);
      ring_done = 1;
    end
    if (dut.u_apb.c_ready && dut.u_apb.ce8) begin
      if (ring_io) ring[ring_n++ % 4096] = $sformatf("    in %04h", dut.u_apb.c_din);
      if (ring_rd && ring_a < 20'h00400 && dut.u_apb.c_din == 16'(apbring)) begin
        for (int i = ring_n - 4096; i < ring_n; i++) if (i >= 0) $display("%s", ring[i % 4096]);
        ring_done = 1;
      end
    end
  end

  // +fdclog: FD1797 register writes and command ends
  logic p_intrq = 1'b0;
  always @(posedge clk) if (rst_n && $test$plusargs("fdclog")) begin
    if (dut.u_fdc.ev_wr)
      $display("[%9.3f ms] FDC reg %0d <= %02h", ms(), dut.u_fdc.acc_a, dut.u_fdc.acc_d);
    if (dut.u_fdc.intrq && !p_intrq)
      $display("[%9.3f ms] FDC INTRQ, status %02h, %0d LBA reads", ms(), dut.u_fdc.status, n_lba);
    p_intrq <= dut.u_fdc.intrq;
  end
  // +apbdump=<clk>: print the 8086 request ring at that clock
  longint apbdump = -1;
  initial void'($value$plusargs("apbdump=%d", apbdump));
  always @(posedge clk) if (apbdump >= 0 && clk_n == apbdump && !ring_done) begin
    for (int i = ring_n - 4096; i < ring_n; i++) if (i >= 0) $display("%s", ring[i % 4096]);
    ring_done = 1;
  end

  // +watchw=<hex>: log CPU writes to one DRAM word (mem_addr[23:1])
  int   watchw = -1;
  logic p_mem_wr = 1'b0;
  initial void'($value$plusargs("watchw=%h", watchw));
  always @(posedge clk) begin
    if (watchw >= 0 && mem_wr && !p_mem_wr && mem_addr == 23'(watchw))
      $display("[%9.3f ms] WATCH %06h <= %04h be %b, last IF1 <%02h>%04h", ms(), {mem_addr, 1'b0},
               mem_wdata, mem_be, last_pc[22:16], last_pc[15:0]);
    p_mem_wr = mem_wr;
  end

  // /SEGT: report the trapping access; +dumpmem writes DRAM at the first one after it
  logic p_segt_n = 1'b1;
  bit   segt_dumped = 0;
  longint dumpmem_from = -1;
  initial void'($value$plusargs("dumpmem=%d", dumpmem_from));
  always @(posedge clk) if (rst_n) begin
    if (p_segt_n && !dut.u_mb.segt_n_q) begin
      $display("[%9.3f ms] SEGT: status %h <%02h>%04h %s, last IF1 <%02h>%04h", ms(), c_st, c_sn, c_addr,
               c_rw ? "read" : "write", last_pc[22:16], last_pc[15:0]);
      if (!segt_dumped && dumpmem_from >= 0 && clk_n >= dumpmem_from) begin
        $writememh({out_dir, "/dram.hex"}, u_sdram.mem);
        segt_dumped = 1;
      end
    end
    p_segt_n = dut.u_mb.segt_n_q;
  end

  // ---- IEEE-488 instrument (+gpibdev=<addr>) ----
  // Listens and talks at one primary address: data it is sent is logged a
  // line at a time; as talker it sends +gpibmsg (default below, '~' = CR LF)
  // from the start at each MTA, EOI with the last byte; in serial poll mode
  // it sends status 0x01.  Commands are accepted whenever ATN is true.
  // With +gpiblate it is plugged in at a '|' in the keys.
  int    gp_addr = -1, gp_tx = 0, gp_n_rx = 0, gp_n_tx = 0;
  string gp_msg = "M20 IEEE-488 OK\r\n", gp_line = "", gp_got = "";
  bit    gp_lad = 0, gp_tad = 0, gp_spe = 0, gp_sp_done = 0, gp_on = 0;
  initial begin
    string m;
    void'($value$plusargs("gpibdev=%d", gp_addr));
    gp_on = gp_addr >= 0 && !$test$plusargs("gpiblate");
    if ($value$plusargs("gpibmsg=%s", m)) begin
      gp_msg = "";
      foreach (m[i]) gp_msg = {gp_msg, m[i] == "~" ? "\r\n" : string'(m[i])};
    end
    if (gp_addr >= 0) $display("tb_core: IEEE-488 device at address %0d", gp_addr);
  end
  assign gpib_lstn = gp_on && (gpib_atn || gp_lad);
  always_comb begin
    gpib_dav = gp_on && gp_tad && !gpib_atn && (gp_spe ? !gp_sp_done : gp_tx < gp_msg.len());
    gpib_din = gp_spe ? 8'h01 : gp_tx < gp_msg.len() ? gp_msg[gp_tx] : 8'h00;
    gpib_ein = !gp_spe && gp_tx == gp_msg.len() - 1;
  end
  always @(posedge clk) if (gp_on) begin
    if (gpib_ifc && (gp_lad || gp_tad)) begin
      $display("[%9.3f ms] gpib IFC", ms());
      gp_lad <= 0; gp_tad <= 0; gp_spe <= 0;
    end
    if (gpib_src && gpib_atn) begin
      logic [6:0] c;
      c = gpib_dout[6:0];
      $display("[%9.3f ms] gpib cmd %02h", ms(), c);
      if (c == 7'h3F) gp_lad <= 0;
      if (c == 7'h5F) gp_tad <= 0;
      if (c == 7'h18) begin gp_spe <= 1; gp_sp_done <= 0; end
      if (c == 7'h19) gp_spe <= 0;
      if (c[6:5] == 2'b01 && c[4:0] == 5'(gp_addr)) gp_lad <= 1;
      if (c[6:5] == 2'b10 && c[4:0] != 5'h1F) begin
        gp_tad <= c[4:0] == 5'(gp_addr);
        gp_tx  <= 0;
        gp_sp_done <= 0;
      end
    end else if (gpib_src && gp_lad) begin
      gp_n_rx++;
      gp_got = {gp_got, string'(gpib_dout)};
      if (gpib_dout != 8'h0A && gpib_dout != 8'h0D) gp_line = {gp_line, string'(gpib_dout)};
      if (gpib_dout == 8'h0A || gpib_eoi) begin
        $display("[%9.3f ms] gpib device got \"%s\"%s", ms(), gp_line, gpib_eoi ? string'(" EOI") : string'(""));
        gp_line = "";
      end
    end
    if (gpib_dac) begin
      gp_n_tx++;
      $display("[%9.3f ms] gpib device sent %02h%s", ms(), gpib_din, gpib_ein ? string'(" EOI") : string'(""));
      if (gp_spe) gp_sp_done <= 1;
      else        gp_tx <= gp_tx + 1;
    end
  end

  // I/O log: runs of identical accesses (polling) print once with a count
  string io_last = "";
  int    io_rep = 0;
  task automatic io_event(input string e);
    if (e == io_last) begin io_rep++; return; end
    if (io_rep > 0) $display("             (x%0d)", io_rep + 1);
    $display("[%9.3f ms] %s", ms(), e);
    io_last = e;
    io_rep = 0;
  endtask

  bit kbd_read_seen = 0;
  int stoppc = -1;
  task automatic on_if1(input logic [22:0] pc, input logic [15:0] op);
    n_if1++;
    if (romcheck && n_if1 <= 8) begin
      logic [22:0] vec;
      logic [15:0] want;
      int a;
      vec = {boot_img[4][6:0], boot_img[6], boot_img[7]};
      a = int'(pc[13:0]) % boot_n;
      want = {boot_img[a], boot_img[a + 1]};
      $display("[%9.3f ms] romcheck: slot %0d, IF1 <%02h>%04h %04h, expected %04h", ms(), boot_slot,
               pc[22:16], pc[15:0], op, want);
      if ((n_if1 == 1 && pc != vec) || op != want) fail("IF1 is not from the expected boot slot");
      if (n_if1 == 8) begin
        end_reason = "romcheck";
        stop_hit = 1;
        done = 1;
      end
    end
    if (stoppc >= 0 && {pc[22:16], pc[15:0]} == 23'(stoppc) && !done) begin
      $display("[%9.3f ms] milestone: reached <%02h>%04h (+stoppc)", ms(), pc[22:16], pc[15:0]);
      end_reason = "stoppc";
      stop_hit = 1;
      done = 1;
    end
    if (clk_n >= pctrace_from && clk_n <= pctrace_to)
      $display("[%9.3f ms] IF1 <%02h>%04h %04h", ms(), pc[22:16], pc[15:0], op);
    if (pc == last_pc && op == 16'hE8FF) same_pc++; else same_pc = 0;
    last_pc = pc;
    if (pc[22:16] == 7'h04) begin
      if (labels && label(pc[15:0]) != "" && !visited.exists(int'(pc[15:0]))) begin
        visited[int'(pc[15:0])] = 1;
        $display("[%9.3f ms] milestone <04>%04h %s", ms(), pc[15:0], label(pc[15:0]));
        if (is_fail_label(pc[15:0])) fail($sformatf("ROM reached %s", label(pc[15:0])));
      end
      if (same_pc == 200) begin
        fail($sformatf("ROM halted in jr t,. at <04>%04h", pc[15:0]));
        end_reason = "ROM halt";
        done = 1;
      end
    end else begin
      if (!left_rom) begin
        left_rom = 1;
        t_left_rom = clk_n;
        $display("[%9.3f ms] milestone: left the ROM, first IF1 <%02h>%04h", ms(), pc[22:16], pc[15:0]);
      end
      if (!seg_seen.exists(int'(pc[22:16]))) begin
        seg_seen[int'(pc[22:16])] = 1;
        $display("[%9.3f ms] first IF1 in segment %02h at %04h", ms(), pc[22:16], pc[15:0]);
      end
      if (!page_seen.exists(int'(pc[22:8])) && n_pages < 200) begin
        page_seen[int'(pc[22:8])] = 1;
        n_pages++;
        if (n_pages <= 60) $display("[%9.3f ms] new code page <%02h>%02hxx", ms(), pc[22:16], pc[15:8]);
      end
      if (same_pc == 2000) $display("[%9.3f ms] note: jr t,. at <%02h>%04h", ms(), pc[22:16], pc[15:0]);
    end
  endtask

  // ---- frames ----
  // Sampled at the clock edge: the values the video mixer takes when ce_pix is high.
  int  ax = 0, ay = 0, fw = 0, fh = 0, frames = 0, n_dump = 0, last_hash = 0, fevery = 25;
  int  last_dump_frame = -1000;
  logic phb = 1'b1, pvb = 1'b1;
  bit  dump_req = 0;
  string dump_name;
  always @(posedge clk) if (ce_pix) begin
    if (!vblank && pvb) begin ax = 0; ay = 0; end
    if (!hblank && !vblank) begin
      fb_set(ax, ay, {8'h00, vid_r, vid_g, vid_b});
      ax++;
    end
    if (hblank && !phb && !vblank) begin
      if (ax > 0) begin fw = ax; ay++; end
      ax = 0;
    end
    if (vblank && !pvb) begin
      fh = ay;
      frames++;
      if (fw > 0 && fh > 0) begin
        if (dump_req) begin
          void'(fb_dump({out_dir, "/", dump_name}, fw, fh));
          $display("[%9.3f ms] frame %0d (%0dx%0d) -> %s/%s", ms(), frames, fw, fh, out_dir, dump_name);
          dump_req = 0;
        end
        if (frames - last_dump_frame >= fevery) begin
          int hsh;
          hsh = fb_hash(fw, fh);
          if (hsh != last_hash) begin
            string f;
            f = $sformatf("frame_%03d.ppm", n_dump);
            void'(fb_dump({out_dir, "/", f}, fw, fh));
            $display("[%9.3f ms] frame %0d (%0dx%0d) -> %s/%s", ms(), frames, fw, fh, out_dir, f);
            n_dump++;
            last_hash = hsh;
            last_dump_frame = frames;
          end
        end
      end
    end
    phb = hblank; pvb = vblank;
  end

  task automatic snap(input string name);
    int f0;
    if (fw == 0 || fh == 0) return;          // no picture (CRTC not set up)
    dump_name = name;
    dump_req = 1;
    f0 = frames;
    wait (frames >= f0 + 2 && !dump_req);
  endtask

  // ---- keyboard unit: commands received, bell ----
  logic bell_on_q = 1'b0;
  always @(posedge clk) if (rst_n) begin
    bell_on_q <= dut.u_kbd.bell_q != '0;
    if (dut.u_kbd.cmd_v) $display("[%9.3f ms] kbd unit got %02h", ms(), dut.u_kbd.rx_sh_q);
    if (dut.u_kbd.bell_q != '0 && !bell_on_q) $display("[%9.3f ms] bell", ms());
  end

  // ---- PS/2 key injector ----
  function automatic logic [8:0] ps2_letter(input byte c);
    logic [8:0] t [0:25];
    t = '{9'h01C, 9'h032, 9'h021, 9'h023, 9'h024, 9'h02B, 9'h034, 9'h033, 9'h043, 9'h03B,
          9'h042, 9'h04B, 9'h03A, 9'h031, 9'h044, 9'h04D, 9'h015, 9'h02D, 9'h01B, 9'h02C,
          9'h03C, 9'h02A, 9'h01D, 9'h022, 9'h035, 9'h01A};
    return t[c - "A"];
  endfunction

  function automatic logic [9:0] ps2_code(input byte c);   // {shift, E0, set-2 code}
    case (c)
      "a": return 10'h01C; "b": return 10'h032; "c": return 10'h021; "d": return 10'h023;
      "e": return 10'h024; "f": return 10'h02B; "g": return 10'h034; "h": return 10'h033;
      "i": return 10'h043; "j": return 10'h03B; "k": return 10'h042; "l": return 10'h04B;
      "m": return 10'h03A; "n": return 10'h031; "o": return 10'h044; "p": return 10'h04D;
      "q": return 10'h015; "r": return 10'h02D; "s": return 10'h01B; "t": return 10'h02C;
      "u": return 10'h03C; "v": return 10'h02A; "w": return 10'h01D; "x": return 10'h022;
      "y": return 10'h035; "z": return 10'h01A;
      "0": return 10'h045; "1": return 10'h016; "2": return 10'h01E; "3": return 10'h026;
      "4": return 10'h025; "5": return 10'h02E; "6": return 10'h036; "7": return 10'h03D;
      "8": return 10'h03E; "9": return 10'h046;
      " ": return 10'h029; ".": return 10'h049; ",": return 10'h041; "~": return 10'h05A;
      "-": return 10'h04E; "=": return 10'h055; "[": return 10'h054; "]": return 10'h05B;
      "\\": return 10'h05D; ";": return 10'h04C; "'": return 10'h052; "/": return 10'h04A;
      "`": return 10'h00E;
      ")": return 10'h245; "!": return 10'h216; "@": return 10'h21E; "#": return 10'h226;
      "$": return 10'h225; "%": return 10'h22E; "^": return 10'h236; "&": return 10'h23D;
      "*": return 10'h23E; "(": return 10'h246; "_": return 10'h24E; "+": return 10'h255;
      "{": return 10'h254; "}": return 10'h25B; "|": return 10'h25D; ":": return 10'h24C;
      "\"": return 10'h252; "<": return 10'h241; ">": return 10'h249; "?": return 10'h24A;
      default: ;
    endcase
    if (c >= "A" && c <= "Z") return {1'b1, ps2_letter(c)};
    return 10'h000;
  endfunction

  task automatic key_event(input logic [8:0] code, input bit press);
    @(posedge clk);
    ps2_key <= {~ps2_key[10], press, code};
  endtask

  longint kgap = 64'd3_840_000;
  initial void'($value$plusargs("kgap=%d", kgap));

  task automatic type_keys(input string s);
    for (int i = 0; i < s.len(); i++) begin
      logic [9:0] k;
      if (s[i] == "`") begin
        $display("[%9.3f ms] waiting for the disks to be quiet", ms());
        repeat (48_000_000) @(posedge clk);
        while (clk_n - last_disk <= kquiet && clk_n < maxclk) @(posedge clk);
        continue;
      end
      if (s[i] == "|" && gp_addr >= 0) begin
        $display("[%9.3f ms] IEEE-488 device plugged in", ms());
        gp_on = 1;
        continue;
      end
      if (s[i] == "^" && apb_fitted) begin
        $display("[%9.3f ms] key COMMAND+RESET", ms());
        key_event(9'h00D, 1'b1);
        repeat (480_000) @(posedge clk);
        key_event(9'h076, 1'b1);
        repeat (960_000) @(posedge clk);
        key_event(9'h076, 1'b0);
        repeat (480_000) @(posedge clk);
        key_event(9'h00D, 1'b0);
        repeat (3_840_000) @(posedge clk);
        continue;
      end
      k = ps2_code(s[i]);
      if (k == 10'h000) begin $display("key '%c' not mapped", s[i]); continue; end
      $display("[%9.3f ms] key '%s'", ms(), (s[i] == "~") ? "RETURN" : string'(s[i]));
      if (k[9]) begin
        key_event(9'h012, 1'b1);            // LShift
        repeat (240_000) @(posedge clk);
      end
      key_event(k[8:0], 1'b1);
      repeat (960_000) @(posedge clk);      // 20 ms held
      key_event(k[8:0], 1'b0);
      if (k[9]) begin
        repeat (240_000) @(posedge clk);
        key_event(9'h012, 1'b0);
      end
      repeat (kgap) @(posedge clk);
    end
  endtask

  // ---- boot key: held for 1 s from the ROM's first keyboard read ----
  string bootkey;
  initial begin
    if ($value$plusargs("bootkey=%s", bootkey)) begin
      wait (kbd_read_seen);
      $display("[%9.3f ms] boot key '%s' pressed", ms(), bootkey);
      key_event(ps2_code(bootkey[0]), 1'b1);
      repeat (48_000_000) @(posedge clk);
      key_event(ps2_code(bootkey[0]), 1'b0);
    end
  end

  // ---- serial host ----
  localparam int SER_BIT = 4992;             // 48 MHz / 9615 Hz
  longint ser_last = -1;
  bit     ser_done = 0;
  string  sertx = "";

  function automatic bit ser_line(input int i);
    case (i)
      0: return ser_txd;
      1: return dut.u_rs232.mb_txd;
      2: return dut.u_rs232.tw_txd[0];
      default: return dut.u_rs232.tw_txd[1];
    endcase
  endfunction

  function automatic string ser_show(input logic [7:0] b);
    if (b >= 8'h20 && b < 8'h7F) return $sformatf("'%c'", b);
    return $sformatf("%02h", b);
  endfunction

  // Waits are on clk_n: concurrent repeat loops share their count.
  task automatic ser_mon(input int i);
    string tag;
    logic [7:0] b;
    longint t0;
    tag = i == 0 ? "H" : i == 1 ? "M" : i == 2 ? "A" : "B";
    forever begin
      @(posedge clk);
      if (rst_n && !ser_line(i)) begin
        t0 = clk_n;
        while (clk_n < t0 + SER_BIT / 2) @(posedge clk);
        if (!ser_line(i)) begin
          for (int k = 0; k < 8; k++) begin
            while (clk_n < t0 + SER_BIT / 2 + SER_BIT * (k + 1)) @(posedge clk);
            b[k] = ser_line(i);
          end
          while (clk_n < t0 + SER_BIT / 2 + SER_BIT * 9) @(posedge clk);
          if (!ser_line(i)) $display("[%9.3f ms] ser %s framing error", ms(), tag);
          ser_seen[i] = {ser_seen[i], string'(b)};
          ser_last = clk_n;
          $display("[%9.3f ms] ser %s %s", ms(), tag, ser_show(b));
        end
      end
    end
  endtask

  initial fork
    ser_mon(0); ser_mon(1); ser_mon(2); ser_mon(3);
  join_none

  task automatic ser_wait(input longint n);
    longint t0;
    t0 = clk_n;
    while (clk_n < t0 + n) @(posedge clk);
  endtask

  task automatic ser_send(input logic [7:0] b);
    longint t0;
    $display("[%9.3f ms] ser host sends %s on port %0d", ms(), ser_show(b), ser_sel);
    t0 = clk_n;
    for (int k = 0; k < 10; k++) begin
      ser_rxd <= k == 0 ? 1'b0 : k == 9 ? 1'b1 : b[k - 1];
      while (clk_n < t0 + SER_BIT * (k + 1)) @(posedge clk);
    end
  endtask

  initial begin
    int code;
    if ($value$plusargs("sersel=%d", code)) ser_sel = 2'(code);
    if ($value$plusargs("sertx=%s", sertx)) begin
      wait (ser_last >= 0);
      while (clk_n - ser_last < 64'd9_600_000) @(posedge clk);
      for (int i = 0; i < sertx.len(); i++) begin
        if (sertx[i] == "@" && i + 1 < sertx.len()) begin
          i++;
          ser_sel <= 2'(sertx[i] - "0");
          $display("[%9.3f ms] ser host on port %c", ms(), sertx[i]);
          ser_wait(480_000);
          continue;
        end
        ser_send(sertx[i] == "~" ? 8'h0D : sertx[i] == "^" ? 8'h1B : sertx[i]);
        ser_wait(2_400_000);
      end
      ser_wait(48_000_000);
      ser_done = 1;
    end
  end

  task automatic ser_check();
    string spec, item, con;
    int s0;
    con = ser_seen[4];
    for (int k = 0; k < con.len(); k++)
      if (con[k] == 8'h0D && (k + 1 == con.len() || con[k + 1] != 8'h0A)) begin
        fail("console: CR without LF");
        break;
      end
    if (!$value$plusargs("serexpect=%s", spec)) return;
    s0 = 0;
    for (int i = 0; i <= spec.len(); i++) begin
      if (i == spec.len() || spec[i] == "/") begin
        item = spec.substr(s0, i - 1);
        s0 = i + 1;
        if (item.len() > 2 && item[1] == ":") begin
          int st;
          string txt;
          bit hit;
          st = item[0] == "H" ? 0 : item[0] == "M" ? 1 : item[0] == "A" ? 2 : item[0] == "B" ? 3 : 4;
          txt = item.substr(2, item.len() - 1);
          hit = 0;
          for (int k = 0; k + txt.len() <= ser_seen[st].len(); k++)
            if (ser_seen[st].substr(k, k + txt.len() - 1) == txt) hit = 1;
          if (hit) $display("serial: stream %c holds \"%s\"", item[0], txt);
          else fail($sformatf("serial: stream %c lacks \"%s\"", item[0], txt));
        end
      end
    end
  endtask

  // ---- disk swap guard ----
  // +guard=hd0: once the ROM's first Read etc. marks hard disk 0 used, eject
  // it.  +guard=hd1: the same moment, eject hard disk 1 (mounted, never
  // used).  +guardoff: guard disabled.  A halt is expected for hd0 with the
  // guard on (+guardexp=0/1 overrides, for negative runs).  Over GUARD_FR
  // frames after the eject the halt case wants disk_halt and /BUSACK low
  // throughout and no CPU /AS or IF1; the others want disk_halt and /BUSACK
  // high and the CPU running.  A halt is then cleared by a machine reset,
  // after which the ROM must restart and reach its first keyboard read.
  localparam int GUARD_FR = 2;
  string  guard_mode = "";
  int     g_as = 0;
  logic   g_pas = 1'b1;
  always @(posedge clk) begin
    if (g_pas && !as_n) g_as++;
    g_pas = as_n;
  end
  initial begin : guard_test
    int     drv, expect_halt, f0, as0, if10;
    bit     hl, hl_any, ba, ba_any;
    longint t0;
    if (!$value$plusargs("guard=%s", guard_mode)) guard_mode = "";
    if (guard_mode == "") disable guard_test;
    if (guard_mode != "hd0" && guard_mode != "hd1") $fatal(1, "+guard=%s: hd0 or hd1", guard_mode);
    drv = guard_mode == "hd1";
    guard_on = !$test$plusargs("guardoff");
    expect_halt = !drv && guard_on;
    void'($value$plusargs("guardexp=%d", expect_halt));
    $display("tb_core: guard test, eject hard disk %0d, guard %s, halt expected %0d",
             drv, guard_on ? "on" : "off", expect_halt);
    wait (rst_n && dut.u_hdc.used_q[0]);
    $display("[%9.3f ms] guard: hard disk 0 used, IF1 <%02h>%04h", ms(), last_pc[22:16], last_pc[15:0]);
    if (dut.u_hdc.used_q[1]) fail("guard: hard disk 1 used before the eject");
    if (!dut.u_hdc.mnt_q[drv]) fail($sformatf("guard: hard disk %0d not mounted", drv));
    if (disk_halt) fail("guard: halted before the eject");
    @(posedge clk);
    img_size <= 64'd0;
    img_mounted[2 + drv] <= 1'b1;
    repeat (8) @(posedge clk);
    img_mounted[2 + drv] <= 1'b0;
    t0 = clk_n;
    // halt and /BUSACK (due within two machine cycles)
    while (clk_n - t0 < 2000 && !(disk_halt && !dut.ext_busack_n)) @(posedge clk);
    $display("[%9.3f ms] guard: eject + %0d clocks, disk_halt %0d /BUSACK %0d", ms(), clk_n - t0,
             disk_halt, dut.ext_busack_n);
    f0 = frames; as0 = g_as; if10 = n_if1; hl = 1; ba = 1; hl_any = 0; ba_any = 0;
    while (frames - f0 < GUARD_FR) begin
      @(posedge clk);
      hl &= disk_halt;
      ba &= !dut.ext_busack_n;
      hl_any |= disk_halt;
      ba_any |= !dut.ext_busack_n;
      if (clk_n - t0 > 64'd48_000_000) begin
        fail("guard: no frames");
        break;
      end
    end
    $display("[%9.3f ms] guard: %0d frames, %0d clocks: halt held %0d, /BUSACK held %0d, %0d /AS, %0d IF1",
             ms(), frames - f0, clk_n - t0, hl, ba, g_as - as0, n_if1 - if10);
    if (expect_halt) begin
      if (!hl) fail("guard: disk_halt not held");
      if (!ba) fail("guard: /BUSACK not held Low");
      if (g_as != as0) fail("guard: CPU bus cycles while halted");
      if (n_if1 != if10) fail("guard: instruction fetches while halted");
      // OSD Reset: machine reset, image slots told again
      rst_n <= 1'b0;
      repeat (1000) @(posedge clk);
      kbd_read_seen = 0;
      if10 = n_if1;
      rst_n <= 1'b1;
      repeat (16) @(posedge clk);
      if (disk_halt) fail("guard: reset left disk_halt set");
      wait (kbd_read_seen || clk_n >= maxclk);
      $display("[%9.3f ms] guard: after reset %0d IF1, keyboard read %0d", ms(), n_if1 - if10, kbd_read_seen);
      if (!kbd_read_seen) fail("guard: the ROM did not restart");
    end else begin
      if (hl_any) fail("guard: halted");
      if (ba_any) fail("guard: /BUSACK Low");
      if (g_as == as0) fail("guard: no CPU bus cycles");
      if (n_if1 == if10) fail("guard: no instruction fetches");
    end
    end_reason = "guard test";
    stop_hit = 1;
    done = 1;
  end

  // ---- run ----
  initial begin
    int fd, n, code;
    string rom_file, rom1_file, ext_file;
    logic [7:0] rom_img [0:16383];
    logic [7:0] rom1_img [0:16383];
    int rom1_n;
    logic [7:0] ext_img [0:49151];
    int rom_n, ext_n;
    longint kpost, status_every, next_status, apbkdelay;
    bit keys_sent, apb_keys_sent;
    string apb_file, apb_keys;

    if ($value$plusargs("cfg=%d", code)) cfg = 3'(code);
    if ($value$plusargs("za=%d", code)) za = code[0];
    if ($value$plusargs("spare1=%d", code)) spare1 = code[0];
    rom1_n = 0;
    if ($value$plusargs("rom1=%s", rom1_file)) begin
      fd = $fopen(rom1_file, "rb");
      if (fd == 0) $fatal(1, "cannot open %s", rom1_file);
      rom1_n = $fread(rom1_img, fd);
      $fclose(fd);
      if (rom1_n != 8192 && rom1_n != 16384) $fatal(1, "%s: %0d bytes, expected 8192 or 16384", rom1_file, rom1_n);
    end
    if ($value$plusargs("pick=%d", code)) rom_pick = code[0];
    romcheck = $test$plusargs("romcheck");
    if (!$value$plusargs("rom=%s", rom_file)) rom_file = rom1_n > 0 ? "" : "boot.rom";
    if (!$value$plusargs("img=%s", img_file)) img_file = "m20_boot.img";
    if (!$value$plusargs("out=%s", out_dir)) out_dir = "out";
    if (!$value$plusargs("keys=%s", keys)) keys = "";
    if ($value$plusargs("keysfile=%s", keys_file)) begin
      fd = $fopen(keys_file, "r");
      if (fd == 0 || $fgets(keys, fd) == 0) $fatal(1, "cannot read %s", keys_file);
      $fclose(fd);
      while (keys.len() > 0 && (keys[keys.len()-1] == 8'h0A || keys[keys.len()-1] == 8'h0D))
        keys = keys.substr(0, keys.len() - 2);
    end
    if ($value$plusargs("layout=%d", code)) layout = 4'(code);
    void'($value$plusargs("maxclk=%d", maxclk));
    void'($value$plusargs("fevery=%d", fevery));
    void'($value$plusargs("pctrace=%d", pctrace_from));
    if (pctrace_from >= 0) begin
      pctrace_to = pctrace_from + 2_000_000;
      void'($value$plusargs("pcto=%d", pctrace_to));
    end
    kquiet = 64'd96_000_000;                // 2 s without a disk access
    void'($value$plusargs("kquiet=%d", kquiet));
    kpost = 64'd240_000_000;                // 5 s after the last key
    void'($value$plusargs("kpost=%d", kpost));
    void'($value$plusargs("iolog=%d", iolog_from));
    ieeelog = $test$plusargs("ieeelog");
    labels = !$test$plusargs("rom20");
    cfg_ieee = $test$plusargs("ieee");
    cfg_twin = $test$plusargs("twin");
    cfg_sound = $test$plusargs("sound");
    if ($value$plusargs("stoppc=%h", code)) stoppc = code;

    rom_n = 0;
    if (rom_file != "") begin
      fd = $fopen(rom_file, "rb");
      if (fd == 0) $fatal(1, "cannot open %s", rom_file);
      rom_n = $fread(rom_img, fd);
      $fclose(fd);
      if (rom_n != 8192 && rom_n != 16384) $fatal(1, "%s: %0d bytes, expected 8192 or 16384", rom_file, rom_n);
    end
    boot_slot = (rom_pick ? rom1_n > 0 || rom_n == 0 : rom_n == 0) ? 1 : 0;
    boot_n = boot_slot ? rom1_n : rom_n;
    for (int i = 0; i < boot_n; i++) boot_img[i] = boot_slot ? rom1_img[i] : rom_img[i];
    ext_n = 0;
    if ($value$plusargs("ext=%s", ext_file)) begin
      fd = $fopen(ext_file, "rb");
      if (fd == 0) $fatal(1, "cannot open %s", ext_file);
      ext_n = $fread(ext_img, fd);
      $fclose(fd);
      $display("tb_core: extension ROM %s (%0d B)", ext_file, ext_n);
    end
    if (cfg_ieee || cfg_twin) $display("tb_core: cards fitted:%s%s", cfg_ieee ? " IEEE-488" : "", cfg_twin ? " twin RS-232" : "");

    fd = $fopen(img_file, "rb");
    if (fd == 0) $fatal(1, "cannot open %s", img_file);
    img_sz = $fread(img, fd);
    $fclose(fd);
    if (img_sz != 286720 && img_sz != 368640) $fatal(1, "%s: %0d bytes, expected 286720 or 368640", img_file, img_sz);

    $display("tb_core: config code %0d, ZA %0d, layout %0d, rom %s, drive 0 %s (%0d B), keys \"%s\"",
             cfg, za, layout, rom_file, img_file, img_sz, keys);

    repeat (4) @(posedge clk);
    ds_rst_n <= 1'b1;
    repeat (16) @(posedge clk);
    img_size <= 64'(img_sz);
    img_readonly <= 1'b0;
    img_mounted[0] <= 1'b1;
    repeat (8) @(posedge clk);
    img_mounted[0] <= 1'b0;
    if ($value$plusargs("imgb=%s", imgb_file)) begin
      fd = $fopen(imgb_file, "rb");
      if (fd == 0) $fatal(1, "cannot open %s", imgb_file);
      imgb_sz = $fread(imgb, fd);
      $fclose(fd);
      if (imgb_sz != 286720 && imgb_sz != 368640) $fatal(1, "%s: %0d bytes, expected 286720 or 368640", imgb_file, imgb_sz);
      $display("tb_core: drive 1 %s (%0d B)", imgb_file, imgb_sz);
      repeat (8) @(posedge clk);
      img_size <= 64'(imgb_sz);
      img_mounted[1] <= 1'b1;
      repeat (8) @(posedge clk);
      img_mounted[1] <= 1'b0;
    end
    if ($value$plusargs("hd=%s", hd_file)) begin
      fd = $fopen(hd_file, "rb");
      if (fd == 0) $fatal(1, "cannot open %s", hd_file);
      hd_sz = $fread(hd_img, fd);
      $fclose(fd);
      if (hd_sz != HD_MX) $fatal(1, "%s: %0d bytes, expected %0d", hd_file, hd_sz, HD_MX);
      $display("tb_core: hard disk 0 %s (%0d B)", hd_file, hd_sz);
      repeat (8) @(posedge clk);
      img_size <= 64'(hd_sz);
      img_mounted[2] <= 1'b1;
      repeat (8) @(posedge clk);
      img_mounted[2] <= 1'b0;
      if (guard_mode == "hd1") begin
        repeat (8) @(posedge clk);
        img_mounted[3] <= 1'b1;
        repeat (8) @(posedge clk);
        img_mounted[3] <= 1'b0;
      end
    end
    // ioctl downloads while the machine is held in reset
    if (rom_n > 0) begin
      @(posedge clk); rom_ext <= 1'b0; rom_slot <= 1'b0; rom_start <= 1'b1;
      @(posedge clk); rom_start <= 1'b0;
      for (int i = 0; i < rom_n; i++) begin
        @(posedge clk); rom_wr <= 1'b1; rom_addr <= 16'(i); rom_data <= rom_img[i];
        @(posedge clk); rom_wr <= 1'b0;
      end
    end
    if (rom1_n > 0) begin
      @(posedge clk); rom_ext <= 1'b0; rom_slot <= 1'b1; rom_start <= 1'b1;
      @(posedge clk); rom_start <= 1'b0;
      for (int i = 0; i < rom1_n; i++) begin
        @(posedge clk); rom_wr <= 1'b1; rom_addr <= 16'(i); rom_data <= rom1_img[i];
        @(posedge clk); rom_wr <= 1'b0;
      end
    end
    if (ext_n > 0) begin
      @(posedge clk); rom_ext <= 1'b1; rom_start <= 1'b1;
      @(posedge clk); rom_start <= 1'b0;
      for (int i = 0; i < ext_n; i++) begin
        @(posedge clk); rom_wr <= 1'b1; rom_addr <= 16'(i); rom_data <= ext_img[i];
        @(posedge clk); rom_wr <= 1'b0;
      end
      @(posedge clk); rom_ext <= 1'b0;
    end
    if ($value$plusargs("apb=%s", apb_file)) begin
      logic [7:0] apb_img [0:18431];
      fd = $fopen(apb_file, "rb");
      if (fd == 0) $fatal(1, "cannot open %s", apb_file);
      n = $fread(apb_img, fd);
      $fclose(fd);
      if (n != 18432) $fatal(1, "%s: %0d bytes, expected 18432", apb_file, n);
      for (int i = 0; i < 18432; i++) begin
        @(posedge clk); apb_ld_we <= 1'b1; apb_ld_addr <= 15'(i); apb_ld_data <= apb_img[i];
      end
      @(posedge clk); apb_ld_we <= 1'b0;
      apb_fitted <= 1'b1;
      $display("tb_core: APB card fitted, %s", apb_file);
    end
    if (!$value$plusargs("apbkeys=%s", apb_keys)) apb_keys = "";
    apbkdelay = 64'd48_000_000;
    void'($value$plusargs("apbkdelay=%d", apbkdelay));
    wait (mem_ready);
    repeat (8) @(posedge clk);
    rst_n <= 1'b1;

    status_every = 64'd24_000_000;          // 0.5 s
    next_status = status_every;
    keys_sent = 0;
    apb_keys_sent = 0;
    while (!done && clk_n < maxclk) begin
      @(posedge clk);
      if (!apb_keys_sent && apb_keys != "" && t_nmi0 >= 0 && clk_n - t_nmi0 > apbkdelay) begin
        snap("apb_prompt.ppm");
        type_keys(apb_keys);
        apb_keys_sent = 1;
      end
      if (clk_n >= next_status) begin
        next_status += status_every;
        $display("[%9.3f ms] status: IF1 <%02h>%04h, %0d frames (%0dx%0d), %0d LBA reads, %0d hps reads, DRAM %0d rd %0d wr",
                 ms(), last_pc[22:16], last_pc[15:0], frames, fw, fh, n_lba, hps_reads, n_rd, n_wr);
      end
      if (!keys_sent && left_rom && keys != "" && clk_n - last_disk > kquiet && clk_n - t_left_rom > kquiet) begin
        snap("before_keys.ppm");
        type_keys({keys, "~"});
        keys_sent = 1;
        begin
          longint t_k;
          t_k = clk_n;
          while ((sertx != "" ? !ser_done : clk_n - t_k < kpost) && clk_n < maxclk) @(posedge clk);
        end
        end_reason = "keys typed";
        done = 1;
      end
      if (!keys_sent && left_rom && keys == "" && clk_n - last_disk > kquiet && clk_n - t_left_rom > kquiet) begin
        end_reason = "disk quiet after boot";
        done = 1;
      end
    end
    snap("last.ppm");
    ser_check();
    if ($test$plusargs("dumpend")) $writememh({out_dir, "/dram_end.hex"}, u_sdram.mem);

    if (gp_addr >= 0) $display("gpib device: %0d bytes received, %0d sent", gp_n_rx, gp_n_tx);
    $display("end (%s): %0d clocks (%.3f s machine time), %0d frames, %0d IF1, last IF1 <%02h>%04h",
             end_reason, clk_n, real'(clk_n) / 48.0e6, frames, n_if1, last_pc[22:16], last_pc[15:0]);
    $display("     disk: %0d LBA reads, %0d LBA writes, %0d hps reads, %0d hps writes; DRAM %0d rd %0d wr",
             n_lba, n_lba_wr, hps_reads, hps_writes, n_rd, n_wr);
    if (!left_rom && !stop_hit) fail("the boot ROM never started the loaded program");
    if (stoppc >= 0 && !stop_hit) fail("+stoppc address never reached");
    if (guard_mode != "" && end_reason != "guard test") fail("guard test not finished");
    if (errors == 0) $display("PASS");
    else $display("FAIL: %0d errors", errors);
    $finish;
  end
endmodule
`default_nettype wire
