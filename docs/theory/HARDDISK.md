# Hard disk card -- theory of operation

RTL: `rtl/hdc/m20_hdc.sv` (one module). Images come through
`disk_stream` slots 2 and 3 ([SYSTEM.md](SYSTEM.md) section 6).

## 1. The card

The M20 hard disk card presents a WD1000-compatible task file at ports
0x1C1-0x1CF (controller A0-A2 on bus A1-A3, D7-D0) and drives up to two
disks of 6 heads x 33 sectors x 256 bytes per cylinder. ROM 2.x boots
from it when the card answers; PCOS's `vformat` and `hdisk` format and
install it. The model is register level: a sector buffer, the task file
and the command set the ROM and PCOS use (Restore, Seek, Read Sector,
Write Sector, Format Track). Seeks are instant; there is no ECC.

### Ports

| port | meaning |
|---|---|
| `io_addr`, `io_wdata`, `io_rd`, `io_wr`, `io_rd_end`, `io_wr_end` | the I/O bus; the card decodes itself |
| `sel`, `rdata` | this access is the card's; its byte (`cs_exp`/`exp_rdata` in `m20_core`) |
| `intrq` | INTRQ; unconnected, as on the real card (section 6) |
| `d_mounted[1:0]`, `d_readonly`, `d_size`, `d_lba`, `d_rd`, `d_wr`, `d_ack`, `d_buff_*` | `disk_stream` drive side |
| `guard`, `halt` | disk swap guard enable (OSD, live); a used drive's image changed (section 4) |

No parameters; the geometry is the localparams `HEADS` = 6, `SPT` = 33,
`SPC` = 198 sectors per cylinder.

### Registers (`rs = io_addr[3:1]`)

| n | read | write |
|---|---|---|
| 0 | data (`b_q`) | data |
| 1 | error `err_q` | write precompensation (stored, unused) |
| 2 | sector count `scnt_q` | sector count |
| 3 | sector `sec_q` | sector |
| 4 | cylinder low | cylinder low |
| 5 | cylinder high (2 bits) | cylinder high |
| 6 | SDH `sdh_q` | SDH: [6:5] size (0 = 256 B), [4:3] drive, [2:0] head |
| 7 | status | command |

While `bsy_q` every register reads as status. Status bits: BSY 0x80, RDY
0x40 (`sdh_q[4] == 0 & mnt_q[drv] & ~held_q[drv]`), SC 0x10 (seek complete, always set
after a seek), DRQ 0x08, ERR 0x01. Errors: ID not found 0x10, aborted
command 0x04.

## 2. Clocking and reset

All on `clk`. `rst_n` clears the task file (`sdh_q` = 0x20: 256-byte
sectors, head 0, drive 0) and `mnt_q`; `disk_stream` replays the mounts
after a machine reset, so `mnt_q` comes back within a few clocks; the
replayed mounts find `used_q` clear and never hold a drive. `rst_n` is
the only clear of `used_q` and `held_q`. `ro_q`
and `nsec_q` (sectors in the image, `d_size / 256`) are not reset.

## 3. Blocks

```
 I/O bus --> sel = mnt_q != 0 & io_addr[15:4] == 0x01C
             wd_q (write data while /DS Low) --> host_wr (io_wr_end) / host_rd (io_rd_end)
                     |
                     v
 [task file] err precomp scnt sec cyl_lo cyl_hi sdh cmd; bsy drq sc err_st intrq
   trk0 = (cyl * 198 + head * 33), lba = trk0 + sec, id_ok / trk_ok
                     |
                     v
 [command engine e_st] E_IDLE E_DATA E_RD E_RDX E_WR E_WRX E_NEXT
   half_q ptr_q blk_q blk_end_q keep_q zero_q
                     |
                     v
 [sector buffer sbuf 512 B] <--> d_lba d_rd d_wr d_buff_* (one image block = two sectors)
```

Why this shape:

- **One block, two sectors.** The image block is 512 bytes and a sector
  256, so `half_q = lba[0]` picks the half. A read fetches the block and
  the host reads its half through `ptr_q`; a write collects 256 host
  bytes in a third buffer part (`sbuf` 512-767), then reads the whole
  block from the image and writes it back with its half taken from
  there.  The half is known only once the buffer is full.
- **Format is a zero fill.** Format Track takes the host's 256 format
  bytes as the WD1000 does (and ignores them), then walks the track's
  blocks `trk0/2 .. (trk0 + 32)/2`, zeroing the halves inside the track
  (`zero_q`) and keeping the neighbours' halves (`keep_q`), since a
  33-sector track starts or ends mid-block.
- **Self-decoding.** The card lives on an open decoder output and is
  present only while an image is mounted (`mnt_q != 0`), so a machine
  without a hard disk image sees 0xFFFF at 0x1C0 and ROM 2.x boots from
  floppy.

## 4. Operation

### Command write (`rs` = 7, not busy)

Clears INTRQ, error and DRQ; with the drive not ready sets aborted
command and INTRQ. Otherwise it latches `jdrv_q`, `half_q`, `trk0_q`,
`blk_q = lba / 2` (used by a read) and dispatches on `wd_q[7:4]`:

| op | code | action |
|---|---|---|
| Restore, Seek | 1, 7 | SC set, INTRQ |
| Read Sector | 2 | `id_ok` else ID-not-found; BSY, `keep_q = 11`, `E_RD` |
| Write Sector, Format | 3, 5 | DRQ, `E_DATA`: wait for 256 host bytes |
| other | | aborted command |

`trk_ok`: size code 0, head below 6, track start inside the image.
`id_ok`: `trk_ok`, sector below 33, LBA inside the image.

### Read

`E_RD` raises `d_rd[jdrv_q]` with `d_lba = blk_q`; `E_RDX` copies the 512
bytes into `sbuf` while `d_ack` and `d_buff_wr` (both halves, `keep_q =
11`); at the end BSY clears, DRQ and INTRQ set. The host reads register
0: each read advances `ptr_q` within `{half_q, ptr_q}`; the 256th clears
DRQ. A read of the cylinder-low register or status clears INTRQ; a
cylinder-low read while idle also clears DRQ.

### Write

`E_DATA`: each data write with DRQ stores `wd_q` at `512 + ptr_q` and
advances. BSY is clear meanwhile, so the host may still change the task
file; the WD1000 does its implied seek and ID search only after the
buffer is full, from the task file as it is then. So at the 256th byte
BSY sets, drive and address are latched from the live task file
(`jdrv_q`, `half_q`, `trk0_q`, `blk_q`) and the checks run on the same
values (drive not ready = aborted, `id_ok` for a write, `trk_ok` for a
format, read-only drive = aborted). Then `E_RD` fetches the whole
block, `E_WR`/`E_WRX` write it back with the `half_q` half read from
the host's part, `E_NEXT` ends with
INTRQ (or, for a format, steps `blk_q` to `blk_end_q` with fresh
`keep_q`/`zero_q` from `in_trk`, and finally zeroes the sector count).

### Multi-sector

`scnt_q` is stored but every command transfers one sector; the ROM and
PCOS issue one command per sector.

### Swap guard

`used_q[d]` sets when a Read, Write or Format command is accepted for
drive `d` (ready), or a write or format buffer fills for it; Restore,
Seek and status reads do not. A `d_mounted` pulse (any image, read-only
included, or an eject) on a used drive that holds an image sets
`held_q[d]` while `guard` is set; `guard` only gates the setting.
Read-only drives count because the OS may write stale cached state to a
writable replacement. A held drive reads not ready, its commands abort,
and its `d_rd`/`d_wr` stay Low, so a job in flight stalls rather than
reach the new image. `halt = |held_q` goes to `m20_core`, which holds the
Z8001's /BUSREQ (it stops within two machine cycles) and stops the APB
8086's clock, until a machine reset. Under
MS-DOS the Z8001 does the 8086's disk I/O, so both stop. `disk_stream`
drops the slot's unwritten blocks and any request Main has not taken at
the mount, so writes from the last QUIET clocks (0.1 s) can be missing
from the old image.

## 5. Timing and resources

A sector read is one block job (`disk_stream` hit: 512 clocks plus handshake)
plus 256 host reads; a write or format is two block jobs per block. The
buffer is one 512-byte M10K. Nothing waits on a spindle: there is no
rotational model.

## 6. Inferred and assumed

| item | status |
|---|---|
| Geometry 6 x 33 x 256, sectors from 0, cylinders from the image size | from the PCOS tools and ROM 2.x; the original drive's parameters are not documented in the repository |
| Instant seeks, SC always set | no timing in the software depends on it |
| Format zero-fills, ignores the format bytes | the WD1000 writes the ID fields from them; the image has no IDs |
| Drives 2 and 3 (SDH bit 4) never ready | two slots only |
| INTRQ unconnected | as on the real card: the G0223 controller leaves its WD1100-12 INTRQ open and its host cable pin 35 unconnected (HW2 7-42, 7-44). The IF131 bus card's strap J319 can route cable pin 35 or 36 to `*COMVI2` (8259 IR2), but nothing drives them (HW2 7-46). The ASM H-7 interrupt table lists no disk on IR2, and neither ROM 2.0f nor PCOS 4.1a unmasks IR2; both poll status. `hdc_intrq` is in `m20_core`'s unused list |
| Status while busy returned for every register | WD1000 behaviour |

## 7. Verification

| bench | checks |
|---|---|
| `tb/hdc/tb_hdc.sv` (`make tb-hdc`) | `m20_iodec` + `m20_hdc` + `disk_stream` against a behavioural hps_io server: slot 2 a 180-cylinder patterned image, slot 3 small and read-only; a reference copy follows every write and format. Card absent while nothing is mounted (0xFFFF); status after mount; both halves of a block read; write then read back with the other half untouched; format of an odd and an even track start with neighbouring sectors kept; ID not found (sector 33, head 6, cylinder 180, size code 1, format head 6); not ready; reads while busy return status; write to the read-only drive aborted; INTRQ; eject; swap guard (no halt for a first mount, a guard-off change, Restore and Seek alone, the other drive's use, or a mount into an empty slot; halt and not ready after Read, Write or Format; guard off while held keeps the halt; reset clears it; an eject after a Read halts; a Read in flight at a change makes no request or transfer for the new image); a load or write-back request not taken drops within 4 clocks of a mount; task file changed during a write's data phase (even to odd half and back: the address at buffer full is written, the first one untouched; changed to sector 33: ID not found, nothing written); the whole image compared after write-back |
| `tb/core/tb_core.sv` `+hd=<file>` | ROM 2.x boot from the card; `+guard=hd0` / `hd1` (`+guardoff`): the guard through `m20_core`, eject after the ROM's first Read halts the Z8001 until reset; guard off or an unused drive does not |
| `tb/bus/tb_bus.sv`, `tb/apb/tb_apb.sv` | the halt path: Z8001 /BUSACK between bus cycles and no strobe while held; the 8086 makes no request or bus cycle while halted |
