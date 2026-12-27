# ============================================================================
# 52_pluto_reader_tests.jl
#
# PLUTO code frontend (multi-code reader): getinfo_pluto / gethydro_pluto read
# PLUTO static-grid output (grid.out + dbl.out + data.NNNN.dbl) into the standard
# Mera structs, so the analysis layer runs unchanged.
#   PART A (data-free) — the format parsers and small runs written here: MHD with fields on the
#           cell faces, a brick away from the origin with particles, grids Mera cannot take.
#   PART B (data-backed) — load the 3-D Sedov fixture, verify the coordinate
#           convention, and confirm getvar/projection/pdf work unchanged.
# ============================================================================

const PL_PATH = joinpath(SIMULATION_PATH, "PLUTO/pluto_sedov3d")
const CH_PATH = joinpath(SIMULATION_PATH, "CHOMBO/chombo_3d", "IsothermalSphere")
const TB_PATH = joinpath(SIMULATION_PATH, "CHOMBO/chombo_3d", "TurbBoxLowRes")

@testset "PLUTO reader" begin

# ------------------------------------------------------------------ PART A
@testset "format parsers (data-free)" begin
    @test Mera._enclosing_cube((64, 64, 64), 0.5) == (6, 32.0)     # a cube of 2^level cells is the box
    @test Mera._enclosing_cube((48, 32, 16), 0.5) == (6, 32.0)     # any other domain sits in the next one
    @test Mera._PLUTO_VARMAP["rho"] == :rho
    @test Mera._PLUTO_VARMAP["vx1"] == :vx && Mera._PLUTO_VARMAP["vx3"] == :vz
    @test Mera._PLUTO_VARMAP["prs"] == :p

    mktempdir() do d
        # a minimal 2³ grid.out + dbl.out, parsed without any simulation
        write(joinpath(d, "grid.out"),
              "# GEOMETRY:   CARTESIAN\n2\n 1 0.0 0.5\n 2 0.5 1.0\n" *
              "2\n 1 0.0 0.5\n 2 0.5 1.0\n2\n 1 0.0 0.5\n 2 0.5 1.0\n")
        geo, n, xc = Mera._pluto_read_grid(joinpath(d, "grid.out"))
        @test geo == "CARTESIAN" && n == (2, 2, 2)
        @test xc[1] ≈ [0.25, 0.75]                     # cell centres
        write(joinpath(d, "dbl.out"),
              "0 0.0 1e-9 0 single_file little rho vx1 vx2 vx3 prs\n" *
              "1 0.5 1e-3 9 single_file little rho vx1 vx2 vx3 prs\n")
        t, ftype, endian, vars = Mera._pluto_read_varfile(joinpath(d, "dbl.out"), 1)
        @test t == 0.5 && ftype == "single_file" && endian == "little"
        @test vars == ["rho", "vx1", "vx2", "vx3", "prs"]
        @test_throws ErrorException Mera._pluto_read_varfile(joinpath(d, "dbl.out"), 99)

        # the code detector recognises a PLUTO directory by grid.out + dbl.out
        @test Mera.detect_simcode(d) == :pluto
        @test Mera.detect_simcode(mktempdir()) == :ramses     # no signature → RAMSES default
    end
end

# A small PLUTO run in `dir`: a brick of cells of size `dx` with its lower corner at `corner`;
# `value(name, i, j, k)` gives the stored variables, one after the other, x1 fastest.
function _write_pluto_run(dir, n, corner, dx, vars, value; output=0, edges=nothing)
    axis(d) = "$(n[d])\n" * join([begin
        lo, hi = edges === nothing ? (corner[d] + (i-1)*dx, corner[d] + i*dx) : edges(d, i)
        " $i  $lo  $hi"; end for i in 1:n[d]], "\n") * "\n"
    write(joinpath(dir, "grid.out"), "# GEOMETRY:   CARTESIAN\n" * axis(1) * axis(2) * axis(3))
    write(joinpath(dir, "dbl.out"), "$output 0.5 1e-3 9 single_file little $(join(vars, " "))\n")
    open(joinpath(dir, "data.$(lpad(output, 4, '0')).dbl"), "w") do io
        for v in vars
            ax = Mera._pluto_staggered(v)                 # one value more along the axis of a face field
            m = ntuple(d -> n[d] + (d == ax), 3)
            for k in 1:m[3], j in 1:m[2], i in 1:m[1]; write(io, Float64(value(v, i, j, k))); end
        end
    end
end

@testset "PLUTO MHD: fields on the cell faces do not shift the other variables (data-free)" begin
    vars = ["rho", "vx1", "vx2", "vx3", "Bx1", "Bx2", "Bx3", "prs", "Bx1s", "Bx2s", "Bx3s", "temp_user"]
    number = Dict(v => 1000.0 * q for (q, v) in enumerate(vars))
    d = mktempdir()
    _write_pluto_run(d, (4, 4, 4), (0., 0., 0.), 0.25, vars,
                     (v, i, j, k) -> number[v] + i + 10j + 100k)
    info = getinfo(0, d; verbose=false)
    @test info.variable_list == [:rho, :vx, :vy, :vz, :bx, :by, :bz, :p, :temp_user]
    gas = gethydro(info; verbose=false)
    id = Mera.select(gas.data, :cx) .+ 10 .* Mera.select(gas.data, :cy) .+ 100 .* Mera.select(gas.data, :cz)
    @test all(getvar(gas, :rho) .== 1000 .+ id) && all(getvar(gas, :p) .== 8000 .+ id)
    @test all(getvar(gas, :bx) .== 5000 .+ id) && all(getvar(gas, :bz) .== 7000 .+ id)
    # a variable the user added stands behind the face fields, which hold one value more per row
    @test all(getvar(gas, :temp_user) .== 12000 .+ id)
    text = capture_stdout(() -> getinfo(0, d))
    @test occursin("Bx1s, Bx2s, Bx3s) are not read", text)
    @test !occursin("lower corner", text)                             # a cube at the origin needs no note
    @test Mera._pluto_staggered("Ex2s") == 2 && Mera._pluto_staggered("b3s") == 3
    @test Mera._pluto_staggered("rho") === nothing && Mera._pluto_staggered("Bx1") === nothing

    # a file that does not fit the grid and the list of variables is refused
    open(io -> write(io, 1.0), joinpath(d, "data.0000.dbl"), "a")
    @test_throws "need $(8 * (9 * 64 + 3 * 80))" gethydro(info; verbose=false)
end

@testset "PLUTO: a brick away from the origin, with particles (data-free)" begin
    d = mktempdir(); n = (4, 2, 6); corner = (-1.0, 2.0, 10.0); dx = 0.5
    _write_pluto_run(d, n, corner, dx, ["rho", "prs"], (v, i, j, k) -> i + 10j + 100k)
    # one particle in the middle of every cell: position, the number of its cell, a field of 2 values
    open(joinpath(d, "particles.0000.dbl"), "w") do io
        println(io, "# PLUTO 4.4 binary particle data file\n# endianity little\n# nparticles $(prod(n))")
        println(io, "# field_names id x1 x2 x3 color mass\n# field_dim 1 1 1 1 2 1")
        for k in 1:n[3], j in 1:n[2], i in 1:n[1]
            write(io, Float64(i + 10j + 100k))
            write(io, (corner .+ ((i, j, k) .- 0.5) .* dx)...)
            write(io, 7.0, 8.0, 3.0)
        end
    end
    info = getinfo(0, d; verbose=false)
    @test info.levelmin == info.levelmax == 3 && info.boxlen == 4.0      # 8³ cells hold the brick
    gas = gethydro(info; verbose=false)
    @test length(gas.data) == prod(n) && msum(gas) ≈ sum(getvar(gas, :rho)) * dx^3
    @test maximum(getvar(gas, :x)) == 1.75 && maximum(getvar(gas, :z)) == 2.75   # from the lower corner on
    p = getparticles(info; verbose=false)
    @test info.particles_variable_list == [:id, :x, :y, :z, :color_1, :color_2, :mass]
    @test Mera.IndexedTables.colnames(p.data) == Tuple(info.particles_variable_list)
    @test all(getvar(p, :color_1) .== 7) && all(getvar(p, :color_2) .== 8) && msum(p) ≈ 3 * prod(n)
    # every particle lies in the middle of the cell with its number
    at(o, q) = sort(collect(zip(getvar(o, q), getvar(o, :x), getvar(o, :y), getvar(o, :z))))
    @test at(p, :id) == at(gas, :rho)
    half = (zrange=[0.0, 0.25], center=[0., 0., 0.], range_unit=:standard, verbose=false)
    @test length(getparticles(info; half...).data) == length(gethydro(info; half...).data) == 4 * 2 * 2
    text = capture_stdout(() -> getinfo(0, d))
    @test occursin("fills [0, 0.5] × [0, 0.25] × [0, 0.75] of the box", text)
    @test occursin("(-1.0, 2.0, 10.0) in the run's own coordinates", text)
end

@testset "PLUTO: grids Mera cannot take stop with a reason (data-free)" begin
    rho(v, i, j, k) = 1.0
    d = mktempdir()                                                   # stretched along x3
    _write_pluto_run(d, (4, 4, 4), (0., 0., 0.), 0.25, ["rho"], rho;
                     edges=(a, i) -> a < 3 ? ((i-1)/4, i/4) : (((i-1)/4)^2, (i/4)^2))
    @test_throws "stretched along x3" getinfo(0, d; verbose=false)
    d = mktempdir()                                                   # cells twice as long along x2
    _write_pluto_run(d, (4, 4, 4), (0., 0., 0.), 0.25, ["rho"], rho;
                     edges=(a, i) -> a == 2 ? ((i-1)/2, i/2) : ((i-1)/4, i/4))
    @test_throws "must be cubes" getinfo(0, d; verbose=false)
    d = mktempdir()
    _write_pluto_run(d, (4, 4, 1), (0., 0., 0.), 0.25, ["rho"], rho)
    @test_throws "3-D only" getinfo(0, d; verbose=false)
end

# PLUTO does not write γ into its output: the keyword, pluto.ini, the problem's init source, 5/3
@testset "PLUTO adiabatic index (data-free)" begin
    mktempdir() do d
        gline(n) = "$n\n" * join([" $i  $((i-1)/n)  $(i/n)" for i in 1:n], "\n") * "\n"
        write(joinpath(d, "grid.out"), "# GEOMETRY:   CARTESIAN\n" * gline(4) * gline(4) * gline(4))
        write(joinpath(d, "dbl.out"), "0 0.0 1e-9 0 single_file little rho vx1 vx2 vx3 prs\n")
        write(joinpath(d, "data.0000.dbl"), zeros(UInt8, 4^3 * 5 * 8))
        g() = getinfo_pluto(0, d; verbose=false).gamma
        @test g() ≈ 5 / 3                                              # nothing says otherwise
        write(joinpath(d, "init.cpp"), "  run_config.gamma = 1.4;\n")   # gPLUTO's init.cpp
        @test g() == 1.4
        write(joinpath(d, "pluto.ini"), "[Grid]\n\n[Parameters]\n\nGAMMA   1.3\n")
        @test g() == 1.3                                               # pluto.ini before the source
        @test getinfo_pluto(0, d; gamma=1.1, verbose=false).gamma == 1.1   # the keyword wins
        @test getinfo(0, d; gamma=1.1, verbose=false).gamma == 1.1         # through getinfo too
        rm(joinpath(d, "pluto.ini")); rm(joinpath(d, "init.cpp"))
        write(joinpath(d, "init.c"), "  g_gamma = 1.6667e0;\n  g_gamma = g_inputParam[GAMMA];\n")
        @test g() ≈ 1.6667                                             # a plain number only
        # no units in the output: getinfo says so, and is quiet once units are given
        @test occursin("does not store physical units", capture_stdout(() -> getinfo_pluto(0, d)))
        @test !occursin("physical units", capture_stdout(() -> getinfo_pluto(0, d; unit_length=3.086e18)))
        @test isempty(capture_stdout(() -> Mera._code_units_notice("X", 1, 1, 1; verbose=false)))
    end
end

@testset "PLUTO particles (synthetic, data-free)" begin
    # a minimal PLUTO run with a particle file, written in the documented format
    mktempdir() do d
        # 4³ grid + one dbl output so getinfo_pluto works
        gline(n) = "$n\n" * join([" $i  $((i-1)/n)  $(i/n)" for i in 1:n], "\n") * "\n"
        write(joinpath(d, "grid.out"),
              "# GEOMETRY:   CARTESIAN\n" * gline(4) * gline(4) * gline(4))
        write(joinpath(d, "dbl.out"),
              "0 0.0 1e-9 0 single_file little rho vx1 vx2 vx3 prs\n")
        write(joinpath(d, "data.0000.dbl"), zeros(UInt8, 4^3 * 5 * 8))   # dummy hydro block

        # particles.0000.dbl: header + particle-major binary (id,x1,x2,x3,vx1,vx2,vx3)
        np = 50; names = ["id","x1","x2","x3","vx1","vx2","vx3"]
        open(joinpath(d, "particles.0000.dbl"), "w") do io
            println(io, "# PLUTO particle file"); println(io, "# field_names ", join(names, " "))
            println(io, "# field_dim ", join(ones(Int, 7), " "))
            println(io, "# nparticles $np"); println(io, "# endianity little")
            for i in 1:np
                write(io, Float64(i))                                     # id
                write(io, Float64(i/np), Float64(0.5), Float64(0.25))     # x1,x2,x3
                write(io, Float64(2.0), Float64(0.0), Float64(0.0))       # vx1,vx2,vx3
            end
        end

        # header parser
        hn, hd, hnp, hend, _ = Mera._pluto_read_particle_header(joinpath(d, "particles.0000.dbl"))
        @test hn == names && hd == ones(Int, 7) && hnp == 50 && hend == "little"

        # full path: getinfo auto-detects particles → getparticles delegates to PLUTO
        info = getinfo(0, d)
        @test info.particles == true
        @test info.particles_variable_list == [:id, :x, :y, :z, :vx, :vy, :vz]
        p = getparticles(info, verbose=false)
        @test p isa Mera.PartDataType
        @test length(p.data) == 50
        @test Mera.IndexedTables.colnames(p.data) == (:id, :x, :y, :z, :vx, :vy, :vz)
        @test getvar(p, :id) == collect(1.0:50.0)                         # particle-major parse
        @test getvar(p, :x) ≈ (1:50) ./ 50
        @test all(getvar(p, :vx) .== 2.0)

        # spatial selection. The registry wrapper used to swallow these keywords, so a caller
        # asking for a sub-box silently received the whole domain.
        # x = i/50 on a unit box, so [0.4, 0.6] keeps i = 20…30 → 11 particles.
        s = getparticles(info; xrange=[0.4, 0.6], center=[0., 0., 0.],
                         range_unit=:standard, verbose=false)
        @test length(s.data) == 11
        @test getvar(s, :x) ≈ (20:30) ./ 50
        @test s.ranges[1] ≈ 0.4 && s.ranges[2] ≈ 0.6

        # a full-box request is unchanged, and the ranges say so
        f = getparticles(info; xrange=[0.0, 1.0], center=[0., 0., 0.],
                         range_unit=:standard, verbose=false)
        @test length(f.data) == 50
    end
end

# ------------------------------------------------------------------ PART B
if DATA_AVAILABLE && isdir(PL_PATH)
    @testset "unified getinfo auto-detects + branches" begin
        # the normal getinfo entry point detects PLUTO and stores simcode
        info = getinfo(5, PL_PATH; verbose=false)
        @test info.simcode == "PLUTO"
        @test getinfo(5, PL_PATH; code=:pluto, verbose=false).simcode == "PLUTO"   # explicit
        # gethydro(info) branches on simcode → the PLUTO frontend, code-blind downstream
        g = gethydro(info, verbose=false)
        @test g isa Mera.HydroDataType && length(g.data) == 64^3
    end

    @testset "load PLUTO into standard Mera structs" begin
        info = getinfo_pluto(5, PL_PATH; verbose=false)
        @test info isa Mera.InfoType
        @test info.simcode == "PLUTO"
        @test info.ndim == 3
        @test info.levelmin == info.levelmax == 6           # 64³ = 2^6 uniform grid
        @test info.boxlen ≈ 1.0
        @test info.variable_list == [:rho, :vx, :vy, :vz, :p]
        @test info.scale isa Mera.ScalesType003             # createscales! ran

        g = gethydro_pluto(info; verbose=false)
        @test g isa Mera.HydroDataType
        @test length(g.data) == 64^3
        @test extrema(Mera.select(g.data, :cx)) == (1, 64)  # 1-based integer cell coords
        # the RAMSES coordinate convention must hold for the analysis to be correct:
        @test getvar(g, :cellsize)[1] ≈ g.boxlen / 2^g.lmin ≈ 1/64
    end

    @testset "analysis layer works UNCHANGED on PLUTO data" begin
        g = gethydro_pluto(getinfo_pluto(5, PL_PATH; verbose=false); verbose=false)
        @test msum(g) > 0                                   # a sensible total
        @test maximum(getvar(g, :rho)) > minimum(getvar(g, :rho))   # the blast evolved
        pr = projection(g, :rho, verbose=false, show_progress=false)
        @test size(pr.maps[:rho]) == (64, 64) && sum(pr.maps[:rho]) > 0
        P = pdf(g, :rho; bins=20)                           # density PDF on PLUTO data
        @test length(P.centers) == 20
        @test sum(P.pdf .* diff(log10.(P.edges))) ≈ 1 rtol=1e-6
    end

    @testset "load-time spatial selection (xrange/yrange/zrange)" begin
        info = getinfo_pluto(5, PL_PATH; verbose=false)
        full = gethydro_pluto(info; verbose=false)
        x = getvar(full, :x); y = getvar(full, :y)               # code units (boxlen = 1)
        # lower-x half × middle-y band, relative to the box origin (center = 0)
        sub = gethydro_pluto(info; xrange=[0.0, 0.5], yrange=[0.25, 0.75],
                             center=[0., 0., 0.], range_unit=:standard, verbose=false)
        @test length(sub.data) == count((x .<= 0.5) .& (0.25 .<= y .<= 0.75))   # matches getvar(:x) filter
        @test maximum(getvar(sub, :x)) <= 0.5 + 1e-9
        @test sub.ranges == [0.0, 0.5, 0.25, 0.75, 0.0, 1.0]     # the window is recorded
        # the generic router forwards the same selection
        sub2 = gethydro(info; xrange=[0.0, 0.5], yrange=[0.25, 0.75],
                        center=[0., 0., 0.], range_unit=:standard, verbose=false)
        @test length(sub2.data) == length(sub.data)
        @test length(gethydro_pluto(info; verbose=false).data) == 64^3          # full box unchanged
    end

    @testset "coordinate mapping matches the raw file (no transpose)" begin
        g = gethydro_pluto(getinfo_pluto(5, PL_PATH; verbose=false); verbose=false)
        rho = getvar(g, :rho); i = argmax(rho)
        peak = (Mera.select(g.data,:cx)[i], Mera.select(g.data,:cy)[i], Mera.select(g.data,:cz)[i])
        # cross-check against the raw .dbl read directly (x1 fastest, C order)
        raw = Vector{Float64}(undef, 64^3)
        read!(joinpath(PL_PATH, "data.0005.dbl"), raw)      # first block = rho
        kmax = argmax(@view raw[1:64^3])
        i1 = (kmax-1) % 64 + 1; i2 = (kmax-1) ÷ 64 % 64 + 1; i3 = (kmax-1) ÷ 64^2 + 1
        @test peak == (i1, i2, i3)
    end
else
    @testset "PLUTO reader data-backed (skipped: pluto_sedov3d unavailable)" begin
        @test_skip "pluto_sedov3d not found under SIMULATION_PATH"
    end
end

# ---- Chombo / PLUTO-AMR (box-structured AMR, HDF5) ----
if DATA_AVAILABLE && isdir(CH_PATH)
    @testset "Chombo / PLUTO-AMR reader" begin
        info = getinfo(0, CH_PATH; verbose=false)
        @test info.simcode == "CHOMBO"
        @test info.levelmin < info.levelmax            # genuine AMR (multi-level)
        @test :rho in info.variable_list && :vx in info.variable_list

        g = gethydro(info, verbose=false)
        @test g isa Mera.HydroDataType
        @test :level in Mera.IndexedTables.colnames(g.data)   # AMR table carries a level column
        @test Mera._CHOMBO_MAP["gravitational-potential"][1] == :gpot   # potential → canonical :gpot
        @test :gpot in info.variable_list && all(isfinite, getvar(g, :gpot))   # self-gravity field, code-blind
        @test length(g.data) == 646248                 # leaf cells — validated vs an independent reader
        @test all(getvar(g, :rho) .> 0)
        @test all(isfinite, getvar(g, :vx))            # momentum → velocity derivation
        # leaf cells span more than one level; cell size halves per level
        lv = getvar(g, :level)
        @test length(unique(lv)) >= 2
        @test getvar(g, :cellsize)[1] ≈ g.boxlen / 2^Int(lv[1])
        # the analysis layer works unchanged on AMR data
        pr = projection(g, :rho, verbose=false, show_progress=false)
        @test sum(pr.maps[:rho]) > 0

        # load-time spatial selection on AMR data — a central box keeps only the refined core,
        # read via per-box HDF5 pruning (only the intersecting boxes' data are loaded)
        x = getvar(g, :x); y = getvar(g, :y); z = getvar(g, :z); bl = info.boxlen
        sub = gethydro(info; xrange=[-0.1, 0.1], yrange=[-0.1, 0.1], zrange=[-0.1, 0.1],
                       center=[:bc], range_unit=:standard, verbose=false)
        lo = 0.4bl; hi = 0.6bl
        mask = (lo .<= x .<= hi) .& (lo .<= y .<= hi) .& (lo .<= z .<= hi)
        @test length(sub.data) == count(mask)
        @test maximum(getvar(sub, :level)) == maximum(lv)        # the finest level survives at the centre
        @test sub.ranges != [0., 1., 0., 1., 0., 1.]
        # the pruned per-box read preserves values: rho matches the full load cell-for-cell
        k(l,a,b,c) = (Int(l), Int(a), Int(b), Int(c))
        fl = getvar(g, :level); fx = Mera.select(g.data,:cx); fy = Mera.select(g.data,:cy); fz = Mera.select(g.data,:cz)
        frho = getvar(g, :rho)
        D = Dict(k(fl[i],fx[i],fy[i],fz[i]) => frho[i] for i in eachindex(fl) if mask[i])
        sl = getvar(sub,:level); sx = Mera.select(sub.data,:cx); sy = Mera.select(sub.data,:cy); sz = Mera.select(sub.data,:cz)
        srho = getvar(sub, :rho)
        @test all(D[k(sl[i],sx[i],sy[i],sz[i])] == srho[i] for i in eachindex(sl))

        # an ORION2 file (yt's rule: no pluto.ini, a CeilVA_mass attribute) with sink particles
        ph = simulationrecord(info)["physics"]
        @test ph["written_by"] == "ORION2"
        @test ph["summary"]["mhd"] === true && ph["summary"]["gravity"] === true && ph["summary"]["sinks"] === true
        @test occursin("Li2012", string(citation(info))) && occursin("Krumholz2004", string(citation(info)))
    end
else
    @testset "Chombo reader (skipped: chombo_3d unavailable)" begin
        @test_skip "chombo_3d/IsothermalSphere not found under SIMULATION_PATH"
    end
end

# ---- ORION2 isothermal MHD turbulence (yt TurbBoxLowRes): three levels, B in the energy ----
if isdir(TB_PATH)
    @testset "Chombo: ORION2 MHD turbulence (TurbBoxLowRes)" begin
        info = getinfo(5, TB_PATH; gamma=1.0001, verbose=false)   # isothermal; the file has no γ
        @test info.simcode == "CHOMBO"
        @test simulationrecord(info)["physics"]["written_by"] == "ORION2"
        @test (info.levelmin, info.levelmax) == (5, 7)
        @test all(in(info.variable_list), (:rho, :vx, :vy, :vz, :bx, :by, :bz, :p))

        g = gethydro(info; verbose=false, show_progress=false)
        # level 0 (32³) is covered by level 1 (64³); 1 207 808 cells at level 2 cover 150 976
        # of level 1, so the leaves are 1 207 808 + 262 144 - 150 976
        @test length(g.data) == 1_318_976
        @test sort(unique(getvar(g, :level))) == [6, 7]
        @test sum(getvar(g, :volume)) ≈ info.boxlen^3 rtol=1e-12
        pr = projection(g, :sd; verbose=false, show_progress=false)
        @test sum(pr.maps[:sd]) * pr.pixsize^2 ≈ msum(g) rtol=1e-10

        # B is stored with magnetic energy B²/2, so Gauss = √(4π)·B
        @test getvar(g, :bx, :Gauss) ≈ sqrt(4π) .* getvar(g, :bx)
        @test maximum(abs, getvar(g, :bz)) > 0
        # isothermal gas: p/ρ is the same everywhere once B²/2 is taken off the total energy
        # (without it, the spread is about 6 % and single cells are off by a factor of 2)
        cs2 = getvar(g, :p) ./ getvar(g, :rho)
        @test std(cs2) / mean(cs2) < 0.02
        T = mean(cs2) * 2.33 * 1.6735575e-24 / 1.380649e-16        # μ = 2.33, CGS units
        @test 9 < T < 11
    end
else
    @testset "Chombo TurbBoxLowRes (skipped: not found)" begin
        @test_skip "chombo_3d/TurbBoxLowRes not found under SIMULATION_PATH"
    end
end

end
