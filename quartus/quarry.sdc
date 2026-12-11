create_clock -name board_clk -period 20.000 [get_ports {CLOCK_50}]
create_generated_clock -name pixel_clk -source [get_ports {CLOCK_50}] \
    -divide_by 2 [get_registers {pixel_clk}]
create_generated_clock -name dac_clk -source [get_registers {pixel_clk}] \
    -divide_by 1 -invert [get_ports {VGA_CLK}]

# Asynchronous inputs are synchronized before use.
set_false_path -from [get_ports {KEY[*] SW[0] SW[9] PS2_CLK PS2_DAT GPIO[*]}]
set_false_path -to [get_ports {GPIO[*]}]
set_false_path -to [get_ports {LEDR[*] HEX0[*] HEX1[*]}]
derive_clock_uncertainty
