# Full-CPU area experiments

Everything here works on copies under `build/experiments/system`. No normal build or test uses it.
Results and conclusions are in [docs/reports/02C-system.md](../../docs/reports/02C-system.md).

Run from the repository root. Simulation needs `vsim` on PATH. Fits need Quartus, found through
`QUARTUS_BIN`, `QUARTUS_ROOTDIR` or PATH.

| Command | Purpose |
|---|---|
| `python experiments/system/compare.py fit --seeds 1,2,3` | Full Quartus compile of every variant, results in `fit.csv` |
| `python experiments/system/compare.py sim [--peer REF]` | Full regression per variant. Cycle traces must equal production. `--peer` adds the program suite of a git ref |
| `python experiments/system/compare.py faults` | Injects known defects and checks which test fails first |
| `python experiments/system/lockstep.py` | Random programs, variant against production in every cycle. Undefined RAM reads return X |
| `python experiments/system/netlist.py [VARIANT ...]` | Post-fit netlist against the RTL |
| `python experiments/system/compare.py stage VARIANT` | Prints the path of a copy for any other test, with `variant.patch` beside it |

Add variant names to run only those. Join names with `+`, for example `rf_sync+early4+dsp_mult`.

## Variants

| Name | Change |
|---|---|
| `logic` | Production, no edit |
| `dsp_mult`, `dsp_rotate` | The whole ALU file is replaced by the candidate from `experiments/execute/candidates` |
| `rf_hint` | `ramstyle = no_rw_check` on the unchanged register array |
| `rf_mlab` | **Unsafe.** Asynchronous MLAB. Kept only to show that the checks reject it |
| `rf_mlab_hold` | The same MLAB plus a copy of the last write for the following cycle |
| `rf_sync` | The register array is read at the ID to EX1 edge and becomes two M10K blocks |
| `early4` | On top of `rf_sync`: the operand muxes in EX1 go from five sources to four |
| `fwd_early` | The same forwarding idea without the RAM |

`variants.py` holds each change as exact text edits. Staging stops if an old text does not occur
exactly once, so a change in production cannot silently alter an experiment.

## Notes

- Fits use four threads each. One thread gives a different result (619 instead of 614 ALMs for `logic`),
  so never compare fits with different thread counts.
- The Intel cell model returns new data when an MLAB is read during a write. The netlist test therefore
  cannot reject `rf_mlab`. `lockstep.py` and `faults` cover that hazard.
