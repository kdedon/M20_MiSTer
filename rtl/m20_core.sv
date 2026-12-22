// m20_core: the Olivetti L1 M20 motherboard with its keyboard and drives.
// Wiring only:
//   m20_mainboard  Z8001, clocks, PROM map, ROM, DRAM client, I/O decode,
//                  port 0x21, NVI/VI, T3 stretch
//   m20_video      MC6845, bitmap planes, palette
//   m20_pic        8259A (U33)      IR0 FDC, IR3 RS-232 RxRDY, IR4 kbd RxRDY,
//                                   IR5 RS-232 TxRDY (JP4), IR6 8255 PC3
//   m20_pit        8253 (U152)      OUT0 RS-232 baud, OUT1 kbd baud, OUT2 NVI
//   m20_ppi        8255A (U62)      Centronics, no printer fitted
//   i8251          U22 keyboard
//   m20_rs232      U131 RS-232 (J7) and the HPS UART routing
//   m20_kbd        the keyboard unit (8048 HLE) on the U22 serial line
//   m20_fdc        FD1797 (U14) and two drives on the disk_stream drive side
//   m20_hdc        hard disk card, two drives on the disk_stream drive side;
//                  INTRQ not wired.  Its swap guard halt holds /BUSREQ to
//                  the Z8001 and stops the 8086 until reset.
//   m20_ieee       IEEE-488 card (optional), slave 8259 on IR1
//   m20_twin       twin RS-232 card (optional), slave 8259 on IR7
//   m20_sound      AY-3-8910 sound card (optional)
//   m20_speech     SP0256-AL2 speech card (optional), port 0x41
//   m20_apb        APB 1086 8086 card (optional), bus master via /BUSREQ
//
// The UART (ser_*) goes to one RS-232 port, picked by ser_sel; every
// port sees CTS and DSR asserted.

`default_nettype none

module m20_core (
  input  logic             clk,           // 48 MHz
  input  logic             rst_n,

  // Jumpers, sampled by the shell at reset
  input  logic [2:0]       cfg_code,      // {BW^COL, 32^128, COL4^8}
  input  logic             cfg_za,        // ZA jumper, port 0x21 D3
  input  logic             cfg_spare1,    // SPARE1 jumper, port 0x21 D4
  input  logic             cfg_ieee,      // IEEE-488 card fitted
  input  logic             cfg_twin,      // twin RS-232 card fitted
  input  logic             cfg_sound,     // sound card fitted
  input  logic             cfg_speech,    // speech card fitted
  input  logic [1:0]       ser_sel,       // UART on: 0 mainboard J7, 1 twin A, 2 twin B

  // Other IEEE-488 devices at byte level (m20_gpib); tie the inputs Low
  // for an empty bus
  output logic             gpib_atn,
  output logic             gpib_ifc,
  output logic             gpib_src,
  output logic [7:0]       gpib_dout,
  output logic             gpib_eoi,
  input  logic             gpib_lstn,
  input  logic             gpib_dav,
  input  logic [7:0]       gpib_din,
  input  logic             gpib_ein,
  output logic             gpib_dac,

  // ROM download: boot image into slot rom_slot (rom_ext = 0) or extension
  // ROM (rom_ext = 1).  Boot slots: 0 ROM 2.x, 1 ROM 1.x.
  input  logic             rom_wr,
  input  logic [15:0]      rom_addr,
  input  logic [7:0]       rom_data,
  input  logic             rom_ext,
  input  logic             rom_slot,
  input  logic             rom_start,
  input  logic             rom_pick,      // preferred boot slot
  output logic [1:0]       rom_loaded,    // boot slots holding an image
  output logic             rom_boot,      // slot the next reset boots

  // APB 1086 card: fitted (sampled at reset), apb.rom download
  input  logic             apb_fitted,
  input  logic             apb_ld_we,
  input  logic [14:0]      apb_ld_addr,
  input  logic [7:0]       apb_ld_data,
  output logic             apb_run,

  // Speech card: SP0256 mask ROM download, audio
  input  logic             spk_rom_we,
  input  logic [10:0]      spk_rom_addr,
  input  logic [7:0]       spk_rom_data,
  output logic signed [15:0] speech,

  // DRAM (SDRAM controller client)
  output logic [23:1]      mem_addr,
  output logic             mem_rd,
  output logic             mem_wr,
  output logic [1:0]       mem_be,
  output logic [15:0]      mem_wdata,
  input  logic [15:0]      mem_rdata,
  input  logic             mem_rvalid,
  input  logic             mem_ack,
  input  logic             mem_ready,
  output logic             mem_refresh_ok,

  // Floppy drives (disk_stream drive side, slots 0 and 1)
  input  logic [1:0]       fd_mounted,
  input  logic             fd_readonly,
  input  logic [63:0]      fd_size,
  output logic [1:0][31:0] fd_lba,
  output logic [1:0]       fd_rd,
  output logic [1:0]       fd_wr,
  input  logic [1:0]       fd_ack,
  input  logic [8:0]       fd_buff_addr,
  input  logic [7:0]       fd_buff_dout,
  output logic [1:0][7:0]  fd_buff_din,
  input  logic             fd_buff_wr,

  // Hard disks (disk_stream slots 2 and 3; buffer bus, size, readonly shared)
  input  logic [1:0]       hd_mounted,
  output logic [1:0][31:0] hd_lba,
  output logic [1:0]       hd_rd,
  output logic [1:0]       hd_wr,
  input  logic [1:0]       hd_ack,
  output logic [1:0][7:0]  hd_buff_din,
  input  logic             cfg_guard,     // halt when a used hard disk's image changes
  output logic             disk_halt,     // halted until reset

  // Keyboard
  input  logic [10:0]      ps2_key,
  input  logic             osd_active,
  input  logic [3:0]       kbd_layout,        // national code, the SL number

  // UART
  input  logic             ser_rxd,
  output logic             ser_txd,
  output logic             ser_rts_n,
  output logic             ser_dtr_n,

  // Video
  output logic             ce_pix,
  output logic [7:0]       vid_r,
  output logic [7:0]       vid_g,
  output logic [7:0]       vid_b,
  output logic             hsync,
  output logic             vsync,
  output logic             hblank,
  output logic             vblank,

  output logic             beep,
  output logic [9:0]       snd_l,         // sound card, unsigned
  output logic [9:0]       snd_r,
  output logic             led_fdd
);

  // ---------------------------------------------------------------- buses
  logic        ce16, ce_pit, ce_usart, ce_fdc;
  logic        vram_we;
  logic [1:0]  vram_plane, vram_be;
  logic [13:1] vram_addr;
  logic [15:0] vram_wdata;
  logic [15:0] io_addr, io_wdata;
  logic        io_rd, io_wr, io_rd_end, io_wr_end;
  logic        cs_fdc, cs_latch, cs_crtc, cs_ppi, cs_kbd, cs_ser, cs_pit, cs_pic, cs_pal;
  logic [7:0]  fdc_rdata, crtc_rdata, ppi_rdata, kbd_rdata, ser_rdata, pit_rdata;
  logic [15:0] pic_rdata, mpic_rdata;
  logic        pic_int, pic_inta_n;
  logic [2:0]  pic_cas;
  logic        cs_exp, cs_exp16;
  logic [7:0]  exp_rdata;
  logic [15:0] exp_rdata16;
  logic        pit_out0, pit_out1, pit_out2;
  logic        crt_fetch;
  logic [1:0]  fdc_ds;
  logic        fdc_motor, fdc_dden_n, fdc_tg43;
  logic        fdc_intrq, fdc_drq, fdc_busy;
  logic        hdc_intrq;
  logic        kbd_rxrdy, kbd_txrdy, ser_rxrdy, ser_txrdy;
  logic        kbd_txd, kbd_rxd;
  logic        ppi_ir6;
  logic [7:0]  ppi_pa, ppi_pc;
  logic        apb_busreq_n, ext_busreq_n, ext_nmi_n, ext_busack_n, ext_clk_rise, nvi;
  logic        ext_as_n, ext_ds_n, ext_ad_drive, ext_r_w, ext_b_w;
  logic [15:0] ext_ad, ext_rdata;
  logic [6:0]  ext_sn;
  logic [3:0]  ext_st;

  // cs_latch is decoded inside the mainboard (port 0x21 latch U15/U16).
  logic unused_ok;
  assign unused_ok = &{1'b0, ce16, cs_latch, fdc_drq, fdc_busy, fdc_motor, fdc_tg43, hdc_intrq};

  // ------------------------------------------------------------ mainboard
  m20_mainboard u_mb (
    .clk, .rst_n,
    .ce16, .ce_pit, .ce_usart, .ce_fdc,
    .cfg_code, .cfg_za, .cfg_spare1,
    .rom_wr, .rom_addr, .rom_data, .rom_ext, .rom_slot, .rom_start, .rom_pick, .rom_loaded, .rom_boot,
    .mem_addr, .mem_rd, .mem_wr, .mem_be, .mem_wdata, .mem_rdata, .mem_rvalid, .mem_ack,
    .mem_ready, .mem_refresh_ok,
    .vram_we, .vram_plane, .vram_addr, .vram_be, .vram_wdata,
    .io_addr, .io_wdata, .io_rd, .io_wr, .io_rd_end, .io_wr_end,
    .cs_fdc, .cs_latch, .cs_crtc, .cs_ppi, .cs_kbd, .cs_ser, .cs_pit, .cs_pic, .cs_pal,
    .fdc_rdata, .crtc_rdata, .ppi_rdata, .kbd_rdata, .ser_rdata, .pit_rdata, .pic_rdata,
    .cs_exp, .exp_rdata, .cs_exp16, .exp_rdata16,
    .pic_int, .pic_inta_n, .pit_out2, .crt_fetch,
    .fdc_ds, .fdc_motor, .fdc_dden_n, .fdc_tg43,
    .ext_busreq_n, .ext_nmi_n, .ext_busack_n, .ext_clk_rise, .ext_as_n, .ext_ds_n, .ext_ad,
    .ext_ad_drive, .ext_sn, .ext_st, .ext_r_w, .ext_b_w, .ext_rdata, .nvi
  );

  // -------------------------------------------------------------- APB 1086
  m20_apb u_apb (
    .clk, .rst_n, .fitted(apb_fitted), .halt(disk_halt),
    .ld_we(apb_ld_we), .ld_addr(apb_ld_addr), .ld_data(apb_ld_data),
    .busreq_n(apb_busreq_n), .nmi_n(ext_nmi_n), .busack_n(ext_busack_n), .clk_rise(ext_clk_rise),
    .as_n(ext_as_n), .ds_n(ext_ds_n), .ad(ext_ad), .ad_drive(ext_ad_drive), .sn(ext_sn),
    .st(ext_st), .r_w(ext_r_w), .b_w(ext_b_w), .rdata(ext_rdata),
    .io_addr, .io_act(io_rd || io_wr), .io_end(io_rd_end || io_wr_end),
    .vi(pic_int), .nvi, .run(apb_run)
  );

  // The Z8001 halts by granting the bus, within two machine cycles.
  assign ext_busreq_n = apb_busreq_n && !disk_halt;

  // ---------------------------------------------------------------- video
  m20_video u_video (
    .clk, .rst_n,
    .io_addr, .io_wdata, .io_rd, .io_wr, .io_wr_end, .cs_crtc, .cs_pal, .crtc_rdata,
    .vram_we, .vram_plane, .vram_addr, .vram_be, .vram_wdata,
    .cfg_code,
    .ce_pix, .vga_r(vid_r), .vga_g(vid_g), .vga_b(vid_b), .hsync, .vsync, .hblank, .vblank,
    .crt_fetch
  );

  // ---------------------------------------------------------- interrupts
  logic comvi1, sysint;
  m20_pic u_pic (
    .clk, .rst_n, .cs_pic, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .pic_rdata(mpic_rdata), .pic_inta_n, .pic_int,
    .ir_fdc(fdc_intrq), .ir_comvi1(comvi1), .ir_comvi2(1'b0), .ir_ser_rxrdy(ser_rxrdy),
    .ir_kbd_rxrdy(kbd_rxrdy), .ir_ser_txrdy(ser_txrdy), .ir_ppi(ppi_ir6), .ir_sysint(sysint),
    .cas(pic_cas)
  );

  // ------------------------------------------------------ expansion cards
  logic        hd_sel, ieee_cs, ieee_cs16, twin_cs, twin_cs16, snd_cs, spk_cs;
  logic [7:0]  hd_rdata, ieee_rdata, twin_rdata, snd_rdata, spk_rdata;
  logic [15:0] ieee_pic, twin_pic;
  logic [1:0]  tw_rxd, tw_txd, tw_cts_n, tw_dsr_n, tw_rts_n, tw_dtr_n;

  m20_ieee u_ieee (
    .clk, .rst_n, .en(cfg_ieee), .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .cs(ieee_cs), .rdata(ieee_rdata), .cs16(ieee_cs16), .pic_rdata(ieee_pic),
    .pic_inta_n, .cas(pic_cas), .comvi1,
    .bus_atn(gpib_atn), .bus_ifc(gpib_ifc), .bus_src(gpib_src), .bus_dio(gpib_dout), .bus_eoi(gpib_eoi),
    .bus_lstn(gpib_lstn), .bus_dav(gpib_dav), .bus_din(gpib_din), .bus_ein(gpib_ein), .bus_dac(gpib_dac)
  );

  m20_twin u_twin (
    .clk, .rst_n, .en(cfg_twin), .ce_pit, .ce_usart,
    .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .cs(twin_cs), .rdata(twin_rdata), .cs16(twin_cs16), .pic_rdata(twin_pic),
    .pic_inta_n, .cas(pic_cas), .sysint,
    .rxd(tw_rxd), .txd(tw_txd), .cts_n(tw_cts_n), .dsr_n(tw_dsr_n),
    .rts_n(tw_rts_n), .dtr_n(tw_dtr_n)
  );

  m20_sound u_sound (
    .clk, .rst_n, .en(cfg_sound), .ce_psg(ce_usart),
    .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata(io_wdata[7:0]),
    .cs(snd_cs), .rdata(snd_rdata), .snd_l, .snd_r
  );

  m20_speech u_speech (
    .clk, .rst_n, .en(cfg_speech), .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .cs(spk_cs), .rdata(spk_rdata), .rom_we(spk_rom_we), .rom_waddr(spk_rom_addr),
    .rom_wdata(spk_rom_data), .audio(speech)
  );

  assign cs_exp      = hd_sel || ieee_cs || twin_cs || snd_cs || spk_cs;
  assign exp_rdata   = hd_sel ? hd_rdata : ieee_cs ? ieee_rdata : twin_cs ? twin_rdata :
                       snd_cs ? snd_rdata : spk_rdata;
  assign cs_exp16    = ieee_cs16 || twin_cs16;
  assign exp_rdata16 = ieee_cs16 ? ieee_pic : twin_pic;

  m20_cascade u_cascade (
    .clk, .rst_n, .pic_inta_n, .cas(pic_cas), .cs_pic, .master_rdata(mpic_rdata),
    .ieee_en(cfg_ieee), .ieee_rdata(ieee_pic), .twin_en(cfg_twin), .twin_rdata(twin_pic),
    .pic_rdata
  );

  m20_pit u_pit (
    .clk, .rst_n, .ce_pit, .cs_pit, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .pit_rdata, .pit_out0, .pit_out1, .pit_out2
  );

  // ------------------------------------------------------------- printer
  m20_ppi u_ppi (
    .clk, .rst_n, .cs_ppi, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .ppi_rdata, .ppi_pa, .ppi_pc, .ppi_ir6
  );
  logic unused_ppi;
  assign unused_ppi = &{1'b0, ppi_pa, ppi_pc};

  // ------------------------------------------------------------- USARTs
  // Keyboard U22: TxC = RxC = 8253 OUT1 (BL.SerClk).  CTS/DSR tied active.
  logic kbd_txempty, kbd_syndet, kbd_dtr_n, kbd_rts_n;
  i8251 u_kbd_usart (
    .clk, .rst_n, .ce_usart, .cs(cs_kbd), .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .rdata(kbd_rdata), .txc(pit_out1), .rxc(pit_out1), .rxd(kbd_rxd), .txd(kbd_txd),
    .cts_n(1'b0), .dsr_n(1'b0), .dtr_n(kbd_dtr_n), .rts_n(kbd_rts_n),
    .txrdy(kbd_txrdy), .rxrdy(kbd_rxrdy), .txempty(kbd_txempty), .syndet(kbd_syndet)
  );

  m20_rs232 u_rs232 (
    .clk, .rst_n, .ce_usart, .cfg_twin, .ser_sel,
    .cs_ser, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .ser_rdata, .ser_rxrdy, .ser_txrdy, .txc(pit_out0),
    .ser_rxd, .ser_txd, .ser_rts_n, .ser_dtr_n,
    .tw_rxd, .tw_cts_n, .tw_dsr_n, .tw_txd, .tw_rts_n, .tw_dtr_n
  );
  logic unused_usart;
  assign unused_usart = &{1'b0, kbd_txrdy, kbd_txempty, kbd_syndet, kbd_dtr_n, kbd_rts_n};

  // ------------------------------------------------------------ keyboard
  logic kbd_overflow;
  m20_kbd u_kbd (
    .clk, .rst_n, .ps2_key, .osd_active, .kbd_layout,
    .kbd_txd, .kbd_rxd, .beep, .kbd_overflow
  );
  logic unused_kbd;
  assign unused_kbd = &{1'b0, kbd_overflow};

  // ---------------------------------------------------------------- floppy
  m20_fdc u_fdc (
    .clk, .rst_n, .ce_fdc,
    .cs_fdc, .io_addr(io_addr[2:1]), .io_wdata(io_wdata[7:0]), .io_rd, .io_wr, .io_rd_end, .io_wr_end,
    .fdc_rdata, .intrq(fdc_intrq), .drq(fdc_drq), .busy(fdc_busy),
    .fdc_ds, .fdc_motor, .fdc_dden_n, .fdc_tg43,
    .d_mounted(fd_mounted), .d_readonly(fd_readonly), .d_size(fd_size),
    .d_lba(fd_lba), .d_rd(fd_rd), .d_wr(fd_wr), .d_ack(fd_ack),
    .d_buff_addr(fd_buff_addr), .d_buff_dout(fd_buff_dout), .d_buff_din(fd_buff_din),
    .d_buff_wr(fd_buff_wr)
  );

  assign led_fdd = |fdc_ds;

  // ------------------------------------------------------------- hard disk
  m20_hdc u_hdc (
    .clk, .rst_n,
    .io_addr, .io_wdata, .io_rd, .io_wr, .io_rd_end, .io_wr_end,
    .sel(hd_sel), .rdata(hd_rdata), .intrq(hdc_intrq),
    .d_mounted(hd_mounted), .d_readonly(fd_readonly), .d_size(fd_size),
    .d_lba(hd_lba), .d_rd(hd_rd), .d_wr(hd_wr), .d_ack(hd_ack),
    .d_buff_addr(fd_buff_addr), .d_buff_dout(fd_buff_dout), .d_buff_din(hd_buff_din),
    .d_buff_wr(fd_buff_wr), .guard(cfg_guard), .halt(disk_halt)
  );

  logic unused_io;
  assign unused_io = &{1'b0, io_addr[15:3], io_addr[0], io_wdata[15:8]};

endmodule

`default_nettype wire
