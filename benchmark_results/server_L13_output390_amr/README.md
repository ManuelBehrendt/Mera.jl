# AMR structure of L13_SN5_CD_only, output 390

Made on op4pgn on 2026-12-24 with Mera `fac41aae5` (branch amr-overview), for the section
"The simulation: what a reader has to work through" of the Performance page.

| file | what it is |
|---|---|
| `amroverview_run.jl` | runs `amroverview(info)` and writes the CSV files below |
| `amr_levels.csv` | one row per level: cell size in pc, grids, leaf cells, cells loaded with that `lmax`, domains, copies, share of empty blocks |
| `amr_grids.csv` | own grids, 5120 domains × 13 levels |
| `amr_copies.csv` | copies of other domains' grids held by each file, 5120 × 13 |
| `amr_empty.csv` | empty blocks in each file, 5120 × 13 (6 boundary regions, so 5126 blocks per level) |
| `amrplot_figure.jl` | rebuilds the overview from the CSV files and draws `amr_structure.webp` with `amrplot` |
| `levelmap_run.jl` | loads the cells with `lmax = 13` and writes the finest level along each line of sight |
| `levelmap_figure.jl` | draws `levelmap.webp` from those maps |

The two maps (`map_xy.csv`, `map_xz.csv`, 1024 × 1024 each) are not kept here; `levelmap_run.jl`
makes them again in about 30 s on the server.
