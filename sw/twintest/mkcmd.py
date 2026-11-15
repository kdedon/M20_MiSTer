#!/usr/bin/env python3
"""Wrap the text of a position-independent l.out object as a PCOS codefile.

    mkcmd.py <in.o> <out.cmd>

Layout, as in the PCOS 2.0f utilities (vquick.cmd and the rest):

    0x00  0x0200 "@TLOCMo1.2 " 0x01, zero to 0x40
    0x40  00 <size16>                    memory to allocate
          03 <size16 + 4> <00000000> <code>
          04 <2n> <n words>              offset relocations
          05 <2n> <n words>              segment relocations
          06 00 00                       end

The code is the PCOS codefile: a configuration word, then the main entry.
Every utility carries one relocation at offset 0 in both lists, and this
program needs no others, so the object must have no relocations.
"""
import struct
import sys

NLSEG = 9
L_SHRI, L_PRVI, L_BSSI, L_SHRD, L_PRVD, L_BSSD, L_DEBUG, L_SYM, L_REL = range(NLSEG)


def pdp_long(b):
    hi, lo = struct.unpack('<HH', b)
    return hi << 16 | lo


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    obj = open(sys.argv[1], 'rb').read()
    magic, _flag, _mach, _tbase = struct.unpack('<4H', obj[:8])
    if magic != 0o407:
        sys.exit('not an l.out object')
    size = [pdp_long(obj[8 + 4 * i:12 + 4 * i]) for i in range(NLSEG)]
    for seg in (L_PRVI, L_BSSI, L_SHRD, L_PRVD, L_BSSD, L_REL):
        if size[seg]:
            sys.exit(f'segment {seg} is not empty ({size[seg]} bytes): '
                     'the program must be one position-independent text section')
    code = obj[48:48 + size[L_SHRI]]
    if len(code) % 2:
        code += b'\0'

    hdr = b'\x02\x00@TLOCMo1.2 \x01'
    hdr += bytes(0x40 - len(hdr))
    out = hdr
    out += struct.pack('>BH', 0, len(code))
    out += struct.pack('>BHI', 3, len(code) + 4, 0) + code
    out += struct.pack('>BHH', 4, 2, 0)
    out += struct.pack('>BHH', 5, 2, 0)
    out += struct.pack('>BH', 6, 0)
    open(sys.argv[2], 'wb').write(out)


if __name__ == '__main__':
    main()
