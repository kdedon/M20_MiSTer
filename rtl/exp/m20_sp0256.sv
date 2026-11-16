// SPDX-License-Identifier: BSD-3-Clause
// GI SP0256 narrator speech processor.  The microsequencer, the data
// formats and the 12-pole LPC filter follow the SP0256 emulation by Joseph
// Zbiciak and Tim Lindner (BSD-3-Clause).
//
// The 2 KB mask ROM sits at 0x1000 in the chip's map; rom_we loads it.
//
// One sample per SAMPLE_DIV clocks (10 kHz: 3.12 MHz / 312).  At each
// tick the sequencer runs until the filter has a repeat count, then the
// excitation and the six two-pole stages give the sample: twelve
// multiply-adds, 3 clocks each.  A command written while one is pending
// is dropped; lrq is high when a command can be written.
//
// Arithmetic is 16-bit and wraps; the output is limited to 14 bits and
// scaled to 16.
`default_nettype none
module m20_sp0256 #(
  parameter int SAMPLE_DIV = 4800       // clocks per sample
) (
  input  logic               clk,
  input  logic               rst_n,
  input  logic               ald,       // command strobe, one clock
  input  logic [7:0]         ald_data,  // A8-A1
  output logic               lrq,       // 1 = ready for a command
  output logic               sby,       // 1 = halted, nothing pending
  input  logic               rom_we,
  input  logic [10:0]        rom_waddr,
  input  logic [7:0]         rom_wdata,
  output logic signed [15:0] sample,
  output logic               sample_stb // sample updated
);

  // ---------------------------------------------------------------- tables
  // Field descriptor {clear all, clear 5, field, delta, param[3:0],
  // shift[3:0], len[3:0]}.
  function automatic logic [15:0] datafmt(input logic [7:0] i);
    unique case (i)
      8'd0: datafmt = 16'h8000; 8'd1: datafmt = 16'h8008; 8'd2: datafmt = 16'h0108; 8'd3: datafmt = 16'h0208;
      8'd4: datafmt = 16'h0308; 8'd5: datafmt = 16'h0408; 8'd6: datafmt = 16'h0508; 8'd7: datafmt = 16'h0608;
      8'd8: datafmt = 16'h0708; 8'd9: datafmt = 16'h0808; 8'd10: datafmt = 16'h0908; 8'd11: datafmt = 16'h0A08;
      8'd12: datafmt = 16'h0B08; 8'd13: datafmt = 16'h0C08; 8'd14: datafmt = 16'h0D08; 8'd15: datafmt = 16'h0E08;
      8'd16: datafmt = 16'h0F08; 8'd17: datafmt = 16'h8026; 8'd18: datafmt = 16'h0108; 8'd19: datafmt = 16'h0834;
      8'd20: datafmt = 16'h0926; 8'd21: datafmt = 16'h0A17; 8'd22: datafmt = 16'h0B26; 8'd23: datafmt = 16'h0C08;
      8'd24: datafmt = 16'h0D08; 8'd25: datafmt = 16'h8026; 8'd26: datafmt = 16'h0108; 8'd27: datafmt = 16'h0816;
      8'd28: datafmt = 16'h0917; 8'd29: datafmt = 16'h0A08; 8'd30: datafmt = 16'h0B08; 8'd31: datafmt = 16'h0C08;
      8'd32: datafmt = 16'h0D08; 8'd33: datafmt = 16'h4000; 8'd34: datafmt = 16'h0026; 8'd35: datafmt = 16'h2926;
      8'd36: datafmt = 16'h2B26; 8'd37: datafmt = 16'h2D08; 8'd38: datafmt = 16'h4000; 8'd39: datafmt = 16'h0026;
      8'd40: datafmt = 16'h2917; 8'd41: datafmt = 16'h2B08; 8'd42: datafmt = 16'h2D08; 8'd43: datafmt = 16'h0000;
      8'd44: datafmt = 16'h0000; 8'd45: datafmt = 16'h1024; 8'd46: datafmt = 16'h1105; 8'd47: datafmt = 16'h1243;
      8'd48: datafmt = 16'h1333; 8'd49: datafmt = 16'h1443; 8'd50: datafmt = 16'h1533; 8'd51: datafmt = 16'h1643;
      8'd52: datafmt = 16'h1733; 8'd53: datafmt = 16'h1833; 8'd54: datafmt = 16'h1924; 8'd55: datafmt = 16'h1A14;
      8'd56: datafmt = 16'h1B24; 8'd57: datafmt = 16'h1C05; 8'd58: datafmt = 16'h1D05; 8'd59: datafmt = 16'h1024;
      8'd60: datafmt = 16'h1105; 8'd61: datafmt = 16'h1214; 8'd62: datafmt = 16'h1324; 8'd63: datafmt = 16'h1414;
      8'd64: datafmt = 16'h1524; 8'd65: datafmt = 16'h1614; 8'd66: datafmt = 16'h1724; 8'd67: datafmt = 16'h1814;
      8'd68: datafmt = 16'h1915; 8'd69: datafmt = 16'h1A05; 8'd70: datafmt = 16'h1B05; 8'd71: datafmt = 16'h1C05;
      8'd72: datafmt = 16'h1D05; 8'd73: datafmt = 16'h4000; 8'd74: datafmt = 16'h0026; 8'd75: datafmt = 16'h2335;
      8'd76: datafmt = 16'h2535; 8'd77: datafmt = 16'h2735; 8'd78: datafmt = 16'h4000; 8'd79: datafmt = 16'h0026;
      8'd80: datafmt = 16'h2326; 8'd81: datafmt = 16'h2526; 8'd82: datafmt = 16'h2726; 8'd83: datafmt = 16'h8026;
      8'd84: datafmt = 16'h0108; 8'd85: datafmt = 16'h0243; 8'd86: datafmt = 16'h0335; 8'd87: datafmt = 16'h0443;
      8'd88: datafmt = 16'h0535; 8'd89: datafmt = 16'h0643; 8'd90: datafmt = 16'h0735; 8'd91: datafmt = 16'h0834;
      8'd92: datafmt = 16'h0926; 8'd93: datafmt = 16'h0A17; 8'd94: datafmt = 16'h0B26; 8'd95: datafmt = 16'h0E05;
      8'd96: datafmt = 16'h0F05; 8'd97: datafmt = 16'h8026; 8'd98: datafmt = 16'h0108; 8'd99: datafmt = 16'h0216;
      8'd100: datafmt = 16'h0326; 8'd101: datafmt = 16'h0416; 8'd102: datafmt = 16'h0526; 8'd103: datafmt = 16'h0616;
      8'd104: datafmt = 16'h0726; 8'd105: datafmt = 16'h0816; 8'd106: datafmt = 16'h0917; 8'd107: datafmt = 16'h0A08;
      8'd108: datafmt = 16'h0B08; 8'd109: datafmt = 16'h0E05; 8'd110: datafmt = 16'h0F05; 8'd111: datafmt = 16'h1024;
      8'd112: datafmt = 16'h1105; 8'd113: datafmt = 16'h1833; 8'd114: datafmt = 16'h1924; 8'd115: datafmt = 16'h1A14;
      8'd116: datafmt = 16'h1B24; 8'd117: datafmt = 16'h1C05; 8'd118: datafmt = 16'h1D05; 8'd119: datafmt = 16'h1024;
      8'd120: datafmt = 16'h1105; 8'd121: datafmt = 16'h1814; 8'd122: datafmt = 16'h1915; 8'd123: datafmt = 16'h1A05;
      8'd124: datafmt = 16'h1B05; 8'd125: datafmt = 16'h1C05; 8'd126: datafmt = 16'h1D05; 8'd127: datafmt = 16'h0026;
      8'd128: datafmt = 16'h0108; 8'd129: datafmt = 16'h8026; 8'd130: datafmt = 16'h0108; 8'd131: datafmt = 16'h0243;
      8'd132: datafmt = 16'h0335; 8'd133: datafmt = 16'h0443; 8'd134: datafmt = 16'h0535; 8'd135: datafmt = 16'h0643;
      8'd136: datafmt = 16'h0735; 8'd137: datafmt = 16'h0834; 8'd138: datafmt = 16'h0926; 8'd139: datafmt = 16'h0A17;
      8'd140: datafmt = 16'h0B26; 8'd141: datafmt = 16'h0C08; 8'd142: datafmt = 16'h0D08; 8'd143: datafmt = 16'h0E05;
      8'd144: datafmt = 16'h0F05; 8'd145: datafmt = 16'h8026; 8'd146: datafmt = 16'h0108; 8'd147: datafmt = 16'h0216;
      8'd148: datafmt = 16'h0326; 8'd149: datafmt = 16'h0416; 8'd150: datafmt = 16'h0526; 8'd151: datafmt = 16'h0616;
      8'd152: datafmt = 16'h0726; 8'd153: datafmt = 16'h0816; 8'd154: datafmt = 16'h0917; 8'd155: datafmt = 16'h0A08;
      8'd156: datafmt = 16'h0B08; 8'd157: datafmt = 16'h0C08; 8'd158: datafmt = 16'h0D08; 8'd159: datafmt = 16'h0E05;
      8'd160: datafmt = 16'h0F05; 8'd161: datafmt = 16'h4000; 8'd162: datafmt = 16'h0026; 8'd163: datafmt = 16'h0108;
      8'd164: datafmt = 16'h2335; 8'd165: datafmt = 16'h2535; 8'd166: datafmt = 16'h2735; 8'd167: datafmt = 16'h0E05;
      8'd168: datafmt = 16'h0F05; 8'd169: datafmt = 16'h4000; 8'd170: datafmt = 16'h0026; 8'd171: datafmt = 16'h0108;
      8'd172: datafmt = 16'h2326; 8'd173: datafmt = 16'h2526; 8'd174: datafmt = 16'h2726; 8'd175: datafmt = 16'h0E05;
      8'd176: datafmt = 16'h0F05;
      default: datafmt = 16'h0000;
    endcase
  endfunction

  // First and last descriptor for {opcode, mode[2:1]}.
  function automatic logic [15:0] df_idx(input logic [5:0] i);
    logic [15:0] idx;
    unique case (i)
      6'b001000: idx = {8'd17, 8'd22}; 6'b001001: idx = {8'd17, 8'd24};
      6'b001010: idx = {8'd25, 8'd30}; 6'b001011: idx = {8'd25, 8'd32};
      6'b001100: idx = {8'd83, 8'd94}; 6'b001101: idx = {8'd129, 8'd142};
      6'b001110: idx = {8'd97, 8'd108}; 6'b001111: idx = {8'd145, 8'd158};
      6'b010000: idx = {8'd83, 8'd96}; 6'b010001: idx = {8'd129, 8'd144};
      6'b010010: idx = {8'd97, 8'd110}; 6'b010011: idx = {8'd145, 8'd160};
      6'b010100: idx = {8'd73, 8'd77}; 6'b010101: idx = {8'd74, 8'd77};
      6'b010110: idx = {8'd78, 8'd82}; 6'b010111: idx = {8'd79, 8'd82};
      6'b011000: idx = {8'd33, 8'd36}; 6'b011001: idx = {8'd34, 8'd37};
      6'b011010: idx = {8'd38, 8'd41}; 6'b011011: idx = {8'd39, 8'd42};
      6'b011100: idx = {8'd127, 8'd128}; 6'b011101: idx = {8'd127, 8'd128};
      6'b011110: idx = {8'd127, 8'd128}; 6'b011111: idx = {8'd127, 8'd128};
      6'b100000: idx = {8'd1, 8'd14}; 6'b100001: idx = {8'd1, 8'd16};
      6'b100010: idx = {8'd1, 8'd14}; 6'b100011: idx = {8'd1, 8'd16};
      6'b100100: idx = {8'd45, 8'd56}; 6'b100101: idx = {8'd45, 8'd58};
      6'b100110: idx = {8'd59, 8'd70}; 6'b100111: idx = {8'd59, 8'd72};
      6'b101000: idx = {8'd161, 8'd166}; 6'b101001: idx = {8'd162, 8'd166};
      6'b101010: idx = {8'd169, 8'd174}; 6'b101011: idx = {8'd170, 8'd174};
      6'b101100: idx = {8'd111, 8'd116}; 6'b101101: idx = {8'd111, 8'd118};
      6'b101110: idx = {8'd119, 8'd124}; 6'b101111: idx = {8'd119, 8'd126};
      6'b110000: idx = {8'd161, 8'd168}; 6'b110001: idx = {8'd162, 8'd168};
      6'b110010: idx = {8'd169, 8'd176}; 6'b110011: idx = {8'd170, 8'd176};
      6'b111100: idx = {8'd0, 8'd0}; 6'b111101: idx = {8'd0, 8'd0};
      6'b111110: idx = {8'd0, 8'd0}; 6'b111111: idx = {8'd0, 8'd0};
      default: idx = 16'h0000;
    endcase
    return idx;
  endfunction

  function automatic logic [8:0] qtbl(input logic [6:0] i);
    unique case (i)
      7'd0: qtbl = 9'd0; 7'd1: qtbl = 9'd9; 7'd2: qtbl = 9'd17; 7'd3: qtbl = 9'd25; 7'd4: qtbl = 9'd33; 7'd5: qtbl = 9'd41;
      7'd6: qtbl = 9'd49; 7'd7: qtbl = 9'd57; 7'd8: qtbl = 9'd65; 7'd9: qtbl = 9'd73; 7'd10: qtbl = 9'd81; 7'd11: qtbl = 9'd89;
      7'd12: qtbl = 9'd97; 7'd13: qtbl = 9'd105; 7'd14: qtbl = 9'd113; 7'd15: qtbl = 9'd121; 7'd16: qtbl = 9'd129; 7'd17: qtbl = 9'd137;
      7'd18: qtbl = 9'd145; 7'd19: qtbl = 9'd153; 7'd20: qtbl = 9'd161; 7'd21: qtbl = 9'd169; 7'd22: qtbl = 9'd177; 7'd23: qtbl = 9'd185;
      7'd24: qtbl = 9'd193; 7'd25: qtbl = 9'd201; 7'd26: qtbl = 9'd209; 7'd27: qtbl = 9'd217; 7'd28: qtbl = 9'd225; 7'd29: qtbl = 9'd233;
      7'd30: qtbl = 9'd241; 7'd31: qtbl = 9'd249; 7'd32: qtbl = 9'd257; 7'd33: qtbl = 9'd265; 7'd34: qtbl = 9'd273; 7'd35: qtbl = 9'd281;
      7'd36: qtbl = 9'd289; 7'd37: qtbl = 9'd297; 7'd38: qtbl = 9'd301; 7'd39: qtbl = 9'd305; 7'd40: qtbl = 9'd309; 7'd41: qtbl = 9'd313;
      7'd42: qtbl = 9'd317; 7'd43: qtbl = 9'd321; 7'd44: qtbl = 9'd325; 7'd45: qtbl = 9'd329; 7'd46: qtbl = 9'd333; 7'd47: qtbl = 9'd337;
      7'd48: qtbl = 9'd341; 7'd49: qtbl = 9'd345; 7'd50: qtbl = 9'd349; 7'd51: qtbl = 9'd353; 7'd52: qtbl = 9'd357; 7'd53: qtbl = 9'd361;
      7'd54: qtbl = 9'd365; 7'd55: qtbl = 9'd369; 7'd56: qtbl = 9'd373; 7'd57: qtbl = 9'd377; 7'd58: qtbl = 9'd381; 7'd59: qtbl = 9'd385;
      7'd60: qtbl = 9'd389; 7'd61: qtbl = 9'd393; 7'd62: qtbl = 9'd397; 7'd63: qtbl = 9'd401; 7'd64: qtbl = 9'd405; 7'd65: qtbl = 9'd409;
      7'd66: qtbl = 9'd413; 7'd67: qtbl = 9'd417; 7'd68: qtbl = 9'd421; 7'd69: qtbl = 9'd425; 7'd70: qtbl = 9'd427; 7'd71: qtbl = 9'd429;
      7'd72: qtbl = 9'd431; 7'd73: qtbl = 9'd433; 7'd74: qtbl = 9'd435; 7'd75: qtbl = 9'd437; 7'd76: qtbl = 9'd439; 7'd77: qtbl = 9'd441;
      7'd78: qtbl = 9'd443; 7'd79: qtbl = 9'd445; 7'd80: qtbl = 9'd447; 7'd81: qtbl = 9'd449; 7'd82: qtbl = 9'd451; 7'd83: qtbl = 9'd453;
      7'd84: qtbl = 9'd455; 7'd85: qtbl = 9'd457; 7'd86: qtbl = 9'd459; 7'd87: qtbl = 9'd461; 7'd88: qtbl = 9'd463; 7'd89: qtbl = 9'd465;
      7'd90: qtbl = 9'd467; 7'd91: qtbl = 9'd469; 7'd92: qtbl = 9'd471; 7'd93: qtbl = 9'd473; 7'd94: qtbl = 9'd475; 7'd95: qtbl = 9'd477;
      7'd96: qtbl = 9'd479; 7'd97: qtbl = 9'd481; 7'd98: qtbl = 9'd482; 7'd99: qtbl = 9'd483; 7'd100: qtbl = 9'd484; 7'd101: qtbl = 9'd485;
      7'd102: qtbl = 9'd486; 7'd103: qtbl = 9'd487; 7'd104: qtbl = 9'd488; 7'd105: qtbl = 9'd489; 7'd106: qtbl = 9'd490; 7'd107: qtbl = 9'd491;
      7'd108: qtbl = 9'd492; 7'd109: qtbl = 9'd493; 7'd110: qtbl = 9'd494; 7'd111: qtbl = 9'd495; 7'd112: qtbl = 9'd496; 7'd113: qtbl = 9'd497;
      7'd114: qtbl = 9'd498; 7'd115: qtbl = 9'd499; 7'd116: qtbl = 9'd500; 7'd117: qtbl = 9'd501; 7'd118: qtbl = 9'd502; 7'd119: qtbl = 9'd503;
      7'd120: qtbl = 9'd504; 7'd121: qtbl = 9'd505; 7'd122: qtbl = 9'd506; 7'd123: qtbl = 9'd507; 7'd124: qtbl = 9'd508; 7'd125: qtbl = 9'd509;
      7'd126: qtbl = 9'd510; 7'd127: qtbl = 9'd511;
      default: qtbl = 9'd0;
    endcase
  endfunction

  // Coefficient code -> signed coefficient.
  function automatic logic signed [9:0] coef(input logic [7:0] x);
    logic [6:0] nx;
    nx = 7'd0 - x[6:0];
    return x[7] ? $signed({1'b0, qtbl(nx)}) : -$signed({1'b0, qtbl(x[6:0])});
  endfunction

  function automatic logic [11:0] amp_of(input logic [7:0] r0);
    return 12'({7'd0, r0[4:0]} << r0[7:5]);
  endfunction

  function automatic logic [3:0] rev4(input logic [3:0] v);
    return {v[0], v[1], v[2], v[3]};
  endfunction

  function automatic logic [7:0] rev8(input logic [7:0] v);
    return {v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]};
  endfunction

  // ---------------------------------------------------------------- ROM
  (* ramstyle = "no_rw_check" *) logic [7:0] rom [0:2047];
  logic [15:0] rom_raddr;              // byte address in the chip's map
  logic [7:0]  rom_q;
  logic        rom_hit;
  always_ff @(posedge clk) begin
    if (rom_we) rom[rom_waddr] <= rom_wdata;
    rom_q <= rom[rom_raddr[10:0]];
  end
  // Reads as zero until loaded: every allophone halts at once.
  logic rom_ok = 1'b0;
  always_ff @(posedge clk) begin
    if (rom_we) rom_ok <= 1'b1;
    rom_hit <= rom_ok && rom_raddr[15:11] == 5'b00010;
  end
  wire [7:0] rom_byte = rom_hit ? rom_q : 8'h00;

  // ---------------------------------------------------------------- tick
  localparam int TW = $clog2(SAMPLE_DIV);
  logic [TW-1:0] div_q;
  logic          tick_q;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      div_q  <= '0;
      tick_q <= 1'b0;
    end else begin
      div_q  <= (div_q == TW'(SAMPLE_DIV - 1)) ? '0 : div_q + 1'b1;
      tick_q <= div_q == TW'(SAMPLE_DIV - 1);
    end
  end

  // ---------------------------------------------------------------- state
  typedef enum logic [4:0] {
    S_IDLE, S_CHK, S_TOP, S_IMM, S_OPC, S_EXEC, S_JMP, S_FMT, S_FLD, S_NEXT,
    S_END, S_DEC, S_EXC, S_INT, S_FA, S_FB, S_FC, S_OUT, S_GB0, S_GB1, S_GB2
  } state_e;

  // getb return point.  A code, not a state: Quartus re-encodes st, and
  // st must not be loaded from another register.
  localparam logic [1:0] R_IMM = 2'd0, R_OPC = 2'd1, R_JMP = 2'd2, R_FLD = 2'd3;

  state_e      st;
  logic [1:0]  gb_ret;
  logic        pend;                   // command waiting in the ALD latch
  logic [7:0]  ald_q;
  logic        halted;
  logic [18:0] pc, stack;              // bit addresses
  logic [3:0]  page;                   // PC bits 18:15
  logic [1:0]  rep_msb;                // repeat count bits 5:4
  logic [1:0]  df_mode;                // data format, mode bits 2:1
  logic [3:0]  immed, opcode;
  logic [7:0]  idx, idx_end;
  logic [7:0]  r [16];                 // encoded register set
  logic [7:0]  rc [12];                // r[2..13] as last decoded: the filter's coefficients
  logic [3:0]  gb_len;
  logic [7:0]  gb_d0, gb_data;
  logic        tick_pend;

  // Filter
  logic signed [7:0]  rpt;
  logic signed [9:0]  cnt;
  logic [7:0]         per;
  logic [11:0]        amp;
  logic [14:0]        rng;
  logic               interp, int_q;
  logic signed [15:0] z0 [6];
  logic signed [15:0] z1 [6];
  logic signed [15:0] acc;
  logic [3:0]         k;               // multiply-add step, 0..11
  logic signed [9:0]  coef_q;
  /* verilator lint_off UNUSEDSIGNAL */
  (* multstyle = "logic" *) logic signed [25:0] prod;   // sign and low bits dropped by the slice
  /* verilator lint_on UNUSEDSIGNAL */

  wire [15:0] dfi   = df_idx({opcode, df_mode});
  wire [15:0] cr    = datafmt(idx);
  wire [3:0]  cr_len = cr[3:0];
  wire [3:0]  cr_shf = cr[7:4];
  wire [3:0]  cr_prm = cr[11:8];

  // getb: the field of gb_len bits at pc, LSB first.
  wire [7:0]  gb_bits = 8'({rom_byte, gb_d0} >> pc[2:0]);
  wire [7:0]  gb_mask = 8'((9'd1 << gb_len) - 9'd1);

  always_comb begin
    unique case (st)
      S_GB0:   rom_raddr = pc[18:3];
      S_GB1:   rom_raddr = pc[18:3] + 16'd1;
      default: rom_raddr = pc[18:3];
    endcase
  end

  // Field value: sign extended (delta) and shifted into place.
  logic [7:0] fv;
  always_comb begin
    fv = gb_data;
    if (cr[12] && cr_len != 4'd0 && gb_data[3'(cr_len - 4'd1)])
      fv = gb_data | ~gb_mask;
    fv = 8'(fv << cr_shf);
  end

  // Excitation for this sample.
  logic               ex_imp, ex_dec, ex_int;
  logic signed [9:0]  ex_cnt;
  logic signed [15:0] ex_samp;
  logic [14:0]        ex_rng;
  always_comb begin
    ex_imp  = 1'b0;
    ex_cnt  = cnt;
    ex_samp = 16'sd0;
    ex_rng  = rng;
    if (per != 8'd0) begin
      if (cnt <= 10'sd0) begin
        ex_imp  = 1'b1;
        ex_cnt  = cnt + $signed({2'b00, per});
        ex_samp = $signed({4'd0, amp});
      end else begin
        ex_cnt = cnt - 10'sd1;
      end
    end else begin
      ex_cnt = cnt - 10'sd1;
      if (ex_cnt <= 10'sd0) begin
        ex_imp = 1'b1;
        ex_cnt = 10'sd64;
      end
      ex_rng  = (rng >> 1) ^ (rng[0] ? 15'h4001 : 15'h0000);
      ex_samp = rng[0] ? $signed({4'd0, amp}) : -$signed({4'd0, amp});
    end
    ex_dec = ex_imp;
    ex_int = ex_imp && interp;
  end

  wire signed [15:0] zsel = k[0] ? z0[k[3:1]] : z1[k[3:1]];
  wire signed [15:0] prod_sh = k[0] ? prod[23:8] : prod[24:9];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st        <= S_IDLE;
      gb_ret    <= R_IMM;
      pend      <= 1'b0;
      ald_q     <= 8'd0;
      halted    <= 1'b1;
      pc        <= '0;
      stack     <= '0;
      page      <= 4'b0001;
      rep_msb   <= 2'd0;
      df_mode   <= 2'd0;
      immed     <= 4'd0;
      opcode    <= 4'd0;
      idx       <= 8'd0;
      idx_end   <= 8'd0;
      gb_len    <= 4'd0;
      gb_d0     <= 8'd0;
      gb_data   <= 8'd0;
      tick_pend <= 1'b0;
      rpt       <= 8'sd0;
      cnt       <= 10'sd0;
      per       <= 8'd0;
      amp       <= 12'd0;
      rng       <= 15'd1;
      interp    <= 1'b0;
      int_q     <= 1'b0;
      acc       <= 16'sd0;
      k         <= 4'd0;
      coef_q    <= 10'sd0;
      prod      <= 26'sd0;
      sample    <= 16'sd0;
      sample_stb <= 1'b0;
      for (int i = 0; i < 16; i++) r[i] <= 8'd0;
      for (int i = 0; i < 12; i++) rc[i] <= 8'd0;
      for (int i = 0; i < 6; i++) begin
        z0[i] <= 16'sd0;
        z1[i] <= 16'sd0;
      end
    end else begin
      sample_stb <= 1'b0;
      if (tick_q) tick_pend <= 1'b1;
      if (ald && !pend) begin
        pend  <= 1'b1;
        ald_q <= ald_data;
      end

      unique case (st)
        S_IDLE:
          if (tick_pend || tick_q) begin
            tick_pend <= 1'b0;
            st        <= S_CHK;
          end

        S_CHK: st <= (rpt > 8'sd0) ? S_EXC : S_TOP;

        // Sequencer: run until a repeat count is loaded or it halts.
        S_TOP:
          if (halted && pend) begin
            pc     <= {4'b0001, 3'd0, ald_q, 4'd0};
            halted <= 1'b0;
            pend   <= 1'b0;
            for (int i = 0; i < 16; i++) r[i] <= 8'd0;
          end else if (halted) begin
            // Halted, the filter rings on to the next period boundary,
            // where a pending command is taken.
            for (int i = 0; i < 16; i++) r[i] <= 8'd0;
            rpt <= 8'sd1;
            st  <= S_EXC;
          end else begin
            gb_len <= 4'd4;
            gb_ret <= R_IMM;
            st     <= S_GB0;
          end

        S_IMM: begin
          immed  <= gb_data[3:0];
          gb_len <= 4'd4;
          gb_ret <= R_OPC;
          st     <= S_GB0;
        end

        S_OPC: begin
          opcode <= gb_data[3:0];
          st     <= S_EXEC;
        end

        S_EXEC: begin
          if (opcode != 4'h1) rep_msb <= 2'b00;
          st <= S_TOP;
          unique case (opcode)
            4'h0:
              if (immed != 4'd0) page <= rev4(immed);
              else begin
                stack <= '0;
                if (stack == '0) begin
                  halted <= 1'b1;
                  pc     <= '0;
                end else
                  pc <= stack;
              end
            4'h1: begin
              rep_msb <= immed[1:0];
              df_mode <= {immed[2], immed[3]};
            end
            4'hD, 4'hE: begin
              gb_len <= 4'd8;
              gb_ret <= R_JMP;
              st     <= S_GB0;
            end
            default:
              if ({rep_msb, immed} != 6'd0) begin
                rpt     <= 8'sd1 + $signed({2'b00, rep_msb, immed});
                idx     <= dfi[15:8];
                idx_end <= dfi[7:0];
                st      <= S_FMT;
              end
          endcase
        end

        S_JMP: begin
          if (opcode == 4'hD) stack <= (pc + 19'd7) & ~19'd7;
          pc <= {page, rev4(immed), rev8(gb_data), 3'd0};
          st <= S_TOP;
        end

        S_FMT: begin
          if (cr[15]) for (int i = 0; i < 16; i++) r[i] <= 8'd0;
          if (cr[14]) begin
            r[12] <= 8'd0;
            r[13] <= 8'd0;
          end
          if (cr_len != 4'd0) begin
            gb_len <= cr_len;
            gb_ret <= R_FLD;
            st     <= S_GB0;
          end else
            st <= S_NEXT;
        end

        S_FLD: begin
          if (cr[13])      r[cr_prm] <= (r[cr_prm] & ~(8'hFF << cr_shf)) | fv;
          else if (cr[12]) r[cr_prm] <= r[cr_prm] + fv;
          else             r[cr_prm] <= fv;
          st <= S_NEXT;
        end

        S_NEXT:
          if (idx == idx_end) st <= S_END;
          else begin
            idx <= idx + 8'd1;
            st  <= S_FMT;
          end

        S_END: begin
          if (opcode == 4'hF) r[1] <= 8'd64;
          st <= S_DEC;
        end

        S_DEC: begin
          amp    <= amp_of(r[0]);
          per    <= r[1];
          cnt    <= 10'sd0;
          interp <= (r[14] != 8'd0) || (r[15] != 8'd0);
          for (int i = 0; i < 12; i++) rc[i] <= r[i + 2];
          st     <= S_EXC;
        end

        // Excitation; an expired repeat count drops the sample and
        // returns to the sequencer.
        S_EXC: begin
          cnt <= ex_cnt;
          rng <= ex_rng;
          acc <= ex_samp;
          if (ex_dec) rpt <= rpt - 8'sd1;
          if (ex_imp)
            for (int i = 0; i < 6; i++) begin
              z0[i] <= 16'sd0;
              z1[i] <= 16'sd0;
            end
          int_q <= ex_int;
          if (ex_int) begin
            r[0] <= r[0] + r[14];
            r[1] <= r[1] + r[15];
          end
          st <= S_INT;
        end

        S_INT: begin
          if (int_q) begin
            amp <= amp_of(r[0]);
            per <= r[1];
          end
          k  <= 4'd0;
          st <= (rpt <= 8'sd0) ? S_TOP : S_FA;
        end

        // Stage j = k/2: acc += B*z1 >> 9, then acc += F*z0 >> 8.
        S_FA: begin
          coef_q <= coef(rc[k]);
          st     <= S_FB;
        end

        S_FB: begin
          prod <= coef_q * zsel;       // logic, not a DSP: the speech went silent on hardware with the DSP
          st   <= S_FC;
        end

        S_FC: begin
          acc <= acc + prod_sh;
          if (k[0]) begin
            z1[k[3:1]] <= z0[k[3:1]];
            z0[k[3:1]] <= acc + prod_sh;
          end
          if (k == 4'd11) st <= S_OUT;
          else begin
            k  <= k + 4'd1;
            st <= S_FA;
          end
        end

        S_OUT: begin
          if (acc > 16'sd8191)       sample <= 16'sd8191 <<< 2;
          else if (acc < -16'sd8192) sample <= -16'sd8192 <<< 2;
          else                       sample <= acc <<< 2;
          sample_stb <= 1'b1;
          st         <= S_IDLE;
        end

        // getb: two ROM bytes, then the field.
        S_GB0: st <= S_GB1;
        S_GB1: begin
          gb_d0 <= rom_byte;
          st    <= S_GB2;
        end
        S_GB2: begin
          gb_data <= gb_bits & gb_mask;
          pc      <= pc + {15'd0, gb_len};
          unique case (gb_ret)
            R_IMM:   st <= S_IMM;
            R_OPC:   st <= S_OPC;
            R_JMP:   st <= S_JMP;
            default: st <= S_FLD;
          endcase
        end

        default: st <= S_IDLE;
      endcase
    end
  end

  assign lrq = !pend;
  assign sby = halted && !pend;

endmodule
`default_nettype wire
