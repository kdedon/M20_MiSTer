# Expansion cards -- theory of operation

RTL: `rtl/exp/m20_twin.sv` (G0221 twin RS-232 card), `m20_ieee.sv` (G0220
IEEE-488 card), `m20_gpib.sv` (its 8291A/8292 registers), `m20_xpic.sv`
(slave 8259 on a card), `m20_cascade.sv` (the vector mux on the
mainboard bus), `m20_sound.sv` (Scott Baker's AY-3-8910 card),
`m20_speech.sv` (his speech card), `m20_sp0256.sv` (its SP0256-AL2) and
`m20_spk_load.sv` (the SP0256 ROM download).

## 1. The cards

Both cards sit on the bus decoder's open outputs, decode their own
ports, and carry a slave 8259A whose INT is one of the master's cascade
inputs: the twin card's `*SYSINT` on IR7, the IEEE-488 card's `*COMVI1`
on IR1. The OSD fits them (`cfg_twin`, `cfg_ieee`, latched at reset);
with a card out its ports read 0xFFFF and its interrupt line is Low.

Both decode with `strobe = io_rd | io_wr | io_rd_end | io_wr_end` so
their `cs`/`cs16` cover the strobe and its end clock, as the mainboard's
read mux needs.

## 2. Twin RS-232 (`m20_twin`)

```
 A15-A12 = 0, A11 = 1 (0x800 block); A7-A5 picks:
   0x801/0x803  8251 A   cs_usart[0]  C/D = A1
   0x821/0x823  8251 B   cs_usart[1]
   0x840/0x842  8259     cs16         D1-D8, A0 = A1
   0x861-0x867  8253     cs_pit       A1-A0 = A2-A1
   0x881        modem status (read)   cs_modem: 0x5F
```

A0, A3, A4, A8-A10 are not decoded. The card's 8253 (`m20_pit`) takes
`ce_pit` as every CLK (the card's own 16 MHz oscillator through a
74LS163, taken as the same /13), GATEs High; OUT0 clocks 8251 A, OUT1
8251 B, OUT2 is not jumpered. The slave 8259 inputs are IR0 RxRDY A, IR1
TxRDY A, IR2 RxRDY B, IR3 TxRDY B; IR4-IR7 grounded. Modem status reads
`{0, 1, 0, 1, BUSY B, SDET B, BUSY A, SDET A}` = 0x5F: receivers idle.
`sysint = en & irq`.

The channels' `rxd`, `txd`, `cts_n`, `dsr_n`, `rts_n`, `dtr_n` go to
`m20_rs232`, which routes the one MiSTer UART to the port chosen in the
OSD and holds CTS/DSR asserted ([PERIPHERALS.md](PERIPHERALS.md)).

## 3. IEEE-488 (`m20_ieee`, `m20_gpib`)

```
 A15-A11 = 0, A8 = 1 (the mainboard's open U21 outputs); A7-A5 picks:
   0x101/0x103         8292 controller   cs_ctl   A0 = A1
   0x161-0x16F (odd)   8291A talker/listener  cs_tl   RS2-RS0 = A3-A1
   0x1A0/0x1A2         8259              cs16     D1-D8
```

`m20_gpib` is the two chips at register level. Other devices meet it at
byte level on `bus_*` (`gpib_*` on `m20_core`): it shows ATN and IFC and
puts out each byte it sources with its EOI (`bus_src`); `bus_lstn` says a
device accepts it; a device sources a byte with `bus_dav` and the card
takes it with `bus_dac`. `M20.sv` ties the inputs Low, an empty bus: a
byte sent finds no acceptor and nothing is ever received, and only the
card's own lines move: ATN, IFC and REN from the 8292, SRQ from the
8291A's rsv. The SYC jumper is at 1, system
controller [HW1 2-81]. Writes commit at `io_wr_end`; read side effects
happen at `io_rd_end`.

Sources:

| tag | document |
|---|---|
| 8291A | Intel 8291A GPIB Talker/Listener data sheet, 205248-002, Nov 1986: Fig. 5, Table 4, pp. 3-8..3-17, start-up p. 3-21..3-22 |
| SBX | Intel iSBX 488 GPIB Multimodule Board Hardware Reference Manual, 143154-001, Jun 1981, §3-13..3-28 (8292 registers and commands), pp. 3-10..3-19 |
| 8292 | Intel MCS-48 Family User's Manual, 8292 data sheet, pp. 9-106..9-107 (pins) |
| DS-1 | Intel 8292 data sheet, 231322-001, 1985 Microsystem Components Handbook Vol. 2, pp. 6-415..6-429: Command Timings table p. 6-425, time out units pp. 6-418..6-419, reset p. 6-421, IFC p. 6-420 |
| AP66 | Intel AP-66, 231324-002, commands pp. 3-45..3-47 |
| HW1 | Olivetti L1 M20 Hardware Architecture and Function, 4100630 W, pp. 2-78..2-81 (Fig. 2-46..2-48) |
| PCOS | PCOS System Programmer's Guide 3.0, ch. 15; the IEEE.SAV code on the PCOS 3.0e disk |

### 8291A

| RS | read | write |
|---|---|---|
| 0 | data in | data out |
| 1 | ISR1 `CPT APT GET END DEC ERR BO BI`, cleared by the read | IMR1, same bits |
| 2 | ISR2 `INT SPAS LLO REM SPC LLOC REMC ADSC` | IMR2 `0 0 DMAO DMAI SPC LLOC REMC ADSC` |
| 3 | serial poll status `S8 SRQS S6-S1` | serial poll mode `S8 rsv S6-S1` |
| 4 | address status `ton lon EOI LPAS TPAS LA TA MJMN` | address mode `ton lon 0 0 0 0 ADM1 ADM0` |
| 5 | command pass-through | auxiliary mode `CNT2-0 COM4-0` |
| 6 | address 0 `INT DT0 DL0 AD5-1-0` | address 0/1 `ARS DT DL AD5-1` |
| 7 | address 1 `X DT1 DL1 AD5-1-1` | EOS |

[8291A Fig. 5]. Behaviour (the empty bus unless `bus_*` says otherwise):

| item | model | source |
|---|---|---|
| chip reset (aux 0x02), RESET | holds the initialisation (pon) state; clears ISR1/2, serial poll mode, aux A/B, ist, EOI; Nf = 8. IMRs, addresses and address mode stay | 8291A p. 3-17 |
| aux 0x08 pon | holds pon, nothing cleared but the interrupt status | 8291A p. 3-14 |
| aux 0x00 immediate pon | releases pon, interrupt status cleared | 8291A p. 3-14 |
| ton (0x80), released | TACS: TA = 1 (address status 0x82), BO sets at once, also with ATN true | 8291A pp. 3-12, 3-22 |
| lon (0x40), released | LA = 1 (0x44); with ATN false a `bus_dav` byte lands in data in with BI, END with its EOI; RFD is held until data in is read | 8291A pp. 3-9, 3-13 |
| ton + lon (0xC0) | talks to itself: a data-out byte lands in data in with BI; BO after data in is read and T1 | 8291A p. 3-12 |
| data out in TACS | goes out on `bus_src`; ERR (`nba TACS DAC RFD`: no acceptor) without `bus_lstn`; BO again after T1 = 2 Nf / 4 MHz | 8291A pp. 3-10, 3-15 |
| aux 0x06 send EOI | EOI with the next byte sourced (also to itself, setting END) | 8291A p. 3-14 |
| data out not talking | ignored | 8291A Table 4 |
| BO, BI cleared | by the ISR1 read, a data-out write / data-in read, pon, leaving TACS | 8291A p. 3-9 |
| serial poll status D6 | SRQS = rsv outside pon; nobody polls | 8291A p. 3-11 |
| command pass-through | the DIO lines: 0x00 | 8291A p. 3-13 |
| EOI, LPAS, TPAS, MJMN, ISR2 D6-D0 | 0: no addressing, no remote | 8291A p. 3-12 |
| INT | OR of enabled ISR1 bits; ISR2 D7 and address 0 D7 copy it; aux B3 inverts the pin | 8291A pp. 3-11, 3-16 |
| parallel poll (8292 EXPP, lon) | data in = the 8291A's own response (lpe line if sense = ist), BI | 8291A p. 3-16, SBX 3-15 |

### 8292

| A0 | read | write |
|---|---|---|
| 1 | interrupt status `SYC ERR SRQ EV X IFCR IBF OBF` | command field `1 1 1 OP C C C C`; IACK `SYC ERR SRQ EV 1 IFCR 1 1` |
| 0 | output buffer | interrupt mask `1 SPI TCI SYC OBFI IBFI 0 SRQ`, error mask `0 0 USER 0 0 TOUT3 TOUT2 TOUT1`, or the value after WTOUT/WEVC |

Registers read through a utility command (TCI, then OBF): error flag
`X X USER X X TOUT3 TOUT2 TOUT1` (E4), controller status `CSBS CA X X
SYCS IFC REN SRQ` (E6), bus status `REN DAV EOI X SYC IFC ATN SRQ` (E7),
event counter (E3), time out (E9), interrupt mask (E5), error mask (EA)
[SBX Table 3-6, §3-14..3-24].

Timing is in tCY = 15 clocks of the 8292's crystal input (`XTAL_KHZ`,
4000: the card feeds it the bus `CLK` [HW1 Fig. 2-46], so tCY = 3.75
us). The firmware takes one byte at a time; times run from the start of
a byte [DS-1 p. 6-425]:

| command | IBF clears | TCI, OBF, effect | end |
|---|---|---|---|
| a data byte (A0 = 0) | 24 | 24 | 24 |
| WTOUT E1, WEVC E2 | 24 | 24 | 63 |
| E3 / E4 / E5, E9, EA / E6 / E7 | 24 | 51 / 47 / 49 / 77 / 72 | 71 / 67 / 69 / 97 / 92 |
| GIDL F1 | 24 | 70 | 88 |
| RST F2 | 24 | SPI high 0-52; IFC 101-174; CACS (ATN) 179; no TCI | 214 |
| RSTI F3 | 24 | 24 | 61 |
| GSEC F4 / GTSB F6 | 24 | 107 / 100 | 125 / 118 |
| EXPP F5 | 24 | 59 | 75 |
| SLOC F7 / SREM F8 | 24 | 55 / 73 | 73 / 91 |
| ABORT F9 | 24 | IFC 42-115; CACS 120; TCI 133 | 155 |
| TCNTR FA / TCAS FC / TCSY FD | 24 | 86 / 67 / 91 | 108 / 92 / 115 |
| IACK | 24 | 73 (SPI down) | 116 |
| others (F0, FE, unknown) | 24 | 24 | 53 (F0, FE: 53, 59) |

A byte written before the one running ends waits for it. A command drops
TCI at 7 tCY.

| item | model | source |
|---|---|---|
| RESET | pins high 7 tCY; interrupt status, masks, error flag, time out and event counter cleared; then an ABORT (IFC, CACS), no TCI | DS-1 pp. 6-421, 6-425 |
| RST (F2) | the same registers cleared when it starts; SPI, IFC, CACS as above; no TCI | DS-1 p. 6-425, AP66 p. 3-46 |
| TCI set | GIDL (from CACS), GTSB/GSEC (as CIC), SLOC, SREM, TCNTR (from CIDS), TCAS/TCSY (from CSBS), ABORT (when not CIC, after IFC), E3-E7, E9, EA | SBX 3-15..3-17, Table 3-7 |
| no TCI | SPCNI, RST, RSTI, EXPP, STCNI, IACK, WTOUT, WEVC, ignored commands | SBX Table 3-7 |
| TCNTR, TCSY | ATN / DAV are already false: take control at once; time out loaded | SBX 3-13, 3-16 |
| standby (GTSB, GSEC) | TOUT2 counts 45 tCY a unit from the time out register (0 = 256); no EOI ever comes, so TOUT2 sets at zero and the count wraps to 256. TOUT1 and TOUT3 (1800 tCY a unit) are not modelled | SBX 3-14, DS-1 pp. 6-418..6-419 |
| ERR | an error flag sets ERR when its error mask bit is 1 | SBX 3-11, 3-14, Fig. 3-5 |
| SRQ | set while the 8292 is CIC and the 8291A's rsv drives SRQ | 8292 p. 9-107, 8291A p. 3-11 |
| SYC, IFCR, EV | 0: fixed jumper, system controller, no COUNT edges | SBX 3-11 |
| IACK | clears the status bits written as 1 (still-true SRQ sets again) | SBX 3-17 |
| RSTI | clears ERR, SRQ, the error flags, stops TOUT2 | SBX 3-15 |
| TCI masked | a command ending while mask D5 is 0 leaves TCI low; enabling the mask later raises no TCI (TCI has no status bit; IEEE.SAV's TCI handler sends no EOI when it is not waiting, so a late TCI would hold IR1 in service) | inferred from IEEE.SAV |
| pins | TCI = TCI & mask D5, SPI = mask D6 & (ERR or SRQ & mask D0), OBFI = OBF & mask D3, IBFI = IBF empty & mask D2 | SBX 3-11, 3-19 |

Slave 8259 inputs [HW1 2-79, Fig. 2-48]: IR1 TCI, IR2 SPI, IR3 8291A
INT through an inverter, IR4 IBFI through an inverter, IR5 OBFI.
`comvi1 = en & irq`.

PCOS's IEEE.SAV finds the card when 8292 IBF reads 0, sends RST and
GTSB, tells the 8291A from the 8291 by BO after reset, puts it in ton
and spins on BO, then writes the interrupt mask (SPI, TCI, SRQ). It
waits only for IBF before each byte, so RST's TCI does not matter; it
never sends GSEC. TCSY, RERF, TCAS, GTSB, SREM and SLOC it waits for by
their TCI interrupt (IR1), giving up after about 9.5 s; ABORT (ISET IFC)
it does not wait for. ABORT leaves the 8292 active, so the next
statement's TCSY is ignored and costs that 9.5 s. Its TCI handler sends
EOI only while it waits; the SPI handler acknowledges with `status |
0x0B`. It ignores 8291A ERR: on an empty bus PRINT@ completes and
INPUT@ ends with a time out.

## 4. Slave 8259 (`m20_xpic`)

The same KF8259 wrapper as `m20_pic` with `slave_program_n = 0` and
`cascade_in = cas` from the master. Its D0-D7 sit on D1-D8 like the
master's, so the card decodes a word port with A0 = CPU A1. During an
acknowledge the slave compares `cas` with its ICW3 number and, when it
matches, drives `{ICW2[7:3], IR}` while the second /INTA is Low; `rdata`
is `{7'h7F, data, 1}` or `{7'h7F, vector, 0}`, held for the clock after
the strobe, as the master's.

## 5. Cascade (`m20_cascade`)

The master puts the slave number on CAS0-2 during the acknowledge and
drives no vector. `cas_q` latches `cas` while `pic_inta_n` is Low, so
the choice holds through the end clock like the data words. The
mainboard's `pic_rdata` is then:

| condition | word |
|---|---|
| `cs_pic` (a read of the master's own ports) | `master_rdata` |
| `cas_q == 1 & ieee_en` | `ieee_rdata` (the IEEE-488 slave) |
| `cas_q == 7 & twin_en` | `twin_rdata` (the twin slave) |
| else | `master_rdata` |

The mainboard's read capture takes `pic_rdata` in a VI-acknowledge cycle
([MAINBOARD.md](MAINBOARD.md) section 9), so a slave's vector reaches the
Z8001 exactly as the master's would. IR2 (`*COMVI2`) has no card and is
tied Low.

## 6. Sound card (`m20_sound`)

From the board's schematic v0.2, decode PAL `addr.pld` and logic PAL
`psg.pld` (github.com/sbelectronics/olivetti, `sound/`):

```
 A15-A0 = 0x43   write: AY address latch (BDIR BC1 = 11)
                 read:  0xFD (PAL drives D0 = 1, D1 = 0)
 A15-A0 = 0x45   write: AY data (10)   read: AY data (01)
```

All 16 address bits are decoded with *IOREQ and *DS; B/W and N/S are not.
The ports sit in the mainboard's open U39 O2 window (0x40-0x5F). The AY
also needs DA7-DA4 = 0 in the address byte, else it ignores data
accesses (they read 0xFF). Writes commit at `io_wr_end`; the read data
follows the address latch every clock.

The PSG clock is bus 4 MHz (pin 76) through a 74HCT74 halving it (JP7
1-2, JP8 2-3): `ce_usart`, 16 MHz / 8. JT49 runs with `sel = 1`, so tone
period TP gives 2 MHz / (16 TP); period 0 acts as 1, as on the AY.
IOA/IOB are unconnected: an input port reads 0xFF, an output port its
latch. The PAL's *INT output has no equation and JP1 is open: no
interrupt.

The jack takes A through 1.6K to both sides, B through 1K to one side, C
through 1K to the other, each channel loaded by 470R. The core uses
`left = B + 5/8 A`, `right = C + 5/8 A` (10 bits, unsigned); `emu` adds
them, shifted left 5, to the buzzer level. The schematic does not say
which jack contact is tip; B is taken as left.

## 7. Speech card (`m20_speech`, `m20_sp0256`)

Scott Baker's M20 speech board (github.com/sbelectronics/olivetti,
`speech/`, schematic rev 0.6): an SP0256A-AL2 with its own 3.12 MHz
crystal, SE tied high, D0-D7 on A1-A8.

```
 22V10:  CS0 = A15-A0 == 0x0041
 16V8:   /ALD = CS0 & IOREQ & /WR & /DS        write: allophone in
         D0 = LRQ asserted, D1 = 0             read, D7-D2 float (0xFD/0xFC)
```

No interrupt (the 16V8's INT output has no equation) and no SBY readback.
The board feeds its own LM358 filter and LM386 speaker; the core mixes
the chip's samples at four times their level onto the buzzer, clipped to 16 bits (`M20.sv`).

`m20_sp0256` runs the chip's microsequencer and 12-pole LPC filter from
the 2 KB mask ROM at chip address 0x1000 (`boot3.rom`, ioctl index 0xC0,
or BIOS FC9). At each 10 kHz tick (4800 clocks) the sequencer executes
until an instruction loads a repeat count, then one sample is made:
excitation (impulse every `per` samples, or the 15-bit LFSR noise when
`per` = 0), optional interpolation of amplitude and period, then six
two-pole stages as twelve sequential multiply-adds on one DSP. A write
while a command is pending is dropped; LRQ reasserts when the sequencer
takes the command, so software can queue one allophone ahead. Halted,
the filter rings on with the last coefficients (latched at decode) to the
next pitch or noise period boundary, where a pending command is taken. Until a
ROM is loaded every byte reads 0, so each command halts at once.
`m20_spk_load` bit-reverses every byte when byte 0 is 0x07 (`al2.bin`),
so either dump loads as MAME's order.

The getb return point is a 2-bit code decoded to constant states, so
`st` is never loaded from a second state register: Quartus re-encodes
both one-hot, and with `st <= gb_ret` the chip was silent on the
DE10-Nano while every bench passed.

## 8. Timing and resources

Byte-rate logic; one KF8259 per card and two 8251s plus a KF8253 on the
twin card. The sound card is one JT49 on the 2 MHz enable. The SP0256
takes about 50 clocks per sample of the 4800 available (a few hundred
when the sequencer decodes) and one M10K; its multiply is built in logic.

## 9. Inferred and assumed

| item | status |
|---|---|
| Twin card 8253 CLK taken as the mainboard's `ce_pit` | the card's oscillator and 74LS163 divide are assumed to give the same 1.23 MHz |
| Modem status bits D4/D6 = 1, D5/D7 = 0 | the RTL's constant; not checked with software |
| IEEE-488 8292 clock | 4 MHz bus `CLK` (tCY 3.75 us), read from HW1 Fig. 2-46 and no crystal on the card; a parameter (`XTAL_KHZ`). The iSBX 488 runs it at 6 MHz |
| 8292 data byte timing | not in the table; taken as 24 tCY like a command's IBF |
| 8292 RST, IFC, ATN times | the table's pin columns; IFC end taken as the CIC time (the data sheet only says at least 100 us) |
| 8292 RST TCI | the table sets it at 192, AP66 p. 3-46 says none; none is used (IEEE.SAV does not wait for it) |
| 8291A T1 on the 4 MHz bus clock | the card's 8291A clock is taken as the bus `CLK` (4 MHz) |
| 8292 GSEC TCI | DS-1, AP66 and SBX's text say TCI, SBX Table 3-7 says none; TCI is used (IEEE.SAV never sends GSEC) |
| 8292 EXPP | no TCI (DS-1, AP66); its EOI/DAV pin times are a column slip in the table |
| 8292 status D3, undefined (X) bits | read 0; interrupt and error mask read back as written |
| 8292 event counter after reset | 0 (SBX); the 8291A data sheet says 255 |
| Slave ICW3 numbers 1 and 7 | what the ROM programs; `m20_cascade` hard-codes them |
| Sound card 0x43 read D7-D2 = 1 | the 74HCT245 drives them from the idle AY bus; undefined on the board |
| Sound card B left, C right | jack contacts not labelled |
| JT49 envelope | 32 steps (YM2149) where the AY has 16; same period |
| SP0256 sample rate 3.12 MHz / 312 = 10 kHz | the data sheet's figure; MAME divides by 336 (9.29 kHz) |
| SP0256 data formats, coefficient table, 16-bit wrapping filter | taken from MAME's `sp0256.cpp` (Zbiciak/Lindner), not from silicon |
| SP0256 output while halted | 0; MAME lets the filter ring out the last period |

## 10. Verification

| bench | checks |
|---|---|
| `tb/exp/tb_twin.sv` | `m20_twin` with the mainboard 8259 as master: decode (ports, mirrors, nothing elsewhere or with the card out), modem status, the 8253 baud timer, a byte from channel A to B over a crossed cable at 9615 baud, channel B's RxRDY vectoring through the slave on IR7 |
| `tb/exp/tb_twintest.sv` | TWINTEST's register sequence on the twin card, U131 and the UART routing: banners and echoes at 9615 baud on M, A and B as the OSD port moves, slave IRR and poll (0x81/0x83 transmitters, 0x80/0x82 receivers), the master kept quiet by its IMR; one acknowledge before set-up, as under PCOS |
| `tb/exp/tb_ieee.sv` | `m20_ieee` with the master: decode (ports, A9/A10 mirrors, nothing elsewhere or with the card out), the 8291A and 8292 registers and commands on an empty bus (TACS and ERR, talking to itself, pon, chip reset, utility reads, controller states, TOUT2, IACK, SRQ from rsv, RST, ABORT; IBF, TCI, OBF, SPI, IFC and ATN times in tCY), the PCOS IEEE.SAV start-up, a device on `bus_*` (commands with ATN, an accepted byte, EOI, bytes taken while data in is free, END), the slave vectoring through IR1 |
| `tb/exp/tb_sound.sv` | `m20_sound` on the I/O bus: decode, register read-back masks, I/O ports, deselect, tone period (TP 200, 0x234, 1, 0), envelope step timing (shape 0x0D) and sawtooth period (0x08), the stereo mix |
| `tb/exp/tb_speech.sv` | `m20_speech` on the I/O bus: decode (0x41 only, nothing with the card out); without a ROM, LRQ drops on a write, reasserts within a noise period, a write while busy is dropped, output silent; with a synthetic ROM (`sp0256_test.hex`, every load/delta opcode, SETMODE, JMP, JSR/RTS, PAUSE, interpolation, noise) three allophones written by polling D0, LRQ held while one plays, and 2100 samples equal to a C model of MAME's algorithm |
| `tb/exp/tb_sp0256.sv` | `m20_sp0256` on the real `al2.bin` (`make AL2=<file>`, skipped without it) against a sample-stepped copy of MAME's sequencer and filter: "daisy bell" (177 allophones written as soon as LRQ is up) every take time and the hash of 173306 samples; "scott was here" written 1000 samples after each LRQ, so the chip halts and rings between allophones |
| `tb/exp/tb_spk_load.sv` | the real `al2.bin` (`make AL2=<file>`, skipped without it) through `hps_io` and `m20_spk_load` as boot3.rom, then MAME's order through BIOS FC9, then an APB download that must not write: every byte in MAME's order, allophone 0x3C taken within a noise period, a second command held, and 2484 samples (count, non-zero count, hash, first) equal to the C model |
| `tb/core/tb_core.sv` `+twin`, `+ieee` | the ROM's and PCOS's device checks with the cards fitted; with `+sertx`, TWINTEST under PCOS 2.0f |
| `tb/core/tb_core.sv` `+gpibdev` | an IEEE-488 device on the card's bus (listener, talker of a fixed reply with EOI, serial poll status 0x01); `+ieeelog` logs the card's ports |
| `tb/core` `make twintest` | TWINTEST's codefile on the whole core without PCOS (`twinrom.s`: reset vector, PSA, console calls to port 0x51): card found, banners on M, A and B, each status, the TxRDY polls, echoes and console lines for bytes on A, B and M, ESC ends |
| `tb/core` `make twintest TWPCOS=1` | the same after `twinpre.s` leaves the mainboard 8251 and 8253 as ROM 2.0f does and the twin card part-programmed: 8251 A waiting for a sync character, 8251 B sending a break with a byte pending, 8253 counter 0 without a count and counter 1 with only its LSB, the slave 8259 after ICW1 |
| `tb/core/tb_core.sv` `+sound` | logs PSG register writes from software |

`make tb-exp` runs the seven card benches.
