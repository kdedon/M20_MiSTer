// TWINTEST's I/O sequence (sw/twintest/twintest.s) against the twin card,
// the mainboard RS-232 port (8253 counter 0 and U131) and the UART routing,
// with the mainboard 8259 as cascade master (IR7 unmasked).  A host on the UART checks each port's banner and echo at
// 9615 baud 8N1 while the OSD port selection moves A, B, mainboard; the
// twin receivers are found by polling the slave 8259 and the transmitter
// requests by the program's poll test.  The master never interrupts: the
// program masks IR3, IR5 and IR7 for the run and restores them.
`timescale 1ns/1ps
`default_nettype none
module tb_twintest;
  `include "tb_io.svh"

  localparam int BIT = 4992;                      // clk per bit at 9615 baud

  // ---- devices ----
  logic        cs8, cs16, sysint, pic_int;
  logic [7:0]  rdata8, ser_rdata, pit_rdata;
  logic [15:0] slave_word, master_word, pic_word;
  logic [2:0]  cas;
  logic [1:0]  tw_rxd, tw_cts_n, tw_dsr_n, tw_txd, tw_rts_n, tw_dtr_n;
  logic        ser_rxrdy, ser_txrdy, pit_out0, pit_out1, pit_out2;
  logic        ser_rxd = 1'b1, ser_txd, ser_rts_n, ser_dtr_n;
  logic [1:0]  ser_sel = 2'd1;

  m20_twin u_twin (
    .clk, .rst_n, .en(1'b1), .ce_pit, .ce_usart,
    .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .cs(cs8), .rdata(rdata8), .cs16, .pic_rdata(slave_word), .pic_inta_n, .cas, .sysint,
    .rxd(tw_rxd), .txd(tw_txd), .cts_n(tw_cts_n), .dsr_n(tw_dsr_n), .rts_n(tw_rts_n), .dtr_n(tw_dtr_n)
  );

  m20_pit u_pit (
    .clk, .rst_n, .ce_pit, .cs_pit, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .pit_rdata, .pit_out0, .pit_out1, .pit_out2
  );

  m20_rs232 u_rs232 (
    .clk, .rst_n, .ce_usart, .cfg_twin(1'b1), .ser_sel,
    .cs_ser, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .ser_rdata, .ser_rxrdy, .ser_txrdy, .txc(pit_out0),
    .ser_rxd, .ser_txd, .ser_rts_n, .ser_dtr_n,
    .tw_rxd, .tw_cts_n, .tw_dsr_n, .tw_txd, .tw_rts_n, .tw_dtr_n
  );

  m20_pic u_master (
    .clk, .rst_n, .cs_pic, .io_rd, .io_wr, .io_rd_end, .io_wr_end, .io_addr, .io_wdata,
    .pic_rdata(master_word), .pic_inta_n, .pic_int,
    .ir_fdc(1'b0), .ir_comvi1(1'b0), .ir_comvi2(1'b0), .ir_ser_rxrdy(ser_rxrdy),
    .ir_kbd_rxrdy(1'b0), .ir_ser_txrdy(ser_txrdy), .ir_ppi(1'b0), .ir_sysint(sysint), .cas
  );

  m20_cascade u_casc (
    .clk, .rst_n, .pic_inta_n, .cas, .cs_pic, .master_rdata(master_word),
    .ieee_en(1'b0), .ieee_rdata(16'h0000), .twin_en(1'b1), .twin_rdata(slave_word),
    .pic_rdata(pic_word)
  );

  // By io_addr, which holds past the strobe (the bench's cs_* do not).
  assign rd_mux = cs16 ? slave_word : cs8 ? {8'hFF, rdata8} :
                  io_addr[15:4] == 12'h00C ? {8'hFF, ser_rdata} :
                  io_addr[15:4] == 12'h012 ? {8'hFF, pit_rdata} : pic_word;

  // ---- program constants ----
  localparam logic [15:0] MB_D = 16'h00C1, TA_D = 16'h0801, TB_D = 16'h0821;
  localparam logic [15:0] MPIC1 = 16'h0142, SPIC0 = 16'h0840, SPIC1 = 16'h0842;
  localparam logic [15:0] MSKBITS = 16'h0150;

  // ---- line monitors: H (the UART), M, A, B ----
  string seen [4];
  int    fe   [4];

  function automatic bit line(input int i);
    case (i)
      0: return ser_txd;
      1: return u_rs232.mb_txd;
      2: return tw_txd[0];
      default: return tw_txd[1];
    endcase
  endfunction

  // Four of these run at once: waits are on cyc, not repeat.
  task automatic mon(input int i);
    logic [7:0] b;
    longint t0;
    forever begin
      @(posedge clk);
      if (rst_n && !line(i)) begin
        t0 = cyc;
        while (cyc < t0 + BIT / 2) @(posedge clk);
        if (!line(i)) begin
          for (int k = 0; k < 8; k++) begin
            while (cyc < t0 + BIT / 2 + BIT * (k + 1)) @(posedge clk);
            b[k] = line(i);
          end
          while (cyc < t0 + BIT / 2 + BIT * 9) @(posedge clk);
          if (!line(i)) fe[i]++;
          seen[i] = {seen[i], string'(b)};
        end
      end
    end
  endtask

  initial fork
    mon(0); mon(1); mon(2); mon(3);
  join_none

  // The host sends on the UART.
  task automatic host_send(input logic [7:0] b);
    ser_rxd <= 1'b0;
    repeat (BIT) @(posedge clk);
    for (int k = 0; k < 8; k++) begin
      ser_rxd <= b[k];
      repeat (BIT) @(posedge clk);
    end
    ser_rxd <= 1'b1;
    repeat (BIT) @(posedge clk);
  endtask

  int master_ints = 0;
  always @(posedge clk) if (rst_n && pic_int) master_ints++;

  // ---- the program's routines ----
  logic [15:0] w;
  logic [7:0]  b;

  task automatic uinit(input logic [15:0] d);
    io_write(d + 16'd2, 16'h0000);
    io_write(d + 16'd2, 16'h0000);
    io_write(d + 16'd2, 16'h0000);
    io_write(d + 16'd2, 16'h0040);
    io_write(d + 16'd2, 16'h004E);
    io_write(d + 16'd2, 16'h0037);
    io_read8(d, b);
  endtask

  task automatic txc(input logic [15:0] d, input logic [7:0] c);
    logic [7:0] st;
    int n;
    n = 0;
    do begin io_read8(d + 16'd2, st); n++; end while (!st[0] && n < 65536);
    if (!st[0]) $fatal(1, "port %h: TxRDY never set", d);
    io_write(d, {8'h00, c});
  endtask

  task automatic txs(input logic [15:0] d, input string s);
    for (int i = 0; i < s.len(); i++) txc(d, s[i]);
  endtask

  function automatic string banner(input byte p);
    return {"\r\nM20 RS-232 test: port ", string'(p), ", 9600 8N1. Type to echo, ESC ends.\r\n"};
  endfunction

  task automatic status(input logic [15:0] d, input string what);
    logic [7:0] st;
    int n;
    n = 0;
    do begin io_read8(d + 16'd2, st); n++; end while (!st[2] && n < 4000);
    check({what, " status after the banner"}, st, 8'h85);
  endtask

  task automatic getirr(output logic [7:0] irr);
    io_write(SPIC0, 16'h0014);
    io_read(SPIC0, w);
    irr = w[8:1];
  endtask

  task automatic poll(output logic [7:0] p);
    io_write(SPIC0, 16'h0018);
    io_read(SPIC0, w);
    p = w[8:1];
  endtask

  // One pass of the main loop; returns the port that had a byte (0 none).
  task automatic loop_once(output byte port, output logic [7:0] c, output logic [7:0] st,
                           output logic [7:0] pw);
    logic [15:0] d;
    port = 0; pw = 8'h00;
    io_read8(MB_D + 16'd2, st);
    if (st[1]) begin
      d = MB_D; port = "M";
    end else begin
      poll(pw);
      if (pw[7]) begin
        d = pw == 8'h80 ? TA_D : TB_D;
        port = pw == 8'h80 ? "A" : pw == 8'h82 ? "B" : "?";
        io_read8(d + 16'd2, st);
      end
    end
    if (port != 0) begin
      io_read8(d, c);
      if (st & 8'h38) io_write(d + 16'd2, 16'h0037);
      txc(d, c);
      if (c == 8'h0D) txc(d, 8'h0A);
      if (pw[7]) io_write(SPIC0, {7'd0, 4'h6, 1'b0, pw[2:0], 1'b0});
    end
  endtask

  // Host sends c on port sel; the loop must find it on port exp, and the
  // echo must come back to the host.
  task automatic echo_test(input logic [1:0] sel, input logic [7:0] c, input byte exp,
                           input logic [7:0] exp_poll, input string echo);
    byte port;
    logic [7:0] got, st, pw;
    int n0, polls;
    string what;
    what = $sformatf("port %c", exp);
    ser_sel = sel;
    clocks(100);
    n0 = seen[0].len();
    fork host_send(c); join_none
    polls = 0;
    do begin loop_once(port, got, st, pw); polls++; end while (port == 0 && polls < 2000);
    check({what, " byte found"}, port, exp);
    check({what, " byte"}, got, c);
    check({what, " status with RxRDY"}, st, 8'h87);
    check({what, " slave poll"}, pw, exp_poll);
    repeat (BIT * 10 * (echo.len() + 1)) @(posedge clk);
    check({what, " echo on the host"}, seen[0].substr(n0, seen[0].len() - 1) == echo, 1);
    loop_once(port, got, st, pw);
    check({what, " nothing more"}, port, 0);
  endtask

  logic [15:0] imr0, imr;
  logic [7:0]  irr, pw;

  initial begin
    reset_dut();

    // Master: cascade on IR1, IR2, IR7; only the RS-232 IR3 and IR5 masked,
    // so an unmasked IR7 would let the slave through.
    io_write(16'h0140, 16'h0022);
    io_write(16'h0142, 16'h0000);
    io_write(16'h0142, 16'h010C);
    io_write(16'h0142, 16'h0022);
    io_write(16'h0142, 16'h0050);

    // An acknowledge before the program sets the slave up, as under PCOS.
    begin
      logic [15:0] id, low;
      inta_cycle(id, low);
    end

    // ---- start: mask IR3, IR5, IR7 at the master ----
    io_read(MPIC1, imr0);
    io_write(MPIC1, imr0 | MSKBITS);
    io_read8(16'h0881, b); check("card found by its modem status", b != 8'hFF, 1);

    // ---- set-up: 8253s, 8251s, slave 8259 ----
    io_write(16'h0127, 16'h0036); io_write(16'h0121, 16'h0008); io_write(16'h0121, 16'h0000);
    uinit(MB_D);
    io_write(16'h0867, 16'h0036); io_write(16'h0861, 16'h0008); io_write(16'h0861, 16'h0000);
    io_write(16'h0867, 16'h0076); io_write(16'h0863, 16'h0008); io_write(16'h0863, 16'h0000);
    uinit(TA_D);
    uinit(TB_D);
    io_write(SPIC0, 16'h0022);
    io_write(SPIC1, 16'h00A0);
    io_write(SPIC1, 16'h000E);
    io_write(SPIC1, 16'h0002);
    io_write(SPIC1, 16'h01FE);

    // ---- banners, the host on twin A ----
    txs(MB_D, banner("M"));
    txs(TA_D, banner("A"));
    txs(TB_D, banner("B"));
    status(MB_D, "M");
    status(TA_D, "A");
    status(TB_D, "B");
    repeat (BIT * 12) @(posedge clk);
    check("banner on M", seen[1] == banner("M"), 1);
    check("banner on A", seen[2] == banner("A"), 1);
    check("banner on B", seen[3] == banner("B"), 1);
    check("host sees the A banner", seen[0] == banner("A"), 1);
    check("no framing errors", fe[0] + fe[1] + fe[2] + fe[3], 0);

    // ---- transmitter requests through the slave ----
    getirr(irr); check("slave IRR after the banners", irr, 8'h0A);
    io_write(SPIC1, 16'h01FA); poll(pw); check("poll, IR1 only", pw, 8'h81);
    io_write(SPIC0, 16'h00C2);
    io_write(SPIC1, 16'h01EE); poll(pw); check("poll, IR3 only", pw, 8'h83);
    io_write(SPIC0, 16'h00C6);
    io_write(SPIC1, 16'h01F4);
    poll(pw); check("poll, receivers idle", pw[7], 1'b0);

    // ---- echo, moving the OSD port ----
    echo_test(2'd1, "x", "A", 8'h80, "x");
    echo_test(2'd2, "y", "B", 8'h82, "y");
    echo_test(2'd0, "z", "M", 8'h00, "z");
    echo_test(2'd1, 8'h0D, "A", 8'h80, "\r\n");
    echo_test(2'd2, 8'h1B, "B", 8'h82, string'(8'h1B));
    check("no framing errors in the echoes", fe[0], 0);

    // ---- quit: slave masked, master restored ----
    io_write(SPIC1, 16'h01FE);
    io_read(MPIC1, w);
    io_write(MPIC1, (w & ~MSKBITS) | (imr0 & MSKBITS));
    io_read(MPIC1, imr); check("master IMR restored", imr[8:1], imr0[8:1]);
    clocks(10);
    check("SYSINT idle at the end", sysint, 0);
    check("the master never interrupted", master_ints, 0);

    finish();
  end
endmodule
`default_nettype wire
