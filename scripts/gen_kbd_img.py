#!/usr/bin/env python3
"""Keyboard map pictures for the docs, drawn from the tables in m20_kbd.sv.

  gen_kbd_img.py           write docs/img/kbd_*.svg
  gen_kbd_img.py --png     also render the PC keyboard and map pictures
                           to PNG at 2x (headless Firefox; shrunk with
                           Pillow if present)
  gen_kbd_img.py --check   fail if the RTL tables changed shape or an SVG is stale
"""
import argparse
import html
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RTL = os.path.join(ROOT, 'rtl', 'periph', 'm20_kbd.sv')
TOP = os.path.join(ROOT, 'M20.sv')
OUT = os.path.join(ROOT, 'docs', 'img')

# Entry counts of the parsed tables.  A change means the RTL map changed:
# review the pictures, then update these.
SHAPE = {'base': 71, 'positional': 10, 'english': 48, 'fixups': 19,
         'modifiers': 5, 'layouts': 12}

# Only these get a PNG.
PNGS = ('kbd_pc_map.svg', 'kbd_m20_map.svg') + tuple(
    'kbd_%s.svg' % i for i in ('us', 'uk', 'it', 'de', 'fr', 'es', 'pt', 'se', 'dk', 'no', 'chf', 'chd'))

FILE_ID = {'US': 'us', 'UK': 'uk', 'Italian': 'it', 'German': 'de',
           'French': 'fr', 'Spanish': 'es', 'Portuguese': 'pt',
           'Swedish/Finnish': 'se', 'Danish': 'dk', 'Norwegian': 'no',
           'Swiss French': 'chf', 'Swiss German': 'chd'}

# ------------------------------------------------------------ RTL parsing

def _hex(s):
    return int(s, 16)


def parse_rtl(text):
    r = {}
    r['lay'] = {n: int(v) for n, v in re.findall(
        r"localparam logic \[3:0\] (LAY_\w+)\s*=\s*4'd(\d+);", text)}
    r['nokey'] = _hex(re.search(r"NO_KEY\s*=\s*7'h(\w+);", text).group(1))

    # mod_hit bit -> name, from the "{LShift, ..., Command}" comment
    names = re.search(r"logic \[4:0\] mod_q;\s*//\s*\{([^}]*)\}", text).group(1)
    bits = [n.strip() for n in names.split(',')][::-1]
    group = {'Command': 'COMMAND', 'LCtrl': 'CTRL', 'RCtrl': 'CTRL',
             'LShift': 'SHIFT', 'RShift': 'SHIFT'}
    r['mods'] = {}
    for k, b in re.findall(r"9'h(\w{3}):\s*mod_hit = 5'b([01]{5});", text):
        r['mods'][_hex(k)] = group[bits[int(b, 2).bit_length() - 1]]

    # mods value -> name ("0x01 COMMAND, 0x02 CTRL, 0x04 RSHIFT, ...")
    line = re.search(r"//\s*(0x01 COMMAND[^\n]*)", text).group(1)
    mval = {int(v, 16): n.replace('RSHIFT', 'SHIFT').replace('LSHIFT', 'SHIFT')
            for v, n in re.findall(r"0x(\w\w) (\w+)", line)}
    r['off'] = {}
    for labels, v in re.findall(
            r"((?:4'h\w,?\s*)+):\s*mod_off = 8'h(\w\w);", text):
        for lab in re.findall(r"4'h(\w)", labels):
            name = mval.get(_hex(lab))
            if name:
                r['off'].setdefault(name, set()).add(_hex(v))
    assert all(len(s) == 1 for s in r['off'].values()), r['off']
    r['off'] = {n: s.pop() for n, s in r['off'].items()}

    start = re.search(r"map_hit\s*=\s*1'b1;", text).end()
    pos_i = text.index('if (positional) begin', start)
    end = text.index('always_comb', pos_i)
    ent = r"9'h(\w{3}):\s*map_code = 8'h(\w\w);"
    r['base'] = {_hex(k): _hex(v) for k, v in re.findall(ent, text[start:pos_i])}
    r['posmap'] = {_hex(k): _hex(v) for k, v in re.findall(ent, text[pos_i:end])}

    sel = re.search(r"unique case \(kbd_layout\)\s*([\w,\s]+):\s*positional = 1'b1;", text)
    r['positional'] = {r['lay'][n] for n in re.findall(r"LAY_\w+", sel.group(1))}
    eng = re.search(r"wire english = ([^;]+);", text).group(1)
    r['english'] = {r['lay'][n] for n in re.findall(r"LAY_\w+", eng)}
    r['uk'] = r['lay'][re.search(r"wire uk\s*=\s*kbd_layout == (LAY_\w+);", text).group(1)]

    en_s = text.index('en_hi  = 7\'h00;')
    fix_s = text.index('unique case ({kbd_layout, key})', en_s)
    fix_e = text.index('endcase', fix_s)
    r['en'] = {}
    for k, lo, hi in re.findall(
            r"9'h(\w{3}):\s*(?:begin\s*)?en_lo = ([^;]+);(?:\s*en_hi = ([^;]+);)?",
            text[en_s:fix_s]):
        r['en'][_hex(k)] = (lo.strip(), hi.strip() or None)
    r['fix'] = {}
    for labels, lo, hi in re.findall(
            r"((?:\{LAY_\w+,\s*9'h\w{3}\},?\s*)+):\s*begin en_lo = ([^;]+); en_hi = ([^;]+); end",
            text[fix_s:fix_e]):
        for lay, k in re.findall(r"\{(LAY_\w+),\s*9'h(\w{3})\}", labels):
            r['fix'][(r['lay'][lay], _hex(k))] = (lo.strip(), hi.strip())
    return r


def parse_layouts(text):
    """OSD layout list: [(name, national code)], from the top level."""
    blk = text[text.index('reg [3:0] kbd_layout;'):]
    blk = blk[:blk.index('endcase')]
    return [(n.strip(), int(v)) for v, n in re.findall(
        r"kbd_layout = 4'd(\d+);\s*//\s*([^\n]+)", blk)]


def expr(r, e, uk):
    """Value of an en_lo/en_hi expression such as uk ? 7'h4E : 7'h28."""
    m = re.fullmatch(r"uk \? 7'h(\w+) : 7'h(\w+)", e)
    if m:
        return _hex(m.group(1) if uk else m.group(2))
    if e == 'NO_KEY':
        return r['nokey']
    return _hex(re.fullmatch(r"7'h(\w+)", e).group(1))


def send(r, lay, key):
    """(plain, shifted) make code of a PS/2 key, 'none' if matched but
    silent, None if unmapped.  Mirrors the code mux in the RTL."""
    if key in r['mods']:
        return None
    en = None
    if lay in r['positional']:
        f = r['fix'].get((lay, key))
        if f:
            en = (expr(r, f[0], False), expr(r, f[1], False))
    elif lay in r['english'] and key in r['en']:
        lo, hi = r['en'][key]
        lo = expr(r, lo, lay == r['uk'])
        hi = expr(r, hi, lay == r['uk']) if hi else 0
        en = (lo, hi or lo + 0x30)
    if en:
        return 'none' if en[0] == r['nokey'] else en
    code = r['base'].get(key)
    if code is None:
        return None
    if lay in r['positional']:
        code = r['posmap'].get(key, code)
    return (code, (code + r['off']['SHIFT']) & 0xFF)

# --------------------------------------------------------------- key data

# M20 legends per national code (the SL number): what PCOS types for keys
# 01-2F plain and 31-5F shifted, from the PCOS kb.all tables with the
# national glyphs of font.all.
LEGENDS = {
    0: ('<abcdefghijkl,nopqrstuvzxywà£é"\'(_è^ç)-ì$mù*;:ò',
        '>ABCDEFGHIJKL?NOPQRSTUVZXYW0123456789°+=&M%§./!'),
    1: ("<abcdefghijklmnopqrstuvwxzy0123456789ß'ü+öä#,.-",
        '>ABCDEFGHIJKLMNOPQRSTUVWXZY=!"§$%&/()?`Ü*ÖÄ^;:_'),
    2: ('<qbcdefghijkl,noparstuvzxywà£é"\'(-è_ç)=^$mù`;:!',
        '>QBCDEFGHIJKL?NOPARSTUVZXYW0123456789°+¨*M%&./§'),
    3: ('\\abcdefghijklmnopqrstuvwxyz0123456789-^@[;:],./',
        '|ABCDEFGHIJKLMNOPQRSTUVWXYZ_!"£$%&\'()=‾`{+*}<>?'),
    4: ('\\abcdefghijklmnopqrstuvwxyz0123456789-^@[;:],./',
        '|ABCDEFGHIJKLMNOPQRSTUVWXYZ_!"#$%&\'()=‾`{+*}<>?'),
    5: ("<abcdefghijklmnopqrstuvwxyz0123456789'`ç+ñ°‾,.-",
        '>ABCDEFGHIJKLMNOPQRSTUVWXYZ=!"£$%&/()?^¿*Ñ¡§;:_'),
    6: ("<abcdefghijklmnopqrstuvwxyz0123456789'`õ+çã°,.-",
        '>ABCDEFGHIJKLMNOPQRSTUVWXYZ=!"#$%&/()?^Õ*ÇÃ§;:_'),
    7: ("<abcdefghijklmnopqrstuvwxyz0123456789+@å‾öä',.-",
        '>ABCDEFGHIJKLMNOPQRSTUVWXYZ=!"#¤%&/()?`Å^ÖÄ*;:_'),
    8: ("<abcdefghijklmnopqrstuvwxyz0123456789+´å¨æø',.-",
        '>ABCDEFGHIJKLMNOPQRSTUVWXYZ=!"£$%&/()?`Å^ÆØ*;:_'),
    11: ("<abcdefghijklmnopqrstuvwxyz0123456789+´å¨øæ',.-",
         '>ABCDEFGHIJKLMNOPQRSTUVWXYZ=!"£$%&/()?`Å^ØÆ*;:_'),
    13: ("<abcdefghijklmnopqrstuvwxzy0123456789'^è§éà$,.-",
         '>ABCDEFGHIJKLMNOPQRSTUVWXZY=+"*ç%&/()?`ü!öä£;:_'),
    14: ("<abcdefghijklmnopqrstuvwxzy0123456789'^ü§öä$,.-",
         '>ABCDEFGHIJKLMNOPQRSTUVWXZY=+"*ç%&/()?`è!éà£;:_'),
}

# M20 keys without a character legend, named as in the PCOS manual;
# the keypad is the same on every national keyboard.
M20_NAMES = {0x00: 'RESET', 0xC0: 'SP', 0xC1: 'CR', 0xC2: 'S1', 0xC3: 'S2',
             0xC4: '.', 0xC5: '0', 0xC6: '00', 0xD0: '+', 0xD1: '-',
             0xD2: '*', 0xD3: '/'}
M20_NAMES.update({0xC7 + i: str(i + 1) for i in range(9)})

# M20 keyboard: (key number or modifier name, x, y, width), in key pitches.
# Row and column positions follow the raw key code figure of the manual.
M20_ROWS = [
    (0, 0.0, [0x00, 0x1D, 0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x1C, 0x26, 0x27]),
    (1, 1.5, [0x12, 0x18, 0x06, 0x13, 0x15, 0x1A, 0x16, 0x0A, 0x10, 0x11, 0x28, 0x29]),
    (2, 1.75, [0x02, 0x14, 0x05, 0x07, 0x08, 0x09, 0x0B, 0x0C, 0x0D, 0x2A, 0x2B, 0x2C]),
    (3, 1.25, [0x01, 0x1B, 0x19, 0x04, 0x17, 0x03, 0x0F, 0x0E, 0x2D, 0x2E, 0x2F]),
]
M20_PAD = [[0xCD, 0xCE, 0xCF, 0xD0], [0xCA, 0xCB, 0xCC, 0xD1],
           [0xC7, 0xC8, 0xC9, 0xD2], [0xC4, 0xC5, 0xC6, 0xD3]]


def m20_keys():
    keys = []
    for y, x0, codes in M20_ROWS:
        keys += [dict(id=c, x=x0 + i, y=y, w=1) for i, c in enumerate(codes)]
    keys += [dict(id=0xC3, x=13, y=0, w=2), dict(id='COMMAND', x=0, y=1, w=1.5),
             dict(id=0xC2, x=13.5, y=1, w=1.5), dict(id='CTRL', x=0.75, y=2, w=1),
             dict(id='SHIFT', x=0, y=3, w=1.25), dict(id='SHIFT', x=12.25, y=3, w=1.1),
             dict(id=0xC1, x=13.75, y=2, w=1.25, low=(13.5, 1.5)),
             dict(id=0xC0, x=3.25, y=4, w=8)]
    for row, codes in enumerate(M20_PAD):
        keys += [dict(id=c, x=15.1 + i, y=row, w=1) for i, c in enumerate(codes)]
    return keys


# PC 105-key ISO keyboard, or 104-key ANSI with ansi set: (name, PS/2 set 2
# code, 0x100 = E0 prefix, None = never mapped), positions in key pitches.
# The ANSI \ above Enter has the same code as the ISO key left of Enter.
def pc_keys(ansi=False):
    keys = []

    def row(y, x, items):
        for it in items:
            name, code, w = (it + (1,))[:3] if len(it) < 3 else it
            if name:
                keys.append(dict(name=name, code=code, x=x, y=y, w=w))
            x += w
    row(0, 0, [('Esc', 0x76)])
    row(0, 2, [('F%d' % (i + 1), c) for i, c in enumerate([0x05, 0x06, 0x04, 0x0C])])
    row(0, 6.5, [('F%d' % (i + 5), c) for i, c in enumerate([0x03, 0x0B, 0x83, 0x0A])])
    row(0, 11, [('F%d' % (i + 9), c) for i, c in enumerate([0x01, 0x09, 0x78, 0x07])])
    row(0, 15.25, [('PrtSc', None), ('ScrLk', 0x7E), ('Pause', None)])
    row(1.5, 0, [('`', 0x0E)] + [(str((i + 1) % 10), c) for i, c in enumerate(
        [0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45])]
        + [('-', 0x4E), ('=', 0x55), ('Bksp', 0x66, 2)])
    row(2.5, 0, [('Tab', 0x0D, 1.5)] + [(c, k) for c, k in zip(
        'QWERTYUIOP', [0x15, 0x1D, 0x24, 0x2D, 0x2C, 0x35, 0x3C, 0x43, 0x44, 0x4D])]
        + [('[', 0x54), (']', 0x5B)])
    row(3.5, 0, [('Caps', 0x58, 1.75)] + [(c, k) for c, k in zip(
        'ASDFGHJKL', [0x1C, 0x1B, 0x23, 0x2B, 0x34, 0x33, 0x3B, 0x42, 0x4B])]
        + [(';', 0x4C), ("'", 0x52)] + ([('Enter', 0x5A, 2.25)] if ansi else [('\\', 0x5D)]))
    if ansi:
        row(2.5, 13.5, [('\\', 0x5D, 1.5)])
    else:
        keys.append(dict(name='Enter', code=0x5A, x=13.5, y=2.5, w=1.5, low=(13.75, 1.25)))
    left = [('Shift', 0x12, 2.25)] if ansi else [('Shift', 0x12, 1.25), ('<>', 0x61)]
    row(4.5, 0, left + [(c, k) for c, k in zip(
        'ZXCVBNM', [0x1A, 0x22, 0x21, 0x2A, 0x32, 0x31, 0x3A])]
        + [(',', 0x41), ('.', 0x49), ('/', 0x4A), ('Shift', 0x59, 2.75)])
    row(5.5, 0, [('Ctrl', 0x14, 1.25), ('Win', 0x11F, 1.25), ('Alt', 0x11, 1.25),
                 ('Space', 0x29, 6.25), ('Alt' if ansi else 'AltGr', 0x111, 1.25), ('Win', 0x127, 1.25),
                 ('Menu', 0x12F, 1.25), ('Ctrl', 0x114, 1.25)])
    row(1.5, 15.25, [('Ins', 0x170), ('Home', 0x16C), ('PgUp', 0x17D)])
    row(2.5, 15.25, [('Del', 0x171), ('End', 0x169), ('PgDn', 0x17A)])
    row(4.5, 16.25, [('\u2191', 0x175)])
    row(5.5, 15.25, [('\u2190', 0x16B), ('\u2193', 0x172), ('\u2192', 0x174)])
    row(1.5, 18.5, [('Num', 0x77), ('KP /', 0x14A), ('KP *', 0x7C), ('KP -', 0x7B)])
    row(2.5, 18.5, [('KP 7', 0x6C), ('KP 8', 0x75), ('KP 9', 0x7D)])
    row(3.5, 18.5, [('KP 4', 0x6B), ('KP 5', 0x73), ('KP 6', 0x74)])
    row(4.5, 18.5, [('KP 1', 0x69), ('KP 2', 0x72), ('KP 3', 0x7A)])
    row(5.5, 18.5, [('KP 0', 0x70, 2), ('KP .', 0x71)])
    keys.append(dict(name='KP +', code=0x79, x=21.5, y=2.5, w=1, h=2))
    keys.append(dict(name='KP Ent', code=0x15A, x=21.5, y=4.5, w=1, h=2))
    return keys

# -------------------------------------------------------------- drawing

FONT = 'DejaVu Sans, Verdana, Arial, sans-serif'
GAP = 0.17                      # space between key caps, in key pitches
C_KEY, C_MOD, C_FN, C_OFF = '#fbfbf8', '#dde8f6', '#fbefc8', '#d4d4d4'
C_NAT, C_BAD, C_GREY = '#1f5fbf', '#c0392b', '#777'


def text_w(s, size):
    """Rough DejaVu Sans advance width, erring wide."""
    w = 0
    for c in s:
        if c in "il.,;:'!|`´¨I":
            w += 0.36
        elif c in 'MWmw@%&ÆæŒœ':
            w += 1.0
        elif c.isupper():
            w += 0.8
        else:
            w += 0.64
    return w * size


def fit(s, maxw, size):
    return min(size, size * maxw / max(text_w(s, size), 1e-6))


class Svg:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.out = []

    def add(self, s):
        self.out.append(s)

    def text(self, x, y, s, size, fill='#222', anchor='middle', weight='normal'):
        self.add('<text x="%.1f" y="%.1f" font-size="%.1f" fill="%s" '
                 'text-anchor="%s" font-weight="%s">%s</text>'
                 % (x, y, size, fill, anchor, weight, html.escape(s)))

    def done(self):
        return ('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" '
                'viewBox="0 0 %d %d" font-family="%s">\n'
                '<rect width="100%%" height="100%%" fill="#ffffff"/>\n%s\n</svg>\n'
                % (self.w, self.h, self.w, self.h, FONT, '\n'.join(self.out)))


def draw_key(svg, k, u, ox, oy, fill, corner='', lines=(), sub='', low_corner=False):
    """One key cap.  lines: [(text, colour)] stacked in the middle;
    corner: small grey label top left (bottom right with low_corner);
    sub: small blue line at the bottom."""
    g = GAP / 2
    x, y, w, h = k['x'], k['y'], k['w'], k.get('h', 1)
    if 'low' in k:                       # L-shaped Enter / Return over two rows
        lx, lw = k['low']
        r = x + w
        if lx > x:
            pts = [(x + g, y + g), (r - g, y + g), (r - g, y + 2 - g), (lx + g, y + 2 - g),
                   (lx + g, y + 1 - g), (x + g, y + 1 - g)]
        else:
            pts = [(x + g, y + g), (r - g, y + g), (r - g, y + 2 - g), (lx + g, y + 2 - g),
                   (lx + g, y + 1 + g), (x + g, y + 1 + g)]
        svg.add('<polygon points="%s" fill="%s" stroke="#888" stroke-width="1" '
                'stroke-linejoin="round"/>' % (' '.join(
                    '%.1f,%.1f' % (ox + px * u, oy + py * u) for px, py in pts), fill))
        x0, h = max(x, lx), 2
        w = r - x0
    else:
        x0 = x
        svg.add('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" rx="%.1f" '
                'fill="%s" stroke="#888" stroke-width="1"/>'
                % (ox + (x + g) * u, oy + (y + g) * u, (w - GAP) * u, (h - GAP) * u,
                   0.09 * u, fill))
    cx = ox + (x0 + w / 2) * u
    inner = (w - GAP) * u - 0.12 * u
    top = oy + (y + g) * u
    if corner and low_corner:
        cs = fit(corner, inner, 0.19 * u)
        svg.text(ox + (x0 + w - g) * u - 0.07 * u, top + (h - GAP) * u - 0.07 * u,
                 corner, cs, C_GREY, 'end')
    elif corner:
        cs = fit(corner, inner, 0.19 * u)
        svg.text(ox + (x + g) * u + 0.07 * u, top + cs + 0.04 * u, corner, cs,
                 C_GREY, 'start')
    if sub:
        ss = fit(sub, inner, 0.19 * u)
        svg.text(cx, top + (h - GAP) * u - 0.07 * u, sub, ss, C_NAT)
    if lines:
        # Free band between the corner label and the sub line.
        # A one-character corner leaves room for a two-line legend
        # beside it, as on a real keycap.
        tight = low_corner or len(lines) > 1 and len(corner) <= 1 and not sub
        b0 = top + (0.27 * u if corner and not tight else 0.06 * u)
        b1 = top + (h - GAP) * u - (0.27 * u if sub else 0.06 * u)
        size = min((b1 - b0) / len(lines) * (1.0 if tight else 0.92), 0.42 * u)
        size = min([size] + [fit(t, inner - (0.3 * u if tight else 0), size)
                             for t, _ in lines])
        step = (b1 - b0) / len(lines)
        if tight:
            cx += -0.1 * u if low_corner else 0.1 * u
        for i, (t, col) in enumerate(lines):
            svg.text(cx, b0 + step * (i + 0.5) + size * 0.36, t, size, col, weight='bold')


def strip(svg, x, y, lines, size=13):
    for i, s in enumerate(lines):
        svg.text(x, y + i * size * 1.45, s, size, '#333', 'start')
    return y + len(lines) * size * 1.45


def canvas(width_u, height_u, u, nstrip):
    m = 16
    w = int(width_u * u + 2 * m)
    h = int(height_u * u + 2 * m + 34 + nstrip * 13 * 1.45 + 8)
    return Svg(w, h), m, m + 34

# ---------------------------------------------------------- the pictures

def hexcode(c):
    """M20 key number; shifted codes as e.g. ⇧2C."""
    return ('\u21e7%02X' % (c - 0x30)) if 0x30 <= c < 0x60 else '%02X' % c


def legend(lay, c):
    if c in M20_NAMES:
        return M20_NAMES[c]
    if 0x01 <= c < 0x30:
        return LEGENDS[lay][0][c - 1]
    if 0x31 <= c < 0x60:
        return LEGENDS[lay][1][c - 0x31]
    return M20_NAMES.get(c - 0x30, '?')


def pc_map(r):
    """PC keyboard with the M20 key number each key sends."""
    u = 56
    nat = sorted(r['positional'])
    lines = [
        'Big: M20 key number (row*8+column, the PCOS raw key code), on the Italian layout. '
        'Grey: PC key (US name). Grey keys send nothing.',
        'Blue: key number on the national layouts where it differs; * = differs by layout, '
        'see the layout pictures. US and UK send whatever gives the PC legend.',
        'Modifiers are not sent: COMMAND (Tab) adds %02Xh, CTRL (Ctrl) %02Xh, SHIFT (Shift) %02Xh '
        'to the key number; two or more together add nothing.'
        % (r['off']['COMMAND'], r['off']['CTRL'], r['off']['SHIFT']),
        'Esc is RESET; Ctrl+Esc is CTRL+RESET, the PCOS logical reset. '
        'F1 is S1, F2 is S2. Keys pressed while the OSD is open send nothing.',
    ]
    svg, ox, oy = canvas(22.5, 6.5, u, len(lines))
    svg.text(ox, 28, 'PC keyboard: the M20 key each key sends', 18, '#222', 'start', 'bold')
    for k in pc_keys():
        code = k['code']
        if code in r['mods']:
            draw_key(svg, k, u, ox, oy, C_MOD, k['name'], [(r['mods'][code], '#222')])
            continue
        it = send(r, 0, code)
        if not it:
            draw_key(svg, k, u, ox, oy, C_OFF, k['name'])
            continue
        c = it[0]
        big = M20_NAMES[c] if c in M20_NAMES else hexcode(c)
        alts = {send(r, lay, code) for lay in nat}
        alts = {a[0] if isinstance(a, tuple) else a for a in alts}
        sub = ''
        if len(alts) > 1:
            sub = '*'
        elif alts != {c}:
            a = alts.pop()
            sub = M20_NAMES.get(a, hexcode(a)) if a != 'none' else '-'
        fill = C_FN if c in (0x00, 0xC2, 0xC3) else C_KEY
        draw_key(svg, k, u, ox, oy, fill, k['name'], [(big, '#222')], sub)
    strip(svg, ox, oy + 6.5 * u + 22, lines)
    return svg.done()


def m20_map(r):
    """M20 keyboard with the PC key that sends each key."""
    u = 60
    names = {}
    for k in pc_keys():
        if k['code'] is not None:
            names.setdefault(k['code'], k['name'])
    nat = sorted(r['positional'])

    def senders(lay):
        out = {}
        for code, n in sorted(names.items()):
            s = send(r, lay, code)
            if isinstance(s, tuple):
                out.setdefault(s[0], []).append(n)
        return out
    it = senders(0)
    na = [senders(lay) for lay in nat]
    mods = {}
    for code, m in r['mods'].items():
        mods.setdefault(m, [])
        if names[code] not in mods[m]:
            mods[m].append(names[code])
    lines = [
        'Big: PC key that sends the M20 key on the Italian layout. Grey: M20 key number.',
        'Blue: PC key on the national layouts where it differs; * = differs by layout. '
        'US and UK follow the PC legends, see the layout pictures.',
        'Key positions and numbers: PCOS System Programmer\'s Guide, Fig. 12-2 "Raw Key Codes".',
    ]
    svg, ox, oy = canvas(19.1, 5, u, len(lines))
    svg.text(ox, 28, 'M20 keyboard: the PC key that sends each key', 18, '#222', 'start', 'bold')
    for k in m20_keys():
        c = k['id']
        if isinstance(c, str):
            draw_key(svg, k, u, ox, oy, C_MOD, c, [(' '.join(mods[c]), '#222')])
            continue
        mine = it.get(c, [])
        theirs = {tuple(s.get(c, [])) for s in na}
        sub = ''
        if len(theirs) > 1:
            sub = '*'
        elif theirs != {tuple(mine)}:
            sub = ' '.join(theirs.pop()) or '-'
        corner = M20_NAMES[c] + ' ' + hexcode(c) if c in M20_NAMES else hexcode(c)
        fill = C_FN if c in (0x00, 0xC2, 0xC3) else C_KEY
        draw_key(svg, k, u, ox, oy, fill, corner, [(' '.join(mine), '#222')], sub)
    strip(svg, ox, oy + 5 * u + 22, lines)
    return svg.done()


def caps(lo, hi):
    """Keycap legends: a letter shows its capital only."""
    if lo.isalpha() and hi == lo.upper() and lo != hi:
        return [(hi, '#222')]
    return [(hi, '#222'), (lo, '#222')]


def reachable(r, lay):
    got = set()
    for k in pc_keys():
        s = send(r, lay, k['code'])
        if isinstance(s, tuple):
            got.update(s)
    return got


# National PC keyboards: legends per key, rows from the key left of 1 to
# the one left of Backspace, Q to the key left of Enter, A to the key
# left of Enter (ISO), and the key right of left Shift to /.  ANSI moves
# the key left of Enter to the end of the Q row and has no key right of
# left Shift.  One letter stands for its capital; two characters are the
# unshifted and shifted legends.
PC_ROWS = ([0x0E, 0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45, 0x4E, 0x55],
           [0x15, 0x1D, 0x24, 0x2D, 0x2C, 0x35, 0x3C, 0x43, 0x44, 0x4D, 0x54, 0x5B],
           [0x1C, 0x1B, 0x23, 0x2B, 0x34, 0x33, 0x3B, 0x42, 0x4B, 0x4C, 0x52, 0x5D],
           [0x61, 0x1A, 0x22, 0x21, 0x2A, 0x32, 0x31, 0x3A, 0x41, 0x49, 0x4A])
PC_ROWS_ANSI = (PC_ROWS[0], PC_ROWS[1] + [0x5D], PC_ROWS[2][:-1], PC_ROWS[3][1:])
_NUM = '1! 2" 3# 4¤ 5% 6& 7/ 8( 9) 0= +? '
_NORDIC = ('q w e r t y u i o p å ¨^ / a s d f g h j k l %s %s \'* / '
           '<> z x c v b n m ,; .: -_')
PC_LEGENDS = {
    'us': '`~ 1! 2@ 3# 4$ 5% 6^ 7& 8* 9( 0) -_ =+ / q w e r t y u i o p [{ ]} \\| / '
          'a s d f g h j k l ;: \'" / z x c v b n m ,< .> /?',
    'uk': '`¬ 1! 2" 3£ 4$ 5% 6^ 7& 8* 9( 0) -_ =+ / q w e r t y u i o p [{ ]} / '
          'a s d f g h j k l ;: \'@ #~ / \\| z x c v b n m ,< .> /?',
    'it': '\\| 1! 2" 3£ 4$ 5% 6& 7/ 8( 9) 0= \'? ì^ / q w e r t y u i o p èé +* / '
          'a s d f g h j k l òç à° ù§ / <> z x c v b n m ,; .: -_',
    'de': '^° 1! 2" 3§ 4$ 5% 6& 7/ 8( 9) 0= ß? ´` / q w e r t z u i o p ü +* / '
          'a s d f g h j k l ö ä #\' / <> y x c v b n m ,; .: -_',
    'fr': '² &1 é2 "3 \'4 (5 -6 è7 _8 ç9 à0 )° =+ / a z e r t y u i o p ^¨ $£ / '
          'q s d f g h j k l m ù% *µ / <> w x c v b n ,? ;. :/ !§',
    'es': 'ºª 1! 2" 3· 4$ 5% 6& 7/ 8( 9) 0= \'? ¡¿ / q w e r t y u i o p `^ +* / '
          'a s d f g h j k l ñ ´¨ ç / <> z x c v b n m ,; .: -_',
    'pt': '\\| 1! 2" 3# 4$ 5% 6& 7/ 8( 9) 0= \'? «» / q w e r t y u i o p +* ´` / '
          'a s d f g h j k l ç ºª ~^ / <> z x c v b n m ,; .: -_',
    'se': '§½ ' + _NUM + '´` / ' + _NORDIC % ('ö', 'ä'),
    'dk': '½§ ' + _NUM + '´` / ' + _NORDIC % ('æ', 'ø'),
    'no': '|§ ' + _NUM + '\\` / ' + _NORDIC % ('ø', 'æ'),
    'chd': '§° 1+ 2" 3* 4ç 5% 6& 7/ 8( 9) 0= \'? ^` / q w e r t z u i o p üè ¨! / '
           'a s d f g h j k l öé äà $£ / <> y x c v b n m ,; .: -_',
    'chf': '§° 1+ 2" 3* 4ç 5% 6& 7/ 8( 9) 0= \'? ^` / q w e r t z u i o p èü ¨! / '
           'a s d f g h j k l éö àä $£ / <> y x c v b n m ,; .: -_',
}


def pc_legends(fid):
    """PS/2 code -> keycap legends of a national PC keyboard."""
    out = {}
    rows = PC_ROWS_ANSI if fid == 'us' else PC_ROWS
    for codes, toks in zip(rows, PC_LEGENDS[fid].split(' / ')):
        toks = toks.split()
        assert len(toks) == len(codes), (fid, toks)
        for c, t in zip(codes, toks):
            out[c] = (t.upper(),) if len(t) == 1 and t.isalpha() else tuple(t)
    return out


def pc_kbd(r, name, lay, fid):
    """The country's PC keyboard with the M20 legend each key gives."""
    u = 56
    ansi = fid == 'us'
    pcl = pc_legends(fid)
    lines = [
        'Big: the M20 key legend each PC key gives (top: with Shift). '
        'Grey: PC key, where its legend differs.',
        'Hatched keys send nothing. Tab is COMMAND, held like Shift. '
        'Ctrl+Esc is CTRL+RESET, the PCOS logical reset.',
    ]
    svg, ox, oy = canvas(22.5, 6.5, u, len(lines))
    svg.add('<defs><pattern id="off" width="8" height="8" patternUnits="userSpaceOnUse" '
            'patternTransform="rotate(45)"><rect width="8" height="8" fill="%s"/>'
            '<line x1="0" y1="0" x2="0" y2="8" stroke="#c4c4c4" stroke-width="3"/>'
            '</pattern></defs>' % C_OFF)
    svg.text(ox, 28, 'PC keyboard on the M20, %s layout (SL %d)' % (name, lay),
             18, '#222', 'start', 'bold')
    for k in pc_keys(ansi=ansi):
        code, name = k['code'], k['name']
        if code in r['mods']:
            m = r['mods'][code]
            draw_key(svg, k, u, ox, oy, C_MOD, '' if name.upper() == m else name,
                     [(m, '#222')])
            continue
        pc = pcl.get(code, (name,))
        s = send(r, lay, code)
        if not isinstance(s, tuple):
            draw_key(svg, k, u, ox, oy, 'url(#off)', ' '.join(pc))
            continue
        lo, hi = s
        # The PC legend is shown only where the M20 types something else.
        if lo in M20_NAMES:
            fill = C_FN if lo in (0x00, 0xC2, 0xC3) else C_KEY
            draw_key(svg, k, u, ox, oy, fill, ' '.join(pc), [(M20_NAMES[lo], '#222')])
        else:
            cap = caps(legend(lay, lo), legend(lay, hi))
            # Compared unshifted first; a one-legend PC key only unshifted.
            got = tuple(t for t, _ in reversed(cap))
            corner = '' if pc == got[:len(pc)] else ' '.join(pc)
            draw_key(svg, k, u, ox, oy, C_KEY, corner, cap)
    strip(svg, ox, oy + 6.5 * u + 22, lines)
    return svg.done()


def m20_layout(r, name, lay):
    u = 60
    got = reachable(r, lay)
    lines = [
        'M20 keyboard with SL %d: big, what PCOS types (top: with Shift); grey, key number.' % lay,
        'Red: no PC key types it on this layout. Legends: PCOS kb.all table %d and font.all.' % lay,
    ]
    svg, ox, oy = canvas(19.1, 5, u, len(lines))
    svg.text(ox, 28, 'M20 keyboard, %s (SL %d)' % (name, lay), 18, '#222', 'start', 'bold')
    for k in m20_keys():
        c = k['id']
        if isinstance(c, str):
            draw_key(svg, k, u, ox, oy, C_MOD, '', [(c, '#222')])
            continue
        if c in M20_NAMES:
            fill = C_FN if c in (0x00, 0xC2, 0xC3) else C_KEY
            draw_key(svg, k, u, ox, oy, fill, hexcode(c), [(M20_NAMES[c], '#222')])
            continue
        lines_k = caps(legend(lay, c), legend(lay, c + 0x30))
        if len(lines_k) == 1:
            ok = c in got or c + 0x30 in got
            lines_k = [(lines_k[0][0], '#222' if ok else C_BAD)]
        else:
            lines_k = [(lines_k[0][0], '#222' if c + 0x30 in got else C_BAD),
                       (lines_k[1][0], '#222' if c in got else C_BAD)]
        draw_key(svg, k, u, ox, oy, C_KEY, hexcode(c), lines_k, low_corner=True)
    strip(svg, ox, oy + 5 * u + 22, lines)
    return svg.done()

# ------------------------------------------------------------------ main

def shape_errors(r, layouts):
    got = {'base': len(r['base']), 'positional': len(r['posmap']),
           'english': len(r['en']), 'fixups': len(r['fix']),
           'modifiers': len(r['mods']), 'layouts': len(layouts)}
    err = ['%s: %d entries, expected %d' % (n, got[n], SHAPE[n])
           for n in SHAPE if got[n] != SHAPE[n]]
    pcodes = {k['code'] for k in pc_keys()}
    used = set(r['base']) | set(r['posmap']) | set(r['en']) | set(r['mods']) \
        | {k for _, k in r['fix']}
    err += ['PS/2 code %03X has no key in the picture' % c for c in sorted(used - pcodes)]
    m20 = {k['id'] for k in m20_keys() if isinstance(k['id'], int)}
    codes = set(r['base'].values()) | set(r['posmap'].values())
    err += ['M20 key %02X has no key in the picture' % c for c in sorted(codes - m20)]
    for name, lay in layouts:
        if name not in FILE_ID:
            err.append('layout %r has no file name' % name)
        if lay not in LEGENDS:
            err.append('layout %r (SL %d) has no legends' % (name, lay))
    return err


def pictures(r, layouts):
    out = {'kbd_pc_map.svg': pc_map(r), 'kbd_m20_map.svg': m20_map(r)}
    for name, lay in layouts:
        out['kbd_%s.svg' % FILE_ID[name]] = pc_kbd(r, name, lay, FILE_ID[name])
        out['kbd_m20_%s.svg' % FILE_ID[name]] = m20_layout(r, name, lay)
    return out


def shrink(png):
    """Flat colours survive a 32-colour palette at a quarter of the size."""
    try:
        from PIL import Image
    except ImportError:
        return
    im = Image.open(png).convert('RGB')
    im.quantize(colors=32, method=Image.Quantize.MEDIANCUT,
                dither=Image.Dither.NONE).save(png, optimize=True)


def render_png(svgs):
    """PNG at twice the SVG size: the page scales the vector image up."""
    ff = shutil.which('firefox')
    if not ff:
        sys.exit('firefox not found: SVGs written, no PNGs')
    # Under the home directory: a confined Firefox cannot see /tmp.
    tmp = tempfile.mkdtemp(prefix='kbdimg-', dir=os.path.expanduser('~'))
    prof = os.path.join(tmp, 'profile')
    os.makedirs(prof)
    try:
        for name in PNGS:
            body = svgs[name]
            w, h = map(int, re.search(r'width="(\d+)" height="(\d+)"', body).groups())
            page = os.path.join(tmp, 'page.html')
            with open(page, 'w') as f:
                f.write('<html><body style="margin:0"><img src="file://%s" width="%d">'
                        '</body></html>' % (os.path.join(OUT, name), 2 * w))
            png = os.path.join(OUT, name[:-4] + '.png')
            subprocess.run([ff, '--headless', '--no-remote', '--profile', prof,
                            '--screenshot', png, '--window-size=%d,%d' % (2 * w, 2 * h),
                            'file://' + page], check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            shrink(png)
    finally:
        shutil.rmtree(tmp)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('--check', action='store_true')
    ap.add_argument('--png', action='store_true')
    a = ap.parse_args()
    with open(RTL, encoding='utf-8') as f:
        r = parse_rtl(f.read())
    with open(TOP, encoding='utf-8') as f:
        layouts = parse_layouts(f.read())
    err = shape_errors(r, layouts)
    if err:
        sys.exit('keyboard tables changed shape:\n  ' + '\n  '.join(err))
    svgs = pictures(r, layouts)
    if a.check:
        stale = []
        for name, body in svgs.items():
            p = os.path.join(OUT, name)
            if not os.path.exists(p) or open(p, encoding='utf-8').read() != body:
                stale.append(name)
        if stale:
            sys.exit('stale pictures, run scripts/gen_kbd_img.py --png: ' + ' '.join(stale))
        print('keyboard pictures up to date')
        return
    os.makedirs(OUT, exist_ok=True)
    for name, body in svgs.items():
        with open(os.path.join(OUT, name), 'w', encoding='utf-8') as f:
            f.write(body)
    if a.png:
        render_png(svgs)
    print('wrote %d pictures to %s' % (len(svgs), os.path.relpath(OUT, ROOT)))


if __name__ == '__main__':
    main()
