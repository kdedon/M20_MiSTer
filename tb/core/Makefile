# Whole-machine bench: m20_core + sdram_lat + disk_stream + hps_io block
# server, boot ROM to PCOS.  Frames in out/ (PPM, last frame also PNG).
#
#   make                 boot ROM 1.0, config code 5, ZA 1, type KEYS at the prompt
#   make ROM=2.0f ZA=0 OBJ=obj_20f OUT=out_20f   another boot ROM
#                        ROM 2.x reads port 0x21 D4:D3 as the drive type; D4 (SPARE1)
#                        is 1 (+spare1=0 via RUNARGS for types 0/1), so ZA=1 selects
#                        80-track drives (double step on a 35-track image)
#   make KEYS=           boot only (ends when the disk has been quiet)
#   make RUNARGS=...     extra plusargs (+maxclk=n +pctrace=n +pcto=n +iolog=n +hd=file)
#   make IMG_SRC=...     another 286,720-byte PCOS image with track 0
#                        (ROM 2.x needs PCOS 2.x: PCOS 1.x calls ROM 1.0 routines)
#   make BOOT_ROM=f.bin ROM=x   a boot.rom file (8 or 16 KB) instead of a dump build
#   make ROM=2.0f ZA=0 KEYS= IMG_SRC=.../pcos20f.img RUNARGS='+hd=<9,123,840 zero bytes> +guard=hd0'
#                        disk swap guard: eject at the ROM's first hard disk Read (5.3 s
#                        machine time, about 30 min); +guard=hd1, +guardoff: no halt
#   make CARDS=1         IEEE-488 and twin RS-232 cards fitted
#   make CFG=6 ROM=2.0f ZA=0 OBJ=obj_20f IMG_SRC=<PCOS 4.1a disk with ieee.sav> \
#        RUNARGS='+ieee +ieeelog +layout=4 +gpibdev=5 +gpiblate +keysfile=f'
#                        the IEEE-488 driver from BASIC (ISET, PRINT@, INPUT@,
#                        POLL), a device at address 5 plugged in at '|' in f
#   make T0_SRC=...      take track 0 (first 4096 B) from this image
#   make APB=1 APBKEYS=y IMG_SRC=.../msdos2_0.img ROM=2.0f ZA=0 ...
#                        APB 1086 card fitted (apb.rom built by make_apb_rom.sh;
#                        UCODE=<file> for a local microcode copy), APBKEYS typed
#                        at the "Select Alternate CPU" prompt
#   make twintest        TWINTEST (sw/twintest) on the core without PCOS: a ROM stub
#                        (twinrom.s, mktwinrom.py) gives it the console on port 0x51;
#                        twin card fitted, banners and echoes on M, A, B checked
#   make twintest TWPCOS=1   the same, the serial devices first left as ROM 2.0f and
#                        PCOS leave them and part-programmed (twinpre.s)
#   make clean
# A run takes about 45 min (PCOS prompt at 17 s machine time).
# The image is copied and the boot ROM built into obj_dir (the bench writes the image).
# The binary runs from the repository root, where m20_prom.hex is found.

VERILATOR ?= verilator
ROOT      := ../..
include $(ROOT)/mk/bus.mk
include $(ROOT)/mk/video.mk
include $(ROOT)/mk/periph.mk
include $(ROOT)/mk/fdc.mk
include $(ROOT)/mk/hdc.mk
include $(ROOT)/mk/exp.mk
include $(ROOT)/mk/apb.mk

IMG_SRC ?= $(HOME)/git/olivetti_m20/reference/software/os/pcos102.img
ROM     ?= 1.0
KEYS    ?= vl
CFG     ?= 5
ZA      ?= 1
OUT     ?= out
OBJ     ?= obj_dir
HERE    := tb/core
APB     ?=
APBKEYS ?= y

SRCS := $(BUS_SRCS) $(VIDEO_SRCS) $(PERIPH_SRCS) $(FDC_SRCS) $(HDC_SRCS) $(EXP_SRCS) $(HOST_SRCS) $(APB_SRCS) $(ROOT)/rtl/m20_core.sv \
        ../bus/sdram_lat.sv tb_core.sv
CSRCS := ../fdc/img_io.cpp fb_io.cpp
VFLAGS := --binary --timing --timescale 1ps/1ps -O3 -j 2 --top-module tb_core \
          --x-initial unique --x-assign unique -Wno-fatal -Wno-lint -Wno-style \
          $(PERIPH_VFLAGS) -CFLAGS -O2
RUNFL := +verilator+rand+reset+2 +verilator+seed+5
ROM_LABELS := $(if $(filter 1.0 1.0bc,$(ROM)),,+rom20)
BOOT_ROM ?= $(OBJ)/boot$(ROM).rom
CARD_ARGS := $(if $(CARDS),+ieee +twin)
APB_ARGS   := $(if $(APB),+apb=$(HERE)/$(OBJ)/apb.rom +apbkeys=$(APBKEYS),)

.PHONY: all run twintest clean

all: run

$(OBJ)/Vtb_core: $(SRCS) $(CSRCS) $(PERIPH_HDRS)
	@mkdir -p $(OBJ)
	$(VERILATOR) $(VFLAGS) --Mdir $(OBJ) $(SRCS) $(CSRCS) > $(OBJ)/build.log 2>&1 || (tail -40 $(OBJ)/build.log; false)

$(OBJ)/boot$(ROM).rom: $(ROOT)/scripts/make_boot_rom.sh
	@mkdir -p $(OBJ)
	$(ROOT)/scripts/make_boot_rom.sh $(ROM) $@

$(OBJ)/apb.rom: $(ROOT)/scripts/make_apb_rom.sh
	@mkdir -p $(OBJ)
	$(ROOT)/scripts/make_apb_rom.sh $@

run: $(OBJ)/Vtb_core $(BOOT_ROM) $(if $(APB),$(OBJ)/apb.rom)
	@mkdir -p $(OUT)
	rm -f $(OUT)/*.ppm $(OUT)/*.png
	cp $(IMG_SRC) $(OBJ)/m20_boot$(ROM).img
	chmod u+w $(OBJ)/m20_boot$(ROM).img
	$(if $(T0_SRC),dd if=$(T0_SRC) of=$(OBJ)/m20_boot$(ROM).img bs=4096 count=1 conv=notrunc status=none)
	cd $(ROOT) && stdbuf -oL $(HERE)/$(OBJ)/Vtb_core $(RUNFL) +cfg=$(CFG) +za=$(ZA) $(ROM_LABELS) $(CARD_ARGS) \
	  +rom=$(abspath $(BOOT_ROM)) +img=$(HERE)/$(OBJ)/m20_boot$(ROM).img +out=$(HERE)/$(OUT) \
	  +keys=$(KEYS) $(APB_ARGS) $(RUNARGS) | tee $(HERE)/$(OUT)/run.log
	@for f in $(OUT)/*.ppm; do python3 -I ppm2png.py $$f > /dev/null; done
	@grep -q '^PASS' $(OUT)/run.log

TW_TX  := @1k@2j@0q@1^
TW_E1  := C:Twin RS-232 card found, modem status 5F/C:M status 85/C:A status 85/C:B status 85
TW_E2  := /C:TxRDY poll: A 81  B 83/C:A rx 6B/C:status 87 IRR 02 poll 80
TW_E3  := /C:B rx 6A/C:status 87 IRR 0A poll 82/C:M rx 71/C:Done.
TW_E4  := /A:port A, 9600 8N1/B:port B, 9600 8N1/M:port M, 9600 8N1/H:port A/H:k/H:j/H:q
twintest: $(OBJ)/Vtb_core
	@mkdir -p $(OUT)
	python3 -I mktwinrom.py $(if $(TWPCOS),--pcos) $(ROOT)/sw/twintest/twintest.cmd $(OBJ)/twintest.rom
	cp $(IMG_SRC) $(OBJ)/twintest.img
	chmod u+w $(OBJ)/twintest.img
	cd $(ROOT) && stdbuf -oL $(HERE)/$(OBJ)/Vtb_core $(RUNFL) +cfg=5 +za=0 +rom20 +twin +sersel=1 \
	  +rom=$(HERE)/$(OBJ)/twintest.rom +img=$(HERE)/$(OBJ)/twintest.img +out=$(HERE)/$(OUT) \
	  +stoppc=4006a +maxclk=96000000 '+sertx=$(TW_TX)' '+serexpect=$(TW_E1)$(TW_E2)$(TW_E3)$(TW_E4)' \
	  | tee $(HERE)/$(OUT)/twintest.log
	@grep -q '^PASS' $(OUT)/twintest.log

clean:
	rm -rf obj_dir obj_* out out_*
