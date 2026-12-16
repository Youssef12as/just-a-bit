# Constrained 100 MHz (10 ns) timing constraint for matched Phase 2A comparisons.
create_clock -name clk -period 10.000 [get_ports {clk}]
derive_clock_uncertainty
