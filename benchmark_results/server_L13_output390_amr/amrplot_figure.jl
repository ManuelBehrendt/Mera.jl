# Rebuild the server overview from its CSV files and draw it with amrplot.
using Mera, CairoMakie, DelimitedFiles
D = ARGS[1]                                  # the folder with the CSV files
grids  = readdlm(joinpath(D, "amr_grids.csv"), ',', Int)
copies = readdlm(joinpath(D, "amr_copies.csv"), ',', Int)
empty  = readdlm(joinpath(D, "amr_empty.csv"), ',', Int)
t = Mera._amr_level_table(grids, copies, empty, 6, 48.0, size(grids, 1) + 6)   # 6 boundary regions
ref = readdlm(joinpath(D, "amr_levels.csv"), ',', header=true)[1]
@assert collect(Mera.IndexedTables.select(t, :cells_upto)) == Int.(ref[:, 5])
@assert collect(Mera.IndexedTables.select(t, :emptyblocks)) ≈ Float64.(ref[:, 8])
ov = (table=t, grids=grids, copies=copies, emptyblocks=empty, info=(scale=(pc=1000.0,),))
save(ARGS[2], amrplot(ov, unit=:pc), px_per_unit=1.4)
