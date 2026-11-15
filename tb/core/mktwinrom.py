#!/usr/bin/env python3
"""Boot ROM image that runs a PCOS codefile without PCOS, for tb_core.

    mktwinrom.py [--pcos] <in.cmd> <out.rom>

The first 0x88 bytes are twinrom.s assembled (C900 toolchain as-z8001):
the reset vector and PSA at <04>0000, a system call handler that writes
SC 11 (put byte) bytes to port 0x51 and answers SC 9 (look) with no key,
and a start that calls the codefile's main with no parameters and its
return address on the stack, as PCOS does.  The codefile follows; on its
return the stub writes 0x04 to port 0x51 and loops at <04>006A (the
bench's +stoppc).  The codefile must be position independent.

--pcos puts twinpre.s assembled in front of the codefile's main: it leaves
the mainboard 8251 and 8253 as ROM 2.0f does and the twin card's 8251s,
8253 and 8259 part-programmed, then falls through into main.
"""
import struct
import sys

STUB = bytes.fromhex(
    '0000c000840000400000c0008400006e0000c0008400006e0000c00084000076'
    '0000c0008400006e0000c0008400006e0000c0008400006e0000c0008400006e'
    '210004007d0c8d087d0d210e0200210ffff03402000e91e28d0893e034040028'
    'a9511e48c8043a8600518d07e8fec8153a860051e8ff21e10a090b0bee033af6'
    '00517b008c787b00')

PRE = bytes.fromhex(
    '0000c8363a860127c8083a8601218c883a860121c8763a860127c8403a860123'
    '8c883a8601233a8600c33a8600c33a8600c3c8403a8600c3c8ce3a8600c3c815'
    '3a8600c33a8400c18c883a8608033a8608233a8608233a860823c8403a860823'
    'c84e3a860823c8083a860823c8553a860821c8363a860867c8763a860867c899'
    '3a860863210000223b060840')


def main():
    args = sys.argv[1:]
    pcos = args[:1] == ['--pcos']
    if pcos:
        args = args[1:]
    if len(args) != 2:
        sys.exit(__doc__)
    cmd = open(args[0], 'rb').read()
    tag, size = struct.unpack('>BH', cmd[0x43:0x46])
    if tag != 3:
        sys.exit('no code record at 0x43')
    code = cmd[0x4A:0x4A + size - 4]
    rom = STUB + (PRE + code[2:] if pcos else code)
    if len(rom) > 8192:
        sys.exit('codefile too large')
    open(args[1], 'wb').write(rom + b'\xff' * (8192 - len(rom)))


if __name__ == '__main__':
    main()
