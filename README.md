# Olivetti M20 for [MiSTer](https://github.com/MiSTer-devel/Main_MiSTer/wiki)

The Olivetti L1 M20 (1982): a Zilog Z8001 personal computer running PCOS.

## Features

- Z8001 CPU at 4 MHz with the mapping PROM, segment traps and CRT wait states.
- Up to 512 KB RAM in every PCOS memory configuration.
- 512×256 bitmap video: black and white, 4 or 8 colors.
- Two floppy drives (FD1797), streamed from SD.
- Optional hard disk card (WD1000-compatible) with two drives, present while an image is mounted.
- M20 keyboard from PS/2, with buzzer.
- Optional AY-3-8910 sound card (Scott Baker's design), in stereo.
- RS-232 port on the MiSTer UART.
- 8259 PIC, 8253 PIT, 8255 PPI.
- Optional expansion cards: twin RS-232 (two 8251, 8253, slave 8259) and IEEE-488 (8291A/8292 registers only, nothing on the bus).
- Boot ROM of 8 KB (2732) or 16 KB (2764), 1.x and 2.x held at once, and the three extension ROM sockets.
- Optional APB 1086 8086 card (MS-DOS 2.0, needs boot ROM 2.0d or 2.0f).
- Optional SP0256-AL2 speech card (Scott Baker's board, port 0x41).

## Screenshots

<table>
<tr><td><img src="docs/img/screens/boot_rom20f.png" width="400"><br>Boot ROM 2.0f, waiting for a system disk</td><td><img src="docs/img/screens/pcos41a.png" width="400"><br>PCOS 4.1a, 512 KB</td></tr>
<tr><td><img src="docs/img/screens/pcos20h_vl.png" width="400"><br>PCOS 2.0h directory listing</td><td><img src="docs/img/screens/color_basic.png" width="400"><br>BASIC graphics in 8 colors</td></tr>
<tr><td><img src="docs/img/screens/startrek.png" width="400"><br>Star Trek</td><td><img src="docs/img/screens/apb_msdos.png" width="400"><br>MS-DOS 2.0 on the APB 8086 card</td></tr>
<tr><td><img src="docs/img/screens/olitest_menu.png" width="400"><br>Olitest diagnostics menu</td><td><img src="docs/img/screens/olitest_motherboard.png" width="400"><br>Olitest motherboard test</td></tr>
</table>

## Installation

- Copy `releases/M20_*.rbf` to `_Computer/`.
- Put ROM 2.x in `games/M20/boot0.rom` and ROM 1.x in `games/M20/boot1.rom`; both are loaded at start.
- Put disk images in `games/M20/`.

### Boot ROM

A boot ROM file is 8192 bytes (two 2732) or 16384 bytes (two 2764, e.g. BIOS 2.0x): the two EPROMs interleaved, high byte first (H = U54, L = U65).

```
scripts/make_boot_rom.sh 2.0f games/M20/boot0.rom   # versions 1.0, 1.0bc, 2.0d, 2.0f
scripts/make_boot_rom.sh 1.0 games/M20/boot1.rom
```

PCOS 1.x needs ROM 1.x, PCOS 2.x and later ROM 2.x. OSD **Boot ROM** picks one when both are loaded; with one, that one boots.

### BIOS page

`boot0-3.rom` are the defaults. The OSD **BIOS** page loads other versions, or dumps as they circulate, without a script:

| Entry | File |
|---|---|
| ROM 2.x image, ROM 1.x image | combined image, as `boot0.rom` / `boot1.rom` (ROM 2.x image: `.rom` only) |
| ROM 2.x H (U54), L (U65); ROM 1.x H, L | one EPROM dump each, 4 KB (2732) or 8 KB (2764) |
| Extension ROM | see below |
| APB ROM | the 16 KB APB ROM as the 8086 sees it, or `boot2.rom` |
| 8086 microcode | z8086 `ucode.hex` |
| SP0256-AL2 ROM | as `boot3.rom` |

A pick is remembered and loaded at each core start; it replaces its ROM, ignoring the matching part of `boot0-3.rom`, and resets the machine. Clear a pick in the file browser; the default returns when the core is next loaded. Main loads remembered picks in menu order, so one-chip picks override a combined-image pick of the same ROM at core start: clear the ones not wanted. A one-chip pick without its partner chip holds the machine in reset while that ROM boots. The OSD then says so after each reset.

ROMs are not included.

### Extension ROM

BIOS **Extension ROM** takes up to 48 KB in the same format, 16 KB per socket pair (U55/U66 at <7>4000, U56/U67 at <7>8000, U57/U68 at <7>C000); an 8 KB image appears twice in its socket. The boot ROM starts it when the `,` key is held at power-on and <7>4008 holds AAAA5555.

### APB 8086 ROM

`boot2.rom` is 18432 bytes: the 16 KB APB ROM as the 8086 sees it at FC000 (U11 even bytes, U12 odd), then the 8086 microcode. The script fetches the microcode from the z8086 repository:

```
scripts/make_apb_rom.sh games/M20/boot2.rom
```

### SP0256-AL2 ROM

The speech card needs the chip's 2 KB mask ROM as `games/M20/boot3.rom` (loaded at start), or picked on the BIOS page: `al2.bin` from http://spatula-city.org/~im14u2c/sp0256-al2/ (distributed with Microchip's permission) or MAME's `sp0256-al2.bin`; the core takes either bit order. Without it the card answers but stays silent.

Speech demo: the board's Forth words in [sbelectronics/olivetti](https://github.com/sbelectronics/olivetti) `forth/say.f` (`41 in 1 and` waits for LRQ, `41 out` sends an allophone). Copy `c/build/lbforth.cmd` and `forth/say.f` to a PCOS disk (e.g. with Christian Groessler's `m20` floppy tool), run `lbforth` and load or type `say.f`; it says "Scott was here".

### Disk images

Raw `.img`, every sector 256 bytes (track 0 side 0 holds 128-byte FM sectors in the first half):

| Size | Format |
|---|---|
| 286,720 | 320K, 35 cylinders, double sided |
| 143,360 | 160K, single sided |
| 655,360 | 640K, 80 cylinders |
| 368,640 | PC 360K (MS-DOS for the APB): 40 cylinders, 9 × 512, all MFM |
| 327,680 / 184,320 / 163,840 | PC 320K / 180K / 160K |

Hard disk images are raw, 6 heads × 33 sectors × 256 bytes per cylinder, sectors in cylinder/head/sector order. A 9 MB drive (180 cylinders) is 9,123,840 bytes; a blank one:

```
truncate -s 9123840 games/M20/hd0.img
```

A drive is empty until its image is mounted, so the boot ROM asks for a disk if it starts first.

- At core start, `games/M20/boot0.vhd` (any floppy image, renamed) is mounted on Floppy 0 before the machine starts; `boot2.vhd` goes to Hard disk 0. These are disks, apart from the `.rom` files.
- In an MGL, mount the floppy before loading the firmware: the firmware load resets the machine.

```
<file delay="1" type="s" index="0" path="pcos20f.img"/>
<file delay="1" type="f" index="1" path="rom20f.rom"/>
```

Paths are relative to `games/M20`. The firmware goes to the ROM picked in **Boot ROM**. To boot a ROM loaded at start, end the MGL with `<reset delay="1"/>` instead.

A blank disk reads as formatted and empty: ROM 2.x reports `Invalid File Error 00 on Drive 10` and boots from the floppy. Prepare it under PCOS 2.x with `vformat 10:`. PCOS 1.x calls ROM 1.0 routines and does not run with ROM 2.x.

### RS-232 test disk

`twintest.cmd` tests the mainboard port and the twin card's ports A and B at 9600 8N1. Add it to a copy of your PCOS 2.0f disk:

```
scripts/make_twintest_disk.sh pcos20f.img games/M20/twintest.img
```

Set the twin card On, reset (the cards are fitted at reset), boot the disk with ROM 2.0f and type `twintest`. On the MiSTer, run a terminal on `/dev/ttyS1` at 9600 8N1, e.g. `picocom -b 9600 /dev/ttyS1`. Each port sends a banner, `M20 RS-232 test: port A, 9600 8N1. ...`, and echoes what it receives; the OSD Serial port picks the port the terminal sees. The screen shows whether the card was found (`Twin RS-232 card found, modem status 5F`; without it port 0x881 reads FF and only the mainboard port runs), each port's 8251 status after its banner, then each received byte with the 8251 status and, for A and B, the slave 8259's IRR and poll byte. ESC from the host or any M20 key ends it.

## OSD

| Option | Meaning |
|---|---|
| Configuration | Memory and video cards: B/W, 4 or 8 colors, 32K, 128K or no cards. Default B/W 128K cards (512 KB); PCOS 2.x does not boot with no cards |
| Floppy 0 / 1 | Mount an image |
| Hard disk 0 / 1 | Mount an image; the card is fitted while one is mounted (ROM 2.x) |
| **System** page | |
| Boot ROM | 2.x or 1.x; offered when both are loaded. Default 2.x |
| Floppy drives | ROM 2.x drive type (jumpers SPARE1/ZA): 320K, 640K, 160K, or ask. Default 320K |
| Self tests | ROM 1.x (jumper ZA): run or skip. Default run; skipping also skips the keyboard check that tells PCOS 1.x its layout |
| Keyboard | Country of the PC keyboard: US, UK, Italian, German, French, Spanish, Portuguese, Swedish/Finnish, Danish, Norwegian, Swiss French or Swiss German |
| Disk swap guard | On (default) or Off; see below |
| **Expansion cards** page | |
| IEEE-488 card, Twin RS-232 card | Fit the card |
| Serial port | RS-232 port on the MiSTer UART: mainboard, twin card A or B. The others see an idle line. |
| APB 8086 card | Fit the card. ROM 2.x then asks "Select Alternate CPU (y/n)?" |
| Sound card | Fit the AY-3-8910 card |
| Speech card | Fit the SP0256-AL2 card |
| **Audio & Video** page | |
| Aspect ratio | Original, full screen, custom |
| Scale | Normal (default) or integer scaling |
| **BIOS** page | Optional ROMs; see [BIOS page](#bios-page) |
| Reset | Reads "Apply and reset" while a changed setting waits for a reset |

Boot ROM, configuration, jumpers, keyboard and cards take effect at reset; until then the Reset row reads "Apply and reset". Setting an option back to its value at the last reset clears that. Options are kept in `config/M20_v9.CFG`; delete it to return to the defaults.

Changing or ejecting a hard disk image after the machine has used it halts the machine until Reset, so nothing is written to the new image; writes from the last ~0.1 s before the change may be missing from the old one. OSD Disk swap guard Off allows swaps, as on real hardware.

Lines run at 18.3–18.75 kHz, as on the M20, so direct video and analog VGA need a multisync monitor, or `forced_scandoubler=1`.

## Keyboard

The OSD Keyboard option selects the PC keyboard's country and the national code the keyboard reports (its SL number); the default is US, SL 4. Each PC key gives the M20 key legend shown below (grey: PC key where it differs); hatched keys send nothing.

![US PC keyboard on the M20](docs/img/kbd_us.png)

Other layouts, on that country's PC keyboard:

| Layout | SL | Layout | SL |
|---|---|---|---|
| [UK](docs/img/kbd_uk.png) | 3 | [Swedish/Finnish](docs/img/kbd_se.png) | 7 |
| [Italian](docs/img/kbd_it.png) | 0 | [Danish](docs/img/kbd_dk.png) | 8 |
| [German](docs/img/kbd_de.png) | 1 | [Norwegian](docs/img/kbd_no.png) | 11 |
| [French](docs/img/kbd_fr.png) | 2 | [Swiss French](docs/img/kbd_chf.png) | 13 |
| [Spanish](docs/img/kbd_es.png) | 5 | [Swiss German](docs/img/kbd_chd.png) | 14 |
| [Portuguese](docs/img/kbd_pt.png) | 6 | | |

Ctrl+Esc is CTRL+RESET, the PCOS logical reset (boot PCOS again). RESET on its own is an ordinary key, and the boot ROM has no reset key: at its prompts use OSD Reset. Under MS-DOS, Tab+Esc (COMMAND+RESET) returns to the Z8001 and restarts it.

PCOS 1.x selects its table from the reported code. PCOS 2.x and later use the table saved on the system disk.

Sources: Service Manual (SL codes), PCOS System Programmer's Guide 3.0 (raw key codes) and the PCOS 2.0h/3.0e keyboard tables; `scripts/gen_kbd_img.py --png` regenerates the pictures from `rtl/periph/m20_kbd.sv`.

## Sound card

Scott Baker's AY-3-8910 board ([sbelectronics/olivetti](https://github.com/sbelectronics/olivetti), `sound/`): register address at port 0x43, data at 0x45, 2 MHz PSG clock. Channel A plays on both sides, B on the left, C on the right.

To test it, put `lbforth.cmd` from that repository's `images/release/m20forth-padded.img` on a PCOS disk, run `lbforth` and type (`value port OUT`) the repository's `forth/tone.f`, a 625 Hz tone on channel A:

```
HEX 0 43 OUT C8 45 OUT 7 43 OUT FE 45 OUT 8 43 OUT 8 45 OUT
```

`8 43 OUT 0 45 OUT` silences it. `poutb.cmd` on `m20tools-padded.img` writes single ports from the PCOS prompt (`poutb 0x43 0`).

## Status

Tested on a DE10-Nano:

- ROM 1.0 and 2.0f; PCOS 1.02, 1.3d, 2.0f, 2.0h, 3.0e and 4.1a; BASIC; CP/M-8000 1.1.
- Black and white, 4 and 8 colors; 128 KB to 512 KB.
- Floppy writes persist; the hard disk formats (`vformat 10:`, `hdisk`) under PCOS 4.1a.
- APB card: MS-DOS 2.0 boots, formats and copies floppies, runs with a hard disk mounted; Tab+Esc returns to the Z8001.
- RS-232 both ways in OLITERM (4800 8N2); TWINTEST at 9600 on the mainboard port and twin card ports A and B.
- US and German keyboards.
- Boot ROM menu: ROM 1.0 and 2.0f from `boot1.rom` and `boot0.rom`.
- Sound card (AY tone) and speech card (Scott Baker's lbforth `say.f` demo).

Known issues:

- The software bell (BEL, Ctrl-G) can sound short or be missed on MiSTer; the power-on beep is fine.
- Under ROM 2.x, CP/M-8000 shows a stray pixel row, as in MAME.

How the core works: [docs/theory](docs/theory/README.md).

## Help wanted: APB 1086 PALs

The APB 1086 (G0246) 8086 board is being built from a best-guess reconstruction (`docs/APB.md`); its two PALs were never published. Any of these would settle the open points:

1. **JEDEC/fuse dumps** of the PALs:
   - PL40, PAL16L8 at C10, program "U17 V2.3" (address translator);
   - PL42, PAL16R6 at A03, program "U18 V2.1" (bus sequencer).

   Secured parts can still be read functionally (exhaustive sweep for the 16L8, a state-exploring reader for the 16R6). Salvatore Paxia reproduced this board and programmed these PALs; his JED files or equations would answer everything.
2. **Photos** of an original board, both sides, showing chip markings and the silkscreen at jumpers G11/G12.
3. **Continuity checks:** the inputs of the 74LS133 port decoder and the A1/A2 gating for 0x3FFA/0x3FFC; what drives bus ST1, R/W, B/W, N/S and A0; what drives 8284 pin 3 (/AEN1) and PL42 pin 12.
4. **G11/G12 jumper settings** used with 128 KB, 32K-card, 128K-card and color machines.
5. **A memory dump** from MS-DOS `DEBUG` on a color or 512 KB M20 with the APB (`D 7000:C000`, `D E000:4000`), plus the power-on "Memory Test" line.

Please open an issue.

## AI disclosure

This core was developed with AI assistance (Claude, by Anthropic): writing and reviewing the RTL, simulation benches and documentation, analysing the original software in MAME, and running the hardware tests. Hardware results were checked on a real DE10-Nano.

## Credits

- Z8001 CPU: k8000.
- Z8001 silicon traces: thanks to Salvatore Paxia (github.com/tpaxia), whose recordings of a physical Z8001 are the vectors k8000 is checked against.
- 8086 CPU: z8086 by nand2mario (Apache 2.0), running the original Intel microcode.
- Speech card: designed by Scott Baker (smbaker.com, github.com/sbelectronics/olivetti). SP0256 synthesis follows the SP0256 emulation by Joseph Zbiciak and Tim Lindner (MAME, BSD-3-Clause).
- 8259, 8253, 8255: KF8259/KF8253/KF8255 by Kitune-san (MIT).
- FD1797: derived from sorgelig's wd1793 (GPL).
- MC6845 and SDRAM controller: from C900_MiSTer and NeoGeo_MiSTer.
- AY-3-8910: JT49 by Jose Tejada (GPL-3.0). Sound card design, port map and test software: Scott Baker, github.com/sbelectronics/olivetti.
- Hardware documentation, ROMs and disk archive: z80ne.com/m20.
