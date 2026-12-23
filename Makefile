# -----------------------------------------------------------------------------
# Asynchronous FIFO - simulation flow (Icarus Verilog + GTKWave)
#
#   make sim                      one default run (wclk 10ns, rclk 10ns)
#   make sim WT=10 RT=27          choose clock periods (ns)
#   make regress                  run every clock-ratio / traffic scenario
#   make plots                    results table + occupancy figure (needs python3, matplotlib)
#   make wave                     open the last waveform in GTKWave
#   make clean                    remove waves/ and logs/
#   make distclean                clean + remove generated docs/results.md and docs/occupancy.png
# -----------------------------------------------------------------------------

SHELL    := /bin/bash
IVERILOG ?= iverilog
VVP      ?= vvp
GTKWAVE  ?= gtkwave

RTL  := rtl/sync_2ff.v rtl/fifo_mem.v rtl/wptr_full.v rtl/rptr_empty.v rtl/async_fifo.v
TB   := tb/tb_async_fifo.v
SIMV := waves/sim.vvp

# defaults for single runs (override on the command line)
WT     ?= 10.0
RT     ?= 10.0
WPROB  ?= 50
RPROB  ?= 50
TOTAL  ?= 1000
NAME   ?= default

.PHONY: all sim regress plots wave clean distclean

all: sim

$(SIMV): $(RTL) $(TB)
	@mkdir -p waves logs
	$(IVERILOG) -g2005 -Wall -o $@ $(TB) $(RTL)

sim: $(SIMV)
	$(VVP) $(SIMV) +WT=$(WT) +RT=$(RT) +WPROB=$(WPROB) +RPROB=$(RPROB) \
	    +TOTAL=$(TOTAL) +VCD=waves/$(NAME).vcd +CSV=logs/$(NAME).csv | tee logs/$(NAME).log
	@grep -q "RESULT: PASS" logs/$(NAME).log

# name:wclk_ns:rclk_ns:wprob:rprob
SCENARIOS := \
	equal_clk:10.0:10.0:50:50 \
	near_equal:10.0:10.3:50:50 \
	write_fast:10.0:27.0:90:90 \
	read_fast:27.0:10.0:90:90 \
	prime_ratio:7.0:11.0:60:60 \
	wide_ratio:4.0:37.0:95:95 \
	bursty_writer:10.0:13.0:95:20 \
	bursty_reader:13.0:10.0:20:95

regress: $(SIMV)
	@mkdir -p logs waves; pass=0; fail=0; \
	for s in $(SCENARIOS); do \
	    IFS=: read n wt rt wp rp <<< "$$s"; \
	    $(VVP) $(SIMV) +WT=$$wt +RT=$$rt +WPROB=$$wp +RPROB=$$rp +TOTAL=2000 \
	        +VCD=waves/$$n.vcd +CSV=logs/$$n.csv > logs/$$n.log; \
	    if grep -q "RESULT: PASS" logs/$$n.log; then \
	        printf "PASS  %-14s wclk=%-5s rclk=%-5s\n" $$n $$wt $$rt; pass=$$((pass+1)); \
	    else \
	        printf "FAIL  %-14s wclk=%-5s rclk=%-5s  (see logs/$$n.log)\n" $$n $$wt $$rt; fail=$$((fail+1)); \
	    fi; \
	done; \
	echo "---- $$pass passed, $$fail failed ----"; [ $$fail -eq 0 ]

plots:
	python3 scripts/plot_results.py

wave:
	$(GTKWAVE) waves/$(NAME).vcd &

clean:
	rm -rf waves logs

distclean: clean
	rm -f docs/results.md docs/occupancy.png