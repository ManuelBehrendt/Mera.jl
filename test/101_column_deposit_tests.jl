# 101_column_deposit_tests.jl: adding up a column of cells first must not change a map (DATA-FREE)
# ==================================================================================================
# The on-axis deposit adds up the cells of one column before it spreads them over the pixels. The
# oracle here follows the definition instead: every cell on its own, by overlap area. What sticks out
# of the picture is folded onto the pixels inside, unless the data go on there (`data`).

using Random

@testset verbose=true "on-axis deposit: by columns = cell by cell (data-free)" begin

    function by_definition(xs, ys, values, weights, level, ext, res, boxlen, data=ext)
        g = zeros(res); w = zeros(res)
        h = boxlen / 2^level
        px, py = (ext[2] - ext[1]) / res[1], (ext[4] - ext[3]) / res[2]
        overlap(lo, hi, origin, p, n) = [max(0.0, min(hi, origin + k * p) - max(lo, origin + (k - 1) * p)) for k in 1:n]
        for i in eachindex(xs)
            ox = overlap((xs[i] - 1) * h, xs[i] * h, ext[1], px, res[1])
            oy = overlap((ys[i] - 1) * h, ys[i] * h, ext[3], py, res[2])
            area = sum(ox) * sum(oy)
            area > 0 && (area = prod(max(0.0, min(c[i] * h, hi) - max((c[i] - 1) * h, lo)) for (c, lo, hi) in ((xs, data[1], data[2]), (ys, data[3], data[4]))))
            area > 0 || continue
            share = (ox .* oy') ./ area
            g .+= values[i] * weights[i] .* share
            w .+= weights[i] .* share
        end
        return g, w
    end

    rng = MersenneTwister(7)
    boxlen = 3.7
    n = 4000
    pictures = (((0.0, boxlen, 0.0, boxlen), (32, 32)),           # pixels line up with the cells
                ((0.0, boxlen, 0.0, boxlen), (37, 29)),           # they do not
                ((0.61, 2.93, 0.33, 1.87), (41, 23)))             # a picture of a part, cut cells at its rim
    for level in (3, 5, 7), (ext, res) in pictures
        # level 3: 64 columns for 4000 cells, so columns are used; level 7: 16384, so cells are
        xs, ys = rand(rng, 1:2^level, n), rand(rng, 1:2^level, n)
        values, weights = 10 .^ (4 .* rand(rng, n)), rand(rng, n)
        g, w = zeros(res), zeros(res)
        Mera.map_amr_cells_to_grid!(g, w, xs, ys, values, weights, level, ext, res, boxlen)
        g0, w0 = by_definition(xs, ys, values, weights, level, ext, res, boxlen)
        @test maximum(abs, g .- g0) <= 1e-12 * maximum(g0)
        @test maximum(abs, w .- w0) <= 1e-12 * maximum(w0)
        # the data go on past the picture on all sides, or on one
        for data in ((0.0, boxlen, 0.0, boxlen), (ext[1], boxlen, ext[3], ext[4]))
            g, w = zeros(res), zeros(res)
            Mera.map_amr_cells_to_grid!(g, w, xs, ys, values, weights, level, ext, res, boxlen, data)
            g0, w0 = by_definition(xs, ys, values, weights, level, ext, res, boxlen, data)
            @test maximum(abs, g .- g0) <= 1e-12 * maximum(g0)
            @test maximum(abs, w .- w0) <= 1e-12 * maximum(w0)
        end
    end

    # nothing to deposit, and a column whose values cancel
    g, w = zeros(8, 8), zeros(8, 8)
    Mera.map_amr_cells_to_grid!(g, w, Int[], Int[], Float64[], Float64[], 3, (0.0, 1.0, 0.0, 1.0), (8, 8), 1.0)
    @test all(iszero, g) && all(iszero, w)
    Mera.map_amr_cells_to_grid!(g, w, fill(2, 200), fill(3, 200), repeat([1.0, -1.0], 100), ones(200), 3,
                                (0.0, 1.0, 0.0, 1.0), (8, 8), 1.0)
    @test abs(sum(g)) <= 1e-12 && w[2, 3] ≈ 200

    # the rows of a level: a range in a sorted table, the matching rows otherwise
    levels = [6, 6, 7, 7, 7, 9]
    @test Mera._level_rows(levels, 7, true) == 3:5
    @test isempty(Mera._level_rows(levels, 8, true))
    @test Mera._level_rows([7, 6, 9, 7], 7, false) == [1, 4]

end
