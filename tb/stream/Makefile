# disk_stream alone: drive writes to a block while the idle flush sends it.
# The array is swapped for a model; RWRAND makes same-clock reads random.
#
#   make                old-data control, then RWRAND
#   make clean

VERILATOR ?= verilator
ROOT      := ../..
include $(ROOT)/mk/fdc.mk

SRCS      := $(HOST_SRCS) tb_stream.sv
VFLAGS    := --binary --timing --timescale 1ns/1ps -j 4 --top-module tb_stream \
             --x-initial unique --x-assign unique -Wno-fatal -Wno-lint -Wno-style -O2 \
             +define+DS_RAM_MODEL +incdir+. $(ROOT)/lint/vendor.vlt

.PHONY: all run clean

all: run

obj_old/Vtb_stream: $(SRCS) ds_ram_model.svh
	@mkdir -p obj_old
	$(VERILATOR) $(VFLAGS) --Mdir obj_old $(SRCS) > obj_old/build.log 2>&1 || (cat obj_old/build.log; false)

obj_rand/Vtb_stream: $(SRCS) ds_ram_model.svh
	@mkdir -p obj_rand
	$(VERILATOR) $(VFLAGS) +define+RWRAND --Mdir obj_rand $(SRCS) > obj_rand/build.log 2>&1 || (cat obj_rand/build.log; false)

run: obj_old/Vtb_stream obj_rand/Vtb_stream
	./obj_old/Vtb_stream +verilator+rand+reset+2 +verilator+seed+7
	./obj_rand/Vtb_stream +verilator+rand+reset+2 +verilator+seed+7

clean:
	rm -rf obj_old obj_rand
