# 58_flash_reader_tests.jl  --  FLASH (HDF5 PARAMESH) reader, contract test (data-free)
# ==============================================================================
# getinfo_flash / gethydro_flash read a FLASH HDF5 plot/checkpoint file (PARAMESH leaf blocks,
# each with a refine level, a bounding box and a node type) into the standard Mera structs, so
# the analysis layer runs unchanged. PART A SYNTHESISES a tiny FLASH file in the real schema
# (compound parameter datasets + bounding box + node type + per-variable block data) and checks
# the things that must be exactly right — leaf-only loading and the block → (:level,:cx,:cy,:cz)
# mapping. PART B loads the real yt GasSloshing FLASH sample if present.
# ==============================================================================

import Mera.HDF5: h5open, FixedString, delete_object

const _FLASH_FS = FixedString{80,0}
_flash_fs(s) = _FLASH_FS(ntuple(i -> i <= ncodeunits(s) ? codeunits(s)[i] : 0x00, 80))
_flash_pr(pairs, T) = [(name=_flash_fs(string(k)), value=T(v)) for (k, v) in pairs]

# write a minimal FLASH file: a non-leaf root (level 1) refined into 8 leaf octants (level 2),
# a 2³ cell block each → a 4³ uniform level-2 grid; dens = f(global cell index) for checking.
function _write_flash(fn)
    nb = 2; octs = [(oi, oj, ok) for ok in 0:1, oj in 0:1, oi in 0:1] |> vec   # 8 octants
    nblk = 1 + length(octs)                                                     # root + 8 children
    bbox = zeros(Float64, 2, 3, nblk); rlev = zeros(Int32, nblk); ntyp = zeros(Int32, nblk)
    # magx/magy/magz and gpot exercise the MHD and gravity entries of _FLASH_VARMAP, which had
    # no fixture at all while multicode.md advertised FLASH as "hydro · MHD".
    vnames = ["dens", "pres", "velx", "vely", "velz", "magx", "magy", "magz", "gpot"]
    vars = Dict(v => zeros(Float64, nb, nb, nb, nblk) for v in vnames)
    bbox[1, :, 1] .= 0.0; bbox[2, :, 1] .= 1.0; rlev[1] = 1; ntyp[1] = 2          # root: non-leaf
    vars["dens"][:, :, :, 1] .= -1.0                                             # must be excluded
    for (bi, (oi, oj, ok)) in enumerate(octs)
        m = bi + 1; rlev[m] = 2; ntyp[m] = 1                                     # leaf at level 2
        bbox[1, :, m] = [oi*0.5, oj*0.5, ok*0.5]; bbox[2, :, m] = bbox[1, :, m] .+ 0.5
        for c in 1:nb, b in 1:nb, a in 1:nb
            gcx = oi*nb + a; gcy = oj*nb + b; gcz = ok*nb + c
            vars["dens"][a, b, c, m] = gcx + 100*gcy + 10000*gcz
            vars["pres"][a, b, c, m] = 1.0; vars["velx"][a, b, c, m] = 10.0
            vars["vely"][a, b, c, m] = 20.0; vars["velz"][a, b, c, m] = 30.0
            vars["magx"][a, b, c, m] = 1.5; vars["magy"][a, b, c, m] = 2.5
            vars["magz"][a, b, c, m] = 3.5; vars["gpot"][a, b, c, m] = -7.25
        end
    end
    h5open(fn, "w") do f
        f["integer scalars"] = _flash_pr(["nxb"=>nb, "nyb"=>nb, "nzb"=>nb, "dimensionality"=>3], Int32)
        f["integer runtime parameters"] = _flash_pr(
            ["nblockx"=>1, "nblocky"=>1, "nblockz"=>1, "lrefine_min"=>1, "lrefine_max"=>2], Int32)
        f["real runtime parameters"] = _flash_pr(
            ["xmin"=>0.0, "xmax"=>1.0, "ymin"=>0.0, "ymax"=>1.0, "zmin"=>0.0, "zmax"=>1.0, "gamma"=>1.4], Float64)
        f["real scalars"] = _flash_pr(["time"=>0.5], Float64)
        f["unknown names"] = reshape(vnames, 1, length(vnames))
        f["bounding box"] = bbox; f["refine level"] = rlev; f["node type"] = ntyp
        for v in vnames; f[v] = vars[v]; end
    end
end

# A snapshot made of `blocks`, each (corner, side, refine level, node type); `value(name, x, y, z)` fills
# the cells by the position of their centres. Names are padded to four characters, as FLASH writes them.
function _write_flash_run(fn, blocks; nb=(2, 2, 2), stored=nb, lo=(0., 0., 0.), hi=(1., 1., 1.), names=["dens", "pres"],
                          value=(name, x, y, z) -> 1.0, integers=[], reals=[], strings=[], logicals=[], scalars=[], T=Float64)
    bbox = zeros(T, 2, 3, length(blocks))
    data = Dict(name => zeros(T, stored..., length(blocks)) for name in names)
    for (m, (corner, side, _, _)) in enumerate(blocks)
        bbox[1, :, m] .= corner; bbox[2, :, m] .= corner .+ side
        centre(d, i) = corner[d] + (i - 0.5) * side[d] / nb[d]
        for name in names, c in 1:nb[3], b in 1:nb[2], a in 1:nb[1]
            data[name][a, b, c, m] = value(name, centre(1, a), centre(2, b), centre(3, c))
        end
    end
    h5open(fn, "w") do f
        f["integer scalars"] = _flash_pr(["nxb"=>nb[1], "nyb"=>nb[2], "nzb"=>nb[3], "dimensionality"=>3], Int32)
        f["integer runtime parameters"] = _flash_pr(["nblockx"=>1, "nblocky"=>1, "nblockz"=>1, integers...], Int32)
        f["real runtime parameters"] = _flash_pr(["xmin"=>lo[1], "xmax"=>hi[1], "ymin"=>lo[2], "ymax"=>hi[2],
                                                  "zmin"=>lo[3], "zmax"=>hi[3], reals...], Float64)
        f["real scalars"] = _flash_pr(["time"=>0.5, scalars...], Float64)
        f["logical runtime parameters"] = _flash_pr(["usehydro"=>1, logicals...], Int32)
        f["string runtime parameters"] = [(name=_flash_fs(k), value=_flash_fs(v)) for (k, v) in ["geometry"=>"cartesian", strings...]]
        f["unknown names"] = reshape(rpad.(names, 4), 1, length(names))
        f["bounding box"] = bbox
        f["refine level"] = Int32[b[3] for b in blocks]; f["node type"] = Int32[b[4] for b in blocks]
        for name in names; f[rpad(name, 4)] = data[name]; end
    end
    return fn
end
const _FLASH_BOX = [((0., 0., 0.), (1., 1., 1.), 1, 1)]                          # one block, the whole box

@testset verbose=true "FLASH reader (HDF5 PARAMESH, data-free contract)" begin
    dir = mktempdir()

    @testset "leaf-only load + exact block → cell mapping" begin
        fn = joinpath(dir, "sim_hdf5_plt_cnt_0000")
        _write_flash(fn)
        info = getinfo_flash(0, dir, verbose=false)
        @test info.simcode == "FLASH"
        @test info.levelmin == 1 && info.levelmax == 2          # base log2(1·2)=1; lrefine 1:2
        @test info.boxlen == 1.0 && info.nvarh == 9
        # FLASH names → Mera symbols, including the MHD and gravity entries of _FLASH_VARMAP
        @test info.variable_list == [:rho, :p, :vx, :vy, :vz, :bx, :by, :bz, :gpot]

        gas = gethydro_flash(info, verbose=false)
        @test gas isa Mera.HydroDataType
        @test length(gas.data) == 64                            # 8 leaf octants × 2³ — root EXCLUDED
        @test sort(unique(Mera.select(gas.data, :level))) == [2]
        cx = Mera.select(gas.data, :cx); cy = Mera.select(gas.data, :cy); cz = Mera.select(gas.data, :cz)
        @test getvar(gas, :rho) == cx .+ 100 .* cy .+ 10000 .* cz   # value reads back at its cell
        @test all(getvar(gas, :vx) .== 10.0)
        @test sort(unique(cx)) == [1, 2, 3, 4]                  # full level-2 lattice covered
        @test sum(getvar(gas, :volume)) ≈ gas.boxlen^3          # leaf cells tile the box exactly
        @test extrema(getvar(gas, :x)) == (0.125, 0.875)     # cell centres (cx-0.5)/2^level

        # MHD: magx/magy/magz reach :bx/:by/:bz, and getvar derives |B| from them
        @test all(getvar(gas, :bx) .== 1.5)
        @test all(getvar(gas, :by) .== 2.5)
        @test all(getvar(gas, :bz) .== 3.5)
        @test all(getvar(gas, :bmag) .≈ sqrt(1.5^2 + 2.5^2 + 3.5^2))
        # gravity: gpot reaches :gpot as an ordinary hydro column (FLASH has no separate
        # gravity file, so there is no getgravity for it)
        @test all(getvar(gas, :gpot) .== -7.25)

        # generic getinfo/gethydro auto-detect FLASH from the *_hdf5_plt_cnt_* file
        info2 = getinfo(0, dir, verbose=false)
        @test info2.simcode == "FLASH"
        @test length(gethydro(info2, verbose=false).data) == 64
    end

    @testset "load-time spatial selection (xrange/yrange/zrange)" begin
        info = getinfo_flash(0, dir, verbose=false)
        full = gethydro_flash(info, verbose=false)
        x = getvar(full, :x)                                    # boxlen = 1 → x = cx/4
        sub = gethydro_flash(info; xrange=[0.0, 0.5], center=[0., 0., 0.], range_unit=:standard, verbose=false)
        @test length(sub.data) == count(x .<= 0.5)             # leaf window matches a getvar(:x) filter
        @test maximum(getvar(sub, :x)) <= 0.5 + 1e-9
        @test sub.ranges[1:2] == [0.0, 0.5]
        # the per-block hyperslab read keeps the cell→value mapping
        cxs = Mera.select(sub.data, :cx); cys = Mera.select(sub.data, :cy); czs = Mera.select(sub.data, :cz)
        @test getvar(sub, :rho) == cxs .+ 100 .* cys .+ 10000 .* czs
        @test length(gethydro(info; xrange=[0.0, 0.5], center=[0., 0., 0.], range_unit=:standard, verbose=false).data) == length(sub.data)
    end

    # PART B (data-backed): the real yt GasSloshing FLASH sample (3-D AMR, CGS).
    # A brick, as SILCC runs one (0.5 × 0.5 × 10 kpc): here 1 × 1 × 2 in two root blocks of 2³
    # cells, so 2 × 2 × 4 cubic cells of side 0.5. Mera places it in the 4-cell cube of side 2.
    @testset "a brick-shaped domain sits in the enclosing cube" begin
        bdir = mktempdir()
        fn = joinpath(bdir, "brick_hdf5_plt_cnt_0000")
        nb = 2; nblk = 2
        bbox = zeros(Float64, 2, 3, nblk)
        for m in 1:nblk
            bbox[1, :, m] = [0.0, 0.0, m - 1.0]; bbox[2, :, m] = [1.0, 1.0, Float64(m)]
        end
        dens = zeros(Float64, nb, nb, nb, nblk)
        for m in 1:nblk, c in 1:nb, b in 1:nb, a in 1:nb
            dens[a, b, c, m] = a + 10b + 100 * ((m - 1) * nb + c)     # tags the global cell
        end
        h5open(fn, "w") do f
            f["integer scalars"] = _flash_pr(["nxb"=>nb, "nyb"=>nb, "nzb"=>nb, "dimensionality"=>3], Int32)
            f["integer runtime parameters"] = _flash_pr(
                ["nblockx"=>1, "nblocky"=>1, "nblockz"=>2, "lrefine_min"=>1, "lrefine_max"=>1], Int32)
            f["real runtime parameters"] = _flash_pr(
                ["xmin"=>0.0, "xmax"=>1.0, "ymin"=>0.0, "ymax"=>1.0, "zmin"=>-1.0, "zmax"=>1.0], Float64)
            f["real scalars"] = _flash_pr(["time"=>0.0], Float64)
            f["unknown names"] = reshape(["dens", "pres"], 1, 2)
            f["bounding box"] = bbox .+ reshape([0.0, 0.0, -1.0], 1, 3, 1)   # z from -1 to 1
            f["refine level"] = Int32[1, 1]; f["node type"] = Int32[1, 1]
            f["dens"] = dens; f["pres"] = ones(nb, nb, nb, nblk)
        end
        info = getinfo_flash(0, bdir, verbose=false)
        @test info.levelmin == 2 && info.boxlen == 2.0              # 4 cells of 0.5: the cube side
        @test occursin("fills [0, 0.5] × [0, 0.5] × [0, 1.0] of the box", capture_stdout(() -> getinfo_flash(0, bdir)))
        gas = gethydro_flash(info, verbose=false)
        cx = Mera.select(gas.data, :cx); cy = Mera.select(gas.data, :cy); cz = Mera.select(gas.data, :cz)
        @test length(gas.data) == 16 && extrema(cx) == (1, 2) && extrema(cz) == (1, 4)
        @test getvar(gas, :rho) == cx .+ 10 .* cy .+ 100 .* cz         # each value at its cell
        @test all(getvar(gas, :cellsize) .== 0.5)
        @test sum(getvar(gas, :volume)) ≈ 2.0                        # the brick, not the cube
        @test extrema(getvar(gas, :z)) == (0.25, 1.75)               # from the brick's lower corner
        p = projection(gas, :sd; direction=:x, verbose=false, show_progress=false)
        @test sum(p.maps[:sd]) * p.pixsize^2 ≈ msum(gas) rtol=1e-12    # the map keeps the mass
        # root cells that are not cubes cannot sit on Mera's lattice
        _write_flash_run(fn, [((0., 0., k / 2), (1., 1., 0.5), 1, 1) for k in 0:1])
        @test_throws "the cells must be cubes" getinfo_flash(0, bdir, verbose=false)
    end

    # A uniform grid (FLASH's UG unit, the usual choice for a turbulent box) has one block per process, all of
    # level 1. Its parameters nblockx, … are 1 and say nothing about it; there is no lrefine_min or lrefine_max.
    @testset "a uniform grid of several blocks" begin
        udir = mktempdir()
        tag(name, x, y, z) = name == "dens" ? 1 + x + 10y + 100z : name == "h2" ? x : 1.0
        blocks = [((i / 2 - 1, j / 2, k / 2), (0.5, 0.5, 0.5), 1, 1) for i in 0:1, j in 0:1, k in 0:3][:]
        _write_flash_run(joinpath(udir, "turb_hdf5_plt_cnt_0003"), blocks; nb=(4, 4, 4), lo=(-1., 0., 0.), hi=(0., 1., 2.),
                         names=["dens", "h2", "pres"], value=tag, T=Float32)
        info = getinfo(3, udir, verbose=false)
        @test info.levelmin == info.levelmax == 4 && info.boxlen == 2.0        # 8 × 8 × 16 cells of 1/8
        gas = gethydro(info, verbose=false)
        x = getvar(gas, :x) .- 1; y = getvar(gas, :y); z = getvar(gas, :z)      # the domain starts at x = -1
        @test length(gas.data) == 8 * 8 * 16 && all(getvar(gas, :cellsize) .== 1/8)
        @test getvar(gas, :rho) ≈ 1 .+ x .+ 10 .* y .+ 100 .* z rtol=1e-6
        @test getvar(gas, :h2) ≈ x rtol=1e-6                                    # a name of two letters
        # a window reads the blocks it needs and gives the cells of the full load
        part = gethydro(info; xrange=[0.1, 0.4], yrange=[0., 0.2], zrange=[0.3, 0.9], verbose=false)
        inside = (0.1 .<= (x .+ 1) ./ 2 .<= 0.4) .& (y ./ 2 .<= 0.2) .& (0.3 .<= z ./ 2 .<= 0.9)
        @test length(part.data) == count(inside) > 0 && getvar(part, :rho) == getvar(gas, :rho)[inside]
        @test Mera._block_reads([1, 2, 5, 40, 41]) == [(1:5, [1, 2, 5]), (40:41, [40, 41])]
    end

    # FLASH counts plot files, checkpoints and forced outputs each on their own
    @testset "the file of an output" begin
        fdir = mktempdir(); at(name) = joinpath(fdir, name)
        write_at(name, time) = _write_flash_run(at(name), _FLASH_BOX; scalars=["time"=>time])
        write_at("run_hdf5_chk_0003", 3.0); write_at("run_forced_hdf5_plt_cnt_0000", 0.1)
        @test getinfo(3, fdir, verbose=false).time == 3.0 && Mera._flash_output_numbers(fdir) == [3]
        write_at("run_hdf5_plt_cnt_0003", 30.0); write_at("run_hdf5_plt_cnt_10003", 40.0); write_at("run_hdf5_part_0003", 1.0)
        @test getinfo(3, fdir, verbose=false).time == 30.0                      # number 3 is the plot file now
        @test getinfo(10003, fdir, verbose=false).time == 40.0
        @test Mera._flash_output_numbers(fdir) == [3, 10003]
        @test getinfo(3, at("run_hdf5_chk_0003"), verbose=false).time == 3.0    # a file by its path
        @test_throws "holds output(s) 3, 10003. FLASH counts plot files, checkpoints" getinfo(0, fdir, verbose=false)
        write_at("runhdf5_plt_cnt_0003", 50.0)                                   # a second run, a name without "_"
        @test occursin("output 3 has 2 files", capture_stdout(() -> getinfo(3, fdir)))
    end

    # B²/2 is the energy density in Mera and in FLASH's default; with UnitSystem = "CGS" the file holds Gauss
    @testset "the magnetic field and UnitSystem" begin
        bdir = mktempdir(); fn = joinpath(bdir, "b_hdf5_plt_cnt_0000")
        field(name, x, y, z) = name == "magx" ? 3e-6 : name == "magy" ? 4e-6 : 1e-12
        function bmag(unitsystem, unit)
            _write_flash_run(fn, _FLASH_BOX; names=["dens", "magx", "magy", "magz"], value=field, strings=["unitsystem"=>unitsystem])
            return getvar(gethydro(getinfo(0, bdir, verbose=false), verbose=false), :bmag, unit)[1]
        end
        @test bmag("none", :standard) ≈ 5e-6 rtol=1e-6
        @test bmag("CGS", :muG) ≈ 5 rtol=1e-6
        @test bmag("'cgs'", :muG) ≈ 5 rtol=1e-6
        @test bmag("SI", :standard) ≈ 5e-6 / sqrt(4pi * 1e-7) rtol=1e-6
        @test occursin("UnitSystem = SI", capture_stdout(() -> getinfo(0, bdir)))
    end

    # comoving x = r/a, v = dx/dt, ρ_c = a³ρ, p_c = a·p, T_c = T/a²
    @testset "a cosmological run" begin
        cdir = mktempdir(); a = 0.5; Mpc = 3.0856775814913674e24
        proper = Dict("dens"=>1e-27, "velx"=>1e7, "pres"=>1e-13, "temp"=>1e6)
        comoving = Dict("dens"=>a^3, "velx"=>1/a, "pres"=>a, "temp"=>1/a^2)
        _write_flash_run(joinpath(cdir, "cosmo_hdf5_chk_0001"), [((0., 0., 0.), (Mpc, Mpc, Mpc), 1, 1)]; hi=(Mpc, Mpc, Mpc),
                         names=collect(keys(proper)), value=(name, x...) -> proper[name] * comoving[name], logicals=["usecosmology"=>1],
                         reals=["omegamatter"=>0.3, "cosmologicalconstant"=>0.7, "hubbleconstant"=>70e5 / Mpc], scalars=["scalefactor"=>a])
        info = getinfo(1, cdir, verbose=false)
        @test iscosmological(info) && redshift(info) ≈ 1 && info.H0 ≈ 70 && info.omega_m == 0.3 && info.omega_l == 0.7
        gas = gethydro(info, verbose=false)
        @test getvar(gas, :rho, :g_cm3)[1] ≈ 1e-27 && getvar(gas, :vx, :km_s)[1] ≈ 100
        @test getvar(gas, :p, :Ba)[1] ≈ 1e-13 && getvar(gas, :temp)[1] ≈ 1e6
        @test getvar(gas, :temp, :K)[1] ≈ 1e6 && getvar(gas, [:rho, :temp], :SI)[:temp][1] ≈ 1e6      # in K as stored
        @test getvar(gas, :cellsize, :kpc)[1] ≈ 250 rtol=1e-3                    # 1 Mpc comoving, 2 cells, a = 0.5
    end

    @testset "files Mera cannot place stop with a reason" begin
        rdir = mktempdir(); fn = joinpath(rdir, "r_hdf5_chk_0000")
        _write_flash_run(fn, _FLASH_BOX; stored=(6, 6, 6))
        @test_throws "guard cells" getinfo(0, rdir, verbose=false)
        _write_flash_run(fn, _FLASH_BOX; integers=["outputsplitnum"=>4])
        @test_throws "splits every output into 4 files" getinfo(0, rdir, verbose=false)
        h5open(f -> delete_object(f, "integer scalars"), fn, "r+")
        @test_throws "FLASH 3 and later" getinfo(0, rdir, verbose=false)
    end

    @testset "real FLASH snapshot — yt GasSloshing (data-backed)" begin
        gd = joinpath(SIMULATION_PATH, "FLASH/flash_gassloshing", "GasSloshing")
        if isdir(gd) && any(f -> occursin("_hdf5_plt_cnt_", f), readdir(gd))
            info = getinfo(150, gd, verbose=false)              # auto-detect (extensionless file)
            @test info.simcode == "FLASH"
            @test info.levelmin == 7 && info.levelmax == 10     # 16³ root (level 4) + FLASH lrefine 4:7
            @test Set([:rho, :p, :vx, :vy, :vz]) ⊆ Set(info.variable_list)
            gas = gethydro(info, verbose=false)
            @test sort(unique(Mera.select(gas.data, :level))) == [7, 8, 9, 10]
            @test all(getvar(gas, :rho) .> 0) && msum(gas) > 0
            @test sum(getvar(gas, :volume)) ≈ gas.boxlen^3 rtol=1e-12   # leaf cells tile the box (no gaps/overlaps)
            @test maximum(projection(gas, :rho, res=64, center=[:bc], verbose=false, show_progress=false).maps[:rho]) > 0
            # multi-output workflow: timeseries discovers + iterates the FLASH plot files
            @test Mera._flash_output_numbers(gd) == [100, 150]
            ts = timeseries(gd, d -> (rmax = maximum(getvar(d, :rho)),); time_unit=:standard, verbose=false)
            @test length(ts) == 2 && :rmax in Mera.IndexedTables.colnames(ts)

            # the run stores the magnetic pressure too: it is B²/2 of the field in Mera's convention
            @test getvar(gas, :pmag) ≈ getvar(gas, :magp) rtol=1e-3

            # load-time sub-region reads only the intersecting leaf blocks
            sub = gethydro(info; xrange=[-0.1, 0.1], yrange=[-0.1, 0.1], zrange=[-0.1, 0.1],
                           center=[:bc], range_unit=:standard, verbose=false)
            @test 0 < length(sub.data) < length(gas.data)
            @test sub.ranges != [0., 1., 0., 1., 0., 1.]
        else
            @test_skip "yt GasSloshing FLASH fixture not present (MERA_TEST_DATA/flash_gassloshing/GasSloshing/)"
        end
    end
end
