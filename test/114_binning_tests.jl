# ============================================================================
# 114_binning_tests.jl: the fast way to bin gives what the plain way gives
# ============================================================================
# `profile`, `phase` and `profile3d` compute the bin of a row and spread the work over the threads. Here the same
# numbers are made the plain way: search the bin of every value, collect its rows, add them up one after the other,
# sort them. Both must agree in every bit, for edges and values that are hard for a computed bin, whatever the number
# of threads.

using Random

@testset "binning: computed and in parallel, as if searched one by one" begin
    # ---- the plain way ----
    function searched(v, edges)
        b = searchsortedlast(edges, v)
        return b < length(edges) ? b : v <= edges[end] ? length(edges) - 1 : 0
    end
    added(values) = foldl(+, values; init=0.0)
    function quantile_of(y, w, q)
        added(w) > 0 || return NaN
        keep = isfinite.(y)
        y, w = y[keep], w[keep]
        order = sortperm(y)
        reached = accumulate(+, w[order])
        return y[order[clamp(searchsortedfirst(reached, q * added(w)), 1, length(y))]]
    end
    smallest(values) = isempty(values) ? NaN : minimum(values)
    largest(values) = isempty(values) ? NaN : maximum(values)
    same(a, b) = isequal(vec(a), vec(b))

    @testset "the bin of a value" begin
        lin(lo, hi, n) = collect(range(lo, hi, length=n + 1))
        even = [lin(0, 1, 10), lin(-3.7, 12.1, 97), lin(-1, 1, 1000), lin(1e-9, 1e9, 7), lin(5.0, 5.0 + 1e-12, 6),
                [2.0, 3.0], [0.0, 0.4, 0.8, 1.0], [1.0, 2.0, 4.0, 8.0, 9.0], [0.0, 1.0, 1.0, 2.0], [-1.0, 0.0, 1.0],
                [-0.0, 1.0, 2.0], [1, 2, 3], Float32[0, 1, 2],
                10 .^ lin(-28, -20, 100), 10 .^ lin(-0.3, 0.2, 33), exp.(lin(-600, 600, 50))]
        uneven = [[0.0, 1.0, 2.0, 100.0], [1.0, 1.1, 1.2, 50.0], [-Inf, 0.0, Inf], [2.0, 1.0], [0.0, 1.5, 1.4, 3.0],
                  [1.0, 1.0], [0.0, NaN, 2.0]]
        rng = MersenneTwister(1)
        for (kind, sets) in (Mera._EvenEdges => even, AbstractVector => uneven), edges in sets
            fast, nb = Mera._with_spacing(edges), length(edges) - 1
            @test fast isa kind
            ends = Float64.(filter(isfinite, edges))
            lo, hi = extrema(ends)
            values = [ends; nextfloat.(ends); prevfloat.(ends); 0.0; -0.0; NaN; Inf; -Inf;
                      lo .+ (hi - lo) .* rand(rng, 500); exp10.(rand(rng, 200) .* 40 .- 30)]
            @test all(v -> Mera._binindex(fast, v, nb) == searched(v, edges), values)
        end
    end

    # several parts for the threads, equal values, values that are not finite, weights of zero
    n = 300_000
    rng = MersenneTwister(2)
    x, z = randn(rng, n), exp.(2 .* randn(rng, n))
    y = round.(randn(rng, n), digits=2)
    w = rand(rng, n) .* rand(rng, (0.0, 1.0, 1e6), n)
    y[1:5000:end] .= NaN
    x[7:9000:end] .= Inf

    @testset "the range of the data" begin
        for v in (x, y, z, view(z, 1:150_000), Float32.(z), fill(NaN, n), Float64[], [Inf, 2.0, -0.0, 0.0])
            ends = filter(isfinite, v)
            @test all(isequal(Mera._finite_range(v), isempty(ends) ? nothing : extrema(ends)) for _ in 1:20)
        end
    end

    @testset "profile" begin
        for (v, scale, range, edges) in ((x, :linear, nothing, nothing), (z, :log, nothing, nothing),
                                         (z, :linear, (0.5, 3.0), nothing),
                                         (x, :linear, nothing, [-1.0, -0.9, 0.0, 2.5]))
            p = Mera._profile1d(v, w, y, 40, range, scale, [0.1, 0.5]; edges)
            rows = [Int[] for _ in p.x]
            foreach(i -> (b = searched(v[i], p.edges)) > 0 && push!(rows[b], i), 1:n)
            @test p.count == length.(rows) && sum(p.count) > n / 5
            @test same(p.sum, [added(w[r]) for r in rows]) && same(p.sumw2, [added(w[r] .^ 2) for r in rows])
            @test same(p.mean, [added(w[r] .* y[r]) / added(w[r]) for r in rows])
            @test same(p.median, [quantile_of(y[r], w[r], 0.5) for r in rows])
            @test same(p.quantiles[:, 1], [quantile_of(y[r], w[r], 0.1) for r in rows])
            @test same(p.min, [smallest(y[r]) for r in rows]) && same(p.max, [largest(y[r]) for r in rows])
            @test Mera._bin_members(v, p.edges, length(p.x)) == rows
        end
    end

    @testset "phase and profile3d" begin
        plane = Mera._phase2d(x, z, w, y, 12, 9, (-2, 2), nothing, :linear, :log; cstat=:full)
        cube = Mera._phase3d(x, z, y, w, y, 5, 4, 3, nothing, nothing, nothing, :linear, :log, :linear)
        square, box = zeros(12, 9), zeros(5, 4, 3)
        rows = [Int[] for _ in square]
        for i in 1:n
            a, b = searched(x[i], plane.xedges), searched(z[i], plane.yedges)
            a > 0 && b > 0 && (square[a, b] += w[i]; push!(rows[a, b], i))
            a, b, c = searched(x[i], cube.xedges), searched(z[i], cube.yedges), searched(y[i], cube.zedges)
            a > 0 && b > 0 && c > 0 && (box[a, b, c] += w[i])
        end
        @test same(plane.H, square) && same(cube.H, box)
        weighted(f) = [square[k] > 0 ? f(y[rows[k]], w[rows[k]]) : NaN for k in eachindex(square)]
        @test same(plane.mean, weighted((y, w) -> added(y .* w) / added(w)))
        @test same(plane.median, weighted((y, w) -> quantile_of(y, w, 0.5)))
        @test same(plane.max, [largest(y[r]) for r in rows])
    end

    info  = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"); verbose=false)
    cells(; kw...) = gethydro(info; kw..., verbose=false, show_progress=false)

    # a function of the user is called for one bin after the other, and cannot harm the data
    @testset "a function of the user" begin
        gas = cells()
        before = deepcopy(Mera.IndexedTables.columns(gas.data))
        seen = Int[]
        careless(y, w) = (push!(seen, length(y)); sort!(y); fill!(w, 0.0); y[1])
        p = profile(gas, :level, :p; statistic=careless, edges=Float32[5.5, 6.5, 7.5, 20])
        filled = p.count .> 0
        @test seen == p.count[filled] && p.custom[filled] == p.min[filled]
        @test Mera.IndexedTables.columns(gas.data) == before
        flow = phase(gas, :rho, :p, :vx; nbins=4, cstat=(v, w) -> (push!(seen, -1); sum(w)))
        @test count(==(-1), seen) == count(>(0), flow.H) && flow.custom[flow.H .> 0] == flow.H[flow.H .> 0]
    end

    # the positions are computed with whole numbers for the powers of two
    @testset "positions of the cells" begin
        for data in (cells(), cells(lmax=info.levelmin))
            c, L, unit = Mera.IndexedTables.columns(data.data), info.boxlen, info.scale.pc
            level = haskey(c, :level) ? c.level : data.lmax
            for (axis, cell, middle) in ((:x, c.cx, 0.3), (:y, c.cy, 0.5), (:z, c.cz, 0.8))
                plain = ((cell .- 0.5) .* L ./ 2.0 .^ level .- L * middle) .* unit
                @test getvar(data, axis, :pc; center=[0.3, 0.5, 0.8]) == plain
            end
            @test getvar(data, :cellsize, :pc) == L ./ 2.0 .^ level .* unit .* ones(length(c.cx))
        end
        @test Mera._cellsize_col(1.0, Int[], 1.0) isa Vector{Float64}
    end
end
