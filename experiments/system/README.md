# Full-CPU area experiments

Everything here works on copies under `build/experiments/system`. No normal build or test uses it.
Results and conclusions are in [docs/reports/02C-system.md](../../docs/reports/02C-system.md).

Run from the repository root. Simulation needs `vsim` on PATH. Fits need Quartus, found through
`QUARTUS_BIN`, `QUARTUS_ROOTDIR` or PATH.

| Command | Purpose |
|---|---|
| `python experiments/system/compare.py fit --seeds 1,2,3` | Full Quartus compile of every variant, results in `fit.csv` |
| `python experiments/system/compare.py sim [--peer REF]` | Full regression per variant. Cycle traces must equal production. `--peer` adds the program suite of a git ref, for a checkout without `scripts/cpu` |
| `python experiments/system/compare.py faults` | Injects known defects and checks which test fails first |
| `python experiments/system/lockstep.py` | Random programs, variant against production in every cycle. Undefined RAM reads return X |
| `python experiments/system/netlist.py [VARIANT ...]` | Post-fit netlist against the RTL |
| `python -m unittest discover -s experiments/system` | Checks that staging and build folders never delete anything else. Needs no tools |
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

## Folders and safety

Each variant owns `build/experiments/system/<variant>`: the copied sources in `tree`, each fit in its own
`seedN` beside it. The `lockstep_`, `netlist_` and `fault_` folders follow the same pattern.

- All names and git refs are checked before anything is deleted. Only known variants are accepted.
- Only the `tree` or output folder of that run is replaced. A folder reached through a link is refused.
- `quartus/static/build.py --out DIR` accepts a new or empty folder inside `build`, or one that an earlier
  build made. It refuses a folder with other files. A later build replaces the whole folder, so do not keep
  notes in it.

## Reading the results

`FAILED` alone is a failed check, so a real difference. `TOOL ERROR` in `compare.py` and `did not run` in
`lockstep.py` mean that a tool or test did not finish, which says nothing about the design.

**Path length on Windows.** The program suite check `F6_nested_path_regression` nests a run below the staged
tree. ModelSim cannot start there if the repository path is long: it reports `couldn't open "transcript"` in
the run's `sim.log`. Use a checkout path of at most 70 characters
for `sim`. A staged tree path of 128 characters worked, 130 failed.

## Notes

- Fits use four threads each. One thread gives a different result (619 instead of 614 ALMs for `logic`),
  so never compare fits with different thread counts.
- The Intel cell model returns new data when an MLAB is read during a write. The netlist test therefore
  cannot reject `rf_mlab`. `lockstep.py` and `faults` cover that hazard.
