# 106_files_of_a_region_tests.jl: a region finds its data in every file that holds some.
#
# RAMSES gives a grid (2 x 2 x 2 cells) to the file that owns the centre of the grid. Up to version
# 1.12.1 Mera read only the files that own the place of the region, so a small region in a coarse
# cell at the edge of a domain came back empty. First the choice of the files is tested on made-up
# domains, then regions of real outputs are compared with the same cells of the full output.

using Random

@testset verbose=true "files of a region" begin
    W = Mera.RamsesWriter
    limits(lo, hi) = [lo[1], hi[1], lo[2], hi[2], lo[3], hi[3]]

    # domains with walls at random places of the Hilbert curve
    function domains(rnd, ncpu, levelmin, levelmax, boxlen)
        info = Mera.InfoType()
        info.ncpu = ncpu; info.ndim = 3; info.boxlen = boxlen; info.levelmin = levelmin; info.levelmax = levelmax
        info.grid_info = Mera.GridInfoType(); info.grid_info.nlevelmax = levelmax
        total = 8.0^(levelmax + 1)
        info.grid_info.bound_key = [0.0; sort(floor.(rand(rnd, ncpu - 1) .* total)); total]
        return info
    end
    # the file of the grid of `level` around the place p (fractions of the box)
    centre(p, level) = Tuple((floor.(p .* 2^(level - 1)) .+ 0.5) ./ 2^(level - 1))
    function file_of_grid(info, p, level, walls = info.grid_info.bound_key)
        W.domain_of_key(W.point_key(centre(p, level) .* info.boxlen, info.boxlen, 1, info.levelmax), walls)
    end
    # a box of random shape inside the unit box, from about its size down to a finest cell and below
    function random_box(rnd, levelmax)
        width = 2.0^(-rand(rnd) * (levelmax + 2)) .* (0.1 .+ 0.9 .* rand(rnd, 3))
        lo = rand(rnd, 3) .* (1 .- width)
        return lo, lo .+ width
    end

    @testset "made-up domains: levels $lmin to $lmax, $ncpu files" for (lmin, lmax, ncpu, boxlen) in
            ((3, 7, 64, 1.0), (6, 13, 5000, 48.0), (7, 20, 300, 0.7))
        rnd  = MersenneTwister(106)
        info = domains(rnd, ncpu, lmin, lmax, boxlen)

        cells = particles = 0                                   # how many files were missed
        for _ in 1:300
            lo, hi = random_box(rnd, lmax)
            upto   = rand(rnd, lmin:lmax)
            files  = Mera._files_in_region(info, limits(lo, hi); lmax=upto)
            @test issorted(files) && allunique(files)
            nearby = Mera._files_in_region(info, limits(lo, hi); drift=1)
            for level in lmin:lmax, _ in 1:4
                p = lo .+ rand(rnd, 3) .* (hi .- lo)            # a place inside the region
                level <= upto && (cells += !(file_of_grid(info, p, level) in files))
                start = mod.(p .+ (2 .* rand(rnd, 3) .- 1) ./ 2^level, 1)      # up to one cell away
                particles += !(file_of_grid(info, start, level) in nearby)
            end
        end
        @test cells == 0
        @test particles == 0

        # every file: the whole box, two domains per file (overload=2), and ordering='bisection'
        region = [0.4, 0.45, 0.4, 0.45, 0.4, 0.45]
        @test length(Mera._files_in_region(info, region)) < ncpu
        @test Mera._files_in_region(info, [0., 1., 0., 1., 0., 1.]) == 1:ncpu
        info.grid_info.bound_key ./= 2
        @test Mera._files_in_region(info, region) == 1:ncpu
        fill!(info.grid_info.bound_key, NaN)
        @test Mera._files_in_region(info, region) == 1:ncpu
    end

    @testset "few needless files" begin
        rnd  = MersenneTwister(4)
        info = domains(rnd, 5000, 6, 13, 1.0)
        for width in (0.01, 0.1, 0.3)
            lo, hi = fill(0.3 - width / 2, 3), fill(0.3 + width / 2, 3)
            files  = Mera._files_in_region(info, limits(lo, hi))
            owners = unique(file_of_grid(info, lo .+ rand(rnd, 3) .* width, 13) for _ in 1:20_000)
            @test issubset(owners, files)
            @test length(files) <= 1.3 * length(owners) + 3
        end
    end

    @testset "walls that the info file gives rounded" begin
        # with 20 levels the keys have 19 digits, and info_*.txt writes 15
        rnd  = MersenneTwister(2)
        info = domains(rnd, 2, 7, 20, 1.0)
        found = Bool[]
        while length(found) < 50
            p   = rand(rnd, 3)
            key = W.point_key(centre(p, 20), 1.0, 1, 20)
            info.grid_info.bound_key[2] = round(key, sigdigits=15)
            info.grid_info.bound_key[2] > key || continue       # the true wall lies at the key: file 2
            push!(found, 2 in Mera._files_in_region(info, limits(p, p .+ 1e-9)))
        end
        @test all(found)
    end

    if PUBLIC_AVAILABLE
        # A region must hold the same cells (particles), with the same values and the same :cpu, as
        # the full output has there. `inside` is the rule of the reader.
        function compare(load, info, lo, hi, full, inside)
            part = load(; xrange=[lo[1], hi[1]], yrange=[lo[2], hi[2]], zrange=[lo[3], hi[3]]).data.columns
            rows = findall(inside(full, lo, hi), eachindex(full.cpu))
            return !isempty(rows) && all(k -> getproperty(part, k) == getproperty(full, k)[rows], propertynames(full))
        end
        cells_inside(info) = (c, lo, hi) -> function (q)
            n = 2.0^(hasproperty(c, :level) ? c.level[q] : info.levelmin)
            all(floor(lo[d] * n) < (c.cx[q], c.cy[q], c.cz[q])[d] <= floor(hi[d] * n) + 1 for d in 1:3)
        end
        particles_inside(info) = (p, lo, hi) -> q ->
            all(lo[d] * info.boxlen <= (p.x[q], p.y[q], p.z[q])[d] <= hi[d] * info.boxlen for d in 1:3)
        quiet = (verbose=false, show_progress=false)

        @testset "$run: regions of $kind" for (run, kind) in ((:cosmo3d, :hydro), (:cosmo3d, :gravity),
                (:stromgren3d, :rt), (:sedov3d_grav_part, :particles), (:sedov3d_bisection, :hydro))
            f = PUBLIC_FIXTURES[run]; info = getinfo(last(checkoutputs(f.path; verbose=false).outputs), f.path; verbose=false)
            load = kind === :hydro     ? (; kw...) -> gethydro(info, [:cpu, :rho, :vx]; quiet..., kw...) :
                   kind === :gravity   ? (; kw...) -> getgravity(info, [:cpu, :epot]; quiet..., kw...) :
                   kind === :rt        ? (; kw...) -> getrt(info, [:cpu, :Np1]; quiet..., kw...) :
                                         (; kw...) -> getparticles(info, [:cpu, :vx, :mass]; quiet..., kw...)
            full   = load().data.columns
            inside = kind === :particles ? particles_inside(info) : cells_inside(info)
            rnd    = MersenneTwister(3)

            # regions of random size around random cells or particles
            place(q) = kind === :particles ? (full.x[q], full.y[q], full.z[q]) ./ info.boxlen :
                       ((full.cx[q], full.cy[q], full.cz[q]) .- 0.5) ./ 2.0^(hasproperty(full, :level) ? full.level[q] : info.levelmin)
            same = map(1:40) do _
                p = place(rand(rnd, eachindex(full.cpu))); w = 10.0^(-4rand(rnd))
                compare(load, info, max.(p .- w .* rand(rnd), 0.0), min.(p .+ w .* rand(rnd), 1.0), full, inside)
            end
            @test all(same)

            # those that lie in another file than the one that owns their place in the box
            walls = info.grid_info.bound_key
            owner(q) = W.domain_of_key(W.point_key(place(q) .* info.boxlen, info.boxlen, 1, info.levelmax), walls)
            away = any(isnan, walls) ? Int[] : filter(q -> owner(q) != full.cpu[q], eachindex(full.cpu))
            run in (:cosmo3d, :sedov3d_grav_part) && @test length(away) > 10
            @test all(q -> compare(load, info, max.(place(q) .- 1e-4, 0.0), place(q) .+ 1e-4, full, inside), first(away, 50))

            # beside the box there is nothing: a table without rows, with the same columns
            nothing_there = load(; range_unit=:kpc, xrange=[2, 3] .* info.boxlen .* info.scale.kpc).data.columns
            @test isempty(nothing_there) && eltype(nothing_there) == eltype(full)
        end

        # A large output need not be there as a whole: a region loads from a copy with only its files.
        @testset "$run: a copy with the files of one region" for (run, kinds) in ((:cosmo3d, ("hydro", "grav", "part")), (:sedov3d_iogroups, ("hydro",)))
            f = PUBLIC_FIXTURES[run]; output = last(checkoutputs(f.path; verbose=false).outputs)
            info   = getinfo(output, f.path; verbose=false)
            gas    = gethydro(info, [:cpu, :rho]; quiet...).data.columns
            function around(q)                                                # the box around cell q
                centre = ([gas.cx[q], gas.cy[q], gas.cz[q]] .- 0.5) ./ 2.0^(hasproperty(gas, :level) ? gas.level[q] : info.levelmin)
                return max.(centre .- 0.02, 0.0), min.(centre .+ 0.02, 1.0)
            end
            files(q) = Mera._files_in_region(info, limits(around(q)...); drift=1)
            q      = argmin(length ∘ files, rand(MersenneTwister(6), eachindex(gas.cpu), 50))
            lo, hi = around(q)
            region = (xrange=[lo[1], hi[1]], yrange=[lo[2], hi[2]], zrange=[lo[3], hi[3]], quiet...)
            needed = union(1, files(q))                                       # getinfo reads file 1
            @test length(needed) < info.ncpu

            copy = mktempdir()
            number(name) = (m = match(r"\.out(\d+)$", name); m === nothing ? 1 : parse(Int, m[1]))
            function bring(files)
                for (dir, _, names) in walkdir(joinpath(f.path, "output_" * lpad(output, 5, '0'))), name in names
                    number(name) in files || continue
                    folder = mkpath(joinpath(copy, relpath(dir, f.path)))
                    cp(joinpath(dir, name), joinpath(folder, name); force=true)
                end
            end
            bring(needed)
            part = getinfo(output, copy; verbose=false)
            gone = setdiff(1:info.ncpu, needed)
            for (kind, load) in (("hydro", gethydro), ("grav", getgravity), ("part", getparticles))
                kind in kinds || continue
                a, b = load(info; region...), load(part; region...)
                @test length(b.data) > 0 && a.data == b.data
                @test_throws "number $(Mera._number_ranges(gone)). Without them" load(part; quiet...)     # the whole box
            end
            bring(gone)                                                       # and with the other files, the whole box
            @test gethydro(part; quiet...).data == gethydro(info; quiet...).data
        end
    end

    @testset "part of an output in groups of $n" for n in (1, 3, 4, 16)
        rnd, ncpu = MersenneTwister(n), 50
        for _ in 1:20
            path  = mktempdir()
            there = Set{Int}()
            for more in (rand(rnd, 1:3), rand(rnd, 1:20), ncpu)               # files that come later are found as well
                for r in union(1, randperm(rnd, ncpu)[1:more])
                    folder = mkpath(joinpath(path, "output_00007", "group_" * lpad(cld(r, n), 5, '0')))
                    touch(joinpath(folder, "part_00007.out" * lpad(r, 5, '0')))
                    r == 1 && touch(joinpath(folder, "info_00007.txt"))
                    push!(there, r)
                end
                part = Mera.createpath(7, path).particles
                @test all(r -> isfile(Mera.getproc2string(part, r)) == (r in there), 1:ncpu)
            end
        end
    end

    @testset "storageoverview counts every file, in $(n == 0 ? "one folder" : "groups of $n")" for n in (0, 1, 3)
        path, ncpu, expected = mktempdir(), 7, Dict{Symbol,Int}()
        folder(r) = mkpath(joinpath(path, "output_00007", n == 0 ? "" : "group_" * lpad(cld(r, n), 5, '0')))
        for (key, name, size) in ((:amr, "amr", 1000), (:hydro, "hydro", 700), (:gravity, "grav", 400), (:particle, "part", 90))
            foreach(r -> write(joinpath(folder(r), "$(name)_00007.out0000$r"), zeros(UInt8, size + r)), 1:ncpu)
            expected[key] = ncpu * size + sum(1:ncpu)
        end
        write(joinpath(folder(1), "info_00007.txt"), "x"^50)
        expected[:folder] = sum(values(expected)) + 50
        info = Mera.InfoType()
        info.output, info.path, info.fnames, info.simcode = 7, path, Mera.createpath(7, path), "RAMSES"
        info.hydro = info.gravity = info.particles = true
        info.clumps = info.rt = info.sinks = false
        info.mtime = info.ctime = Mera.Dates.now()
        text = tempname()
        found = open(io -> redirect_stdout(() -> storageoverview(info), io), text, "w")
        @test all(found[key] == size for (key, size) in expected)
        @test found[:clump] == found[:rt] == found[:sink] == 0 && !occursin("NaN", read(text, String))
        @test found == storageoverview(info, verbose=false)
    end

    @testset "numbers as ranges" begin
        @test Mera._number_ranges([1, 2, 3, 7, 9, 10]) == "1-3, 7, 9-10"
        @test Mera._number_ranges([5]) == "5" && Mera._number_ranges(Int[]) == ""
    end
end
