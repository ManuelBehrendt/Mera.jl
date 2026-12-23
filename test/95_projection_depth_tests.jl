# 95_projection_depth_tests.jl: which cells a depth range along the line of sight selects.
#
# Cell `c` of level `l` covers [c-1, c]/2^l of the box. A cell belongs to a slab if it reaches into
# it, and then it counts whole. The lower edge used `c >= floor(lo*2^l)`, which also took the layer
# that ends at (or below) the edge. The expected cells are found here from their positions alone.

using Random

@testset "projection: cells selected by a depth range" begin
    info = Mera.InfoType()
    info.output = 1; info.boxlen = 1.0; info.time = 0.0; info.simcode = "RAMSES"
    info.levelmin = 3; info.levelmax = 4; info.gamma = 5/3
    info.constants = Mera.createconstants()
    info.scale = Mera.createscales(3.7 * info.constants.kpc, 1e-24, 1e15, 1e40, info.constants)

    # the half x <= 1/2 of the box on level 3, the other half on level 4, each cell its own density
    cells = [(l, x, y, z) for l in (3, 4) for x in 1:2^l for y in 1:2^l for z in 1:2^l if (x <= 2^(l-1)) == (l == 3)]
    n = length(cells)
    col(i) = Int32[c[i] for c in cells]
    rho = 1.0 .+ rand(MersenneTwister(95), n)
    gas = Mera.HydroDataType()
    gas.data = Mera.IndexedTables.table(col(1), col(2), col(3), col(4), rho, zeros(n), zeros(n), zeros(n), ones(n);
        names=[:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p], pkey=[:level, :cx, :cy, :cz])
    gas.info = info; gas.lmin = 3; gas.lmax = 4; gas.boxlen = 1.0
    gas.ranges = [0., 1., 0., 1., 0., 1.]; gas.selected_hydrovars = [1, 2, 3, 4, 5]
    gas.used_descriptors = Dict(); gas.smallr = 0.0; gas.smallc = 0.0; gas.scale = info.scale

    m = getvar(gas, :mass); size_ = 1 ./ 2.0 .^ col(1)
    @test sum(m) ≈ sum(rho .* size_ .^ 3)
    axis = Dict(:x => 2, :y => 3, :z => 4); rangeof = Dict(:x => :xrange, :y => :yrange, :z => :zrange)
    mass(p) = sum(p.maps[:sd]) * p.pixsize^2
    slab(dir, lo, hi) = mass(projection(gas, :sd; direction=dir, rangeof[dir] => [lo, hi], verbose=false, show_progress=false))
    touching(dir, lo, hi) = (c = col(axis[dir]); sum(m[(c .* size_ .> lo) .& ((c .- 1) .* size_ .< hi)]))

    @testset "direction $dir" for dir in (:x, :y, :z)
        # edges on cell faces of both levels, on faces of level 4 only, and inside cells
        for (lo, hi) in ((0.25, 0.75), (0.5, 0.625), (0.1875, 0.4375), (0.3, 0.55), (0.51, 0.52), (0.0, 0.25), (0.5, 1.0), (0.0, 1.0))
            @test slab(dir, lo, hi) ≈ touching(dir, lo, hi) rtol = 1e-12
        end
        # slabs that meet on cell faces share no cell: together they are the box
        @test sum(slab(dir, k / 8, (k + 1) / 8) for k in 0:7) ≈ sum(m) rtol = 1e-12
        # a slice at one position, through the centre of a level-4 cell: one layer per level
        @test slab(dir, 0.59375, 0.59375) ≈ touching(dir, 0.59374, 0.59376) rtol = 1e-12
    end
end
