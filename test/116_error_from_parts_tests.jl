# ============================================================================
# 116_error_from_parts_tests.jl: profile(...; parts=2) and its error of the mean
# ============================================================================
# `sem` counts every cell as an independent measurement, `mean_err` compares parts of the region. The references here
# are made-up data with a known error, a direct calculation that leaves out one part after the other, and the octants
# of a public simulation, computed outside of Mera.

using Random

# Gas that fills the box, with random numbers in its columns, or with the columns given. The cells have level 5, or
# with `refined` level 4 and only in the middle level 5.
function _gas_box(rng; refined=false, columns...)
    gas = synthetic_clumps(; lmax=5).gas
    cells(n) = [(cx, cy, cz) for cx in 1:n for cy in 1:n for cz in 1:n]
    middle(cell) = all(in(5:12), cell)
    rows = [(5, c...) for c in cells(32) if !refined || middle(cld.(c, 2))]
    refined && (rows = [[(4, c...) for c in cells(16) if !middle(c)]; rows])
    level, cx, cy, cz = (getindex.(rows, i) for i in 1:4)
    n = length(rows)
    random = (rho=exp.(randn(rng, n)), vx=randn(rng, n), vy=randn(rng, n), vz=randn(rng, n), p=rand(rng, n))
    all_columns = merge((; level, cx, cy, cz), random, NamedTuple(columns))
    gas.data = IndexedTables.table(all_columns; pkey=[:level, :cx, :cy, :cz])
    gas.lmin = gas.info.levelmin = refined ? 4 : 5
    return gas
end

# ---- a direct calculation ----
# the part of every row, from the extent of the chosen rows
function _part_by_hand(data, chosen, number; half=0.0)
    part, step = ones(Int, length(chosen)), 1
    for (axis, n) in zip((:x, :y, :z), number)
        at = getvar(data, axis)
        lo, hi = minimum((at .- half)[chosen]), maximum((at .+ half)[chosen])
        part .+= step .* clamp.(floor.(Int, (at .- lo) ./ (hi - lo) .* n), 0, n - 1)
        step *= n
    end
    return part
end
# the errors from the means without part 1, without part 2, and so on
function _leaving_out(data, xvar, yvar, chosen, part; kw...)
    whole = profile(data, xvar, yvar; mask=chosen, kw...)
    without = [profile(data, xvar, yvar; mask=chosen .& (part .!= j), kw...) for j in 1:maximum(part)]
    return map(eachindex(whole.mean)) do b
        share = [1 - p.sum[b] / whole.sum[b] for p in without]
        moved = [share[j] < 1e-12 ? 0.0 : without[j].mean[b] - whole.mean[b] for j in eachindex(share)]
        nparts = count(>(1e-12), share)
        (; nparts, err=nparts < 4 ? NaN : sqrt(sum(abs2, (1 .- share) .* moved) / (1 - sum(abs2, share))),
         equal=(g = length(share); sqrt((g - 1) / g * sum(abs2, moved .- mean(moved)))))
    end
end

@testset "error of the mean from parts of the region" begin
    quiet = (verbose=false, show_progress=false)
    rms(x) = sqrt(mean(abs2, x))
    velocities = [:vx, :vy, :vz]
    of(p, stat) = reduce(vcat, [p.fields[v][stat] for v in velocities])
    in_cells(f) = [f((cx, cy, cz)) for cx in 1:32 for cy in 1:32 for cz in 1:32]    # in the order of the table

    # ---- made-up data with a known error ----
    @testset "independent values: as large as sem, within its scatter" begin
        noise = _gas_box(MersenneTwister(1))
        for weight in (:volume, :mass)
            p = profile(noise, :p, velocities; nbins=40, weight, parts=2)
            ratio = of(p, :mean_err) ./ of(p, :sem)
            @test 0.8 < rms(ratio) < 1.2
            @test 0.18 < std(ratio) < 0.4                               # 0.27 = 1/sqrt(2 * 7) for 8 parts
            @test all(==(8), of(p, :nparts))
        end
    end

    @testset "one value for the 64 cells of a block" begin
        block = in_cells(c -> 1 + sum((c .- 1) .÷ 4 .* (1, 8, 64)))
        truth = 1 / sqrt(512)                                           # 512 blocks, their values scatter by 1
        runs = map(1:20) do seed
            rng = MersenneTwister(seed)
            blocks = _gas_box(rng; (v => randn(rng, 512)[block] for v in velocities)...)
            profile(blocks, :p, velocities; nbins=1, weight=:volume, parts=2)
        end
        gather(stat) = reduce(vcat, of.(runs, stat))
        @test 0.7 < std(gather(:mean)) / truth < 1.3
        @test 0.85 < rms(gather(:mean_err)) / truth < 1.15
        @test all(gather(:sem) .< truth / 7)                            # the 64 cells count as 64 measurements
        # to draw cells at random does not help
        blocks = _gas_box(MersenneTwister(1); vx=randn(MersenneTwister(1), 512)[block])
        low, high = profile(blocks, :p, :vx; nbins=1, weight=:volume, bootstrap=40).mean_ci
        @test (high - low) / 2 < truth / 2
    end

    @testset "hot gas is thin: the weight belongs to the value" begin
        # The pressure is the same everywhere, so T goes as 1/rho and its mean by mass as 1/mean(rho). The cells are
        # independent, and still sem is three times too large.
        rng, cells, sigma = MersenneTwister(1), 32^3, 1.5
        truth = sqrt(expm1(sigma^2) / cells)                            # the relative error of the mean of rho
        runs = map(1:20) do _
            box = _gas_box(rng; rho=exp.(sigma .* randn(rng, cells)), p=ones(cells))
            p = profile(box, :vx, :T; nbins=1, parts=2)
            (sem=p.sem[1] / p.mean[1], parts=p.mean_err[1] / p.mean[1])
        end
        @test all(run -> run.sem > 2truth, runs)
        @test 0.8 < rms(getfield.(runs, :parts)) / truth < 1.2
    end

    @testset "dense gas decides the mean by mass" begin
        # Blocks with a density of their own, 8 in each of 64 parts. In many boxes the density by mass scatters by its
        # true error. The jackknife for unequal parts finds half of it: it takes a heavy part for one with many
        # measurements.
        rng = MersenneTwister(1)
        rho = exp.(randn(rng, 8, 64, 20_000))
        truth = std(sum(abs2, rho[:, :, i]) / sum(rho[:, :, i]) for i in axes(rho, 3))
        sums(f, i) = vec(sum(f, rho[:, :, i], dims=1))
        found = [Mera._mean_error(sums(identity, i), sums(abs2, i)) for i in 1:2000]
        @test 0.8 < rms(found) / truth < 1.1
        # parts with very different numbers of independent values, all with the same scatter
        count = [2, 3, 5, 10, 20, 50, 100, 200]
        found = [Mera._mean_error(count, count .* randn(rng, 8) ./ sqrt.(count)) for _ in 1:20_000]
        @test 0.97 < rms(found) * sqrt(sum(count)) < 1.03
    end

    # ---- against a direct calculation ----
    agree(p, direct) =
        isapprox(p.mean_err, [d.err for d in direct]; nans=true) && p.nparts == [d.nparts for d in direct]

    gas = _gas_box(MersenneTwister(2); refined=true)
    n = length(gas.data)
    all_rows = trues(n)
    x, size_of = getvar(gas, :x), getvar(gas, :cellsize)
    some = (x .< 0.55 * gas.boxlen) .& (rand(MersenneTwister(3), n) .< 0.7)          # not in the middle of the box
    edges = collect(range(0, 1, length=6))

    @testset "leaving out one part after the other" begin
        half = size_of ./ 2
        # the octants of the whole box have equal volumes: there it is the usual jackknife
        by_volume = (edges=[0.0, 1.0], weight=:volume)
        direct = _leaving_out(gas, :p, :vx, all_rows, _part_by_hand(gas, all_rows, (2, 2, 2); half); by_volume...)
        p = profile(gas, :p, :vx; by_volume..., parts=2)
        @test agree(p, direct) && p.mean_err[1] ≈ direct[1].equal && p.parts == (2, 2, 2)
        for chosen in (all_rows, some), number in ((2, 2, 2), (3, 2, 1)), weight in (:volume, :mass, :none)
            part = _part_by_hand(gas, chosen, number; half)
            p = profile(gas, :p, [:vx, :rho]; edges, weight, mask=chosen, parts=number)
            for v in (:vx, :rho)
                @test agree(p.fields[v], _leaving_out(gas, :p, v, chosen, part; edges, weight))
            end
        end
        stars = synthetic_clumps(; lmax=5).particles
        chosen = trues(length(stars.data))
        shells = [0.0, 0.2, 0.5, 1.0] .* stars.boxlen
        direct = _leaving_out(stars, :r_sphere, :vz, chosen, _part_by_hand(stars, chosen, (2, 2, 2)); edges=shells)
        @test agree(profile(stars, :r_sphere, :vz; edges=shells, parts=2), direct)
    end

    @testset "the pixels of a map" begin
        map_of = projection(gas, :sd; center=[:bc], quiet...)
        sd = map_of.maps[:sd]
        halves(n) = (1:n÷2, n÷2+1:n)
        quarters(A) = [mean(filter(isfinite, A[i, j])) for i in halves(size(A, 1)), j in halves(size(A, 2))]
        p = profile(map_of, :sd; xvar=:x, nbins=1, parts=2)
        @test p.mean_err[1] ≈ std(quarters(sd)) / 2 && p.nparts == [4] && p.parts == (2, 2)
        sd[1:4, :] .= NaN                                               # the extent is that of the other pixels
        @test profile(map_of, :sd; xvar=:x, nbins=1, parts=2).mean_err[1] ≈ std(quarters(sd[5:end, :])) / 2
        @test profile(map_of, :sd; xvar=:x, nbins=2, parts=(4, 2)).nparts == [4, 4]
        @test_throws ArgumentError profile(map_of, :sd; parts=(2, 2, 2))
    end

    if PUBLIC_AVAILABLE && isdir(PUBLIC_FIXTURES[:cosmo3d].path)
        @testset "the density of cosmo3d" begin
            # the jackknife over the octants of the box, computed outside of Mera
            path = PUBLIC_FIXTURES[:cosmo3d].path
            info = getinfo(last(checkoutputs(path; verbose=false).outputs), path; verbose=false)
            cells = gethydro(info; quiet...)
            p = profile(cells, :rho, :rho; nbins=1, weight=:volume, parts=2)
            @test round(p.mean[1], digits=5) == 0.14173 && round(p.sem[1], digits=5) == 0.00121
            @test round(p.mean_err[1], digits=5) == 0.01028 && p.nparts == [8]
            q = profile(cells, :rho, [:rho, :T]; nbins=1, parts=2).fields[:rho]             # by mass, 0.53 ± 0.22
            @test q.mean_err[1] > 10 * q.sem[1] && 0.3 < q.mean_err[1] / q.mean[1] < 0.5
        end
    end

    # ---- which parts ----
    @testset "the parts follow the data that count" begin
        # a ball beside the middle of the box: the planes go through the ball, not through the box
        ball = profile(gas, :r_sphere, :rho; center=[0.25, 0.25, 0.25], xrange=(0, 0.2gas.boxlen), nbins=3, parts=2)
        @test ball.nparts == [8, 8, 8] && all(isfinite, ball.mean_err)
        # bins along an axis lie in four of eight parts
        layers(parts) = profile(gas, :z, :rho; nbins=4, parts)
        @test layers(2).nparts == fill(4, 4) && layers((4, 4, 1)).nparts == fill(16, 4)
        @test isequal(layers([4, 4, 1]).mean_err, layers((4, 4, 1)).mean_err)
    end

    @testset "empty bins, few parts, a single cell" begin
        ask(; kw...) = profile(gas, :p, :vx; edges=[-2.0, -1.0, 0.0, 1.0], kw...)
        p = ask(parts=2)
        @test p.count == [0, 0, n] && p.nparts == [0, 0, 8] && isequal(isnan.(p.mean_err), [true, true, false])
        three = ask(parts=(3, 1, 1))
        @test three.nparts == [0, 0, 3] && all(isnan, three.mean_err) && isfinite(three.mean[3])
        @test isfinite(ask(parts=(4, 1, 1)).mean_err[3])
        for data in (gas, synthetic_clumps(; lmax=5).particles)          # one cell, one particle
            one_row = [i == 5 for i in 1:length(data.data)]
            single = profile(data, :vy, :vx; nbins=3, mask=one_row, parts=2)
            @test sum(single.count) == 1 && maximum(single.nparts) == 1 && all(isnan, single.mean_err)
        end
        @test profile(gas, :p, :vx; edges=[5.0, 6.0], parts=2).nparts == [0]           # no row at all
        # weights: none, below zero, and nearly all in one cell
        heavy = fill(1e-25, n); heavy[7] = 1.0
        @test ask(weight=zeros(n), parts=2).nparts == [0, 0, 0] && all(isnan, ask(weight=zeros(n), parts=2).mean_err)
        @test all(isnan, ask(weight=-ones(n), parts=2).mean_err)
        @test ask(weight=heavy, parts=2).nparts[3] == 8 && ask(weight=heavy, parts=2).mean_err[3] >= 0
        # a particle without a place counts in the mean, but in no part
        stars = synthetic_clumps(; lmax=5).particles
        lost = [i == 5 for i in 1:length(stars.data)]
        without = profile(stars, :vy, :vx; nbins=1, mask=.!lost, parts=2)
        stars.data = IndexedTables.transform(stars.data, :x => ifelse.(lost, NaN, IndexedTables.select(stars.data, :x)))
        with = profile(stars, :vy, :vx; nbins=1, parts=2)
        @test with.count == without.count .+ 1 && with.mean_err ≈ without.mean_err && with.nparts == without.nparts
        stars.data = IndexedTables.transform(stars.data, :z => fill(NaN, length(lost)))
        @test profile(stars, :vy, :vx; nbins=1, parts=2).nparts == [0]
        # a value that is not a number spoils its own bin only
        broken = _gas_box(MersenneTwister(4); vx=[i == 1 ? NaN : 1.0 * isodd(i) for i in 1:32^3])
        q = profile(broken, :z, :vx; nbins=2, parts=2)
        @test isequal(isnan.(q.mean), isnan.(q.mean_err)) && count(isnan, q.mean_err) == 1
    end

    # ---- the call ----
    @testset "without parts nothing changes" begin
        same(a, b, names) = all(name -> name === :info || isequal(a[name], b[name]), names)
        plain = (:x, :edges, :count, :sum, :sumw2, :mean, :std, :var, :sem, :neff, :min, :max, :median, :quantiles,
                 :qlevels, :skewness, :kurtosis, :weight, :weight_unit, :xvar, :yvar, :xunit, :unit, :source, :info)
        off, on = profile(gas, :r_sphere, :rho; nbins=7), profile(gas, :r_sphere, :rho; nbins=7, parts=2)
        @test keys(off) == plain && setdiff(keys(on), plain) == [:mean_err, :nparts, :parts] && same(on, off, plain)
        @test keys(profile(gas, :r_sphere, :rho; nbins=7, parts=0)) == plain
        several(; kw...) = profile(gas, :r_sphere, [:rho, :vx]; nbins=7, kw...)
        @test keys(several().fields[:vx]) == plain[6:17]
        @test all(v -> same(several(parts=2).fields[v], several().fields[v], plain[6:17]), (:rho, :vx))
        @test isequal(several(parts=2).fields[:rho].mean_err, on.mean_err)
        both, drawn = (profile(gas, :r_sphere, :rho; nbins=7, bootstrap=5, parts) for parts in (2, 0))
        @test isequal(both.mean_err, on.mean_err) && isequal(both.mean_ci, drawn.mean_ci)
    end

    @testset "one thread and many" begin
        for kw in ((parts=2,), (parts=(3, 2, 2), mask=some, weight=:volume))
            one = Mera.@with_threads 1 profile(gas, :r_sphere, velocities; nbins=9, kw...)
            many = profile(gas, :r_sphere, velocities; nbins=9, kw...)
            @test all(stat -> isequal(of(one, stat), of(many, stat)), (:mean_err, :nparts, :mean))
        end
    end

    @testset "over several snapshots" begin
        kw = (edges=[0.0, 0.3, 1.0], parts=2)
        errors = profiletimeseries(_ -> gas, [1, 2], :p, :vx; field=:mean_err, kw...).M
        @test errors == repeat(profile(gas, :p, :vx; kw...).mean_err, 1, 2)
    end

    @testset "what `parts` cannot be" begin
        for bad in (1, (1, 1, 1), -2, (2, 2), (2, 2, 0), 2.5, "2", nothing, 101)
            @test_throws ArgumentError profile(gas, :rho, :T; parts=bad)
        end
        message(f) = try f(); "" catch e; sprint(showerror, e) end
        @test occursin("one piece", message(() -> profile(gas, :rho, :T; parts=1)))
        @test occursin("needs a yvar", message(() -> profile(gas, :rho; parts=2)))
    end

    @testset "in a file, with its unit" begin
        mktempdir() do dir
            file = joinpath(dir, "profile.h5")
            p = profile(gas, :r_sphere, [:rho, :vx]; nbins=4, unit=:cgs, parts=(2, 2, 1))
            exportdata(p, file; verbose=false)
            Mera.HDF5.h5open(file) do h
                unit_of(name) = read(Mera.HDF5.attributes(h[name])["unit"])
                @test unit_of("fields.rho.mean_err") == unit_of("fields.rho.mean") != unit_of("fields.vx.mean_err")
                @test length(read(h["fields.vx.nparts"])) == 4
            end
            settings = Mera.JSON3.read(read(file * ".meta.json", String))["result"]["attributes"]
            @test settings["fields.rho.parts"] == [2, 2, 1]
        end
    end

    # ---- wstat and profile ----
    @testset "wstat and a profile with one bin" begin
        rho, volume = getvar(gas, :rho), getvar(gas, :volume)
        s, p = wstat(rho, volume), profile(gas, :p, :rho; nbins=1, weight=:volume)
        @test s.mean ≈ p.mean[1] && s.std ≈ p.std[1] && (s.min, s.max) == (p.min[1], p.max[1])
        # the median of a profile is a value of the data, that of wstat lies between it and the one before
        order = sortperm(rho)
        k = findfirst(>=(sum(volume) / 2), cumsum(volume[order]))
        @test p.median[1] == rho[order[k]] && rho[order[k-1]] <= s.median <= rho[order[k+1]]
        @test wstat([1.0, 2.0, 3.0, 4.0]).median == wstat([1.0, 2.0, 3.0, 4.0], ones(4)).median == 2.5
        # the shape has weights in a profile only
        third(w) = sum(w .* (rho .- s.mean) .^ 3) / sum(w)
        @test p.skewness[1] ≈ third(volume) / p.std[1]^3
        @test s.skewness ≈ third(ones(n)) / mean(abs2, rho .- s.mean)^1.5
    end
end
