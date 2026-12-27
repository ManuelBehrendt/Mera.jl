# ============================================================================
# 99_amroverview_tests.jl — the AMR structure from the amr file headers
# ============================================================================
# 1. Data-free: the level table from a grid matrix, and the one-pass level counts behind
#    amroverview of loaded data (levels in any order, gaps, the cpu column).
# 2. The public RAMSES fixtures: amroverview(info) reads no cell, yet its counts must equal
#    what the getters load, for every lmax. Two fixtures have boundary regions, which add a
#    second grid table to every header.

@testset "amroverview" begin
    @testset "level table from grid counts" begin
        # 2 domains, 4 levels. levelmin 2: level 1 is fully refined (one grid, 8 cells, all refined)
        grids = [1 4 6 2
                 0 4 3 0]
        copies = zeros(Int, 2, 4)
        empty = [3 1 0 2
                 3 1 1 3]
        t = Mera._amr_level_table(grids, copies, empty, 2, 1.0, 3)
        @test select(t, :level) == [2, 3, 4]
        @test select(t, :grids) == [8, 9, 2]
        @test select(t, :cells) == [8*8 - 9, 8*9 - 2, 8*2]           # 8 G(l) - G(l+1)
        @test select(t, :cells_upto) == [64, 55 + 72, 55 + 70 + 16]
        @test select(t, :domains) == [2, 2, 1]
        @test select(t, :cellsize) == [1/4, 1/8, 1/16]
        @test select(t, :emptyblocks) ≈ [2/6, 1/6, 5/6]
        # the deepest level with grids ends the table
        @test maximum(select(Mera._amr_level_table(hcat(grids, zeros(Int, 2, 2)), zeros(Int, 2, 6),
                                                   zeros(Int, 2, 6), 2, 1.0, 3), :level)) == 4
    end

    @testset "one-pass level counts" begin
        data = table([5, 3, 5, 4, 3, 5], [2, 1, 2, 7, 2, 1], names=[:level, :cpu])
        n, cpus = Mera._level_counts(data, 3, 6, true)
        @test n == [2, 1, 3, 0]
        @test cpus == [2, 1, 2, 0]
        n, cpus = Mera._level_counts(data, 3, 6, false)
        @test n == [2, 1, 3, 0] && isempty(cpus)
    end

    @testset "cells within a budget" begin
        info = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"), verbose = false)
        n = length(gethydro(info, [:rho], verbose = false, show_progress = false).data)
        @test last(Mera._cells_upto(info)) == n
        @test Mera._quicklook_level(info, n) == (info.levelmax, false)

        # an output of another code has no such header: the size of its files gives an estimate
        other = deepcopy(info); other.simcode = "OTHER"
        @test Mera._cells_upto(other) === nothing
        @test n <= last(Mera._cells_by_level(other)) < 3n
        other.fnames.hydro = "/nowhere/hydro_"
        @test Mera._cells_by_level(other) === nothing
        @test Mera._quicklook_level(other, 1) == (info.levelmax, false)
        @test Mera._predicted_cells(other, info.levelmax) == 8^info.levelmin
    end

    if !PUBLIC_AVAILABLE
        @info "RAMSES-PUBLIC fixtures not present at $PUBLIC_PATH: skipping the amroverview(info) checks."
    else
        lastoutput(path) = maximum(parse(Int, d[8:end]) for d in readdir(path)
                                   if startswith(d, "output_"))
        @testset "fixture $name" for name in (:sedov3d_amr, :cosmo3d, :sedov3d_bisection,
                                               :sedov3d_iogroups, :mhdtube3d, :stromgren3d)
            path = PUBLIC_FIXTURES[name].path
            info = getinfo(lastoutput(path), path, verbose = false)
            ov = amroverview(info, verbose = false)
            t = ov.table
            @test size(ov.grids) == (info.ncpu, info.grid_info.nlevelmax)
            @test vec(sum(ov.grids, dims=1))[select(t, :level)] == select(t, :grids)

            # every lmax: the header predicts exactly the cells the reader returns
            for r in rows(t)
                gas = gethydro(info, [:rho], lmax = r.level, verbose = false, show_progress = false)
                @test length(gas.data) == r.cells_upto
            end

            # the header of the first file alone gives the same numbers, which quicklook uses
            @test Mera._cells_upto(info)[select(t, :level)] == select(t, :cells_upto)
            @test quicklook(info.output, path = path, read = false, verbose = false).summary.ncells_total ==
                  sum(select(t, :cells))

            # the leaf cells per level agree with amroverview of the loaded data
            gas = gethydro(info, [:rho], verbose = false, show_progress = false)
            if info.levelmax > info.levelmin
                a = amroverview(gas, verbose = false)
                for ra in rows(a)
                    rt = filter(x -> x.level == ra.level, t)
                    @test ra.cells == (isempty(rt) ? 0 : first(rt).cells)
                end
            end

            # one thread reads the same headers
            @test amroverview(info, max_threads = 1, verbose = false).table == t
        end

        @testset "printed overview" begin
            path = PUBLIC_FIXTURES[:sedov3d_amr].path
            info = getinfo(lastoutput(path), path, verbose = false)
            out = mktemp() do f, io
                redirect_stdout(io) do
                    amroverview(info)
                end
                close(io)
                read(f, String)
            end
            @test occursin("no cells read", out)
            @test occursin("leaf cells in total", out)
            @test occursin("cells_upto", out)
        end
    end

    # Without a Makie backend the stub must fail with a readable hint.
    if Base.find_package("CairoMakie") === nothing && Base.find_package("GLMakie") === nothing
        @test_throws ErrorException amrplot((table = nothing,))
    end
end
