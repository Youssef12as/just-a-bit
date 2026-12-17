# Backend area experiments

Compares small structural variants of `rtl/pipeline/backend/cpu_backend.vhd`. Results and the decision are in `verification/unit/backend/results.md`.

```
python experiments/backend/compare.py sim
python experiments/backend/compare.py fit --seeds 1,2,3
```

`sim` runs the three backend suites on every variant. `fit` compiles each one with Quartus and writes `build/experiments/backend/fit.csv`. Both commands write only to `build/`. `vsim` and `vcom` must be on PATH. Set `QUARTUS_BIN` if Quartus 20.1 Lite is not in its default folder.

A variant is a list of text edits to the production file, defined in `compare.py`. If production changes and an edit no longer matches, the script stops with the name of the variant.

| Variant | Difference from production |
|---|---|
| `gated_return` | Explicit kill gates in EX2 for a return in MEM |
| `separate_address` | Own 12-bit address register in MEM |
| `wb_load_bit` | WB select from a registered load bit |
| `stack_mux` | Stack address selected after the address adder |
| `full_payload` | 32 payload registers in EX2 and MEM |
| `stack_mux_full_payload` | Both of the above, the first working version |

`fit/backend_top.vhd` registers all inputs and outputs and leaves out the RAM. Use it to compare variants, never to estimate the size of the CPU. It favors `wb_load_bit`, which is about 29 ALMs larger once the real frontend is connected.
