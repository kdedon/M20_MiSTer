// m20_kbd: 1200 baud 8N2 frames, the 0x03 / 0x0A / 0x80 commands, make
// codes with the modifier offsets, replies before queued keys, no
// transmission while a host byte is arriving, FIFO overflow, and the
// US / UK legend maps and the national positional maps with their fix-ups.
`timescale 1ns/1ps
`default_nettype none
module tb_kbd;
  `include "tb_io.svh"

  localparam int BIT = 48_000_000 / 1200;

  logic [10:0] ps2_key = 11'd0;
  logic [3:0]  layout = 4'h0;
  logic        host_txd = 1'b1;          // M20 -> keyboard
  logic        kbd_rxd;                  // keyboard -> M20
  logic        beep, overflow;
  logic        osd = 1'b0;

  m20_kbd dut (
    .clk          (clk),
    .rst_n        (rst_n),
    .ps2_key      (ps2_key),
    .osd_active   (osd),
    .kbd_layout   (layout),
    .kbd_txd      (host_txd),
    .kbd_rxd      (kbd_rxd),
    .beep         (beep),
    .kbd_overflow (overflow)
  );

  assign rd_mux = 16'hFFFF;

  // ---- host UART receiver: collects bytes, checks start/stop bits.
  logic [7:0] rxq[$];
  logic [7:0] dig[4] = '{8'h3D, 8'h3E, 8'h46, 8'h45};   // PC 7 8 9 0
  longint     rx_start[$];
  initial begin
    forever begin
      logic [7:0] v;
      longint t;
      @(negedge kbd_rxd);
      t = cyc;
      repeat (BIT / 2) @(posedge clk);
      if (kbd_rxd !== 1'b0) begin errors++; $display("FAIL start bit glitch"); end
      for (int i = 0; i < 8; i++) begin repeat (BIT) @(posedge clk); v[i] = kbd_rxd; end
      repeat (BIT) @(posedge clk);
      if (kbd_rxd !== 1'b1) begin errors++; $display("FAIL stop bit 1"); end
      repeat (BIT) @(posedge clk);
      if (kbd_rxd !== 1'b1) begin errors++; $display("FAIL stop bit 2"); end
      rxq.push_back(v);
      rx_start.push_back(t);
    end
  end

  // Host frame, 8N2, LSB first.  Inline waits: this runs beside key(),
  // and Verilator 5.020 shares a task's repeat count between processes.
  task automatic host_send(input logic [7:0] v);
    host_txd <= 1'b0;
    repeat (BIT) @(posedge clk);
    for (int i = 0; i < 8; i++) begin
      host_txd <= v[i];
      repeat (BIT) @(posedge clk);
    end
    host_txd <= 1'b1;
    repeat (2 * BIT) @(posedge clk);
  endtask

  task automatic key(input logic ext, input logic [7:0] code, input logic pressed);
    @(posedge clk);
    ps2_key <= {~ps2_key[10], pressed, ext, code};
    clocks(2000);
  endtask

  task automatic tap(input logic ext, input logic [7:0] code);
    key(ext, code, 1'b1);
    key(ext, code, 1'b0);
  endtask

  task automatic stap(input logic [7:0] code);
    key(1'b0, 8'h12, 1'b1);
    tap(1'b0, code);
    key(1'b0, 8'h12, 1'b0);
  endtask

  // Select a layout and check its 0x03 reply.
  task automatic national(input string what, input logic [3:0] code);
    logic [7:0] rep = {code, 4'hF};
    layout <= code;
    clocks(10);
    host_send(8'h03);
    expect_bytes({what, " 0x03"}, '{rep}, 2);
  endtask

  // Expect exactly these bytes (and nothing else) within the window.
  task automatic expect_bytes(input string what, input logic [7:0] exp[$], input int frames);
    clocks(frames * 12 * BIT);
    check({what, " byte count"}, rxq.size(), exp.size());
    foreach (exp[i]) begin
      if (rxq.size() == 0) break;
      check({what, " byte"}, rxq.pop_front(), exp[i]);
    end
    rxq.delete();
    rx_start.delete();
  endtask

  longint t0, half;
  int     beep_rises;
  always @(posedge beep) beep_rises++;

  initial begin
    reset_dut();
    check("line idle", kbd_rxd, 1);

    // ---- commands
    host_send(8'h03);
    expect_bytes("0x03 -> 0x0F (Italian, OK)", '{8'h0F}, 2);
    layout <= 4'h3;
    host_send(8'h03);
    expect_bytes("0x03 -> layout nibble", '{8'h3F}, 2);
    layout <= 4'h0;
    host_send(8'h80);
    expect_bytes("0x80 -> 0x80", '{8'h80}, 2);
    host_send(8'h55);
    expect_bytes("unknown command, no reply", '{}, 2);

    // ---- bell: 3100 Hz for 50 ms, no reply
    beep_rises = 0;
    host_send(8'h0A);
    @(posedge beep);
    t0 = cyc;
    @(negedge beep);
    half = cyc - t0;
    clocks(60 * 48_000);
    check_range("bell half period (3100 Hz)", half, 48_000_000 / 6200 - 1, 48_000_000 / 6200 + 1);
    check_range("bell cycles in 50 ms", beep_rises, 154, 156);
    check("bell, line stayed idle", kbd_rxd, 1);
    check("bell off after 50 ms", beep, 0);
    expect_bytes("bell, no reply", '{}, 1);

    // ---- make codes ('D' = 0x05, 'L' = 0x0D)
    tap(1'b0, 8'h23);                      // D
    tap(1'b0, 8'h4B);                      // L
    tap(1'b0, 8'h76);                      // Esc -> RESET 0x00
    tap(1'b0, 8'h1D);                      // W -> w 0x1B
    tap(1'b0, 8'h3A);                      // M -> m 0x2A
    tap(1'b0, 8'h45);                      // 0 -> 0x1C
    tap(1'b0, 8'h29);                      // space 0xC0
    tap(1'b1, 8'h5A);                      // KP Enter -> 00 0xC6
    tap(1'b1, 8'h4A);                      // KP / 0xD3
    tap(1'b0, 8'h04);                      // F3: unmapped
    expect_bytes("make codes", '{8'h05, 8'h0D, 8'h00, 8'h1B, 8'h2A, 8'h1C, 8'hC0, 8'hC6, 8'hD3}, 10);

    // ---- modifiers (offsets mod 256)
    key(1'b0, 8'h12, 1'b1); tap(1'b0, 8'h1C); key(1'b0, 8'h12, 1'b0);   // LShift a -> 0x32
    key(1'b0, 8'h59, 1'b1); tap(1'b0, 8'h7D); key(1'b0, 8'h59, 1'b0);   // RShift KP9 -> 0xFF
    key(1'b0, 8'h14, 1'b1); tap(1'b0, 8'h1C); key(1'b0, 8'h14, 1'b0);   // LCtrl a -> 0x62
    key(1'b1, 8'h14, 1'b1); tap(1'b1, 8'h4A); key(1'b1, 8'h14, 1'b0);   // RCtrl KP/ -> 0x33
    key(1'b0, 8'h0D, 1'b1); tap(1'b0, 8'h1C); key(1'b0, 8'h0D, 1'b0);   // COMMAND a -> 0x92
    key(1'b0, 8'h12, 1'b1); key(1'b0, 8'h59, 1'b1); tap(1'b0, 8'h1C);
    key(1'b0, 8'h59, 1'b0); key(1'b0, 8'h12, 1'b0);                     // both shifts -> 0x32
    key(1'b0, 8'h12, 1'b1); key(1'b0, 8'h14, 1'b1); tap(1'b0, 8'h1C);
    key(1'b0, 8'h14, 1'b0); key(1'b0, 8'h12, 1'b0);                     // shift+ctrl -> 0x02
    tap(1'b0, 8'h1C);                                                   // released: 0x02
    expect_bytes("modifier offsets", '{8'h32, 8'hFF, 8'h62, 8'h33, 8'h92, 8'h32, 8'h02, 8'h02}, 9);

    // ---- half duplex and reply priority: a key pressed while 0x80 arrives
    fork
      host_send(8'h80);
      begin clocks(3 * BIT); tap(1'b0, 8'h23); end
    join
    clocks(1);
    check("nothing sent while the host byte arrives", rxq.size(), 0);
    expect_bytes("reply before key", '{8'h80, 8'h05}, 3);

    // ---- FIFO: 1 in the shifter + 8 queued; the 10th is dropped
    for (int i = 0; i < 10; i++) key(1'b0, 8'h16 + 8'(i == 9 ? 8 : 0), 1'b1);
    check("overflow flag", overflow, 1);
    expect_bytes("9 of 10 rapid keys", '{8'h1D, 8'h1D, 8'h1D, 8'h1D, 8'h1D, 8'h1D, 8'h1D, 8'h1D, 8'h1D}, 10);

    // ---- US (4): legends to PCOS ASCII table codes
    layout <= 4'h4;
    clocks(10);
    tap(1'b0, 8'h1D);                                                   // w 0x18
    tap(1'b0, 8'h1A);                                                   // z 0x1B
    tap(1'b0, 8'h3A);                                                   // m 0x0E
    tap(1'b0, 8'h55);                                                   // = 0x56
    tap(1'b0, 8'h52);                                                   // ' 0x53
    tap(1'b0, 8'h5D);                                                   // \ 0x01
    tap(1'b0, 8'h05);                                                   // F1 S1 0xC2
    tap(1'b0, 8'h76);                                                   // Esc 0x00
    expect_bytes("US plain", '{8'h18, 8'h1B, 8'h0E, 8'h56, 8'h53, 8'h01, 8'hC2, 8'h00}, 9);
    key(1'b0, 8'h12, 1'b1);
    tap(1'b0, 8'h1E);                                                   // @ 0x28
    tap(1'b0, 8'h36);                                                   // ^ 0x27
    tap(1'b0, 8'h52);                                                   // " 0x4E
    tap(1'b0, 8'h55);                                                   // + 0x5A
    tap(1'b0, 8'h5D);                                                   // | 0x31
    tap(1'b0, 8'h1D);                                                   // W 0x48
    tap(1'b0, 8'h45);                                                   // ) 0x55
    tap(1'b0, 8'h29);                                                   // space +0x30 0xF0
    key(1'b0, 8'h12, 1'b0);
    expect_bytes("US shifted", '{8'h28, 8'h27, 8'h4E, 8'h5A, 8'h31, 8'h48, 8'h55, 8'hF0}, 9);
    key(1'b0, 8'h14, 1'b1); tap(1'b0, 8'h1D); tap(1'b0, 8'h55); key(1'b0, 8'h14, 1'b0);  // ^W 0x78, ^= 0x86
    key(1'b0, 8'h0D, 1'b1); tap(1'b0, 8'h1A); key(1'b0, 8'h0D, 1'b0);  // COMMAND z 0xAB
    key(1'b0, 8'h12, 1'b1); key(1'b0, 8'h14, 1'b1); tap(1'b0, 8'h52);
    key(1'b0, 8'h14, 1'b0); key(1'b0, 8'h12, 1'b0);                     // shift+ctrl ' -> key 0x23
    expect_bytes("US ctrl, command", '{8'h78, 8'h86, 8'hAB, 8'h23}, 5);

    // ---- UK (3)
    layout <= 4'h3;
    clocks(10);
    tap(1'b0, 8'h5D);                                                   // # 0x4F
    tap(1'b0, 8'h61);                                                   // ISO \ 0x01
    key(1'b0, 8'h59, 1'b1);
    tap(1'b0, 8'h1E);                                                   // " 0x4E
    tap(1'b0, 8'h52);                                                   // @ 0x28
    tap(1'b0, 8'h26);                                                   // pound -> # 0x4F
    tap(1'b0, 8'h5D);                                                   // ~ 0x57
    tap(1'b0, 8'h61);                                                   // | 0x31
    key(1'b0, 8'h59, 1'b0);
    expect_bytes("UK", '{8'h4F, 8'h01, 8'h4E, 8'h28, 8'h4F, 8'h57, 8'h31}, 8);

    // ---- German (1): QWERTZ by position.  Expected codes index the PCOS
    // German table to the PC legend (umlauts and ß replace {|}[\]~@).
    layout <= 4'h1;
    clocks(10);
    host_send(8'h03);
    expect_bytes("German 0x03", '{8'h1F}, 2);
    tap(1'b0, 8'h1A);                                                   // y 0x1B
    tap(1'b0, 8'h35);                                                   // z 0x1A
    tap(1'b0, 8'h3A);                                                   // m 0x0E
    tap(1'b0, 8'h4C);                                                   // ö 0x2A
    tap(1'b0, 8'h52);                                                   // ä 0x2B
    tap(1'b0, 8'h54);                                                   // ü 0x28
    tap(1'b0, 8'h4E);                                                   // ß 0x26
    expect_bytes("German letters", '{8'h1B, 8'h1A, 8'h0E, 8'h2A, 8'h2B, 8'h28, 8'h26}, 8);
    tap(1'b0, 8'h5D);                                                   // # 0x2C
    tap(1'b0, 8'h0E);                                                   // ^ 0x5C
    tap(1'b0, 8'h4A);                                                   // - 0x2F
    expect_bytes("German symbols", '{8'h2C, 8'h5C, 8'h2F}, 4);
    key(1'b0, 8'h12, 1'b1);
    tap(1'b0, 8'h26);                                                   // § 0x4F
    tap(1'b0, 8'h3D);                                                   // / 0x53
    tap(1'b0, 8'h45);                                                   // = 0x4C
    tap(1'b0, 8'h4E);                                                   // ? 0x56
    tap(1'b0, 8'h4C);                                                   // Ö 0x5A
    key(1'b0, 8'h12, 1'b0);
    expect_bytes("German shifted", '{8'h4F, 8'h53, 8'h4C, 8'h56, 8'h5A}, 6);
    // Shift+7 8 9 0 each as Shift make, key make, key break, Shift break.
    // SL 1 types / ( ) =; a disk saved with SL 15 shows ) _ § / instead.
    foreach (dig[i]) begin
      key(1'b0, 8'h12, 1'b1);
      tap(1'b0, dig[i]);
      key(1'b0, 8'h12, 1'b0);
    end
    expect_bytes("German Shift+7-0", '{8'h53, 8'h54, 8'h55, 8'h4C}, 5);
    key(1'b0, 8'h12, 1'b1);
    tap(1'b0, 8'h5D);                                                   // ' 0x27
    tap(1'b0, 8'h41);                                                   // ; 0x5D
    tap(1'b0, 8'h61);                                                   // > 0x31
    tap(1'b0, 8'h35);                                                   // Z 0x4A
    key(1'b0, 8'h12, 1'b0);
    expect_bytes("German shifted 2", '{8'h27, 8'h5D, 8'h31, 8'h4A}, 5);
    key(1'b0, 8'h14, 1'b1); tap(1'b0, 8'h1A); key(1'b0, 8'h14, 1'b0);  // ^Y 0x7B
    expect_bytes("German ctrl", '{8'h7B}, 2);

    // ---- the other national layouts.  Expected codes are the M20 keys
    // carrying each PC legend; ` (key left of 1) sends nothing where the
    // M20 lacks its legends.
    national("French", 4'h2);
    tap(1'b0, 8'h15);                                                   // a 0x12
    tap(1'b0, 8'h1D);                                                   // z 0x18
    tap(1'b0, 8'h1C);                                                   // q 0x02
    tap(1'b0, 8'h3A);                                                   // , 0x0E
    tap(1'b0, 8'h4C);                                                   // m 0x2A
    tap(1'b0, 8'h52);                                                   // u-grave 0x2B
    tap(1'b0, 8'h0E);                                                   // superscript 2: none
    expect_bytes("French letters", '{8'h12, 8'h18, 8'h02, 8'h0E, 8'h2A, 8'h2B}, 7);
    tap(1'b0, 8'h16);                                                   // & 0x5C
    stap(8'h16);                                                        // 1 0x4D
    tap(1'b0, 8'h5B);                                                   // $ 0x29
    stap(8'h5B);                                                        // pound 0x1D
    tap(1'b0, 8'h5D);                                                   // * 0x59
    stap(8'h5D);                                                        // micro -> & 0x5C
    key(1'b0, 8'h14, 1'b1); tap(1'b0, 8'h16); key(1'b0, 8'h14, 1'b0);  // CTRL & 0x8C
    expect_bytes("French fix-ups", '{8'h5C, 8'h4D, 8'h29, 8'h1D, 8'h59, 8'h5C, 8'h8C}, 8);

    national("Spanish", 4'h5);
    tap(1'b0, 8'h4C);                                                   // n-tilde 0x2A
    tap(1'b0, 8'h1A);                                                   // z 0x1B
    tap(1'b0, 8'h3A);                                                   // m 0x0E
    tap(1'b0, 8'h52);                                                   // acute -> degree 0x2B
    tap(1'b0, 8'h0E);                                                   // ordinal: none
    expect_bytes("Spanish by position", '{8'h2A, 8'h1B, 8'h0E, 8'h2B}, 5);
    tap(1'b0, 8'h55);                                                   // inverted ! 0x5B
    stap(8'h55);                                                        // inverted ? 0x58
    tap(1'b0, 8'h54);                                                   // ` 0x27
    stap(8'h54);                                                        // ^ 0x57
    tap(1'b0, 8'h5D);                                                   // c-cedilla 0x28
    stap(8'h5D);                                                        // C-cedilla -> section 0x5C
    expect_bytes("Spanish fix-ups", '{8'h5B, 8'h58, 8'h27, 8'h57, 8'h28, 8'h5C}, 7);

    national("Portuguese", 4'h6);
    tap(1'b0, 8'h4C);                                                   // c-cedilla 0x2A
    tap(1'b0, 8'h52);                                                   // ordinal -> a-tilde 0x2B
    tap(1'b0, 8'h4E);                                                   // ' 0x26
    tap(1'b0, 8'h0E);                                                   // \: none
    tap(1'b0, 8'h54);                                                   // + 0x29
    stap(8'h54);                                                        // * 0x59
    tap(1'b0, 8'h5B);                                                   // acute -> + 0x29
    stap(8'h5B);                                                        // ` 0x27
    tap(1'b0, 8'h5D);                                                   // ~ -> degree 0x2C
    stap(8'h5D);                                                        // ^ 0x57
    expect_bytes("Portuguese", '{8'h2A, 8'h2B, 8'h26, 8'h29, 8'h59, 8'h29, 8'h27,
                                 8'h2C, 8'h57}, 10);

    national("Swedish/Finnish", 4'h7);
    tap(1'b0, 8'h54);                                                   // a-ring 0x28
    tap(1'b0, 8'h4C);                                                   // o-umlaut 0x2A
    tap(1'b0, 8'h52);                                                   // a-umlaut 0x2B
    tap(1'b0, 8'h5D);                                                   // ' 0x2C
    stap(8'h5D);                                                        // * 0x5C
    tap(1'b0, 8'h55);                                                   // acute -> @ 0x27
    tap(1'b0, 8'h0E);                                                   // section: none
    expect_bytes("Swedish/Finnish", '{8'h28, 8'h2A, 8'h2B, 8'h2C, 8'h5C, 8'h27}, 7);

    national("Danish", 4'h8);
    tap(1'b0, 8'h4C);                                                   // ae 0x2A
    tap(1'b0, 8'h52);                                                   // o-slash 0x2B
    stap(8'h26);                                                        // # -> pound 0x4F
    tap(1'b0, 8'h0E);                                                   // one-half: none
    expect_bytes("Danish", '{8'h2A, 8'h2B, 8'h4F}, 4);

    national("Norwegian", 4'hB);
    tap(1'b0, 8'h4C);                                                   // o-slash 0x2A
    tap(1'b0, 8'h52);                                                   // ae 0x2B
    tap(1'b0, 8'h55);                                                   // \ -> acute 0x27
    tap(1'b0, 8'h0E);                                                   // |: none
    expect_bytes("Norwegian", '{8'h2A, 8'h2B, 8'h27}, 4);

    for (int i = 0; i < 2; i++) begin
      national(i == 0 ? "Swiss French" : "Swiss German", i == 0 ? 4'hD : 4'hE);
      tap(1'b0, 8'h35);                                                 // z 0x1A
      tap(1'b0, 8'h1A);                                                 // y 0x1B
      tap(1'b0, 8'h54);                                                 // u-umlaut / e-grave 0x28
      tap(1'b0, 8'h5D);                                                 // $ 0x2C
      stap(8'h25);                                                      // c-cedilla 0x50
      tap(1'b0, 8'h0E);                                                 // section 0x29
      stap(8'h0E);                                                      // degree -> section 0x29
      expect_bytes("Swiss", '{8'h1A, 8'h1B, 8'h28, 8'h2C, 8'h50, 8'h29, 8'h29}, 8);
    end

    // ---- back to Italian: \ is S1 again
    layout <= 4'h0;
    clocks(10);
    tap(1'b0, 8'h5D);
    tap(1'b0, 8'h1D);
    expect_bytes("Italian again", '{8'hC2, 8'h1B}, 3);

    // ---- reset with the PS/2 toggle at 1: the last event is not replayed
    if (ps2_key[10]) key(1'b0, 8'h23, 1'b0);                          // release only
    key(1'b0, 8'h23, 1'b1);                                           // D
    check("toggle high before reset", ps2_key[10], 1);
    expect_bytes("key before reset", '{8'h05}, 2);
    reset_dut();
    expect_bytes("no stale key after reset", '{}, 2);
    tap(1'b0, 8'h4B);                                                 // L
    expect_bytes("next key after reset", '{8'h0D}, 2);

    // ---- OSD: Main sends no events while it is open, so Shift released
    // there gives no event; it must not stay held after the OSD closes.
    key(1'b0, 8'h12, 1'b1);                                           // LShift down
    osd <= 1'b1;
    clocks(2000);                                                     // LShift up: no event
    expect_bytes("nothing while the OSD is open", '{}, 2);
    osd <= 1'b0;
    clocks(10);
    expect_bytes("nothing when the OSD closes", '{}, 2);
    tap(1'b0, 8'h1C);                                                 // a, unshifted 0x02
    expect_bytes("Shift released in the OSD", '{8'h02}, 2);

    finish();
  end

  initial begin
    #4s;
    $fatal(1, "timeout");
  end
endmodule
`default_nettype wire
