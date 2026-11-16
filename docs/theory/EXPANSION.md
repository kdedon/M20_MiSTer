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

`m20_gpib` is the two chips at register level on an empty bus: no device
ever answers, so nothing moves; the registers hold, read back and
interrupt as the header of `m20_gpib.sv` tabulates (ISR1 ERR sets on each
data-out write since no listener holds NRFD/NDAC; address status follows
the address mode; auxiliary command 0x02 resets; the 8292 TCI clears
while a command is written and sets at its end; SYC = 1). Writes commit
at `io_wr_end`. Slave 8259 inputs: IR1 8292 TCI, IR2 SPI, IR3 8291A INT,
IR4 8292 input buffer empty (`~ibf`), IR5 OBF. `comvi1 = en & irq`.

The card exists so that software probing for it (PCOS device checks,
the ROM) finds a quiet, correctly registered card; it carries no bus.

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
or OSD F4). At each 10 kHz tick (4800 clocks) the sequencer executes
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
| IEEE-488 register behaviour on an empty bus | derived from the 8291A/8292 data sheets for the no-handshake case |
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
| `tb/exp/tb_ieee.sv` | `m20_ieee` with the master: decode (ports, A9/A10 mirrors, nothing elsewhere or with the card out), the 8291A and 8292 registers on an empty bus, the slave vectoring through IR1 |
| `tb/exp/tb_sound.sv` | `m20_sound` on the I/O bus: decode, register read-back masks, I/O ports, deselect, tone period (TP 200, 0x234, 1, 0), envelope step timing (shape 0x0D) and sawtooth period (0x08), the stereo mix |
| `tb/exp/tb_speech.sv` | `m20_speech` on the I/O bus: decode (0x41 only, nothing with the card out); without a ROM, LRQ drops on a write, reasserts within a noise period, a write while busy is dropped, output silent; with a synthetic ROM (`sp0256_test.hex`, every load/delta opcode, SETMODE, JMP, JSR/RTS, PAUSE, interpolation, noise) three allophones written by polling D0, LRQ held while one plays, and 2100 samples equal to a C model of MAME's algorithm |
| `tb/exp/tb_sp0256.sv` | `m20_sp0256` on the real `al2.bin` (`make AL2=<file>`, skipped without it) against a sample-stepped copy of MAME's sequencer and filter: "daisy bell" (177 allophones written as soon as LRQ is up) every take time and the hash of 173306 samples; "scott was here" written 1000 samples after each LRQ, so the chip halts and rings between allophones |
| `tb/exp/tb_spk_load.sv` | the real `al2.bin` (`make AL2=<file>`, skipped without it) through `hps_io` and `m20_spk_load` as boot3.rom, then MAME's order through OSD F4, then an APB download that must not write: every byte in MAME's order, allophone 0x3C taken within a noise period, a second command held, and 2484 samples (count, non-zero count, hash, first) equal to the C model |
| `tb/core/tb_core.sv` `+twin`, `+ieee` | the ROM's and PCOS's device checks with the cards fitted; with `+sertx`, TWINTEST under PCOS 2.0f |
| `tb/core` `make twintest` | TWINTEST's codefile on the whole core without PCOS (`twinrom.s`: reset vector, PSA, console calls to port 0x51): card found, banners on M, A and B, each status, the TxRDY polls, echoes and console lines for bytes on A, B and M, ESC ends |
| `tb/core` `make twintest TWPCOS=1` | the same after `twinpre.s` leaves the mainboard 8251 and 8253 as ROM 2.0f does and the twin card part-programmed: 8251 A waiting for a sync character, 8251 B sending a break with a byte pending, 8253 counter 0 without a count and counter 1 with only its LSB, the slave 8259 after ICW1 |
| `tb/core/tb_core.sv` `+sound` | logs PSG register writes from software |

`make tb-exp` runs the seven card benches.
