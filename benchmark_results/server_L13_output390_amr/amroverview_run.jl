using Mera, CairoMakie, DelimitedFiles
sim = "/data1/mabe/Simulations/MilkyWay/RAMSES_files/L13_SN5_CD_only"
info = getinfo(390, sim, verbose=false)
amroverview(info, verbose=false)                       # compile
t = @elapsed ov = amroverview(info)
println("header overview: ", round(t, digits=2), " s for ", info.ncpu, " files")
t1 = @elapsed amroverview(info, max_threads=1, verbose=false)
println("one thread: ", round(t1, digits=2), " s")
tb = ov.table
open("amr_levels.csv", "w") do io
    println(io, "level,cellsize_pc,grids,cells,cells_upto,domains,copies,emptyblocks")
    for r in Mera.IndexedTables.rows(tb)
        println(io, join((r.level, r.cellsize * info.scale.pc, r.grids, r.cells, r.cells_upto,
                          r.domains, r.copies, r.emptyblocks), ","))
    end
end
writedlm("amr_grids.csv", ov.grids, ',')
writedlm("amr_copies.csv", ov.copies, ',')
writedlm("amr_empty.csv", ov.emptyblocks, ',')
save("amr_structure.png", amrplot(ov, unit=:pc), px_per_unit=1.4)
println("boxlen ", info.boxlen, " code = ", info.boxlen * info.scale.kpc, " kpc")
