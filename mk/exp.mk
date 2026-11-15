# Expansion cards: IEEE-488, twin RS-232 (both use the peripheral block),
# sound (vendored JT49), speech.
#   needs: ROOT, mk/periph.mk
#   EXP_SRCS   RTL of the block
#   tb-exp     card benches
#   lint-exp   verilator -Wall on each card

EXP_GOAL := $(.DEFAULT_GOAL)

JT49_SRCS := $(addprefix $(ROOT)/rtl/vendor/jt49/, jt49_cen.v jt49_div.v jt49_noise.v jt49_eg.v jt49_exp.v jt49.v)
EXP_SRCS := $(JT49_SRCS) $(addprefix $(ROOT)/rtl/exp/, m20_xpic.sv m20_gpib.sv m20_ieee.sv m20_twin.sv m20_cascade.sv m20_sound.sv m20_sp0256.sv m20_speech.sv m20_spk_load.sv)
EXP_TOPS := m20_ieee m20_twin m20_cascade m20_sound m20_speech m20_spk_load

.PHONY: tb-exp lint-exp
tb-exp:
	$(MAKE) -C $(ROOT)/tb/exp

lint-exp:
	@for t in $(EXP_TOPS); do \
	  verilator --lint-only -Wall $(PERIPH_VFLAGS) $(PERIPH_SRCS) $(EXP_SRCS) --top-module $$t || exit 1; \
	  echo "lint $$t clean"; \
	done

.DEFAULT_GOAL := $(EXP_GOAL)
