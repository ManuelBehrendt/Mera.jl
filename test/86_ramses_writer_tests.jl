# 86_ramses_writer_tests.jl: writing RAMSES outputs: repartition, writeramses and friends
#
# Three claims are tested, each against something independent of the writer itself:
#
# 1. the writer reproduces RAMSES's OWN files: rebuilding every rank's amr file with the
#    output's own ncpu and domain table gives exactly the grids, ghost zones and pointers
#    RAMSES wrote (compared index-free, so a different grid numbering is not a failure);
# 2. values survive: after repartition to other rank counts, and after a round trip, every
#    cell value and every particle is bit-identical to the original;
# 3. Mera data is enough: an object loaded with gethydro & co, or from a mera file, is proved
#    complete and written back as a RAMSES output whose leaves are bit-identical; incomplete
#    data (a subregion, fewer levels, fewer variables, a missing cell) is refused.
#
# Whether RAMSES then CONTINUES the run needs a RAMSES build and is shown in the documentation,
# not here. The data-free part runs everywhere; the rest needs the public fixtures.

using Test, Mera, Random
const RW = Mera.RamsesWriter

# Every grid identified by (level, list, integer coordinates) and every pointer (father,
# neighbour, son) replaced by the coordinates of what it points to, so two amr files can be
# compared even when their grids are numbered differently.
function _rw_canonical_amr(path)
    h, lists = RW.read_amr_file(path)
    L = Int(h.nlevelmax); ncoarse = Int(h.nx * h.ny * h.nz); ngm = Int(h.ngridmax)
    where = Dict{Int32,Tuple{Int,RW.Coord}}()
    for l in 1:L, g in lists[l], i in 1:RW.ngrids(g)
        where[g.ind_grid[i]] = (l, RW.grid_coord(view(g.xg, i, :), l))
    end
    cellc(p) = p == 0 ? nothing : p <= ncoarse ? (0, p) : begin
        ind = (p - ncoarse - 1) ÷ ngm + 1
        ig = p - ncoarse - (ind - 1) * ngm
        haskey(where, ig) ? (where[ig]..., ind) : (:dangling, ig)
    end
    gridc(p) = p == 0 ? nothing : get(where, p, (:dangling, p))
    out = Dict(f => Set() for f in (:father, :nbor, :son, :cpu_map, :flag1))
    for l in 1:L, (ib, g) in enumerate(lists[l]), i in 1:RW.ngrids(g)
        key = (l, ib, RW.grid_coord(view(g.xg, i, :), l))
        push!(out[:father], (key, cellc(g.father[i])))
        push!(out[:nbor], (key, Tuple(cellc(x) for x in g.nbor[i, :])))
        push!(out[:son], (key, Tuple(gridc(x) for x in g.son[i, :])))
        push!(out[:cpu_map], (key, Tuple(g.cpu_map[i, :])))
        # flag1 means something only where a cell has a child grid; RAMSES leaves scratch
        # values in leaf cells
        push!(out[:flag1], (key, Tuple(g.son[i, c] > 0 ? g.flag1[i, c] : nothing for c in 1:8)))
    end
    out[:coarse] = Set([(Tuple(gridc.(h.son_coarse)), Tuple(h.cpu_map_coarse))])
    out[:counts] = Set([(h.numbl, h.numbb, h.numbtot)])
    return out
end

# The straightforward bit-array form of RAMSES's hilbert3d, kept as a reference for the
# allocation-free one in the package.
function _rw_hilbert_ref(ix, iy, iz, bit_length)
    bits = falses(3bit_length)
    for i in 0:bit_length-1
        bits[3i+3] = (ix >> i) & 1 == 1; bits[3i+2] = (iy >> i) & 1 == 1; bits[3i+1] = (iz >> i) & 1 == 1
    end
    cstate = 0
    for i in bit_length-1:-1:0
        sdigit = 4bits[3i+3] + 2bits[3i+2] + bits[3i+1]
        nstate = RW.HILBERT_STATE[sdigit+1, 1, cstate+1]
        hdigit = RW.HILBERT_STATE[sdigit+1, 2, cstate+1]
        bits[3i+3] = (hdigit >> 2) & 1 == 1; bits[3i+2] = (hdigit >> 1) & 1 == 1; bits[3i+1] = hdigit & 1 == 1
        cstate = nstate
    end
    return sum(Float64(bits[i+1]) * 2.0^i for i in 0:3bit_length-1)
end

# The plain form of the bisection walls, all cell centres in one list split recursively, kept as a
# reference for the package's form, which never stores them.
function _rw_bisection_ref(t, ncpu; extra_points=NTuple{3,Float64}[])
    scale = RW.box_scale(t)
    res = scale / 2.0^(t.header.nlevelmax + 1)
    pts = copy(extra_points)
    for l in 1:RW.nlevels(t), i in 1:RW.ngrids(t.levels[l]), ind in 1:8
        push!(pts, RW.cell_center(t, l, i, ind))
    end
    n = RW.nbinodes(ncpu)
    wall = zeros(n); next = zeros(Int32, n, 2); indx = zeros(Int32, n)
    boxmin = zeros(ncpu, 3); boxmax = zeros(ncpu, 3); load = zeros(ncpu)
    todo = [(1, 1, 1, ncpu, (zeros(3), fill(scale, 3)), collect(1:length(pts)))]
    while !isempty(todo)
        node, dir, r1, r2, (bmin, bmax), idx = popfirst!(todo)
        if r1 == r2
            indx[node] = r1; boxmin[r1, :] .= bmin; boxmax[r1, :] .= bmax; load[r1] = length(idx)
            continue
        end
        n1 = (r2 - r1 + 1) ÷ 2
        c = sort!([pts[i][dir] for i in idx])
        k = isempty(c) ? 0 : clamp(round(Int, n1 / (r2 - r1 + 1) * length(c)), 1, length(c))
        ck = isempty(c) ? nothing : (c[k], k < length(c) ? c[k+1] : nothing)
        w = RW._bisection_wall(ck, bmin[dir], bmax[dir], res)
        wall[node] = w; next[node, :] .= (2node, 2node + 1)
        lmax = copy(bmax); lmax[dir] = w; rmin = copy(bmin); rmin[dir] = w
        nd = dir == 3 ? 1 : dir + 1
        push!(todo, (2node, nd, r1, r1 + n1 - 1, (copy(bmin), lmax), [i for i in idx if !(pts[i][dir] > w)]))
        push!(todo, (2node + 1, nd, r1 + n1, r2, (rmin, copy(bmax)), [i for i in idx if pts[i][dir] > w]))
    end
    return RW.BisectionTree(wall, next, indx, boxmin, boxmax, load)
end

# The plain form of the refined cells (one allocation per child and per conversion), kept as a
# reference for the package's in-place, threaded form, which must give the same bits.
function _rw_restriction_ref(names, gamma; interpol_var=0)
    any(n -> startswith(n, "momentum") || n == "total_energy", names) && return (identity, identity, Tuple{Int,Vector{Int}}[])
    iv = [findfirst(==("velocity_$c"), names) for c in ("x", "y", "z")]
    ip = findfirst(in(("pressure", "thermal_pressure")), names)
    ibl = [findfirst(==("B_$(c)_left"), names) for c in ("x", "y", "z")]
    ibr = [findfirst(==("B_$(c)_right"), names) for c in ("x", "y", "z")]
    mhd = !any(isnothing, ibl) && !any(isnothing, ibr)
    isc = [i for (i, n) in enumerate(names) if i > ip && n != "equilibrium_density" && n != "equilibrium_pressure"]
    emag(q) = mhd ? 0.125 * sum((q[ibl[k]] + q[ibr[k]])^2 for k in 1:3) : 0.0
    internal = mhd ? interpol_var == 1 : interpol_var in (1, 2)
    to_cons(q) = (c = copy(q); ρ = q[1]; for k in 1:3; c[iv[k]] = ρ * q[iv[k]]; end;
                  c[ip] = internal ? q[ip] / (gamma - 1) : q[ip] / (gamma - 1) + 0.5ρ * sum(q[iv[k]]^2 for k in 1:3) + emag(q);
                  for i in isc; c[i] = ρ * q[i]; end; c)
    to_prim(c) = (q = copy(c); ρ = c[1]; for k in 1:3; q[iv[k]] = c[iv[k]] / ρ; end;
                  q[ip] = internal ? (gamma - 1) * c[ip] : (gamma - 1) * (c[ip] - 0.5 * sum(c[iv[k]]^2 for k in 1:3) / ρ - emag(c));
                  for i in isc; q[i] = c[i] / ρ; end; q)
    faces = Tuple{Int,Vector{Int}}[]
    mhd && for d in 1:3
        push!(faces, (ibl[d], [k for k in 1:8 if ((k - 1) >> (d - 1)) & 1 == 0]), (ibr[d], [k for k in 1:8 if ((k - 1) >> (d - 1)) & 1 == 1]))
    end
    return to_cons, to_prim, faces
end
function _rw_cell_values_ref(t, leaves, (to_cons, to_prim, faces))
    vals = [fill(NaN, RW.ngrids(lv), 8, size(leaves.values, 2)) for lv in t.levels]
    for (i, (l, c)) in enumerate(zip(leaves.level, leaves.cells))
        vals[l][t.levels[l].lookup[RW.Coord(c .>> 1)], RW.cell_index((c .& 1)...), :] .= view(leaves.values, i, :)
    end
    for l in RW.nlevels(t)-1:-1:1, (g, ig) in enumerate(t.levels[l].ig), ind in 1:8
        child = RW.find_grid(t, l + 1, RW.child_coord(ig, ind)); child == 0 && continue
        cc = [to_cons(vals[l+1][child, k, :]) for k in 1:8]
        acc = sum(cc) ./ 8
        for (iv, ks) in faces; acc[iv] = sum(cc[k][iv] for k in ks) / length(ks); end
        vals[l][g, ind, :] .= to_prim(acc)
    end
    return vals
end

@testset verbose=true "writing RAMSES outputs" begin

    @testset "Fortran records (data-free)" begin
        path = tempname()
        RW.FortranWriter(path) do w
            RW.write_record(w, Int32(7))
            RW.write_record(w, [1.5, 2.5, 3.5])
            RW.write_record(w, Int32(1), Int32(2), 3.0)          # one mixed record
            RW.write_record(w, RW.fstring("hilbert", 128))
        end
        r = RW.FortranReader(path)
        @test RW.read_scalar(r, Int32) == 7
        @test RW.read_record(r, Float64) == [1.5, 2.5, 3.5]
        @test RW.read_record(r) == reinterpret(UInt8, [(Int32(1), Int32(2), 3.0)])
        s = String(RW.read_record(r))
        @test length(s) == 128 && strip(s) == "hilbert"
        @test eof(r)
        # gfortran splits long records into subrecords: [-3]abc[3] [2]de[-2] is ONE record
        bytes = vcat(reinterpret(UInt8, Int32[-3]), Vector{UInt8}("abc"), reinterpret(UInt8, Int32[3]),
                     reinterpret(UInt8, Int32[2]), Vector{UInt8}("de"), reinterpret(UInt8, Int32[-2]))
        write(path, bytes)
        @test String(RW.read_record(RW.FortranReader(path))) == "abcde"
        # and written that way: [-3]abc[3] [-3]def[-3] [2]gh[-2]
        RW.FortranWriter(w -> RW.write_record(w, "abcdefgh"; max_subrecord=3), path)
        marker(i) = reinterpret(Int32, read(path)[i:i+3])[1]
        @test marker.((1, 8, 12, 19, 23, 29)) == (-3, 3, -3, -3, 2, -2) && filesize(path) == 32
        @test String(RW.read_record(RW.FortranReader(path))) == "abcdefgh"
        file = Mera.FortranFile(path)
        @test Mera.FortranFiles.trimstring(read(file, Mera.FortranFiles.FString{8})) == "abcdefgh"
        close(file)                                            # Windows does not delete an open file
        rm(path)
    end

    @testset "velocities behind a wall (data-free)" begin
        names = ["density", "velocity_x", "velocity_y", "velocity_z", "pressure"]
        cell = [1.0, 2.0, -3.0, 4.0, 5.0]
        gas = RW.MemoryCellSet("hydro", Vector{UInt8}[], 5, [permutedims(repeat(cell, 1, 1, 8), (2, 3, 1))])
        value = RW.memory_value(gas, RW.vector_components(names), true)
        behind(flip, clamp) = [value(ntuple(_ -> RW.BoundaryCellSource(1, 1, flip, clamp), 8), 1, 1, v) for v in 1:5]
        open_wall = (false, false, false)
        @test [value(Int32(1), 1, 1, v) for v in 1:5] == cell
        @test behind((true, false, false), (0, 0, 0)) == [1.0, -2.0, -3.0, 4.0, 5.0]     # a reflexive wall at x
        @test behind(open_wall, (-1, -1, 0)) == [1.0, 0.0, -3.0, 4.0, 5.0]               # `no_inflow`, lower walls
        @test behind(open_wall, (1, 1, 0)) == [1.0, 2.0, 0.0, 4.0, 5.0]                  # `no_inflow`, upper walls
    end

    @testset "Hilbert curve (data-free)" begin
        for bits in (1, 2, 3)
            n = 2^bits
            keys = Dict(RW.hilbert3d(i, j, k, bits) => (i, j, k) for i in 0:n-1, j in 0:n-1, k in 0:n-1)
            # a bijection onto 0:n^3-1 ...
            @test length(keys) == n^3 && minimum(first, keys) == 0 && maximum(first, keys) == n^3 - 1
            # ... whose consecutive keys are face neighbours: the defining property of the curve
            @test all(sum(abs.(keys[Float64(h)] .- keys[Float64(h + 1)])) == 1 for h in 0:n^3-2)
        end
        # a point's key lies inside the key range of every cell that contains it
        x = (0.3, 0.71, 0.12); lmax = 6
        k = RW.point_key(x, 1.0, 1, lmax)
        for l in 1:lmax
            c = ntuple(d -> (floor(x[d] * 2^l) + 0.5) / 2^l, 3)
            kmin, kmax = RW.cell_key_range(c, l, 1.0, 1, lmax)
            @test kmin <= k < kmax
        end
        @test RW.domain_of_key(5.0, [0.0, 5.0, 5.0, 10.0]) == 3     # an empty domain is skipped, as in RAMSES
        # bisection trees have RAMSES's size, and survive the amr-file records
        @test [RW.nbinodes(n) for n in (1, 2, 3, 4, 5, 8, 9)] == [1, 3, 7, 7, 15, 15, 31]
        bt = RW.BisectionTree([0.5, 0.25, 0.0], Int32[2 3; 0 0; 0 0], Int32[0, 1, 2],
                              [0 0 0; 0.5 0 0.0], [0.5 1 1; 1 1 1.0], zeros(2))
        rt = RW.bisection_from_records(RW.bisection_records(bt), 2)
        @test rt.wall == bt.wall && rt.next == bt.next && rt.indx == bt.indx && rt.boxmax == bt.boxmax
        @test RW.bisection_cpu(bt, (0.5, 0.9, 0.9)) == 1 && RW.bisection_cpu(bt, (0.51, 0.1, 0.1)) == 2
        # deep keys (wider than the 53 bits of a double) round exactly as the reference does
        rng = Random.MersenneTwister(1)
        for bits in (10, 19, 25)
            @test all(1:2000) do _
                i, j, k = rand(rng, 0:2^bits-1, 3)
                RW.hilbert3d(i, j, k, bits) === _rw_hilbert_ref(i, j, k, bits)
            end
        end
        # measured inside a function: at testset scope Julia 1.10 and 1.11 count 16 bytes that
        # belong to the surrounding scope, not to hilbert3d
        _hilbert_alloc() = @allocated RW.hilbert3d(5, 9, 17, 25)
        _hilbert_alloc()
        @test _hilbert_alloc() == 0
    end

    @testset "text formats (data-free)" begin
        # RAMSES writes reals with Fortran's E format; the info file must match it digit for digit
        @test RW.fortran_E(2097152.0) == "  0.209715200000000E+07"
        @test RW.fortran_E(0.0)       == "  0.000000000000000E+00"
        @test RW.fortran_E(1.234e-5)  == "  0.123400000000000E-04"
        nml = tempname()
        write(nml, "&RUN_PARAMS\nhydro=.true.\n/\n&BOUNDARY_PARAMS\nnboundary = 6 ! comment\n" *
                   "bound_type= 6*2\nibound_min=-1,+1,-1,-1,-1,-1\n/\n")
        g = RW.read_namelist_group(nml, "BOUNDARY_PARAMS")
        @test g["nboundary"] == ["6"]
        @test RW.nml_ints(g, "bound_type", []) == fill(2, 6)          # Fortran's repeat count 6*2
        # Mera's own copy of a namelist (info.namelist_content), as a mera file stores it: a key with
        # a trailing blank, and a comment written straight after the values (`!2=outflow`) cut at `=`
        mg = Mera._nml_group((namelist_content=Dict("&BOUNDARY_PARAMS" => Dict("bound_type" => " 2, 2, 2    !2",
                              "nboundary " => " 6", "ibound_min" => "3*-1")),), "&BOUNDARY_PARAMS")
        @test mg == Dict("bound_type" => ["2", "2", "2"], "nboundary" => ["6"], "ibound_min" => ["-1", "-1", "-1"])
        rm(nml)
    end

    @testset "completeness of leaf cells (data-free)" begin
        # one coarse cell, levelmin 1: its 8 level-1 cells, the last one refined into 8 level-2 cells
        lvl1 = [(1, ((k - 1) & 1, ((k - 1) >> 1) & 1, (k - 1) >> 2)) for k in 1:8]
        lvl2 = [(2, (2 + i, 2 + j, 2 + k)) for i in 0:1 for j in 0:1 for k in 0:1]
        leafset(ks) = RW.LeafCells(first.(ks), last.(ks), zeros(length(ks), 0), String[])
        result(ks) = Dict(RW.leaf_coverage(leafset(ks), (0, 0, 0), (0, 0, 0), 1))
        passed(ks) = Dict(k => v[1] for (k, v) in result(ks))
        @test all(values(passed(lvl1)))
        @test all(values(passed([lvl1[1:7]; lvl2])))                           # refined, still complete
        @test !passed([lvl1; lvl1[3:3]])["unique cells"]                        # a cell twice
        bad = passed([lvl1; lvl2])                                              # a leaf with leaves inside it
        @test !bad["no overlap"] && !bad["full coverage"]
        bad = passed([lvl1[1:7]; lvl2[1:7]])                                    # an oct with a cell missing
        @test !bad["closed octs"] && !bad["full coverage"]
        @test result([lvl1[1:7]; lvl2[1:7]])["closed octs"][2] == "1 cells of partly filled octs are missing"
        @test !Dict(RW.leaf_coverage(leafset(lvl1), (0, 0, 0), (0, 0, 0), 2))["levels"][1]   # below levelmin
    end

    if !PUBLIC_AVAILABLE
        @info "RAMSES-PUBLIC fixtures not present at $PUBLIC_PATH: skipping the RAMSES-writer data tests."
    else
    q = (verbose=false, show_progress=false)
    lastout(path) = maximum(parse(Int, m.captures[1]) for m in
                            (match(r"^output_(\d+)$", d) for d in readdir(path)) if m !== nothing)

    @testset "$key" for key in (:sedov3d_amr, :sedov3d_grav_part, :mhdtube3d, :clumps3d)
        fx   = PUBLIC_FIXTURES[key]
        o    = lastout(fx.path)
        info = getinfo(o, fx.path, verbose=false)
        dir  = joinpath(fx.path, "output_" * lpad(o, 5, '0'))
        tmp  = mktempdir()

        @testset "an amr file read and written again is the same file" begin
            # (every rank's file rebuilt from the global tree is tested in the matrix below)
            for k in (1, info.ncpu)
                f = RW.amr_filename(dir, o, k)
                h, lists = RW.read_amr_file(f)
                g = tempname(); RW.write_amr_file(g, h, lists)
                @test read(f) == read(g)
                rm(g)
            end
        end

        @testset "repartition to $n ranks keeps every value" for n in (1, 7)
            out = joinpath(tmp, "n$n")
            rep = repartition(o, fx.path, n; outpath=out, verbose=false)
            @test rep.ncpu_new == n && rep.ncpu_old == info.ncpu
            @test startswith(sprint(show, rep), "RAMSES output repartitioned: ncpu $(info.ncpu) → $n")
            c = compareramses(o, fx.path, out)
            @test c.same_tree
            @test all(v -> all(iszero, v), values(c.maxdiff))
            @test c.nparticles[1] == c.nparticles[2]
            @test c.particle_ids_match
            @test c.particle_maxdiff == (0.0, 0.0)
            # the new info file carries the new ncpu, and Mera reads the output like any other
            i2 = getinfo(o, out, verbose=false)
            @test i2.ncpu == n
            @test msum(gethydro(i2; q...)) == msum(gethydro(info; q...))
        end

        @testset "round trip to 7 ranks and back" begin
            repartition(o, joinpath(tmp, "n7"), info.ncpu; outpath=joinpath(tmp, "back"), verbose=false)
            c = compareramses(o, fx.path, joinpath(tmp, "back"))
            @test c.same_tree && all(v -> all(iszero, v), values(c.maxdiff))
        end

        @testset "ordering='bisection'" begin
            # the box cut recursively instead of the Hilbert curve (amr/bisection.f90)
            out = joinpath(tmp, "bisec")
            repartition(o, fx.path, 5; outpath=out, ordering=:bisection, verbose=false)
            b = joinpath(out, "output_" * lpad(o, 5, '0'))
            t = RW.read_global_tree(b, o; verbose=false)
            @test strip(t.header.ordering) == "bisection"
            # every rank's file is what the stored tree gives: the owners, the ghost cells (a cell
            # touching the rank's box, closed bounds) and the tree records
            dec = RW.own_decomposition(t)
            @test all(RW.bisection_cpu(dec.bisection, x) == k for k in 1:5
                      for x in (0.5 .* (dec.bisection.boxmin[k, :] .+ dec.bisection.boxmax[k, :]),))
            @test RW.rank1_reproduced(t, b, o, RW.detect_nexpand_bound(b); dec)
            # Mera reads a bisection output (every file, as there are no Hilbert walls)
            ib = getinfo(o, out, verbose=false)
            @test all(isnan, ib.grid_info.bound_key)
            @test msum(gethydro(ib; q...)) ≈ msum(gethydro(info; q...)) rtol=1e-14
            # and back to Hilbert
            repartition(o, out, info.ncpu; outpath=joinpath(tmp, "bisec_back"), ordering=:hilbert, verbose=false)
            c = compareramses(o, fx.path, joinpath(tmp, "bisec_back"))
            @test c.same_tree && all(v -> all(iszero, v), values(c.maxdiff))
        end

        @testset "IO groups (IOGROUPSIZEREP)" begin
            # every 2 ranks in one group_GGGGG folder, the files written once in group_00001 and
            # the info file also on top, where RAMSES looks for it before a restart
            out = joinpath(tmp, "grouped")
            rep = repartition(o, fx.path, 5; outpath=out, iogroupsize=2, verbose=false)
            g = joinpath(out, "output_" * lpad(o, 5, '0'))
            @test rep.iogroupsize == 2
            @test filter(startswith("group_"), readdir(g)) == ["group_00001", "group_00002", "group_00003"]
            @test isfile(RW.amr_filename(g, o, 5)) && dirname(RW.amr_filename(g, o, 5)) == joinpath(g, "group_00003")
            @test isfile(joinpath(g, "info_" * lpad(o, 5, '0') * ".txt"))
            # Mera reads it like any other, although a copy of the info file lies on top
            ig = getinfo(o, out, verbose=false)
            @test basename(dirname(ig.fnames.info)) == "group_00001" && ig.ncpu == 5
            @test ig.hydro == info.hydro && ig.gravity == info.gravity && ig.particles == info.particles
            gg, g0 = gethydro(ig; q...), gethydro(info; q...)
            @test length(gg.data) == length(g0.data)
            @test msum(gg) ≈ msum(g0) rtol=1e-14
            # and so does repartition, here back to a plain one
            RW.repartition(g, info.ncpu; outpath=joinpath(tmp, "ungrouped"), verbose=false)
            c = compareramses(o, fx.path, joinpath(tmp, "ungrouped"))
            @test c.same_tree && all(v -> all(iszero, v), values(c.maxdiff))
            @test getinfo(o, joinpath(tmp, "ungrouped"), verbose=false).ncpu == info.ncpu
        end

        @testset "walls without a namelist" begin
            # older RAMSES versions leave namelist.txt empty: the walls are read from the boundary
            # grids of the amr files, and their types chosen by which reproduce rank 1's file
            t  = RW.read_global_tree(dir, o; verbose=false)
            ti = RW.read_global_tree(dir, o; verbose=false, namelist="")
            @test ti.boundaries == t.boundaries
            @test ti.geom == t.geom
        end

        @testset "boundary cells copy the gas on the other side of the wall" begin
            t = RW.read_global_tree(dir, o; verbose=false)
            @test isempty(t.boundaries) == (key !== :mhdtube3d)
            sources = [(l, b, r, RW.boundary_cell_source(t, l, b, 1, r, true)) for l in eachindex(t.bnd_src)
                       for (b, (r, _, _)) in t.bnd_src[l] if RW.boundary_region(t.boundaries, RW.coarse_cell_of(b, l)) == r]
            @test all(((l, b, r, s),) -> s.g == RW.boundary_fallback_grid(t, l, b, r), sources)
            @test all(((l, b, r, s),) -> s.clamp == (isodd(t.boundaries[r].btype) ? -1 : 1, 0, 0), sources)
        end

        @testset "guards" begin
            @test_throws ErrorException repartition(o, fx.path, 7; outpath=joinpath(tmp, "n7"), verbose=false)
            @test repartition(o, fx.path, 3; outpath=joinpath(tmp, "n7"), overwrite=true,
                              verbose=false).ncpu_new == 3
            @test_throws ArgumentError repartition(o + 100, fx.path, 3; outpath=tmp, verbose=false)
            @test repartition(info, 2; outpath=joinpath(tmp, "via_info"), verbose=false).ncpu_new == 2
            # writing over the output the data came from would delete it: refused, even with overwrite
            own = joinpath(tmp, "own"); mkpath(own); cp(dir, joinpath(own, basename(dir)))
            io = getinfo(o, own, verbose=false)
            @test_throws ErrorException writeramses(info.ncpu; hydro=gethydro(io; q...), gravity=
                io.gravity ? getgravity(io; q...) : nothing, particles=io.particles ? getparticles(io; q...) : nothing,
                outpath=own, overwrite=true, verbose=false)
            @test isfile(RW.amr_filename(joinpath(own, basename(dir)), o, 1))
            # a file that was not copied, or not to its end, is named (reading past it could crash Julia)
            hydro1 = RW.cell_filename(joinpath(own, basename(dir)), "hydro", o, 1)
            for (bytes, words) in ((0, " is empty or missing"), (filesize(hydro1) ÷ 2, ": its records do not fit"), (30, " ends too early"))
                chmod(hydro1, 0o644); write(hydro1, read(RW.cell_filename(dir, "hydro", o, 1))[1:bytes])
                @test_throws hydro1 * words repartition(o, own, 2; outpath=joinpath(tmp, "broken"), overwrite=true, verbose=false)
            end
            if info.particles
                cut = joinpath(tmp, "cut.out00001")
                write(cut, read(RW.part_filename(dir, o, 1))[1:end-100])
                @test_throws cut * " ends too early" RW.open_part_file(cut)
            end
        end

        @testset "what a mera file must carry" begin
            # (every route from a mera file is tested in the matrix below)
            gas = gethydro(info; q...)
            mf = mkpath(joinpath(tmp, "merafile"))
            savedata(gas, mf, :write; verbose=false)
            @test !isempty(loaddata(o, mf, :hydro; verbose=false).info.grid_info.amr_header)
            if info.gravity
                # without parents=true the refined gravity cells are averages: leaves exact, refined not
                part = info.particles ? getparticles(info; q...) : nothing
                rep = writeramses(3; hydro=gas, gravity=getgravity(info; q...), particles=part,
                                  outpath=joinpath(tmp, "w3_noparents"), verbose=false)
                # leaf data has no rank count to come from
                @test startswith(sprint(show, rep), "RAMSES output written for ncpu 3\n")
                c0 = compareramses(o, fx.path, joinpath(tmp, "w3_noparents"))
                @test maximum(c0.maxdiff["grav"]) > 0
                @test all(iszero, compareramses(o, fx.path, joinpath(tmp, "w3_noparents"); leaves_only=true).maxdiff["grav"])
            end
        end

        @testset "old mera files and missing namelists warn" begin
            if !info.gravity && !info.particles
                gas = gethydro(info; q...)
                gas.info = deepcopy(gas.info)          # the objects share one InfoType; keep `info` intact
                # a file saved before the header existed, whose simulation is gone: written, with a warning
                empty!(gas.info.grid_info.amr_header); gas.info.path = "/nowhere/gone"
                @test_logs (:warn, r"predates grid_info.amr_header") match_mode=:any writeramses(
                    3; hydro=gas, outpath=joinpath(tmp, "old"), verbose=false)
                @test isdir(joinpath(tmp, "old", "output_" * lpad(o, 5, '0')))
                # no namelist: the walls and the energy rule of the parents (interpol_var) are then
                # read from the original output, so even the parents come out right ...
                empty!(gas.info.namelist_content)
                gas.info.path = fx.path
                writeramses(3; hydro=gas, outpath=joinpath(tmp, "nonml"), verbose=false)
                c = compareramses(o, fx.path, joinpath(tmp, "nonml"))
                @test c.same_tree && maximum(c.maxdiff["hydro"]) < 1e-13
                # ... and once the output is gone too, the rule is unknown (a warning) and a box
                # with walls is unknown (refused)
                gas.info.path = "/nowhere/gone"
                if isempty(RW.read_namelist_group(joinpath(dir, "namelist.txt"), "BOUNDARY_PARAMS"))
                    @test_logs (:warn, r"no namelist") match_mode=:any writeramses(
                        3; hydro=gas, outpath=joinpath(tmp, "nonml"), overwrite=true, verbose=false)
                else
                    @test !first(restart_completeness(gas))
                end
            end
        end

        @testset "incomplete data is refused" begin
            gas  = gethydro(info; q...)
            grav = info.gravity   ? getgravity(info; q...)   : nothing
            part = info.particles ? getparticles(info; q...) : nothing
            complete(h) = first(restart_completeness(h; gravity=grav, particles=part))
            @test !complete(subregion(gas, :cuboid, xrange=[0, 0.5], verbose=false))
            info.levelmax > info.levelmin &&
                @test !complete(gethydro(info; lmax=info.levelmax - 1, q...))
            @test !complete(gethydro(info, [:rho]; q...))
            # one cell removed: the octree no longer covers the box
            keep = trues(length(gas.data)); keep[1] = false
            holed = Mera._copy_with_data(gas, Mera._subset_table_keyed(gas.data, keep))
            @test !complete(holed)
            @test_throws ErrorException writeramses(3; hydro=holed, gravity=grav, particles=part,
                                                    outpath=joinpath(tmp, "never"), verbose=false)
            @test !isdir(joinpath(tmp, "never", "output_" * lpad(o, 5, '0')))
        end

        rm(tmp; recursive=true)
    end
    end

    # Every kind of run through every route. For each public simulation: RAMSES's own rank files
    # are rebuilt from its own decomposition; it is repartitioned to Hilbert (3 ranks), bisection
    # (5 ranks) and IO groups; and its Mera data, saved as a mera file and loaded back, is written
    # in the same three ways. On an AMR run every cell must match, because RAMSES averages the
    # refined cells, below levelmin too. On a uniform grid RAMSES never updates the cells below
    # levelmin (adaptive_loop.f90 uploads them only when levelmin < levelmax), so they keep their
    # initial values and only the leaves carry the solution; there the leaves are compared.
    PUBLIC_AVAILABLE && @testset verbose=true "every kind of run, every route" begin
        matrix = [(:sedov3d_amr, 0), (:sedov3d_grav_part, 0), (:mhdtube3d, 0), (:clumps3d, 0), (:stromgren3d, 0),
                  (:sinks3d, 0), (:ramses_abc_flow, 0), (:ramses_rt_dirac, 0), (:legacy_particles3d, 0),
                  (:cosmo3d, 3), (:sedov3d_bisection, 0), (:dm_gas3d_bisection, 0), (:sedov3d_iogroups, 0)]
        routes = (("Hilbert", 3, (ordering=:hilbert,)), ("bisection", 5, (ordering=:bisection,)),
                  ("IO groups", 3, (ordering=:hilbert, iogroupsize=2)))
        allzero(c) = all(v -> all(iszero, v), values(c.maxdiff))
        ordering_of(out, o) = strip(RW.read_amr_file(RW.amr_filename(joinpath(out, "output_" * lpad(o, 5, '0')), o, 1))[1].ordering)
        covered = Set{Symbol}(); ran = 0
        for (key, oo) in matrix
            fx = PUBLIC_FIXTURES[key]
            isdir(fx.path) || continue
            o = oo > 0 ? oo : haskey(fx, :output) ? fx.output : lastout(fx.path)
            ran += 1
            @testset "$key, output $o" begin
                q = (verbose=false, show_progress=false); tmp = mktempdir()
                dir = joinpath(fx.path, "output_" * lpad(o, 5, '0'))
                info = getinfo(o, fx.path, verbose=false)
                mass = msum(gethydro(info; q...)); cells = length(gethydro(info; q...).data)
                # what was written is an output Mera reads, with all cells and all of their mass
                function mera_reads(out)
                    gas = gethydro(getinfo(o, out, verbose=false); q...)
                    return length(gas.data) == cells && isapprox(msum(gas), mass; rtol=1e-12)
                end
                # RAMSES's own rank files, from the output's own walls or tree
                t = RW.read_global_tree(dir, o; verbose=false)
                ncpu = Int(t.header.ncpu)
                dec = RW.own_decomposition(t)
                nexp = RW.auto_nexpand_bound(t, dir, o)
                nlocal, owned = RW.rank_sizes(t, dec; nexpand_bound=nexp)
                nt = RW.global_numbtot(owned); umt = maximum(nlocal)
                # the domain walls take the keys at given ranks without sorting all keys; they must be
                # the keys a full sort puts there, particle keys included
                pk = [RW.key_of(t, Tuple(rand(MersenneTwister(k), 3) .* t.header.boxlen)) for k in 1:500]
                allk = sort!(vcat(pk, [RW.key_of(t, RW.cell_center(t, l, i, ind)) for l in 1:RW.nlevels(t)
                                       for i in 1:RW.ngrids(t.levels[l]) for ind in 1:8]))
                rk = [1; rand(MersenneTwister(1), 1:length(allk), 60); length(allk)]
                @test RW.ranked_keys(t, pk, rk) == allk[rk]
                @test RW.ranked_keys(t, pk, rk; chunk=7) == allk[rk]      # many chunks, as on large outputs
                # the bisection walls, placed without storing the cells, are the walls of the plain form
                pp = RW.particle_positions(dir, o, t)
                @test all((1, 5, 7)) do n
                    b, r = RW.balanced_bisection(t, n; extra_points=pp), _rw_bisection_ref(t, n; extra_points=pp)
                    b.wall == r.wall && b.next == r.next && b.indx == r.indx && b.boxmin == r.boxmin &&
                        b.boxmax == r.boxmax && b.load == r.load
                end
                # the blocks of the per-cell files, located from the list sizes of the amr headers,
                # are the ones found by walking every list record of the files
                for kind in ("hydro", "grav", "rt")
                    cs = RW.open_cell_files(dir, kind, o, ncpu, t.header.nlevelmax, length(t.boundaries))
                    cs === nothing && continue
                    @test all(1:ncpu) do k
                        p = foldl((p, _) -> RW._skip(cs.data[k], p), 1:RW.CELL_HEADER_RECORDS[kind]; init=1)
                        RW._cell_blocks(cs.data[k], p, t.lists[k], cs.nvar) == cs.blocks[k]
                    end
                end
                @test all(1:ncpu) do k
                    g = tempname()
                    lt = RW.build_local_tree(t, dec, k; nexpand_bound=nexp)
                    RW.write_amr_file(g, RW.amr_file_content(t, dec, lt, Int(t.header.ngridmax), nt, umt)...)
                    h1, h2 = RW.read_amr_file(RW.amr_filename(dir, o, k))[1], RW.read_amr_file(g)[1]
                    same = _rw_canonical_amr(RW.amr_filename(dir, o, k)) == _rw_canonical_amr(g) &&
                           h1.bisection_records == h2.bisection_records && h1.bound_key == h2.bound_key
                    rm(g); same
                end
                # RAMSES files to RAMSES files
                for (lab, n, kw) in routes
                    out = joinpath(tmp, "repartition " * lab)
                    repartition(o, fx.path, n; outpath=out, verbose=false, kw...)
                    c = compareramses(o, fx.path, out)
                    @test ordering_of(out, o) == string(kw.ordering)
                    @test c.same_tree && allzero(c) && c.particle_maxdiff == (0.0, 0.0) && c.sink_maxdiff == 0
                    @test mera_reads(out)
                end
                # Mera data, through a mera file, to RAMSES files
                uniform = info.levelmin == info.levelmax
                d = (hydro = gethydro(info; q...),
                     gravity = info.gravity ? getgravity(info; parents=true, q...) : nothing,
                     rt = info.rt ? getrt(info; q...) : nothing,
                     particles = info.particles ? getparticles(info; q...) : nothing,
                     sinks = info.sinks ? getsinks(info; verbose=false) : nothing)
                @test first(restart_completeness(d.hydro; gravity=d.gravity, rt=d.rt, particles=d.particles, sinks=d.sinks))
                mf = mkpath(joinpath(tmp, "merafile")); mode = :write
                for obj in values(d)
                    obj === nothing && continue
                    savedata(obj, mf, mode; verbose=false); mode = :append
                end
                L = NamedTuple{keys(d)}(Tuple(obj === nothing ? nothing : loaddata(o, mf, k; verbose=false) for (k, obj) in pairs(d)))
                info.gravity && @test haskey(L.gravity.used_descriptors, :parents)
                # the refined cells, in place and threaded, are bit for bit those of the plain form
                n3 = (info.grid_info.nx, info.grid_info.ny, info.grid_info.nz)
                cmin3, _ = RW.coarse_box(n3, Mera._boundary_group(info))
                hl = Mera._leafcells(L.hydro, Mera._hydro_names(info), info.variable_list, cmin3)
                tl = RW.tree_from_leaves(RW.LeafInput(output=o, header=Mera.amr_header_of(info)[1], n=n3,
                        nlevelmax=info.levelmax, levelmin=info.levelmin, boxlen=Float64(info.boxlen),
                        ngridmax=info.grid_info.ngridmax, gamma=info.gamma, boundary_group=Mera._boundary_group(info), hydro=hl))
                for rule in (0, 1)
                    @test isequal(RW.cell_values(tl, hl, RW.hydro_restriction(hl.names, info.gamma; interpol_var=rule)),
                                  _rw_cell_values_ref(tl, hl, _rw_restriction_ref(hl.names, info.gamma; interpol_var=rule)))
                end
                if info.gravity
                    gl = Mera._leafcells(L.gravity, String.(info.gravity_variable_list), info.gravity_variable_list, cmin3)
                    @test isequal(RW.cell_values(tl, gl, RW.PLAIN), _rw_cell_values_ref(tl, gl, (identity, identity, Tuple{Int,Vector{Int}}[])))
                end
                for (lab, n, kw) in routes
                    out = joinpath(tmp, "mera file " * lab)
                    Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
                        writeramses(n; L..., outpath=out, verbose=false, kw...)
                    end
                    c = compareramses(o, fx.path, out; leaves_only=uniform)
                    @test ordering_of(out, o) == string(kw.ordering)
                    @test c.same_tree
                    @test maximum(c.maxdiff["hydro"]) < 1e-13
                    haskey(c.maxdiff, "grav") && @test all(iszero, c.maxdiff["grav"])
                    # RT refined cells are averages too (round-off); gravity ones are stored, so exact
                    haskey(c.maxdiff, "rt") && @test maximum(c.maxdiff["rt"]) < 1e-13
                    @test c.nparticles[1] == c.nparticles[2] && c.particle_maxdiff == (0.0, 0.0) && c.sink_maxdiff == 0
                    @test mera_reads(out)
                end
                # writing changed nothing in the data it was given
                info.particles && @test L.particles.data == d.particles.data
                # without `ordering`, writeramses keeps the ordering of the run the data came from
                if strip(t.header.ordering) == "bisection"
                    Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
                        writeramses(3; L..., outpath=joinpath(tmp, "auto"), verbose=false)
                    end
                    @test ordering_of(joinpath(tmp, "auto"), o) == "bisection"
                end
                # what this simulation adds to the coverage
                push!(covered, :hydro, uniform ? :uniform : :amr, strip(t.header.ordering) == "bisection" ? :bisection : :hilbert)
                RW.groupsize_of(dir) > 0 && push!(covered, :iogroups)
                info.gravity && push!(covered, :gravity)
                info.rt && push!(covered, :rt)
                :bx_left in info.variable_list && push!(covered, :mhd)
                info.particles && push!(covered, info.descriptor.pversion > 0 ? :particles : :legacy_particles)
                info.sinks && push!(covered, :sinks)
                info.clumps && push!(covered, :clumps)
                isempty(t.boundaries) || push!(covered, :walls)
                Mera.iscosmological(info) && push!(covered, :cosmological)
                rm(tmp; recursive=true)
            end
        end
        if ran == length(matrix)
            @test covered ⊇ Set([:hydro, :amr, :uniform, :hilbert, :bisection, :iogroups, :gravity, :rt, :mhd,
                                 :particles, :legacy_particles, :sinks, :clumps, :walls, :cosmological])
        end
    end

    PUBLIC_AVAILABLE && @testset "a mera file written again keeps all it holds" begin
        fx = PUBLIC_FIXTURES[:sedov3d_grav_part]; o = 3; dir = mktempdir()
        name = "output_00003.jld2"; file = joinpath(dir, name)
        quiet = (verbose=false, show_progress=false)
        info = getinfo(o, fx.path; verbose=false)
        gas, grav, part = gethydro(info; quiet...), getgravity(info; quiet...), getparticles(info; quiet...)
        info.grid_info.amr_header = Dict{Symbol,Any}()              # as in a file from before 1.8.0
        savedata(gas, dir, :write; comments="first run", note="my note", verbose=false)
        savedata(grav, dir, :append; verbose=false)
        savedata(part, dir, :append; verbose=false)
        header(kind) = loaddata(o, dir, kind; verbose=false).info.grid_info.amr_header

        # only the hydro data are brought up to date, the others stay in the file
        @test upgrade_merafile(o, dir; datatypes=[:hydro], verbose=false) == [:hydro]
        @test !isempty(header(:hydro)) && isempty(header(:gravity)) && isempty(header(:particles))
        @test loaddata(o, dir, :hydro; verbose=false).data == gas.data
        @test loaddata(o, dir, :gravity; verbose=false).data == grav.data
        @test loaddata(o, dir, :particles; verbose=false).data == part.data
        @test viewdata(o; path=dir, verbose=false)["hydro"]["comments"] == "first run"
        record = readsidecar(file)
        @test record.status === :unchanged && record["note"] == "my note"
        @test Set(string.(keys(record["result"]["contents"]))) == Set(["hydro", "gravity", "particles"])
        @test readdir(dir) == [name, name * ".meta.json"]
        @test Set(upgrade_merafile(o, dir; verbose=false)) == Set([:hydro, :gravity, :particles])
        @test !isempty(header(:gravity)) && !isempty(header(:particles))
        @test haskey(loaddata(o, dir, :gravity; verbose=false).used_descriptors, :parents)
        @test_throws ErrorException upgrade_merafile(o, dir; datatypes=[:sinks], verbose=false)

        # a data type that cannot be read stops the upgrade, and the old file stays
        Mera.JLD2.jldopen(f -> (f["clumps/info"] = 1; f["clumps/data"] = 2), file, "a+")
        before = read(file)
        @test_throws Exception upgrade_merafile(o, dir; verbose=false)
        @test read(file) == before && readdir(dir) == [name, name * ".meta.json"]

        # the file of `convertdata` matches its sidecar, and keeps its statistics in an upgrade
        conv = mktempdir()
        convertdata(o; path=fx.path, fpath=conv, quiet...)
        record = readsidecar(joinpath(conv, name))
        @test record.status === :unchanged
        @test Set(string.(keys(record["result"]["contents"]))) == Set(["hydro", "gravity", "particles"])
        @test record["result"]["contents"]["hydro"]["rows"] == length(gas.data)
        upgrade_merafile(o, conv; verbose=false)
        @test haskey(viewdata(o; path=conv, verbose=false), "convertstat")
        @test readsidecar(joinpath(conv, name)).status === :unchanged
    end

    # What the data do not say (walls, ordering, the energy rule of the parents, the files written once
    # per output) is taken from the original output, also when its files lie in IO groups.
    PUBLIC_AVAILABLE && isdir(PUBLIC_FIXTURES[:sedov3d_iogroups].path) &&
    @testset "the original lies in IO groups" begin
        fx = PUBLIC_FIXTURES[:sedov3d_iogroups]; o = fx.output; tmp = mktempdir()
        name = "output_" * lpad(o, 5, '0'); own = mkpath(joinpath(tmp, "own"))
        cp(joinpath(fx.path, name), joinpath(own, name))
        gas = gethydro(getinfo(o, own, verbose=false); verbose=false, show_progress=false)
        @test Mera._original_dir(gas.info) == joinpath(own, name)
        writeramses(3; hydro=gas, outpath=joinpath(tmp, "w"), verbose=false)
        once(d) = filter(f -> isfile(joinpath(d, f)) && !occursin(r"\.out\d+$", f), readdir(d))
        @test once(joinpath(tmp, "w", name)) == once(joinpath(own, name, "group_00001"))
        @test compareramses(o, own, joinpath(tmp, "w")).same_tree
        # writing over the original would delete it: refused, even with overwrite
        @test_throws ErrorException writeramses(3; hydro=gas, outpath=own, overwrite=true, verbose=false)
        @test isfile(RW.amr_filename(joinpath(own, name), o, 1))
        # mera files of older versions keep the names of the namelist groups as they were written
        info = deepcopy(gas.info)
        groups = Dict(k => v for (k, v) in info.namelist_content)
        empty!(info.namelist_content)
        for (k, v) in groups; info.namelist_content[lowercase(string(k))] = v; end
        for group in ("&RUN_PARAMS", "&AMR_PARAMS")
            @test !isempty(Mera._nml_group(info, group)) && Mera._nml_group(info, group) == Mera._nml_group(gas.info, group)
        end
        rm(tmp; recursive=true)
    end

    # Three community samples, run when present:
    # * an MHD tube on an AMR grid with outflow walls and neither a hydro descriptor nor a
    #   namelist.txt: the walls, the ghost width and the variable layout are all inferred;
    # * a RAMSES-RT run: photon densities are written as rt_c × Np, and rt_c is zero below
    #   levelmin, while the fluxes there are averages of the children;
    # * a cosmological run from an older RAMSES: legacy particle files (no descriptor, stars
    #   numbered apart from dark matter, metallicity after the birth time), gravity files with the
    #   forces only, and no namelist, so interpol_var is read from the stored parents.
    for key in (:ramses_mhd_amr, :rt_stromgren, :yt_cosmo)
        (@isdefined(DATASETS) && haskey(DATASETS, key) && isdir(DATASETS[key].path)) || continue
        @testset "$key" begin
            ds = DATASETS[key]; o = ds.output; q = (verbose=false, show_progress=false)
            info = getinfo(o, ds.path, verbose=false); tmp = mktempdir()
            repartition(o, ds.path, 3; outpath=joinpath(tmp, "r3"), verbose=false)
            c = compareramses(o, ds.path, joinpath(tmp, "r3"))
            @test c.same_tree && all(v -> all(iszero, v), values(c.maxdiff)) && c.particle_maxdiff == (0.0, 0.0)
            gas  = gethydro(info; q...)
            rt   = info.rt        ? getrt(info; q...)        : nothing
            grav = info.gravity   ? getgravity(info; q...)   : nothing
            part = info.particles ? getparticles(info; q...) : nothing
            @test first(restart_completeness(gas; rt, gravity=grav, particles=part))
            Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
                writeramses(3; hydro=gas, rt, gravity=grav, particles=part, outpath=joinpath(tmp, "w3"), verbose=false)
            end
            c = compareramses(o, ds.path, joinpath(tmp, "w3"))
            @test c.same_tree
            @test maximum(c.maxdiff["hydro"]) < 1e-13
            haskey(c.maxdiff, "rt") && @test all(iszero, c.maxdiff["rt"])
            if key == :yt_cosmo
                @test info.gravity_variable_list == [:ax, :ay, :az]
                @test :metals in propertynames(columns(part.data))
                @test c.nparticles[1] == c.nparticles[2] && c.particle_ids_match && c.particle_maxdiff == (0.0, 0.0)
                cl = compareramses(o, ds.path, joinpath(tmp, "w3"); leaves_only=true)
                @test all(iszero, cl.maxdiff["grav"])
                # Mera reads the written legacy files back to the same particles
                p2 = getparticles(getinfo(o, joinpath(tmp, "w3"), verbose=false); q...)
                a, b = columns(part.data), columns(p2.data)
                pa, pb = sortperm(collect(zip(a.id, a.birth, a.x))), sortperm(collect(zip(b.id, b.birth, b.x)))
                @test all(getproperty(a, k)[pa] == getproperty(b, k)[pb] for k in propertynames(a))
            end
            rm(tmp; recursive=true)
        end
    end
end
