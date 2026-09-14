set_property PACKAGE_PIN L5 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]
create_clock -name sys_clk -period 20.000 -waveform {0.000 10.000} [get_ports clk]

set_property PACKAGE_PIN R4 [get_ports rst_n]
set_property IOSTANDARD LVCMOS33 [get_ports rst_n]

set_property PACKAGE_PIN H6 [get_ports uart_tx]
set_property IOSTANDARD LVCMOS33 [get_ports uart_tx]
