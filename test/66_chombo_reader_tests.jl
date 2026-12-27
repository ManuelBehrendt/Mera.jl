# 66_chombo_reader_tests.jl -- Chombo / PLUTO-AMR (HDF5) reader, contract test (data-free)
# ==============================================================================
# getinfo_chombo / gethydro_chombo flatten the Chombo box-structured AMR hierarchy to a
# leaf-cell HydroDataType in the RAMSES cell convention. This synthesises tiny Chombo
# files (no simulation needed): a 2-level PLUTO-AMR file (leaf extraction, exact tiling,
# value mapping, window pruning), a 1-level Orion file (momentum -> velocity and
# energy-density -> pressure derivation), a brick with refinement ratios 2 and 4 and ghost cells,
# and the choice of the file. Complements the indirect coverage in test/52.
# ==============================================================================

import Mera: HDF5
import Mera.HDF5: h5open, create_group, attributes

const _ChomboBox = @NamedTuple{lo_i::Int32, lo_j::Int32, lo_k::Int32,
                               hi_i::Int32, hi_j::Int32, hi_k::Int32}

_chombo_box(lo, hi) = _ChomboBox((Int32(lo[1]), Int32(lo[2]), Int32(lo[3]),
                                  Int32(hi[1]), Int32(hi[2]), Int32(hi[3])))

function _chombo_scalar_attr(g, name, val)
    dt = HDF5.datatype(typeof(val))
    attr = HDF5.create_attribute(g, name, dt, HDF5.dataspace(()))
    HDF5.write_attribute(attr, dt, Ref(val))
end

# write one level group holding `boxes` (by default ONE box over the whole domain `lo..hi`) with
# per-component cell values from `fill(c, i, j, k)` (global level indices, 0-based; i fastest,
# matching the reader); with `ghost`, every box carries that many extra cells on each side
function _chombo_level(f, L, lo, hi, dx, ncomp, fillfun; boxes=[(lo, hi)], ghost=(0, 0, 0), grid=(;))
    g = create_group(f, "level_$L")
    _chombo_scalar_attr(g, "prob_domain", _chombo_box(lo, hi))
    attributes(g)["dx"] = dx
    for (name, value) in pairs(grid); attributes(g)[String(name)] = value; end
    data = Float64[]; offsets = Int64[0]
    for (blo, bhi) in boxes
        for c in 0:ncomp-1, k in blo[3]-ghost[3]:bhi[3]+ghost[3],
                j in blo[2]-ghost[2]:bhi[2]+ghost[2], i in blo[1]-ghost[1]:bhi[1]+ghost[1]
            push!(data, all(blo .<= (i, j, k) .<= bhi) ? fillfun(c, i, j, k) : NaN)
        end
        push!(offsets, length(data))
    end
    g["boxes"] = [_chombo_box(b...) for b in boxes]
    g["data:offsets=0"] = offsets
    g["data:datatype=0"] = data
    if any(>(0), ghost)
        _chombo_scalar_attr(create_group(g, "data_attributes"), "outputGhost",
            (intvecti=Int32(ghost[1]), intvectj=Int32(ghost[2]), intvectk=Int32(ghost[3])))
    end
end

# the root attributes of a file with these components
function _chombo_root(f, components, nlevels; time=0.0)
    a = attributes(f)
    a["num_components"] = Int32(length(components)); a["num_levels"] = Int32(nlevels); a["time"] = time
    for (i, c) in enumerate(components); a["component_$(i-1)"] = c; end
end

# deterministic rho encoding a cell's identity: Mera (level, cx, cy, cz), 1-based cx
_rho_of(level, cx, cy, cz) = level * 1.0e6 + cx * 1.0e4 + cy * 1.0e2 + cz

@testset verbose=true "Chombo reader (PLUTO-AMR HDF5, data-free contract)" begin

    # ---- 2-level PLUTO-AMR file: 8^3 base (Mera level 3) + one refined 8^3 box over the
    # coarse (1..4)^3 corner (Mera level 4) --------------------------------------------
    dir = mktempdir()
    fn = joinpath(dir, "data.0007.3d.hdf5")
    h5open(fn, "w") do f
        a = attributes(f)
        a["num_components"] = Int32(5); a["num_levels"] = Int32(2); a["time"] = 0.25
        for (i, c) in enumerate(["rho", "vx1", "vx2", "vx3", "prs"])
            a["component_$(i-1)"] = c
        end
        # component values: rho encodes identity; vx=2, vy=-1, vz=0.5, prs=3
        fillv(level) = (c, i, j, k) ->
            c == 0 ? _rho_of(level, i + 1, j + 1, k + 1) :
            c == 1 ? 2.0 : c == 2 ? -1.0 : c == 3 ? 0.5 : 3.0
        _chombo_level(f, 0, (0, 0, 0), (7, 7, 7),    0.125,  5, fillv(3))
        _chombo_level(f, 1, (0, 0, 0), (7, 7, 7),    0.0625, 5, fillv(4))
    end

    @testset "getinfo + auto-detect" begin
        info = getinfo_chombo(7, dir, verbose=false)
        @test info.simcode == "CHOMBO"
        @test info.levelmin == 3 && info.levelmax == 4
        @test info.boxlen ≈ 1.0                                    # 8 * 0.125
        @test info.variable_list == [:rho, :vx, :vy, :vz, :p]
        # generic entry points route via detect_simcode (an .hdf5 that is not GADGET/FLASH)
        @test Mera.detect_simcode(dir) === :chombo
        @test getinfo(7, dir, verbose=false).simcode == "CHOMBO"
    end

    @testset "an .hdf5 file beside RAMSES outputs stays RAMSES" begin
        mktempdir() do run
            cp(joinpath(dir, only(filter(f -> endswith(f, ".hdf5"), readdir(dir)))),
               joinpath(run, "my_map.hdf5"))
            @test Mera.detect_simcode(run) === :chombo            # no RAMSES output yet
            mkpath(joinpath(run, "output_00001"))
            touch(joinpath(run, "output_00001", "info_00001.txt"))
            @test Mera.detect_simcode(run) === :ramses
            rm(joinpath(run, "output_00001", "info_00001.txt"))   # IO groups: info in group_00001/
            mkpath(joinpath(run, "output_00001", "group_00001"))
            touch(joinpath(run, "output_00001", "group_00001", "info_00001.txt"))
            @test Mera.detect_simcode(run) === :ramses
        end
    end

    @testset "leaf extraction + exact tiling + value mapping" begin
        info = getinfo_chombo(7, dir, verbose=false)
        gas = gethydro_chombo(info, verbose=false)
        lvl = Mera.select(gas.data, :level)
        # fine 8^3 box covers coarse (1..4)^3 -> 512-64 coarse leaves + 512 fine leaves
        @test count(==(3), lvl) == 448 && count(==(4), lvl) == 512
        # exact tiling: leaves partition the domain
        @test sum(getvar(gas, :volume)) ≈ info.boxlen^3 rtol=1e-12
        # a value written at a known fine cell reads back at the right (level, cx, cy, cz)
        row = filter(r -> r.level == 4 && r.cx == 5 && r.cy == 6 && r.cz == 7, gas.data)
        @test length(row) == 1 && Mera.select(row, :rho)[1] == _rho_of(4, 5, 6, 7)
        # a coarse cell outside the refined corner survives as a leaf
        row3 = filter(r -> r.level == 3 && r.cx == 8 && r.cy == 8 && r.cz == 8, gas.data)
        @test length(row3) == 1 && Mera.select(row3, :rho)[1] == _rho_of(3, 8, 8, 8)
        # covered coarse cells are gone: no level-3 cell inside (1..4)^3
        cov = filter(r -> r.level == 3 && r.cx <= 4 && r.cy <= 4 && r.cz <= 4, gas.data)
        @test isempty(cov)
        # direct components pass through
        @test all(Mera.select(gas.data, :vx) .== 2.0)
        @test all(Mera.select(gas.data, :p) .== 3.0)
    end

    @testset "load-time window == full load filtered (box pruning exact)" begin
        info = getinfo_chombo(7, dir, verbose=false)
        full = gethydro_chombo(info, verbose=false)
        win = gethydro_chombo(info; xrange=[0.0, 0.3], yrange=[0.0, 0.3], zrange=[0.0, 0.3],
                              center=[0., 0., 0.], range_unit=:standard, verbose=false)
        # reference: filter the full load with the same normalised ranges on getvar(:x)/boxlen
        bl = info.boxlen
        x = getvar(full, :x); y = getvar(full, :y); z = getvar(full, :z)
        keep = (x ./ bl .<= 0.3) .& (y ./ bl .<= 0.3) .& (z ./ bl .<= 0.3)
        @test length(win.data) == count(keep)
        @test sort(Mera.select(win.data, :rho)) == sort(Mera.select(full.data, :rho)[keep])
    end

    # ---- 1-level Orion-style file: momentum -> velocity, energy-density -> pressure ----
    @testset "Orion component mapping (:mom and :energy branches)" begin
        dir2 = mktempdir()
        fno = joinpath(dir2, "plt.0001.3d.hdf5")
        γ = 5 / 3
        ρ0 = 2.0; v0 = (1.0, 2.0, 3.0); p0 = 1.0
        E0 = p0 / (γ - 1) + 0.5 * ρ0 * sum(abs2, v0)              # 1.5 + 14 = 15.5
        h5open(fno, "w") do f
            a = attributes(f)
            a["num_components"] = Int32(5); a["num_levels"] = Int32(1); a["time"] = 0.0
            for (i, c) in enumerate(["density", "X-momentum", "Y-momentum", "Z-momentum", "energy-density"])
                a["component_$(i-1)"] = c
            end
            fillo = (c, i, j, k) ->
                c == 0 ? ρ0 : c == 1 ? ρ0 * v0[1] : c == 2 ? ρ0 * v0[2] :
                c == 3 ? ρ0 * v0[3] : E0
            _chombo_level(f, 0, (0, 0, 0), (7, 7, 7), 0.125, 5, fillo)
        end
        info = getinfo_chombo(1, dir2, verbose=false)
        @test info.variable_list == [:rho, :vx, :vy, :vz, :p]
        gas = gethydro_chombo(info, verbose=false)
        @test length(gas.data) == 512
        @test all(Mera.select(gas.data, :vx) .≈ v0[1])            # momentum / density
        @test all(Mera.select(gas.data, :vy) .≈ v0[2])
        @test all(Mera.select(gas.data, :vz) .≈ v0[3])
        @test all(Mera.select(gas.data, :p) .≈ p0)                # (γ-1)(E - ½ρv²)
    end

    # ---- 8×4×16 cells, refined by 2 and then by 4, with two boxes on the finest level, one ghost
    # cell around each box, a domain that starts at cell (-8, 0, 32), and an unknown component
    @testset "a brick, refinement ratios 2 and 4, ghost cells" begin
        dir3 = mktempdir()
        lo0 = (-8, 0, 32); n0 = (8, 4, 16); r = (1, 2, 8); dx = 0.5 ./ r
        dom(L) = (lo0 .* r[L], (lo0 .+ n0) .* r[L] .- 1)
        # the cell centre in the run's own coordinates, as three components, and the level
        cell(L) = (c, i, j, k) -> c == 0 ? 1.0 : c == 4 ? Float64(L) : ((i, j, k)[c] + 0.5) * dx[L]
        h5open(joinpath(dir3, "data.0002.hdf5"), "w") do f
            _chombo_root(f, ["rho", "vx1", "vx2", "vx3", "my tracer"], 3)
            grid = (geometry=Int32(1), logr=Int32(0), g_x2stretch=1.0, g_x3stretch=1.0,
                    domBeg1=-4.0, domBeg2=0.0, domBeg3=16.0)
            _chombo_level(f, 0, dom(1)..., dx[1], 5, cell(1); ghost=(1, 1, 1), grid=grid)
            _chombo_level(f, 1, dom(2)..., dx[2], 5, cell(2); ghost=(1, 1, 1),
                          boxes=[((-16, 0, 64), (-9, 3, 71))])          # coarse (-8,0,32)…(-5,1,35)
            _chombo_level(f, 2, dom(3)..., dx[3], 5, cell(3); ghost=(1, 1, 1),
                          boxes=[((-64, 0, 256), (-57, 7, 263)), ((-56, 0, 256), (-49, 7, 263))])
        end
        info = getinfo(2, dir3; verbose=false)
        @test (info.levelmin, info.levelmax, info.boxlen) == (4, 7, 8.0)     # 16³ cells hold the brick
        @test info.variable_list == [:rho, :vx, :vy, :vz, :my_tracer]
        gas = gethydro(info; verbose=false)
        @test sum(getvar(gas, :volume)) ≈ prod(n0 .* dx[1])                   # every place exactly once
        # 32 of the 512 coarse cells and 16 of the 256 middle ones are refined
        @test [count(==(l), Mera.select(gas.data, :level)) for l in 4:7] == [480, 240, 0, 1024]
        # the values of a cell are its own position and level: nothing is displaced, no ghost is read
        for (d, q, v) in ((1, :x, :vx), (2, :y, :vy), (3, :z, :vz))
            @test getvar(gas, q) ≈ getvar(gas, v) .- lo0[d] * dx[1]
        end
        @test getvar(gas, :my_tracer) == map(l -> Dict(4 => 1.0, 5 => 2.0, 7 => 3.0)[l],
                                             Mera.select(gas.data, :level))
        @test all(getvar(gas, :cellsize) .≈ [dx[Int(t)] for t in getvar(gas, :my_tracer)])
        win = gethydro(info; zrange=[0.0, 0.06], center=[0., 0., 0.], range_unit=:standard, verbose=false)
        @test length(win.data) == count(getvar(gas, :z) .<= 0.06 * 8)
        # a window that ends 0.6 cells inside the second box of the finest level: the values of its
        # last cells were left at zero, because the box did not count as inside the window
        win = gethydro(info; xrange=[0.0, 8.6/128], center=[0., 0., 0.], range_unit=:standard, verbose=false)
        @test length(win.data) == count(getvar(gas, :x) .<= 8.6/128 * 8) && all(getvar(win, :rho) .== 1)
        @test getvar(win, :x) ≈ getvar(win, :vx) .- lo0[1] * dx[1]
        text = capture_stdout(() -> getinfo(2, dir3))
        @test occursin("fills [0, 0.5] × [0, 0.25] × [0, 1.0] of the box", text)
        @test occursin("(-4.0, 0.0, 16.0) in the run's own coordinates", text)
    end

    @testset "files Mera cannot take stop with a reason" begin
        one = (c, i, j, k) -> 1.0
        file(name, components, dx...; grid=(;)) = begin
            d = mktempdir()
            h5open(joinpath(d, name), "w") do f
                _chombo_root(f, components, length(dx))
                for (L, h) in enumerate(dx)
                    _chombo_level(f, L-1, (0, 0, 0), (3, 3, 3), h, length(components), one; grid=grid)
                end
            end
            d
        end
        @test_throws "spherical grid" getinfo(0, file("data.0000.hdf5", ["rho"], 0.25; grid=(geometry=Int32(4),)); verbose=false)
        @test_throws "stretched along an axis" getinfo(0, file("data.0000.hdf5", ["rho"], 0.25; grid=(g_x3stretch=1.1,)); verbose=false)
        @test_throws "power of two" getinfo(0, file("data.0000.hdf5", ["rho"], 0.3, 0.1); verbose=false)
        d = file("data.0000.hdf5", ["X-momentum"], 0.25)
        @test_throws "no density" gethydro(getinfo(0, d; verbose=false); verbose=false)
        h5open(joinpath(d, "data.0000.hdf5"), "r+") do f           # fewer values than the boxes need
            HDF5.delete_object(f["level_0"], "data:datatype=0"); f["level_0"]["data:datatype=0"] = zeros(63)
        end
        @test_throws "holds 63 values; its boxes need 64" getinfo(0, d; verbose=false)
    end

    @testset "the file of an output" begin
        d = mktempdir(); src = joinpath(dir, "data.0007.3d.hdf5")
        for name in ("data.0003.3d.hdf5", "data.0012.3d.hdf5", "chk.0004.3d.hdf5", "chk.0012.3d.hdf5")
            cp(src, joinpath(d, name))
        end
        file(n) = basename(Mera._chombo_file(n, d))
        @test Mera._chombo_output_numbers(d) == [3, 12]                # plot files only
        @test file(12) == "data.0012.3d.hdf5"                         # not the checkpoint 12
        @test_throws "no output 4 in" file(4)                         # was: the first file
        @test_throws "it holds output(s) 3, 12" getinfo(5, d; verbose=false)
        @test Mera._chombo_file(4, joinpath(d, "chk.0004.3d.hdf5")) == joinpath(d, "chk.0004.3d.hdf5")
        rm(joinpath(d, "data.0003.3d.hdf5")); rm(joinpath(d, "data.0012.3d.hdf5"))
        @test Mera._chombo_output_numbers(d) == [4, 12]                # nothing but checkpoints
        # one file without a number is the output; two of them are not enough to choose
        d = mktempdir(); cp(src, joinpath(d, "my_run.hdf5"))
        @test basename(Mera._chombo_file(9, d)) == "my_run.hdf5"
        cp(src, joinpath(d, "other.hdf5"))
        @test_throws "hold no output number" Mera._chombo_file(9, d)
        @test_throws "no snapshot file" Mera._files_of_output("X", 1, d, String[], identity)
        @test_throws "20 outputs, 1 to 20" Mera._files_of_output("X", 0, d, 1:20, identity)
        @test Mera._chombo_number("plt000123.3d.hdf5") == 123 && Mera._chombo_number("data.0004.hdf5") == 4
    end
end
