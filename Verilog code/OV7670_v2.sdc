# DE1-SoC OV7670 -> VGA timing constraints

# ---- Clocks ----------------------------------------------------------------
create_clock -name CLOCK_50 -period 20.000 [get_ports {CLOCK_50}]
create_clock -name cam_pclk -period 41.667 [get_ports {GPIO_1[4]}]

derive_pll_clocks

# 25.175 MHz PLL output that drives the VGA logic
set pll_vga {u_sys_pll|sys_pll_inst|altera_pll_i|general[1].gpll~PLL_OUTPUT_COUNTER|divclk}

# Forwarded DAC clock (VGA_CLK = ~clk_vga)
create_generated_clock -name vga_clk -source [get_pins $pll_vga] -invert [get_ports {VGA_CLK}]

derive_clock_uncertainty

# ---- Unrelated clock domains -----------------------------------------------
set_clock_groups -asynchronous \
    -group {CLOCK_50} \
    -group {cam_pclk} \
    -group [list [get_clocks $pll_vga] [get_clocks {vga_clk}]]

# ---- Camera inputs (data changes after the falling edge of PCLK) -----------
set cam_in [get_ports {GPIO_1[2] GPIO_1[3] GPIO_1[6] GPIO_1[7] GPIO_1[8] GPIO_1[9] GPIO_1[10] GPIO_1[11] GPIO_1[12] GPIO_1[13]}]
set_input_delay -clock cam_pclk -clock_fall -max 5.0 $cam_in
set_input_delay -clock cam_pclk -clock_fall -min 1.0 $cam_in

# ---- VGA DAC outputs -------------------------------------------------------
set vga_out [get_ports {VGA_R[*] VGA_G[*] VGA_B[*] VGA_BLANK_N}]
set_output_delay -clock vga_clk -max 0.264  $vga_out
set_output_delay -clock vga_clk -min -1.519 $vga_out

# ---- Slow or asynchronous I/O, not timing critical -------------------------
set_false_path -from [get_ports {KEY[*] SW[*] GPIO_1[1]}]
set_false_path -to [get_ports {LEDR[*] HEX0[*] HEX1[*] HEX2[*] HEX3[*] HEX4[*] HEX5[*]}]
set_false_path -to [get_ports {GPIO_1[0] GPIO_1[1] GPIO_1[5] VGA_HS VGA_VS}]
