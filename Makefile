IVERILOG ?= iverilog
VVP ?= vvp
BUILD_DIR ?= build
RTL := rtl/game_pkg.sv $(filter-out rtl/game_pkg.sv,$(sort $(wildcard rtl/*.sv)))

.PHONY: sim
sim: $(BUILD_DIR)/tb_game.vvp $(BUILD_DIR)/tb_video.vvp
	$(VVP) $(BUILD_DIR)/tb_game.vvp
	$(VVP) $(BUILD_DIR)/tb_video.vvp

$(BUILD_DIR)/%.vvp: sim/%.sv $(RTL)
	mkdir -p $(BUILD_DIR)
	$(IVERILOG) -g2012 -Wall -s $* -o $@ $(RTL) $<
