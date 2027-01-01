# Apply-and-reset marker bench, with the RESET_MASK of M20.sv.
#   make            the bench, then the negative controls
#   make negative   a reset bit left out, a live bit put in: both must fail
#   make clean

VERILATOR ?= verilator
ROOT      := ../..
SRCS      := $(ROOT)/rtl/host/m20_osd_apply.sv tb_osd_apply.sv
MASK      := $(shell sed -n "s/^localparam logic \[127:0\] RESET_MASK = 128'h\([0-9A-Fa-f]*\);/\1/p" $(ROOT)/M20.sv)
OBJ       := obj_dir
VFLAGS    := --binary --timing -j 2 --top-module tb_osd_apply -Wno-fatal -Wno-lint -Wno-style

.PHONY: all run negative clean
all: run negative

# $(1) build name, $(2) mask in hex
define build
	@mkdir -p $(OBJ)/$(1)
	@$(VERILATOR) $(VFLAGS) -GMASK="128'h$(2)" --Mdir $(OBJ)/$(1) $(SRCS) > $(OBJ)/$(1)/build.log 2>&1 || (tail -40 $(OBJ)/$(1)/build.log; false)
endef

run: $(SRCS) $(ROOT)/M20.sv
	@test -n "$(MASK)" || (echo "FAIL: RESET_MASK not found in M20.sv"; false)
	$(call build,mask,$(MASK))
	@./$(OBJ)/mask/Vtb_osd_apply > $(OBJ)/mask/run.log; grep -E '^[0-9]+ checks' $(OBJ)/mask/run.log
	@grep '^FAIL' $(OBJ)/mask/run.log | head -5; grep -q '^PASS' $(OBJ)/mask/run.log

# Mask without bit 5 (configuration), and with bit 19 (swap guard, live).
negative: $(SRCS) $(ROOT)/M20.sv
	$(call build,nobit,$(shell printf '%X' $$((0x$(MASK) & ~0x20))))
	$(call build,live,$(shell printf '%X' $$((0x$(MASK) | 0x80000))))
	@for c in nobit live; do \
	  ./$(OBJ)/$$c/Vtb_osd_apply > $(OBJ)/$$c/run.log; \
	  echo "negative $$c: $$(grep -c '^FAIL' $(OBJ)/$$c/run.log) FAIL lines"; \
	  if grep -q '^PASS' $(OBJ)/$$c/run.log; then echo "negative control passed"; exit 1; fi; \
	done

clean:
	rm -rf $(OBJ)
