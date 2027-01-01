//============================================================================
//  Olivetti L1 M20 for MiSTer: the emu shell around m20_core.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module emu
(
	`include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////

assign ADC_BUS  = 'Z;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;

assign VGA_SL      = 0;
assign VGA_F1      = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

assign LED_POWER = 0;
assign BUTTONS   = 0;
assign USER_OUT  = 7'h7F;

//////////////////////////////////////////////////////////////////
// Status bit map
//   0       reset
//   1       boot ROM: 2.x, 1.x
//   3:2     ROM 2.x floppy type (jumpers SPARE1/ZA)
//   4       ROM 1.x self tests (jumper ZA)
//   7:5     configuration (jumpers BW^COL, 32^128, COL4^8)
//   11:8    keyboard layout
//   12      IEEE-488 card
//   13      twin RS-232 card
//   15:14   serial port on the UART: mainboard, twin A, twin B
//   16      APB 1086 8086 card
//   17      AY-3-8910 sound card
//   18      SP0256 speech card
//   19      disk swap guard: on (a used hard disk's image changed or ejected
//           halts the machine until reset), off
//   122:121 aspect ratio
//   124:123 scale
//////////////////////////////////////////////////////////////////

`include "build_id.v"
localparam CONF_STR = {
	"M20;UART9600:4800:2400:1200:300;",
	"O[7:5],Configuration,B/W 128K cards,B/W 32K cards,B/W no cards,4 colours 32K,4 colours 128K,8 colours 32K,8 colours 128K;",
	"-;",
	"S0,IMG,Floppy 0;",
	"S1,IMG,Floppy 1;",
	"S2,IMG,Hard disk 0;",
	"S3,IMG,Hard disk 1;",
	"-;",
	"P1,System;",
	"P2,Expansion cards;",
	"P3,Audio & Video;",
	"P4,BIOS;",
	"HFR[0],Reset;",
	"hFR[0],Apply and reset;",

	"D0P1O[1],Boot ROM,2.x,1.x;",
	"H1P1O[3:2],Floppy drives,320K,640K,160K,Ask;",
	"h1P1O[4],Self tests,Run,Skip;",
	"P1O[11:8],Keyboard,US,UK,Italian,German,French,Spanish,Portuguese,Swedish/Finnish,Danish,Norwegian,Swiss French,Swiss German;",
	"P1-;",
	"P1O[19],Disk swap guard,On,Off;",

	"P2O[12],IEEE-488 card,Off,On;",
	"P2O[13],Twin RS-232 card,Off,On;",
	"P2O[15:14],Serial port,Mainboard,Twin card A,Twin card B;",
	"P2O[16],APB 8086 card,Off,On;",
	"P2O[17],Sound card,Off,On;",
	"P2O[18],Speech card,Off,On;",

	"P3O[122:121],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"P3O[124:123],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer;",

	"P4FC0,ROM,ROM 2.x image;",
	"P4FC1,ROMBIN,ROM 1.x image;",
	"P4FC2,ROMBIN,ROM 2.x H (U54);",
	"P4FC3,ROMBIN,ROM 2.x L (U65);",
	"P4FC4,ROMBIN,ROM 1.x H (U54);",
	"P4FC5,ROMBIN,ROM 1.x L (U65);",
	"P4FC6,ROMBIN,Extension ROM;",
	"P4FC7,ROMBIN,APB ROM;",
	"P4FC8,HEX,8086 microcode;",
	"P4FC9,ROMBIN,SP0256-AL2 ROM;",
	"v,9;",
	"I,Disk changed: Reset to continue,Boot ROM needs both H and L;",
	"V,v",`BUILD_DATE
};

// Options read only at reset: Boot ROM, floppy drives, self tests,
// configuration, keyboard, IEEE-488, twin RS-232, APB, sound and speech cards.
localparam logic [127:0] RESET_MASK = 128'h73FFE;

wire        forced_scandoubler;
wire  [1:0] rom_loaded;
wire        rom_boot;
wire        rom_info;
wire  [1:0] buttons;
wire [127:0] status;
wire [10:0] ps2_key;

wire        ioctl_download;
wire [15:0] ioctl_index;
wire        ioctl_wr;
wire [26:0] ioctl_addr;
wire  [7:0] ioctl_dout;

wire  [3:0] img_mounted;
wire        img_readonly;
wire [63:0] img_size;
wire [31:0] sd_lba[4];
wire  [5:0] sd_blk_cnt[4];
wire  [3:0] sd_rd;
wire  [3:0] sd_wr;
wire  [3:0] sd_ack;
wire [13:0] sd_buff_addr;
wire  [7:0] sd_buff_dout;
wire  [7:0] sd_buff_din[4];
wire        sd_buff_wr;
wire        disk_halt;
wire        osd_pending;

hps_io #(.CONF_STR(CONF_STR), .VDNUM(4)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(),

	.forced_scandoubler(forced_scandoubler),

	.buttons(buttons),
	.status(status),
	.status_in(128'd0),
	.status_set(1'b0),
	.status_menumask({osd_pending, 13'd0, rom_boot, ~&rom_loaded}),

	.ps2_key(ps2_key),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(1'b0),

	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba('{sd_lba[0], sd_lba[1], sd_lba[2], sd_lba[3]}),
	.sd_blk_cnt('{sd_blk_cnt[0], sd_blk_cnt[1], sd_blk_cnt[2], sd_blk_cnt[3]}),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din('{sd_buff_din[0], sd_buff_din[1], sd_buff_din[2], sd_buff_din[3]}),
	.sd_buff_wr(sd_buff_wr),
	// Main drops the message while the OSD is open: raised again at each close
	.info_req((disk_halt & ~osd_open) | rom_info),
	.info(rom_info ? 8'd2 : 8'd1)
);

///////////////////////   CLOCKS   ///////////////////////////////

wire clk_sys, clk_ram;
wire pll_locked;

// clk_sys: the one machine clock, 48 MHz (CLK_VIDEO too).  clk_ram: 96 MHz
// for the SDRAM controller, rising edges with clk_sys.
pll pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.outclk_1(clk_ram),
	.locked(pll_locked)
);

///////////////////////   RESET   ////////////////////////////////

wire reset_in;
c900_sync2 #(.INIT(1'b1)) u_reset_sync (.clk(clk_sys), .d(RESET), .q(reset_in));

wire osd_open;
c900_sync2 u_osd_sync (.clk(clk_sys), .d(OSD_STATUS), .q(osd_open));

// Main holds status[0] from the core load until the options, boot ROMs and
// the mounts are in: that is power-on, not a reset press.
reg hps_rst = 1'b1, hps_seen = 1'b0;
always @(posedge clk_sys) begin
	if (status[0]) hps_seen <= 1'b1;
	if (hps_seen && !status[0]) hps_rst <= 1'b0;
end

wire sdram_ready, ld_busy;
wire [1:0] rom_bad;
reg  reset_req = 1'b1;
always @(posedge clk_sys)
	reset_req <= reset_in | hps_rst | status[0] | buttons[1] | ld_busy | rom_bad[rom_boot] | ~sdram_ready;

wire rst_n;
c900_rst_sync u_rst (.clk(clk_sys), .arst(reset_req), .pll_locked(pll_locked), .rst_n(rst_n));

m20_osd_apply #(.MASK(RESET_MASK)) u_osd_apply (.clk(clk_sys), .rst_n(rst_n), .status(status), .pending(osd_pending));

// Jumpers are read at reset, as on the board.  OSD order -> configuration
// code {BW^COL, 32^128, COL4^8} (port 0x21 D7..D5).
reg [2:0] cfg_code = 3'd6;
reg       cfg_za     = 1'b0;
reg       cfg_spare1 = 1'b1;
reg       cfg_ieee, cfg_twin, cfg_apb, cfg_sound, cfg_speech;
reg [3:0] cfg_kbd = 4'd0;
always @(posedge clk_sys) begin
	if (!rst_n) begin
		cfg_kbd  <= status[11:8];
		cfg_ieee <= status[12];
		cfg_twin <= status[13];
		cfg_apb  <= status[16];
		cfg_sound <= status[17];
		cfg_speech <= status[18];
		case (status[7:5])
			3'd0: cfg_code <= 3'd6;   // 128K cards, B/W
			3'd1: cfg_code <= 3'd7;   // 32K cards, B/W
			3'd2: cfg_code <= 3'd5;   // no cards, B/W
			3'd3: cfg_code <= 3'd3;   // 32K cards, 4 colours
			3'd4: cfg_code <= 3'd1;   // 128K cards, 4 colours
			3'd5: cfg_code <= 3'd2;   // 32K cards, 8 colours
			3'd6: cfg_code <= 3'd0;   // 128K cards, 8 colours
			default: cfg_code <= 3'd6;
		endcase
		// {SPARE1, ZA} = port 0x21 D4:D3.  ROM 1.x reads ZA as the self-test
		// switch; ROM 2.x reads D4:D3 as the floppy type (0 = ask).
		if (rom_boot)
			{cfg_spare1, cfg_za} <= {1'b1, ~status[4]};
		else case (status[3:2])
			2'd0: {cfg_spare1, cfg_za} <= 2'b10;   // type 2, 320K
			2'd1: {cfg_spare1, cfg_za} <= 2'b11;   // type 3, 640K
			2'd2: {cfg_spare1, cfg_za} <= 2'b01;   // type 1, 160K
			default: {cfg_spare1, cfg_za} <= 2'b00;   // ask at boot
		endcase
	end
end

///////////////////////   FIRMWARE   /////////////////////////////

wire        rom_wr, rom_ext, rom_slot, rom_start, apb_ld_we, spk_sel;
wire [15:0] rom_addr;
wire  [7:0] rom_data, apb_ld_data;
wire [14:0] apb_ld_addr;
m20_rom_load u_rom_load (
	.clk(clk_sys), .boot_phase(hps_rst),
	.ioctl_download(ioctl_download), .ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index),
	.ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .busy(ld_busy), .bad(rom_bad),
	.boot_sel(rom_boot), .quiet(reset_in | hps_rst | status[0] | buttons[1] | osd_open), .bad_info(rom_info),
	.rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data), .rom_ext(rom_ext),
	.rom_slot(rom_slot), .rom_start(rom_start),
	.apb_we(apb_ld_we), .apb_addr(apb_ld_addr), .apb_data(apb_ld_data), .spk_sel(spk_sel)
);

wire        spk_rom_we;
wire [10:0] spk_rom_addr;
wire  [7:0] spk_rom_data;
m20_spk_load u_spk_load (
	.clk(clk_sys), .ioctl_download(ioctl_download), .ioctl_wr(ioctl_wr), .sel(spk_sel),
	.ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
	.we(spk_rom_we), .addr(spk_rom_addr), .data(spk_rom_data)
);

///////////////////////   MEMORY   ///////////////////////////////

wire [23:1] mem_addr;
wire        mem_rd, mem_wr, mem_rvalid, mem_ack, mem_refresh_ok;
wire  [1:0] mem_be;
wire [15:0] mem_wdata, mem_rdata;

// SDRAM follows PLL lock only: memory survives a machine reset.
wire sdram_rst_n, sdram_ram_rst_n;
c900_rst_sync u_sdram_rst (.clk(clk_sys), .arst(1'b0), .pll_locked(pll_locked), .rst_n(sdram_rst_n));
c900_rst_sync u_sdram_ram_rst (.clk(clk_ram), .arst(1'b0), .pll_locked(pll_locked), .rst_n(sdram_ram_rst_n));

c900_sdram u_sdram (
	.clk(clk_sys), .clk_ram(clk_ram), .rst_n(sdram_rst_n), .rst_ram_n(sdram_ram_rst_n),
	.refresh_ok(mem_refresh_ok), .ready(sdram_ready),
	.addr(mem_addr), .rd(mem_rd), .wr(mem_wr), .be(mem_be), .wdata(mem_wdata),
	.rdata(mem_rdata), .rvalid(mem_rvalid), .ack(mem_ack),
	.sdram_clk(SDRAM_CLK), .sdram_cke(SDRAM_CKE), .sdram_a(SDRAM_A), .sdram_ba(SDRAM_BA),
	.sdram_dq(SDRAM_DQ), .sdram_dqml(SDRAM_DQML), .sdram_dqmh(SDRAM_DQMH),
	.sdram_ncs(SDRAM_nCS), .sdram_nras(SDRAM_nRAS), .sdram_ncas(SDRAM_nCAS), .sdram_nwe(SDRAM_nWE)
);

///////////////////////   SERIAL   ///////////////////////////////

// The HPS UART goes to the RS-232 port picked in the OSD.  UART_CTS and
// UART_DSR are not used: the core holds CTS and DSR asserted.
wire uart_rxd_s;
c900_sync2 #(.INIT(1'b1)) u_rxd_sync (.clk(clk_sys), .d(UART_RXD), .q(uart_rxd_s));

reg  [1:0] ser_sel = 2'd0;
always @(posedge clk_sys) ser_sel <= status[15:14];

wire ser_txd, ser_rts_n, ser_dtr_n;
assign UART_TXD = ser_txd;
assign UART_RTS = ser_rts_n;
assign UART_DTR = ser_dtr_n;

///////////////////////   DISK IMAGES   //////////////////////////

// Disk images are streamed from the SD card on demand, one cylinder per
// drive in BRAM, written back in the background (disk_stream).  Slots 0
// and 1 are floppies, 2 and 3 hard disks (99 blocks per cylinder).
wire [3:0][31:0] st_h_lba;
wire [3:0][5:0]  st_h_blk_cnt;
wire  [7:0]      st_h_din;
genvar gs;
generate
	for (gs = 0; gs < 4; gs = gs + 1) begin : g_sd
		assign sd_lba[gs]      = st_h_lba[gs];
		assign sd_blk_cnt[gs]  = st_h_blk_cnt[gs];
		assign sd_buff_din[gs] = st_h_din;
	end
endgenerate

wire  [3:0]      core_img_mounted;
wire             core_img_readonly;
wire [63:0]      core_img_size;
wire [1:0][31:0] core_fd_lba;
wire  [1:0]      core_fd_rd, core_fd_wr;
wire  [3:0]      core_sd_ack;
wire  [8:0]      core_sd_buff_addr;
wire  [7:0]      core_sd_buff_dout;
wire [1:0][7:0]  core_fd_buff_din;
wire [1:0][31:0] core_hd_lba;
wire  [1:0]      core_hd_rd, core_hd_wr;
wire [1:0][7:0]  core_hd_buff_din;
wire             core_sd_buff_wr;
wire  [3:0]      ds_resident;
wire             img_loading, img_wb_busy, fmt_full;
wire [1:0][15:0] ld_min, ld_max;

disk_stream #(.UMAX(99)) u_disk_stream (
	.clk(clk_sys), .rst_n(sdram_rst_n), .core_rst_n(rst_n), .bpc({12'd99, 12'd99}),
	.img_mounted(img_mounted), .img_readonly(img_readonly), .img_size(img_size),
	.h_lba(st_h_lba), .h_blk_cnt(st_h_blk_cnt), .h_rd(sd_rd), .h_wr(sd_wr), .h_ack(sd_ack),
	.h_buff_addr(sd_buff_addr), .h_buff_dout(sd_buff_dout), .h_buff_din(st_h_din),
	.h_buff_wr(sd_buff_wr),
	.d_mounted(core_img_mounted), .d_readonly(core_img_readonly), .d_size(core_img_size),
	.d_lba({core_hd_lba, core_fd_lba}), .d_scr(4'd0),
	.d_rd({core_hd_rd, core_fd_rd}), .d_wr({core_hd_wr, core_fd_wr}), .d_ack(core_sd_ack),
	.d_buff_addr(core_sd_buff_addr), .d_buff_dout(core_sd_buff_dout),
	.d_buff_din({core_hd_buff_din, core_fd_buff_din}),
	.d_buff_wr(core_sd_buff_wr),
	.resident(ds_resident), .busy(img_loading), .wb_busy(img_wb_busy), .fmt_full(fmt_full),
	.ld_min(ld_min), .ld_max(ld_max)
);

///////////////////////   CORE   /////////////////////////////////

// Keyboard national code (P14-P17 jumpers, the SL number).
reg [3:0] kbd_layout;
always @(*) begin
	case (cfg_kbd)
		4'd1:    kbd_layout = 4'd3;    // UK
		4'd2:    kbd_layout = 4'd0;    // Italian
		4'd3:    kbd_layout = 4'd1;    // German
		4'd4:    kbd_layout = 4'd2;    // French
		4'd5:    kbd_layout = 4'd5;    // Spanish
		4'd6:    kbd_layout = 4'd6;    // Portuguese
		4'd7:    kbd_layout = 4'd7;    // Swedish/Finnish
		4'd8:    kbd_layout = 4'd8;    // Danish
		4'd9:    kbd_layout = 4'd11;   // Norwegian
		4'd10:   kbd_layout = 4'd13;   // Swiss French
		4'd11:   kbd_layout = 4'd14;   // Swiss German
		default: kbd_layout = 4'd4;    // US
	endcase
end

wire       ce_pix, hsync, vsync, hblank, vblank;
wire [7:0] vid_r, vid_g, vid_b;
wire       beep, led_fdd, apb_run;
wire [9:0] snd_l, snd_r;
wire signed [15:0] speech;

m20_core u_core (
	.clk(clk_sys), .rst_n(rst_n),
	.cfg_code(cfg_code), .cfg_za(cfg_za), .cfg_spare1(cfg_spare1),
	.cfg_ieee(cfg_ieee), .cfg_twin(cfg_twin), .cfg_sound(cfg_sound), .ser_sel(ser_sel),
	.gpib_atn(), .gpib_ifc(), .gpib_src(), .gpib_dout(), .gpib_eoi(), .gpib_dac(),
	.gpib_lstn(1'b0), .gpib_dav(1'b0), .gpib_din(8'h00), .gpib_ein(1'b0),
	.rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data),
	.rom_ext(rom_ext), .rom_slot(rom_slot), .rom_start(rom_start),
	.rom_pick(status[1]), .rom_loaded(rom_loaded), .rom_boot(rom_boot),
	.apb_fitted(cfg_apb), .apb_ld_we(apb_ld_we), .apb_ld_addr(apb_ld_addr), .apb_ld_data(apb_ld_data),
	.apb_run(apb_run),
	.cfg_speech(cfg_speech), .spk_rom_we(spk_rom_we), .spk_rom_addr(spk_rom_addr),
	.spk_rom_data(spk_rom_data), .speech(speech),
	.mem_addr(mem_addr), .mem_rd(mem_rd), .mem_wr(mem_wr), .mem_be(mem_be),
	.mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_rvalid(mem_rvalid), .mem_ack(mem_ack),
	.mem_ready(sdram_ready), .mem_refresh_ok(mem_refresh_ok),
	.fd_mounted(core_img_mounted[1:0]), .fd_readonly(core_img_readonly), .fd_size(core_img_size),
	.fd_lba(core_fd_lba), .fd_rd(core_fd_rd), .fd_wr(core_fd_wr), .fd_ack(core_sd_ack[1:0]),
	.fd_buff_addr(core_sd_buff_addr), .fd_buff_dout(core_sd_buff_dout), .fd_buff_din(core_fd_buff_din),
	.fd_buff_wr(core_sd_buff_wr),
	.hd_mounted(core_img_mounted[3:2]), .hd_lba(core_hd_lba), .hd_rd(core_hd_rd), .hd_wr(core_hd_wr),
	.hd_ack(core_sd_ack[3:2]), .hd_buff_din(core_hd_buff_din),
	.cfg_guard(~status[19]), .disk_halt(disk_halt),
	.ps2_key(ps2_key), .osd_active(osd_open), .kbd_layout(kbd_layout),
	.ser_rxd(uart_rxd_s), .ser_txd(ser_txd),
	.ser_rts_n(ser_rts_n), .ser_dtr_n(ser_dtr_n),
	.ce_pix(ce_pix), .vid_r(vid_r), .vid_g(vid_g), .vid_b(vid_b),
	.hsync(hsync), .vsync(vsync), .hblank(hblank), .vblank(vblank),
	.beep(beep), .snd_l(snd_l), .snd_r(snd_r), .led_fdd(led_fdd)
);

///////////////////////   AUDIO   ////////////////////////////////

// Keyboard buzzer (8048 P27): m20_kbd toggles beep at 3100 Hz during a bell.
// Signed mix: buzzer 0x1800, sound card up to 0x33A0, speech x4 (the
// card's own amplifier makes up the chip's low level), summed in 20 bits
// (full-scale speech plus the rest overflows 18) and clipped to 16.
wire signed [19:0] mix_c = (beep ? 20'sh01800 : 20'sh00000) + ($signed({{4{speech[15]}}, speech}) <<< 2);
wire signed [19:0] mix_l = mix_c + $signed({5'b00000, snd_l, 5'd0});
wire signed [19:0] mix_r = mix_c + $signed({5'b00000, snd_r, 5'd0});
function automatic [15:0] clip16(input signed [19:0] v);
	clip16 = (v > 20'sh07FFF) ? 16'h7FFF : (v < -20'sh08000) ? 16'h8000 : v[15:0];
endfunction
reg  [15:0] audio_l = 16'h0000, audio_r = 16'h0000;
always @(posedge clk_sys) begin
	audio_l <= clip16(mix_l);
	audio_r <= clip16(mix_r);
end

assign AUDIO_S   = 1;
assign AUDIO_L   = audio_l;
assign AUDIO_R   = audio_r;
assign AUDIO_MIX = 0;

///////////////////////   VIDEO   ////////////////////////////////

// 12 MHz dots (ce_pix) on the 48 MHz CLK_VIDEO: 4 clocks per pixel.
// 18.3-18.75 kHz lines take the scandoubler.
assign CLK_VIDEO = clk_sys;

wire vga_de;

video_mixer #(.LINE_LENGTH(660), .HALF_DEPTH(0), .GAMMA(0)) video_mixer
(
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.ce_pix(ce_pix),
	.scandoubler(forced_scandoubler),
	.hq2x(1'b0),
	.gamma_bus(),
	.R(vid_r), .G(vid_g), .B(vid_b),
	.HSync(hsync), .VSync(vsync), .HBlank(hblank), .VBlank(vblank),
	.HDMI_FREEZE(HDMI_FREEZE),
	.freeze_sync(),
	.VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
	.VGA_VS(VGA_VS), .VGA_HS(VGA_HS), .VGA_DE(vga_de)
);

wire [1:0] ar = status[122:121];

video_freak video_freak
(
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.VGA_VS(VGA_VS),
	.HDMI_WIDTH(HDMI_WIDTH),
	.HDMI_HEIGHT(HDMI_HEIGHT),
	.VGA_DE(VGA_DE),
	.VIDEO_ARX(VIDEO_ARX),
	.VIDEO_ARY(VIDEO_ARY),
	.VGA_DE_IN(vga_de),
	.ARX((!ar) ? 12'd4 : (ar - 1'd1)),
	.ARY((!ar) ? 12'd3 : 12'd0),
	.CROP_SIZE(12'd0),
	.CROP_OFF(5'd0),
	.SCALE({1'b0, status[124:123]})
);

///////////////////////   LEDS   /////////////////////////////////

// The disk LED stays on while written sectors are still queued for the
// image file: eject only once it is off.
assign LED_DISK = {1'b0, led_fdd | img_loading | img_wb_busy};
assign LED_USER = ~pll_locked | apb_run;

endmodule
