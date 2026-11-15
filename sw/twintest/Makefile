# TWINTEST, the RS-232 port test, as a PCOS codefile.
#   make          twintest.cmd from twintest.s (Commodore 900 toolchain assembler)
#   make clean
# twintest.cmd is kept in the repository, so building a disk needs no assembler.

TOOLCHAIN ?= $(HOME)/git/commodore-900-toolchain
Z8AS      ?= $(TOOLCHAIN)/host/build/as-z8001

twintest.cmd: twintest.s mkcmd.py
	$(Z8AS) -o twintest.o twintest.s
	python3 mkcmd.py twintest.o $@
	rm -f twintest.o

.PHONY: clean
clean:
	rm -f twintest.o
