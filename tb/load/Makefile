# Firmware download bench: hps_io, m20_rom_load, the boot ROM sockets, the
# APB card and the speech ROM loader.
#   make            scenarios 1-10, then the negative control
#   make negative   mask disabled: the scenarios with picks must fail
#   make clean

VERILATOR ?= verilator
ROOT      := ../..
include $(ROOT)/mk/apb.mk

SRCS   := $(ROOT)/rtl/host/m20_rom_load.sv $(ROOT)/rtl/bus/m20_boot_rom.sv \
          $(ROOT)/rtl/exp/m20_spk_load.sv $(APB_SRCS) tb_rom_load.sv
OBJ    := obj_dir
VFLAGS := --binary --timing --timescale 1ns/1ps -j 2 --top-module tb_rom_load \
          --x-initial unique --x-assign unique -Wno-fatal -Wno-lint -Wno-style \
          $(ROOT)/lint/vendor.vlt $(ROOT)/lint/apb.vlt -y $(ROOT)/sys -Wno-PROCASSWIRE -Wno-BLKANDNBLK
RUNFL  := +verilator+rand+reset+2 +verilator+seed+3
SCENS  := 1 2 3 4 5 6 7 8 9 10

.PHONY: all run negative clean
all: run negative

$(OBJ)/mask/Vtb_rom_load: $(SRCS)
	@mkdir -p $(dir $@)
	$(VERILATOR) $(VFLAGS) --Mdir $(dir $@) $(SRCS) > $(dir $@)build.log 2>&1 || (tail -40 $(dir $@)build.log; false)

$(OBJ)/nomask/Vtb_rom_load: $(SRCS)
	@mkdir -p $(dir $@)
	$(VERILATOR) $(VFLAGS) -GMASK=0 --Mdir $(dir $@) $(SRCS) > $(dir $@)build.log 2>&1 || (tail -40 $(dir $@)build.log; false)

run: $(OBJ)/mask/Vtb_rom_load
	@for s in $(SCENS); do \
	  ./$< $(RUNFL) +scen=$$s > $(OBJ)/mask/scen$$s.log; \
	  echo "scenario $$s: $$(grep -E '^[0-9]+ checks|^FAIL: [0-9]+ of' $(OBJ)/mask/scen$$s.log)"; \
	  grep -q '^PASS' $(OBJ)/mask/scen$$s.log || exit 1; \
	done

# Scenarios 2-6 rely on the mask; each must fail without it.
negative: $(OBJ)/nomask/Vtb_rom_load
	@for s in 2 3 4 5 6; do \
	  ./$< $(RUNFL) +scen=$$s > $(OBJ)/nomask/scen$$s.log; \
	  echo "no mask, scenario $$s: $$(grep -c '^FAIL' $(OBJ)/nomask/scen$$s.log) FAIL lines"; \
	  if grep -q '^PASS' $(OBJ)/nomask/scen$$s.log; then echo "negative control passed"; exit 1; fi; \
	done

clean:
	rm -rf $(OBJ)
