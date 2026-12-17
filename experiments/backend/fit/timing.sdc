# 100 MHz register to register. Pins are not timed in these wrappers.
create_clock -name clk -period 10.000 [get_ports clk]
derive_clock_uncertainty
set_false_path -from [remove_from_collection [all_inputs] [get_ports clk]]
set_false_path -to [all_outputs]
