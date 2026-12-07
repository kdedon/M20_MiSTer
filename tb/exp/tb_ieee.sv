// m20_ieee with the mainboard 8259 as master: decode (ports, A9/A10
// mirrors, nothing elsewhere or with the card out), the 8291A and 8292
// registers on an empty bus, the PCOS IEEE.SAV start-up sequence, and the
// slave 8259 vectoring through IR1.
`timescale 1ns/1ps
`default_nettype none
module tb_ieee;
  `include "tb_io.svh"

  logic        en = 1'b1;
  logic        cs8, cs16, comvi1, pic_int;
  logic [7:0]  rdata8;
  logic [15:0] slave_word, master_word, pic_word;
  logic [2:0]  cas;

  m20_ieee dut (
    .clk, .rst_n, .en, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .cs(cs8), .rdata(rdata8), .cs16, .pic_rdata(slave_word), .pic_inta_n, .cas, .comvi1,
    .bus_atn, .bus_ifc, .bus_src, .bus_dio, .bus_eoi, .bus_dac, .bus_lstn, .bus_dav, .bus_din, .bus_ein
  );

  // Another device on the bus, byte level; absent until bus_lstn or bus_dav.
  logic       bus_atn, bus_ifc, bus_src, bus_eoi, bus_dac;
  logic       bus_lstn = 1'b0, bus_dav = 1'b0, bus_ein = 1'b0;
  logic [7:0] bus_dio, bus_din = 8'h00, src_d;
  logic       src_atn, src_eoi;
  int         n_src = 0, n_dac = 0;
  always @(posedge clk) begin
    if (bus_src) begin
      n_src++;
      {src_d, src_atn, src_eoi} <= {bus_dio, bus_atn, bus_eoi};
    end
    if (bus_dac) n_dac++;
  end

  m20_pic u_master (
    .clk, .rst_n, .cs_pic, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .pic_rdata(master_word), .pic_inta_n, .pic_int,
    .ir_fdc(1'b0), .ir_comvi1(comvi1), .ir_comvi2(1'b0), .ir_ser_rxrdy(1'b0),
    .ir_kbd_rxrdy(1'b0), .ir_ser_txrdy(1'b0), .ir_ppi(1'b0), .ir_sysint(1'b0), .cas
  );

  m20_cascade u_casc (
    .clk, .rst_n, .pic_inta_n, .cas, .cs_pic, .master_rdata(master_word),
    .ieee_en(en), .ieee_rdata(slave_word), .twin_en(1'b0), .twin_rdata(16'h0000),
    .pic_rdata(pic_word)
  );

  // Mainboard read mux.
  assign rd_mux = cs16 ? slave_word : cs8 ? {8'hFF, rdata8} : pic_word;

  localparam logic [15:0] CTL0 = 16'h0101, CTL1 = 16'h0103;
  localparam logic [15:0] SPIC0 = 16'h01A0, SPIC1 = 16'h01A2;
  function automatic logic [15:0] tl(input int r);
    return 16'h0161 + 16'(2 * r);
  endfunction

  logic [7:0]  b;
  logic [15:0] w, id, lw;

  // Select clocks seen.
  int n8 = 0, n16 = 0;
  always @(posedge clk) begin
    if (cs8)  n8++;
    if (cs16) n16++;
  end

  // Clocks of a master port access where the word is the master's.
  int n_mstr = 0;
  always @(posedge clk) if (cs_pic && io_rd && pic_word == master_word) n_mstr++;

  task automatic us_wait(input int n);
    clocks(48 * n);
  endtask

  // 8292 tCY at 4 MHz: 3.75 us.
  task automatic tcy_wait(input int n);
    clocks(180 * n);
  endtask

  task automatic ctl_idle();
    do clocks(1); while (dut.u_gpib.busy_q || dut.u_gpib.ibf_q);
  endtask

  // 8292 write, then wait for it to complete.
  task automatic ctl_wr(input bit a0, input logic [7:0] d);
    io_write(a0 ? CTL1 : CTL0, {8'h00, d});
    ctl_idle();
  endtask

  // 8292 register read through a utility command.
  task automatic ctl_rd(input logic [7:0] c, output logic [7:0] d);
    ctl_wr(1, c);
    io_read8(CTL0, d);
  endtask

  task automatic probe(input logic [15:0] a, input bit exp8, input bit exp16, input string what);
    int s8, s16;
    s8 = n8; s16 = n16;
    io_read(a, w);
    check({what, " byte select"}, n8 != s8, exp8);
    check({what, " 8259 select"}, n16 != s16, exp16);
  endtask

  initial begin
    reset_dut();

    // ---- decode ----
    probe(16'h0101, 1, 0, "0x101");
    probe(16'h0103, 1, 0, "0x103");
    probe(16'h0161, 1, 0, "0x161");
    probe(16'h016F, 1, 0, "0x16F");
    probe(16'h01A0, 0, 1, "0x1A0");
    probe(16'h01A2, 0, 1, "0x1A2");
    probe(16'h0301, 1, 0, "0x301 (A9 mirror)");
    probe(16'h05A0, 0, 1, "0x5A0 (A10 mirror)");
    probe(16'h0121, 0, 0, "0x121 (8253)");
    probe(16'h0140, 0, 0, "0x140 (8259)");
    probe(16'h0181, 0, 0, "0x181 (palette)");
    probe(16'h01C1, 0, 0, "0x1C1 (hard disk)");
    probe(16'h0001, 0, 0, "0x001 (FDC)");
    probe(16'h0901, 0, 0, "0x901 (A11)");
    probe(16'h8101, 0, 0, "0x8101 (A15)");
    en = 1'b0;
    probe(16'h0101, 0, 0, "0x101 card out");
    probe(16'h01A0, 0, 0, "0x1A0 card out");
    en = 1'b1;

    // ---- 8291A ----
    ctl_idle();                                    // 8292 power-on ABORT
    io_read8(tl(1), b); check("ISR1 idle", b, 8'h00);
    io_read8(tl(2), b); check("ISR2 idle", b, 8'h00);
    io_read8(tl(4), b); check("address status idle", b, 8'h00);
    io_write(tl(6), 16'h0015);                     // ADR0 = 0x15
    io_write(tl(6), 16'h00E3);                     // ADR1: DT1 DL1, 3
    io_read8(tl(6), b); check("address 0", b, 8'h15);
    io_read8(tl(7), b); check("address 1", b, 8'h63);
    io_write(tl(4), 16'h0080);                     // ton
    io_read8(tl(4), b); check("ton held in pon", b, 8'h80);
    io_read8(tl(1), b); check("no BO in pon", b, 8'h00);
    io_write(tl(5), 16'h0000);                     // immediate execute pon
    io_read8(tl(4), b); check("address status ton", b, 8'h82);
    io_read8(tl(1), b); check("BO after pon", b, 8'h02);
    io_read8(tl(1), b); check("ISR1 cleared by read", b, 8'h00);
    io_write(tl(0), 16'h0055);                     // data out, no acceptor
    io_read8(tl(1), b); check("ERR, BO waits T1", b, 8'h04);
    us_wait(4);                                    // T1 = 8 / 2 us
    io_read8(tl(1), b); check("BO after T1", b, 8'h02);
    io_write(tl(4), 16'h0040);                     // lon
    io_read8(tl(4), b); check("address status lon", b, 8'h44);
    io_write(tl(0), 16'h0055);
    io_read8(tl(1), b); check("no ERR as listener", b, 8'h00);
    io_write(tl(4), 16'h00C0);                     // talk to itself
    io_read8(tl(4), b); check("address status ton lon", b, 8'hC6);
    io_write(tl(0), 16'h005A);
    io_read8(tl(1), b); check("own byte in", b, 8'h01);
    us_wait(5);
    io_read8(tl(1), b); check("no BO before data in is read", b, 8'h00);
    io_read8(tl(0), b); check("data in", b, 8'h5A);
    us_wait(5);
    io_read8(tl(1), b); check("BO after data in is read", b, 8'h02);
    io_write(tl(4), 16'h0080);
    io_write(tl(3), 16'h0041);
    io_read8(tl(3), b); check("serial poll status", b, 8'h41);
    io_write(tl(5), 16'h0008);                     // pon held
    io_read8(tl(3), b); check("no SRQS in pon", b, 8'h01);
    io_read8(tl(4), b); check("no TA in pon", b, 8'h80);
    io_write(tl(5), 16'h0000);
    io_read8(tl(1), b);
    io_write(tl(1), 16'h0004);                     // IMR1 ERR
    io_write(tl(0), 16'h0055);
    check("INT on ERR", dut.tl_int, 1);
    io_read8(tl(2), b); check("ISR2 INT", b, 8'h80);
    io_read8(tl(6), b); check("address 0 INT", b, 8'h95);
    io_read8(tl(1), b); check("ISR1 ERR", b, 8'h04);
    check("INT cleared", dut.tl_int, 0);
    io_write(tl(5), 16'h00A8);                     // aux B: INT active low
    check("INT pin inverted", dut.tl_int, 1);
    io_write(tl(5), 16'h0002);                     // chip reset
    check("chip reset clears aux B", dut.tl_int, 0);
    io_read8(tl(6), b); check("chip reset keeps address 0", b, 8'h15);
    io_read8(tl(3), b); check("chip reset clears serial poll", b, 8'h00);
    io_read8(tl(4), b); check("chip reset keeps the mode", b, 8'h80);
    io_write(tl(5), 16'h0000);
    io_read8(tl(1), b);
    io_write(tl(0), 16'h0055);
    check("chip reset keeps IMR1", dut.tl_int, 1);
    io_read8(tl(1), b);
    io_write(tl(1), 16'h0000);

    // ---- 8292 ----
    io_read8(CTL1, b); check("8292 status: SRQ from the rsv above", b, 8'h20);
    ctl_wr(1, 8'h2B);                              // IACK SRQ
    io_read8(CTL1, b); check("8292 status idle", b, 8'h00);
    io_read8(CTL0, b); check("8292 output buffer", b, 8'h00);
    io_write(CTL1, 16'h00E6);                      // RCST
    io_read8(CTL1, b); check("IBF while busy", b, 8'h02);
    tcy_wait(22);
    io_read8(CTL1, b); check("IBF until 24 tCY", b, 8'h02);
    tcy_wait(3);
    io_read8(CTL1, b); check("IBF clear after 24 tCY", b, 8'h00);
    tcy_wait(50);
    io_read8(CTL1, b); check("no OBF before 77 tCY", b, 8'h00);
    tcy_wait(4);
    io_read8(CTL1, b); check("OBF", b, 8'h01);
    ctl_idle();
    check("TCI pin masked", dut.u_gpib.ctl_tci, 0);
    io_read8(CTL0, b); check("controller status CACS, SYC", b, 8'h48);
    io_read8(CTL1, b); check("OBF cleared by the read", b, 8'h00);
    ctl_rd(8'hE7, b); check("bus status ATN, SYC", b, 8'h0A);
    ctl_wr(0, 8'hA0);                              // interrupt mask: TCI
    check("no TCI from a masked command", dut.u_gpib.ctl_tci, 0);
    ctl_rd(8'hE5, b); check("interrupt mask", b, 8'hA0);
    check("TCI pin", dut.u_gpib.ctl_tci, 1);
    io_write(CTL1, 16'h00F6);                      // GTSB
    tcy_wait(8);
    check("TCI drops at a command", dut.u_gpib.ctl_tci, 0);
    tcy_wait(90);
    check("no TCI before 100 tCY", dut.u_gpib.ctl_tci, 0);
    tcy_wait(3);
    check("TCI after GTSB", dut.u_gpib.ctl_tci, 1);
    ctl_idle();
    ctl_rd(8'hE6, b); check("controller status CSBS", b, 8'h88);
    ctl_rd(8'hE7, b); check("bus status ATN off", b, 8'h08);
    ctl_wr(1, 8'hFD);                              // TCSY
    ctl_rd(8'hE6, b); check("TCSY: CACS", b, 8'h48);
    ctl_wr(1, 8'hF8);                              // SREM
    ctl_rd(8'hE7, b); check("REN", b, 8'h8A);
    ctl_wr(1, 8'hF7);                              // SLOC
    ctl_rd(8'hE7, b); check("REN off", b, 8'h0A);
    ctl_wr(1, 8'hF1);                              // GIDL
    ctl_rd(8'hE6, b); check("GIDL: CIDS", b, 8'h08);
    io_write(CTL1, 16'h00FC);                      // TCAS, not in standby
    ctl_idle();
    check("TCAS ignored, no TCI", dut.u_gpib.ctl_tci, 0);
    ctl_wr(1, 8'hFA);                              // TCNTR
    check("TCNTR: TCI", dut.u_gpib.ctl_tci, 1);
    ctl_rd(8'hE6, b); check("TCNTR: CACS", b, 8'h48);

    // Standby time out: TOUT2 after 2 x 45 tCY without EOI, counted from
    // GTSB's TCI (100 tCY); RERF samples at 47 tCY, ends at 67.
    ctl_wr(1, 8'hE1);                              // WTOUT
    ctl_wr(0, 8'h02);
    ctl_wr(1, 8'hF6);                              // ends 18 tCY after TCI
    ctl_rd(8'hE4, b); check("no TOUT2 at 65 tCY", b, 8'h00);
    ctl_rd(8'hE4, b); check("error flag TOUT2", b, 8'h02);
    ctl_rd(8'hE9, b); check("time out status: wrapped, two counts on", b, 8'hFE);
    io_read8(CTL1, b); check("TOUT2 masked: no ERR", b, 8'h00);
    ctl_wr(1, 8'hF3);                              // RSTI
    ctl_rd(8'hE4, b); check("RSTI clears error flags", b, 8'h00);
    ctl_wr(0, 8'h02);                              // error mask TOUT2
    ctl_rd(8'hEA, b); check("error mask", b, 8'h02);
    ctl_wr(0, 8'hE0);                              // interrupt mask: SPI TCI
    ctl_wr(1, 8'hFD);
    ctl_wr(1, 8'hF6);
    tcy_wait(80);
    io_read8(CTL1, b); check("ERR", b, 8'h40);
    check("SPI on ERR", dut.u_gpib.ctl_spi, 1);
    ctl_wr(1, 8'h4B);                              // IACK ERR
    io_read8(CTL1, b); check("IACK clears ERR", b, 8'h00);
    check("SPI drops", dut.u_gpib.ctl_spi, 0);
    ctl_wr(1, 8'hF3);
    ctl_wr(1, 8'hFD);

    // SRQ from the 8291A's rsv.
    io_write(tl(3), 16'h0040);
    io_read8(CTL1, b); check("SRQ", b, 8'h20);
    ctl_rd(8'hE7, b); check("bus status SRQ", b, 8'h0B);
    io_write(tl(3), 16'h0000);
    ctl_wr(1, 8'h2B);                              // IACK SRQ
    io_read8(CTL1, b); check("IACK clears SRQ", b, 8'h00);

    // RST: SPI high to 52 tCY, IFC 101-174, CACS at 179, no TCI.
    io_write(CTL1, 16'h00F2);
    tcy_wait(2);
    check("RST: SPI high", dut.u_gpib.ctl_spi, 1);
    check("RST: no TCI", dut.u_gpib.ctl_tci, 0);
    tcy_wait(48);
    check("SPI high to 52 tCY", dut.u_gpib.ctl_spi, 1);
    tcy_wait(4);
    check("SPI down", dut.u_gpib.ctl_spi, 0);
    io_read8(CTL1, b); check("RST: IBF clear", b, 8'h00);
    tcy_wait(44);
    check("no IFC before 101 tCY", bus_ifc, 0);
    tcy_wait(3);
    check("IFC", bus_ifc, 1);
    check("IFC: not CIC", bus_atn, 0);
    tcy_wait(70);
    check("IFC to 174 tCY", bus_ifc, 1);
    tcy_wait(9);
    check("IFC over, ATN", {bus_ifc, bus_atn}, 2'b01);
    ctl_idle();
    check("still no TCI", dut.u_gpib.tci_q, 0);
    ctl_rd(8'hE5, b); check("RST clears the interrupt mask", b, 8'h00);
    ctl_rd(8'hE6, b); check("RST: CACS", b, 8'h48);

    // ABORT: IFC 42-115 tCY, CACS at 120; TCI at 133 only from idle.
    io_write(CTL1, 16'h00F9);
    tcy_wait(40);
    check("no IFC before 42 tCY", bus_ifc, 0);
    tcy_wait(3);
    check("ABORT: IFC", bus_ifc, 1);
    tcy_wait(70);
    check("IFC to 115 tCY", bus_ifc, 1);
    tcy_wait(3);
    check("ABORT: IFC over", bus_ifc, 0);
    ctl_idle();
    check("ABORT as CIC: no TCI", dut.u_gpib.tci_q, 0);
    ctl_wr(0, 8'hA0);                              // interrupt mask: TCI
    ctl_wr(1, 8'hF1);                              // GIDL
    io_write(CTL1, 16'h00F9);
    tcy_wait(131);
    check("no TCI before 133 tCY", dut.u_gpib.tci_q, 0);
    tcy_wait(3);
    check("ABORT from idle: TCI", dut.u_gpib.tci_q, 1);
    ctl_idle();
    ctl_rd(8'hE6, b); check("ABORT: CACS", b, 8'h48);

    // PCOS IEEE.SAV start: probe IBF, RST, GTSB, 8291A in ton, BO.
    io_read8(CTL1, b); check("probe IBF clear", b[1], 0);
    io_write(CTL1, 16'h00F2);
    do io_read8(CTL1, b); while (b[1]);
    io_write(CTL1, 16'h00F6);
    io_write(tl(5), 16'h0000);
    io_write(tl(5), 16'h0002);
    io_read8(tl(1), b); check("8291A, not 8291", b[1], 0);
    io_write(tl(6), 16'h0060);
    io_write(tl(6), 16'h00E0);
    io_write(tl(4), 16'h0080);
    io_write(tl(5), 16'h0024);
    io_write(tl(1), 16'h0000);
    io_write(tl(2), 16'h0000);
    io_write(tl(5), 16'h0000);
    io_read8(tl(1), b); check("driver BO wait", b[1], 1);
    do io_read8(CTL1, b); while (b[1]);
    ctl_wr(0, 8'h00);

    // ---- a device on the bus ----
    n_src = 0;
    check("no ATN in standby", bus_atn, 0);
    ctl_wr(1, 8'hFD);                              // TCSY
    check("ATN", bus_atn, 1);
    bus_lstn = 1'b1;
    io_write(tl(0), 16'h0025);                     // MLA 5
    check("command on the bus", {n_src, src_d, src_atn, src_eoi}, {32'd1, 8'h25, 1'b1, 1'b0});
    io_read8(tl(1), b); check("accepted: no ERR, BO waits T1", b, 8'h00);
    us_wait(4);
    io_read8(tl(1), b); check("BO after an accepted byte", b, 8'h02);
    ctl_wr(1, 8'hF6);                              // GTSB
    io_write(tl(5), 16'h0006);                     // send EOI
    io_write(tl(0), 16'h0041);
    check("data byte with EOI", {n_src, src_d, src_atn, src_eoi}, {32'd2, 8'h41, 1'b0, 1'b1});
    us_wait(4);
    io_write(tl(0), 16'h0042);
    check("EOI for one byte only", {n_src, src_d, src_eoi}, {32'd3, 8'h42, 1'b0});
    bus_lstn = 1'b0;
    io_write(tl(4), 16'h0040);                     // lon
    io_read8(tl(1), b);
    {bus_din, bus_ein, bus_dav} = {8'h4F, 1'b0, 1'b1};
    clocks(2);
    check("byte taken", n_dac, 1);
    {bus_din, bus_ein} = {8'h4B, 1'b1};            // the next one, with EOI
    io_read8(tl(1), b); check("BI", b, 8'h01);
    us_wait(5);
    check("held until data in is read", n_dac, 1);
    io_read8(tl(0), b); check("data in from the bus", b, 8'h4F);
    clocks(2);
    bus_dav = 1'b0;
    check("next byte taken", n_dac, 2);
    io_read8(tl(1), b); check("BI and END", b, 8'h11);
    io_read8(tl(0), b); check("last byte", b, 8'h4B);
    ctl_wr(1, 8'hFD);
    bus_dav = 1'b1;
    clocks(2);
    bus_dav = 1'b0;
    check("nothing taken with ATN", n_dac, 2);
    io_write(tl(4), 16'h0080);
    io_read8(tl(1), b);

    // ---- cascade: master as the ROM sets it, slave id 1, vector base 0x40 ----
    io_write(16'h0140, 16'h0022);
    io_write(16'h0142, 16'h0000);
    io_write(16'h0142, 16'h010C);
    io_write(16'h0142, 16'h0022);
    io_write(16'h0142, 16'h01FA);                  // master: IR1 only
    io_write(SPIC0, 16'h0022);                     // ICW1 cascade, ICW4
    io_write(SPIC1, 16'h0080);                     // ICW2 0x40
    io_write(SPIC1, 16'h0002);                     // ICW3 id 1
    io_write(SPIC1, 16'h0002);                     // ICW4 8086
    io_write(SPIC1, 16'h01FA);                     // slave: IR1 only
    io_read(SPIC1, w); check("slave IMR readback", w, 16'hFFFB);

    // TCI unmasked; SREM: TCI falls, rises at the end -> IR1 -> COMVI1 -> master IR1.
    ctl_wr(0, 8'hA0);
    io_write(CTL1, 16'h00F8);
    tcy_wait(80);
    check("slave INT on TCI", comvi1, 1);
    check("master INT", pic_int, 1);
    inta_cycle(id, lw);
    check("identifier from the slave", id, {7'h7F, 8'h41, 1'b0});
    check("identifier while /INTA low", lw, {7'h7F, 8'h41, 1'b0});
    check("slave INT drops", comvi1, 0);
    n_mstr = 0;
    io_read(16'h0140, w);
    check("master port read after a slave acknowledge sees the master", n_mstr > 20, 1);
    io_write(SPIC0, 16'h0016);                     // OCW3: read ISR
    io_read(SPIC0, w); check("slave ISR", w[8:1], 8'h02);
    io_write(SPIC0, 16'h00C2);                     // specific EOI IR1
    io_write(16'h0140, 16'h00C2);
    io_read(SPIC0, w); check("slave ISR after EOI", w[8:1], 8'h00);

    // Card out: no request reaches the master.
    en = 1'b0;
    io_write(CTL1, 16'h00F8);
    tcy_wait(80);
    check("no COMVI1 with the card out", comvi1, 0);

    finish();
  end
endmodule
`default_nettype wire
