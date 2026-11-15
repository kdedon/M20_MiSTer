# Synthetic SP0256 microcode for the bench: three allophones that use every
# load/delta opcode, SETMODE, JMP, JSR/RTS, PAUSE and interpolation.
# The bench's expected samples come from a C model of the same algorithm.
#   python3 sp0256_test_rom.py out.bin
import random, sys
random.seed(20261114)
# (opcode, mode & 6) -> data bits after the opcode
DF = {(2, 0): 37, (2, 2): 53, (2, 4): 43, (2, 6): 59, (3, 0): 61, (3, 2): 77, (3, 4): 79, (3, 6): 95, (4, 0): 71, (4, 2): 87, (4, 4): 89, (4, 6): 105, (5, 0): 21, (5, 2): 21, (5, 4): 24, (5, 6): 24, (6, 0): 18, (6, 2): 26, (6, 4): 21, (6, 6): 29, (7, 0): 14, (7, 2): 14, (7, 4): 14, (7, 6): 14, (8, 0): 112, (8, 2): 128, (8, 4): 112, (8, 6): 128, (9, 0): 42, (9, 2): 52, (9, 4): 52, (9, 6): 62, (10, 0): 29, (10, 2): 29, (10, 4): 32, (10, 6): 32, (11, 0): 24, (11, 2): 34, (11, 4): 28, (11, 6): 38, (12, 0): 39, (12, 2): 39, (12, 4): 42, (12, 6): 42, (15, 0): 0, (15, 2): 0, (15, 4): 0, (15, 6): 0}
rev = lambda v,n: int(format(v,'0%db'%n)[::-1],2)
class Bits:
    def __init__(s): s.bits=[]
    def put(s,v,n):
        for i in range(n): s.bits.append((v>>i)&1)
    def align(s):
        while len(s.bits)%8: s.bits.append(0)
rom = bytearray(2048)
def place(off, b):
    b.align()
    for i in range(0,len(b.bits),8):
        rom[off+i//8] = sum(b.bits[i+j]<<j for j in range(8))
def jmp(b, op, target):
    b.put(rev((target>>8)&0xF,4),4); b.put(op,4); b.put(rev(target&0xFF,8),8)
mode = 0
def ins(b, op, rep, fields=None):
    b.put(rep,4); b.put(op,4)
    n = DF[(op,mode)]
    if fields is None:
        b.put(random.getrandbits(n) if n else 0, n)
    else:
        for v,w in fields: b.put(v,w)
def setmode(b, m, msb=0):
    global mode
    b.put(((m&2)<<2)|(m&4)|msb,4); b.put(1,4); mode = m
def rts(b): b.put(0,4); b.put(0,4)
LOADALL,LOAD_2,SETMSB_3,LOAD_4,SETMSB_5,SETMSB_6,DELTA_9,SETMSB_A,LOAD_C,DELTA_D,LOAD_E,PAUSE = 8,4,12,2,10,6,9,5,3,11,7,15
# Entries
for n,t in enumerate((0x100,0x200,0x500)):
    e=Bits(); jmp(e,0xE,t); place(2*n,e)
# 0: voiced, delta, pause
b=Bits(); mode=0
co=[0x20,0xF0,0x18,0xF8,0x10,0xE8,0x08,0x00,0,0,0,0]
ins(b,LOADALL,3,[(0x47,8),(40,8)]+[(c,8) for c in co])
ins(b,DELTA_9,2,[(1,4),(3,5)]+[(random.getrandbits(w),w) for w in (3,3,3,3,3,3,3,4,4,4)])
ins(b,PAUSE,1); rts(b); place(0x100,b)
# 1: mode 01 with interpolation, JSR to noise, LOAD_2
b=Bits(); mode=0; setmode(b,2)
ins(b,LOADALL,4,[(0x46,8),(60,8)]+[(c,8) for c in co]+[(0x60,8),(0x40,8),(0x02,8),(0xFE,8)])
jmp(b,0xD,0x480); setmode(b,0); ins(b,LOAD_2,1); rts(b); place(0x200,b)
b=Bits(); mode=0; ins(b,LOAD_E,2,[(0x0B,6),(0,8)]); rts(b); place(0x480,b)
# 2: the rest, in every mode
b=Bits(); mode=0
for m in (0,2,4,6):
    if m: setmode(b,m)
    for op in (LOAD_4,SETMSB_A,DELTA_D,LOAD_C,SETMSB_3,SETMSB_5,SETMSB_6,LOAD_2,DELTA_9):
        ins(b,op,1)
setmode(b,0,1)          # repeat MSBs = 1: 17 repeats
ins(b,LOAD_E,1); rts(b); place(0x500,b)
open(sys.argv[1],'wb').write(rom)
