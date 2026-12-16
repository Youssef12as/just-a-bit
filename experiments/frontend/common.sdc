# Diagnostic clock constraint for matched Phase 2B frontend comparisons.
# Note: 100 MHz is diagnostic only (not an acceptance threshold); candidates
# are selected by minimum fitted ALMs, then minimum total registers.
create_clock -name clk -period 10.000 [get_ports {clk}]
derive_clock_uncertainty
