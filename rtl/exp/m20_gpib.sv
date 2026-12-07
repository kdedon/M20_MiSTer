// IEEE-488 chips of the G0220 card at register level: i8291A
// talker/listener and i8292 controller (SYC jumper at 1).  Other devices
// meet the card at byte level on bus_*; tied off, the bus is empty: a byte
// sent finds no acceptor, nothing is received, and only the card's own
// lines (ATN, IFC, REN, SRQ) move.
//
// i8291A (cs_tl), RS2-RS0 = A3-A1:
//   read   0 data in   1 ISR1 (cleared by the read)   2 ISR2
//          3 serial poll status   4 address status   5 command pass-through
//          6 address 0   7 address 1
//   write  0 data out   1 IMR1   2 IMR2   3 serial poll mode   4 address mode
//          5 auxiliary mode   6 address 0/1   7 EOS
//   ISR1 = {CPT APT GET END DEC ERR BO BI}, ISR2 = {INT SPAS LLO REM SPC
//   LLOC REMC ADSC}, address status = {ton lon EOI LPAS TPAS LA TA MJMN}.
//   Chip reset (aux 0x02) and pon (0x08) hold the initialisation state
//   until aux 0x00.  Chip reset clears ISR1/2, serial poll mode, aux B and
//   ist and sets Nf to 8; IMRs and addresses survive.  Once released, ton
//   is TACS: BO sets, a data-out write goes out on bus_src (ERR when no
//   bus_lstn) and BO sets again T1 later.  ton + lon talk to themselves:
//   the byte lands in data in with BI, BO follows its read.  A listener
//   with ATN false takes a bus_dav byte when data in is free (bus_dac);
//   EOI with it sets END.  Aux 0x06 sends EOI with the next byte.  INT pin
//   polarity follows aux B3.
//
// i8292 (cs_ctl), A0 = A1:
//   read  A0 = 1  interrupt status {SYC ERR SRQ EV 0 IFCR IBF OBF}
//   read  A0 = 0  output buffer (clears OBF)
//   write A0 = 1  command (IACK when D3, D1, D0 = 1)
//   write A0 = 0  interrupt mask (D7 = 1), error mask (D7 = 0), or the
//                 time out / event counter value after E1 / E2
//   A write sets IBF; the firmware runs one byte at a time with the data
//   sheet's command timings in tCY (15 XTAL clocks).  A command drops TCI;
//   GIDL, GTSB, GSEC, SLOC, SREM, TCNTR, TCAS, TCSY, ABORT (from idle) and
//   the reads E3-E7, E9, EA set it if the mask enables it.  Reset: pins high 7 tCY, registers
//   cleared, then an ABORT (IFC, CACS).  RST clears the registers, SPI
//   high, IFC, CACS; no TCI.  In standby the time out counter runs at
//   45 tCY a count; with no EOI it sets TOUT2 at zero and wraps.  SRQ is
//   the 8291A's rsv.
//   Pins TCI, SPI, OBFI, IBFI (high: input buffer empty) are gated by
//   their interrupt mask bits.
//
// Writes commit at io_wr_end.
`default_nettype none
module m20_gpib #(
  parameter int CLK_MHZ  = 48,
  parameter int XTAL_KHZ = 4000       // 8292 clock: the bus CLK
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        cs_tl,          // 8291A
  input  logic        cs_ctl,         // 8292
  input  logic        io_rd,
  input  logic        io_wr,
  input  logic        io_rd_end,
  input  logic        io_wr_end,
  input  logic [15:0] io_addr,
  input  logic [15:0] io_wdata,
  output logic [7:0]  rdata,
  output logic        tl_int,         // 8291A INT pin
  output logic        ctl_tci,
  output logic        ctl_spi,
  output logic        ctl_obfi,
  output logic        ctl_ibfi,
  // Other devices, byte level
  output logic        bus_atn,
  output logic        bus_ifc,
  output logic        bus_src,        // one clock: bus_dio, bus_eoi on the bus
  output logic [7:0]  bus_dio,
  output logic        bus_eoi,
  input  logic        bus_lstn,       // a device accepts the byte sourced
  input  logic        bus_dav,        // a device sources bus_din, bus_ein
  input  logic [7:0]  bus_din,
  input  logic        bus_ein,
  output logic        bus_dac         // one clock: the card took it
);

  // Write held from the strobe to its commit.
  logic       wr_tl_q, wr_ctl_q;
  logic [2:0] wr_a_q;
  logic [7:0] wr_d_q;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      wr_tl_q  <= 1'b0;
      wr_ctl_q <= 1'b0;
    end else if (io_wr_end) begin
      wr_tl_q  <= 1'b0;
      wr_ctl_q <= 1'b0;
    end else if (io_wr) begin
      if (cs_tl)  wr_tl_q  <= 1'b1;
      if (cs_ctl) wr_ctl_q <= 1'b1;
    end
  end
  always_ff @(posedge clk) begin
    if ((cs_tl || cs_ctl) && io_wr) begin
      wr_a_q <= io_addr[3:1];
      wr_d_q <= io_wdata[7:0];
    end
  end

  wire tl_wr  = io_wr_end && wr_tl_q;
  wire ctl_wr = io_wr_end && wr_ctl_q;

  // Reads act at the strobe end, after the CPU took the data.
  logic [2:0] rd_a_q;
  logic       rd_tl_q, rd_ctl_q;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rd_tl_q  <= 1'b0;
      rd_ctl_q <= 1'b0;
    end else begin
      rd_tl_q  <= cs_tl && io_rd;
      rd_ctl_q <= cs_ctl && io_rd;
    end
    rd_a_q <= io_addr[3:1];
  end
  wire tl_rd_end  = io_rd_end && rd_tl_q;
  wire ctl_rd_end = io_rd_end && rd_ctl_q;

  logic ifc;                          // 8292 drives IFC
  logic expp;                         // 8292 parallel poll done

  // ---- 8291A ----
  logic [7:0] imr1_q, imr2_q, spm_q, din_q;
  logic       ton_q, lon_q;           // address mode D7, D6
  logic [6:0] adr0_q, adr1_q;
  logic       init_q;                 // initialisation (pon) state
  logic       err_q, bo_q, bi_q, end_q, seoi_q;
  logic       auxb3_q, ist_q;
  logic       ppe_q, pps_q;           // parallel poll enabled, sense
  logic [2:0] ppl_q;                  // response line
  logic [3:0] nf_q;                   // T1 = Nf / 2 us on the 4 MHz clock
  logic [8:0] t1_q;
  logic       hold_q;                 // listener holds RFD until data in is read
  logic       ta_q;

  wire ta = ton_q && !init_q && !ifc;
  wire la = lon_q && !init_q && !ifc;
  wire aux_wr   = tl_wr && wr_a_q == 3'd5;
  wire aux_cmd  = aux_wr && wr_d_q[7:4] == 4'b0000;
  wire chip_rst = aux_cmd && wr_d_q[3:0] == 4'h2;
  wire pon      = aux_cmd && (wr_d_q[3:0] == 4'h0 || wr_d_q[3:0] == 4'h8);
  wire dout_wr  = tl_wr && wr_a_q == 3'd0;
  wire din_rd   = tl_rd_end && rd_a_q == 3'd0;
  wire isr1_rd  = tl_rd_end && rd_a_q == 3'd1;
  assign bus_src = dout_wr && ta && !la;
  assign bus_dio = wr_d_q;
  assign bus_eoi = seoi_q;
  assign bus_dac = bus_dav && la && !ta && !bus_atn && !hold_q;
  wire [8:0] t1_clk = 9'(nf_q * (CLK_MHZ / 2));

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      imr1_q <= 8'h00;
      imr2_q <= 8'h00;
      ton_q  <= 1'b0;
      lon_q  <= 1'b0;
      adr0_q <= 7'h00;
      adr1_q <= 7'h00;
      ppe_q  <= 1'b0;
      pps_q  <= 1'b0;
      ppl_q  <= 3'd0;
    end else if (tl_wr) begin
      unique case (wr_a_q)
        3'd1: imr1_q <= wr_d_q;
        3'd2: imr2_q <= wr_d_q;
        3'd4: {ton_q, lon_q} <= wr_d_q[7:6];
        3'd5: if (wr_d_q[7:5] == 3'b011) {ppe_q, pps_q, ppl_q} <= {!wr_d_q[4], wr_d_q[3:0]};
        3'd6: if (wr_d_q[7]) adr1_q <= wr_d_q[6:0];
              else           adr0_q <= wr_d_q[6:0];
        default: ;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n || chip_rst) begin
      spm_q   <= 8'h00;
      auxb3_q <= 1'b0;
      ist_q   <= 1'b0;
      nf_q    <= 4'd8;
    end else if (tl_wr && wr_a_q == 3'd3) begin
      spm_q <= wr_d_q;
    end else if (aux_wr) begin
      if (wr_d_q[7:4] == 4'b0010) nf_q <= wr_d_q[3:0];
      if (wr_d_q[7:4] == 4'b1010) auxb3_q <= wr_d_q[3];
      if (aux_cmd && wr_d_q[2:0] == 3'b001) ist_q <= wr_d_q[3];
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n || chip_rst || aux_cmd && wr_d_q[3:0] == 4'h8) init_q <= 1'b1;
    else if (aux_cmd && wr_d_q[3:0] == 4'h0)                  init_q <= 1'b0;
  end

  // Interrupt status and the source handshake.
  always_ff @(posedge clk) begin
    ta_q <= rst_n && ta;
    if (!rst_n) din_q <= 8'h00;
    if (!rst_n || chip_rst || pon) begin
      err_q  <= 1'b0;
      bo_q   <= 1'b0;
      bi_q   <= 1'b0;
      end_q  <= 1'b0;
      seoi_q <= 1'b0;
      t1_q   <= 9'd0;
      hold_q <= 1'b0;
    end else begin
      if (isr1_rd) begin
        err_q <= 1'b0;
        bo_q  <= 1'b0;
        bi_q  <= 1'b0;
        end_q <= 1'b0;
      end
      if (aux_cmd && wr_d_q[3:0] == 4'h6) seoi_q <= 1'b1;
      if (din_rd) begin
        bi_q <= 1'b0;
        if (hold_q) begin
          hold_q <= 1'b0;
          t1_q   <= t1_clk;
        end
      end
      if (t1_q != 9'd0) begin
        t1_q <= t1_q - 1'b1;
        if (t1_q == 9'd1 && ta) bo_q <= 1'b1;
      end
      if (ta && !ta_q) bo_q <= 1'b1;
      if (!ta) bo_q <= 1'b0;
      if (dout_wr && ta) begin
        bo_q   <= 1'b0;
        seoi_q <= 1'b0;
        if (la) begin
          din_q  <= wr_d_q;
          bi_q   <= 1'b1;
          end_q  <= seoi_q;
          hold_q <= 1'b1;
        end else begin
          if (!bus_lstn) err_q <= 1'b1;
          t1_q <= t1_clk;
        end
      end
      if (bus_dac) begin
        din_q  <= bus_din;
        bi_q   <= 1'b1;
        end_q  <= bus_ein;
        hold_q <= 1'b1;
      end
      if (expp && la) begin
        din_q <= (ppe_q && pps_q == ist_q) ? 8'h01 << ppl_q : 8'h00;
        bi_q  <= 1'b1;
      end
    end
  end

  logic [7:0] isr1;
  logic       int_l;
  assign isr1   = {3'b000, end_q, 1'b0, err_q, bo_q, bi_q};
  assign int_l  = |(isr1 & imr1_q);
  assign tl_int = int_l ^ auxb3_q;

  logic [7:0] tl_rd;
  always_comb begin
    tl_rd = 8'h00;
    unique case (io_addr[3:1])
      3'd0: tl_rd = din_q;
      3'd1: tl_rd = isr1;
      3'd2: tl_rd = {int_l, 7'h00};
      3'd3: tl_rd = {spm_q[7], spm_q[6] & !init_q, spm_q[5:0]};
      3'd4: tl_rd = {ton_q, lon_q, 3'b000, la, ta, 1'b0};
      3'd5: tl_rd = 8'h00;
      3'd6: tl_rd = {int_l, adr0_q};
      3'd7: tl_rd = {1'b0, adr1_q};
      default: ;
    endcase
  end

  // ---- 8292 ----
  // Its firmware takes one byte at a time.  Times are in tCY (15 crystal
  // clocks) from the start of a command, from the data sheet's command
  // timing table: IBF clears at 24; a byte written meanwhile waits for the
  // end of the one running.
  localparam int TCY = CLK_MHZ * 15000 / XTAL_KHZ;   // clk per tCY
  localparam int TW  = $clog2(TCY);
  logic [TW-1:0] tcy_cnt;
  always_ff @(posedge clk) begin
    if (!rst_n || tcy_cnt == TW'(TCY - 1)) tcy_cnt <= '0;
    else                                   tcy_cnt <= tcy_cnt + 1'b1;
  end
  wire tcy = tcy_cnt == '0;

  // Effect (TCI where set, OBF, register writes) and end of a byte.
  function automatic logic [7:0] t_act(input logic a0, input logic [7:0] c);
    if (!a0) return 8'd24;
    if ((c & 8'h0B) == 8'h0B) return 8'd73;           // IACK: SPI down
    unique case (c)
      8'hE3:               return 8'd51;
      8'hE4:               return 8'd47;
      8'hE5, 8'hE9, 8'hEA: return 8'd49;
      8'hE6:               return 8'd77;
      8'hE7:               return 8'd72;
      8'hF1:               return 8'd70;
      8'hF4:               return 8'd107;
      8'hF5:               return 8'd59;
      8'hF6:               return 8'd100;
      8'hF7:               return 8'd55;
      8'hF8:               return 8'd73;
      8'hFA:               return 8'd86;
      8'hFC:               return 8'd67;
      8'hFD:               return 8'd91;
      default:             return 8'd24;
    endcase
  endfunction
  function automatic logic [7:0] t_end(input logic a0, input logic [7:0] c);
    if (!a0) return 8'd24;
    if ((c & 8'h0B) == 8'h0B) return 8'd116;
    unique case (c)
      8'hE1, 8'hE2:        return 8'd63;
      8'hE3:               return 8'd71;
      8'hE4:               return 8'd67;
      8'hE5, 8'hE9, 8'hEA: return 8'd69;
      8'hE6:               return 8'd97;
      8'hE7:               return 8'd92;
      8'hF1:               return 8'd88;
      8'hF2:               return 8'd214;
      8'hF3:               return 8'd61;
      8'hF4:               return 8'd125;
      8'hF5:               return 8'd75;
      8'hF6:               return 8'd118;
      8'hF7:               return 8'd73;
      8'hF8:               return 8'd91;
      8'hF9:               return 8'd155;
      8'hFA:               return 8'd108;
      8'hFC:               return 8'd92;
      8'hFD:               return 8'd115;
      8'hFE:               return 8'd59;
      default:             return 8'd53;
    endcase
  endfunction

  typedef enum logic [1:0] {CIDS, CACS, CSBS} cst_t;
  cst_t       cst_q;
  logic [7:0] imask_q, emask_q, tout_q, evc_q, evcnt_q, tcnt_q, eflag_q, obuf_q;
  logic [7:0] inb_q, cmd, t_q;
  logic       ibf_q, obf_q, tci_q, err_f_q, srq_f_q, ren_q, ifc_q;
  logic       inb_a0_q, a0_q, busy_q, ab_tci_q, t2_on_q;
  logic [1:0] wsel_q;                 // next data byte: 1 time out, 2 event counter
  logic [5:0] t2_q;
  logic [2:0] pulse_q;                // reset: all pins high
  logic [5:0] spi_hi_q;               // RST: SPI high

  wire srq_line = spm_q[6] && !init_q;
  wire cic      = cst_q != CIDS;
  assign ifc    = ifc_q;
  assign bus_atn = cst_q == CACS;
  assign bus_ifc = ifc;
  wire [7:0] tn = t_q + 1'b1;
  wire step     = busy_q && tcy;
  wire act      = step && tn == t_act(a0_q, cmd);
  wire iack     = a0_q && (cmd & 8'h0B) == 8'h0B;
  wire rst_cmd  = a0_q && cmd == 8'hF2;
  wire ab_cmd   = a0_q && cmd == 8'hF9;
  assign expp   = act && a0_q && cmd == 8'hF5 && cic;

  logic [7:0] ctl_st, bus_st;
  assign ctl_st = {cst_q == CSBS, cst_q == CACS, 2'b00, 1'b1, ifc, ren_q, srq_line};
  assign bus_st = {ren_q, 3'b000, 1'b1, ifc, cst_q == CACS, srq_line};

  // Reset runs an ABORT; RST clears the registers when it starts.
  wire start = !busy_q && ibf_q;
  wire clr   = !rst_n || start && inb_a0_q && inb_q == 8'hF2;

  always_ff @(posedge clk) begin
    if (clr) begin
      cst_q    <= CIDS;
      imask_q  <= 8'h00;
      emask_q  <= 8'h00;
      tout_q   <= 8'h00;
      evc_q    <= 8'h00;
      evcnt_q  <= 8'h00;
      tcnt_q   <= 8'h00;
      eflag_q  <= 8'h00;
      err_f_q  <= 1'b0;
      srq_f_q  <= 1'b0;
      ren_q    <= 1'b0;
      tci_q    <= 1'b0;
      obf_q    <= 1'b0;
      wsel_q   <= 2'd0;
      t2_on_q  <= 1'b0;
      ab_tci_q <= 1'b0;
      if (!rst_n) begin
        obuf_q   <= 8'h00;
        ibf_q    <= 1'b0;
        ifc_q    <= 1'b0;
        busy_q   <= 1'b1;
        cmd      <= 8'hF9;
        a0_q     <= 1'b1;
        t_q      <= 8'd0;
        pulse_q  <= 3'd7;
        spi_hi_q <= 6'd0;
      end else begin
        busy_q   <= 1'b1;
        cmd      <= inb_q;
        a0_q     <= 1'b1;
        t_q      <= 8'd0;
        spi_hi_q <= 6'd52;
      end
    end else begin
      if (tcy && pulse_q != 3'd0)  pulse_q  <= pulse_q - 1'b1;
      if (tcy && spi_hi_q != 6'd0) spi_hi_q <= spi_hi_q - 1'b1;

      if (srq_line && cic) srq_f_q <= 1'b1;

      // Standby time out (TOUT2): no EOI ever comes.
      if (t2_on_q && tcy) begin
        if (t2_q == 6'd44) begin
          t2_q   <= 6'd0;
          tcnt_q <= tcnt_q - 1'b1;
          if (tcnt_q == 8'd1) begin
            eflag_q[1] <= 1'b1;
            if (emask_q[1]) err_f_q <= 1'b1;
          end
        end else begin
          t2_q <= t2_q + 1'b1;
        end
      end
      if (cst_q != CSBS) t2_on_q <= 1'b0;

      if (ctl_rd_end && !rd_a_q[0]) obf_q <= 1'b0;

      if (ctl_wr) begin
        inb_q    <= wr_d_q;
        inb_a0_q <= wr_a_q[0];
        ibf_q    <= 1'b1;
      end

      if (start) begin
        busy_q   <= 1'b1;
        cmd      <= inb_q;
        a0_q     <= inb_a0_q;
        t_q      <= 8'd0;
        ab_tci_q <= !cic;
      end else if (step) begin
        t_q <= tn;
        if (tn == 8'd24 && !ctl_wr) ibf_q <= 1'b0;
        if (tn == 8'd7 && a0_q) tci_q <= 1'b0;
        if (tn == t_end(a0_q, cmd)) busy_q <= 1'b0;
        if (rst_cmd) begin
          if (tn == 8'd101) ifc_q <= 1'b1;
          if (tn == 8'd174) ifc_q <= 1'b0;
          if (tn == 8'd179) cst_q <= CACS;
        end
        if (ab_cmd) begin
          if (tn == 8'd42)  ifc_q <= 1'b1;
          if (tn == 8'd115) ifc_q <= 1'b0;
          if (tn == 8'd120) cst_q <= CACS;
          if (tn == 8'd133 && ab_tci_q) tci_q <= imask_q[5];
        end
      end

      if (act) begin
        if (!a0_q) begin
          wsel_q <= 2'd0;
          unique case (wsel_q)
            2'd1:    tout_q <= cmd;
            2'd2:    evc_q  <= cmd;
            default: if (cmd[7]) imask_q <= cmd;
                     else        emask_q <= cmd;
          endcase
        end else if (iack) begin
          if (cmd[6]) err_f_q <= 1'b0;
          if (cmd[5]) srq_f_q <= 1'b0;
        end else if (cmd[7:5] == 3'b111) begin
          unique case (cmd[4:0])
            5'h11: if (cst_q == CACS) begin                   // GIDL
                     cst_q <= CIDS;
                     tci_q <= imask_q[5];
                   end
            5'h13: begin                                      // RSTI
                     err_f_q <= 1'b0;
                     srq_f_q <= 1'b0;
                     eflag_q <= 8'h00;
                     t2_on_q <= 1'b0;
                   end
            5'h14, 5'h16: if (cic) begin                      // GSEC, GTSB
                     cst_q   <= CSBS;
                     tci_q   <= imask_q[5];
                     t2_on_q <= 1'b1;
                     t2_q    <= 6'd0;
                     tcnt_q  <= tout_q;
                     if (!cmd[1]) evcnt_q <= evc_q;
                   end
            5'h17: begin ren_q <= 1'b0; tci_q <= imask_q[5]; end    // SLOC
            5'h18: begin ren_q <= 1'b1; tci_q <= imask_q[5]; end    // SREM
            5'h1A, 5'h1C, 5'h1D:                              // TCNTR, TCAS, TCSY
                   if (cmd[2] ? cst_q == CSBS : cst_q == CIDS) begin
                     cst_q <= CACS;
                     tci_q <= imask_q[5];
                     if (cmd[1:0] != 2'b00) tcnt_q <= tout_q;
                   end
            5'h01: wsel_q <= 2'd1;                            // WTOUT
            5'h02: wsel_q <= 2'd2;                            // WEVC
            5'h03, 5'h04, 5'h05, 5'h06, 5'h07, 5'h09, 5'h0A: begin
                     obf_q <= 1'b1;
                     tci_q <= imask_q[5];
                     unique case (cmd[3:0])
                       4'h3:    obuf_q <= evcnt_q;
                       4'h4:    obuf_q <= eflag_q;
                       4'h5:    obuf_q <= imask_q;
                       4'h6:    obuf_q <= ctl_st;
                       4'h7:    obuf_q <= bus_st;
                       4'h9:    obuf_q <= tcnt_q;
                       default: obuf_q <= emask_q;
                     endcase
                   end
            default: ;
          endcase
        end
      end
    end
  end

  wire pulse = pulse_q != 3'd0;
  assign ctl_tci  = pulse || tci_q && imask_q[5];
  assign ctl_spi  = pulse || spi_hi_q != 6'd0 || imask_q[6] && (err_f_q || srq_f_q && imask_q[0]);
  assign ctl_obfi = pulse || obf_q && imask_q[3];
  assign ctl_ibfi = pulse || !ibf_q && imask_q[2];

  logic [7:0] ctl_rd;
  assign ctl_rd = io_addr[1] ? {1'b0, err_f_q, srq_f_q, 3'b000, ibf_q, obf_q} : obuf_q;

  // Last value driven, still valid in the clock the strobe ends (ISR1 has
  // cleared by then).
  logic [7:0] live, hold_rd_q;
  assign live = cs_ctl ? ctl_rd : tl_rd;
  always_ff @(posedge clk) begin
    if (!rst_n)                          hold_rd_q <= 8'hFF;
    else if ((cs_tl || cs_ctl) && io_rd) hold_rd_q <= live;
  end
  assign rdata = io_rd ? live : hold_rd_q;

  /* verilator lint_off UNUSEDSIGNAL */
  wire unused_ok = &{1'b0, io_addr[15:4], io_addr[0], io_wdata[15:8], imr2_q};
  /* verilator lint_on UNUSEDSIGNAL */

endmodule
`default_nettype wire
