# 96_projection_pixel_grid_tests.jl: where the cells land when a picture ends inside a pixel.
#
# A range that does not end on pixel borders is rounded outwards to whole pixels; `extent` and
# `pixsize` describe that picture. The cells must be laid on the same pixels. They used to be laid
# on a grid stretched over the range as given, which smeared every map by up to a pixel towards
# its border. The oracle is the map of the whole box, whose borders are always pixel borders: a
# picture of a range must be the piece of it that `extent` names.

using Random

@testset "projection: a range and the pixels of its picture" begin
    info = Mera.InfoType()
    info.output = 1; info.boxlen = 1.0; info.time = 0.0; info.simcode = "RAMSES"
    info.levelmin = 4; info.levelmax = 5; info.gamma = 5/3
    info.constants = Mera.createconstants()
    info.scale = Mera.createscales(3.7 * info.constants.kpc, 1e-24, 1e15, 1e40, info.constants)
    rng = MersenneTwister(96)

    function gas_of(cells, lmin)
        n = length(cells); col(i) = Int32[c[i] for c in cells]
        g = Mera.HydroDataType()
        g.data = Mera.IndexedTables.table(col(1), col(2), col(3), col(4), 1 .+ rand(rng, n), randn(rng, n), randn(rng, n), randn(rng, n), ones(n);
            names=[:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p], pkey=[:level, :cx, :cy, :cz])
        g.info = info; g.lmin = lmin; g.lmax = 5; g.boxlen = 1.0
        g.ranges = [0., 1., 0., 1., 0., 1.]; g.selected_hydrovars = [1, 2, 3, 4, 5]
        g.used_descriptors = Dict(); g.smallr = 0.0; g.smallc = 0.0; g.scale = info.scale
        return g
    end
    quiet = (verbose=false, show_progress=false)
    axes_of = Dict(:x => (:yrange, :zrange), :y => (:xrange, :zrange), :z => (:xrange, :yrange))
    # the pixels of the whole-box map that the extent of `p` names
    piece(p) = (i = round.(Int, p.extent ./ p.pixsize); (i[1]+1:i[2], i[3]+1:i[4]))

    one_level = gas_of([(5, x, y, z) for x in 1:32 for y in 1:32 for z in 1:32], 5)
    two_levels = gas_of([(l, x, y, z) for l in (4, 5) for x in 1:2^l for y in 1:2^l for z in 1:2^l if (z <= 2^(l-1)) == (l == 4)], 4)
    # borders on pixels, inside pixels, and near the edge of the box
    pairs = (([0.25, 0.75], [0.375, 0.625]), ([0.26, 0.77], [0.39, 0.61]), ([0.31, 0.68], [0.40, 0.59]), ([0.01, 0.43], [0.52, 0.99]))

    @testset "direction $dir, res $res" for dir in (:x, :y, :z), res in (32, 16, 64)
        a, b = axes_of[dir]
        whole = projection(one_level, [:sd, :vx, :mass]; direction=dir, res=res, quiet...)
        whole2 = projection(two_levels, :sd; direction=dir, res=res, quiet...)
        for (ra, rb) in pairs
            p = projection(one_level, [:sd, :vx, :mass]; direction=dir, res=res, a => ra, b => rb, quiet...)
            i, j = piece(p)
            @test size(p.maps[:sd]) == (length(i), length(j))
            # up to the last pixel: of a cell that sticks out of the picture only the part inside counts
            for v in (:sd, :vx, :mass)
                @test p.maps[v] ≈ whole.maps[v][i, j] rtol = 1e-10
            end
            q = projection(two_levels, :sd; direction=dir, res=res, a => ra, b => rb, quiet...)
            @test q.maps[:sd] ≈ whole2.maps[:sd][i, j] rtol = 1e-10
        end
    end

    @testset "coarse cells on the edge of the picture, direction $dir" for dir in (:x, :y, :z)
        # coarse cells beside fine ones, pixels eight times finer than the coarse cells
        a, b = axes_of[dir]
        mixed = gas_of([(l, x, y, z) for l in (4, 5) for x in 1:2^l for y in 1:2^l for z in 1:2^l
                        if (isodd((x - 1) >> (l - 4)) ⊻ isodd((y - 1) >> (l - 4)) ⊻ isodd((z - 1) >> (l - 4))) == (l == 4)], 4)
        @test sum(getvar(mixed, :volume)) ≈ 1
        whole = projection(mixed, [:sd, :rho, :vx, :σx]; direction=dir, res=128, quiet...)
        for (ra, rb) in (([0.29, 0.72], [0.41, 0.58]), ([0.0, 0.40], [0.53, 1.0]))
            p = projection(mixed, [:sd, :rho, :vx, :σx]; direction=dir, res=128, a => ra, b => rb, quiet...)
            i, j = piece(p)
            for v in (:sd, :rho, :vx, :σx)
                @test p.maps[v] ≈ whole.maps[v][i, j] rtol = 1e-10
            end
            # the same number for the mass, from the cells themselves
            lev = getvar(mixed, :level); h = 1 ./ 2.0 .^ lev; m = getvar(mixed, :mass)
            ca, cb = dir === :x ? (:cy, :cz) : dir === :y ? (:cx, :cz) : (:cx, :cy)
            inside(c, lo, hi) = max.(0, min.(Mera.select(mixed.data, c) .* h, hi) .- max.((Mera.select(mixed.data, c) .- 1) .* h, lo)) ./ h
            direct = sum(m .* inside(ca, p.extent[1], p.extent[2]) .* inside(cb, p.extent[3], p.extent[4]))
            @test sum(p.maps[:sd]) * p.pixsize^2 ≈ direct rtol = 1e-10
        end

        # all of a selection in one picture still holds all of its mass, whole cells included
        sub = subregion(mixed, :cuboid; xrange=[0.29, 0.72], yrange=[0.29, 0.72], zrange=[0.29, 0.72], verbose=false)
        s = projection(sub, [:sd, :mass]; direction=dir, res=128, quiet...)
        @test sum(s.maps[:sd]) * s.pixsize^2 ≈ msum(sub) rtol = 1e-10
        @test sum(s.maps[:mass]) ≈ msum(sub) rtol = 1e-10
        # and a cut through the selection is a piece of that picture
        c = projection(sub, :sd; direction=dir, res=128, a => [0.35, 0.60], b => [0.29, 0.61], quiet...)
        off = round.(Int, (c.extent .- s.extent[[1, 1, 3, 3]]) ./ s.pixsize)
        @test c.maps[:sd] ≈ s.maps[:sd][off[1]+1:off[2], off[3]+1:off[4]] rtol = 1e-10
    end

    @testset "a region and its own window, direction $dir" for dir in (:x, :y, :z)
        # A region keeps the ranges of the data it was cut from, and its cut cells hold only their mass
        # inside. In a window of the region's size nothing of that mass may be left out.
        a, b = axes_of[dir]
        one = gas_of([(4, x, y, z) for x in 1:16 for y in 1:16 for z in 1:16], 4)
        one.data = Mera.IndexedTables.transform(one.data, :rho => ones(length(one.data)))
        ranges = (xrange=[0.27, 0.72], yrange=[0.22, 0.66], zrange=[0.30, 0.79])     # faces inside the cells
        box = subregion(one, cuboid(; ranges..., center=[0., 0., 0.], range_unit=:standard); verbose=false)
        p = projection(box, [:sd, :mass]; direction=dir, res=400, a => ranges[a], b => ranges[b], quiet...)
        @test sum(p.maps[:mass]) ≈ msum(box) rtol = 1e-10
        depth = -(reverse(ranges[only(setdiff((:xrange, :yrange, :zrange), (a, b)))])...)
        @test all(isapprox(depth; rtol=1e-10), p.maps[:sd])          # constant density, up to the last pixel

        ball = subregion(two_levels, sphere(0.13; range_unit=:standard); verbose=false)
        p = projection(ball, :mass; direction=dir, res=400, a => [-0.13, 0.13], b => [-0.13, 0.13], center=[:bc], quiet...)
        @test sum(p.maps[:mass]) ≈ msum(ball) rtol = 1e-10

        # a window inside the region is a piece of the region's map again
        whole = projection(box, :sd; direction=dir, res=400, quiet...)
        p = projection(box, :sd; direction=dir, res=400, a => [0.41, 0.52], b => [0.40, 0.51], quiet...)
        i, j = piece(p)
        @test p.maps[:sd] ≈ whole.maps[:sd][i, j] rtol = 1e-10
    end

    @testset "maps of radius and angle, direction $dir" for dir in (:x, :y, :z)
        a, b = axes_of[dir]
        n = 200
        stars = Mera.PartDataType()
        stars.data = Mera.IndexedTables.table(collect(1:n), fill(Int32(5), n), rand(rng, n), rand(rng, n), rand(rng, n), ones(n), zeros(n), zeros(n), zeros(n);
            names=[:id, :level, :x, :y, :z, :mass, :vx, :vy, :vz], pkey=[:id])
        stars.info = info; stars.lmin = 5; stars.lmax = 5; stars.boxlen = 1.0
        stars.ranges = [0., 1., 0., 1., 0., 1.]; stars.selected_partvars = [:mass, :vx, :vy, :vz]
        stars.used_descriptors = Dict(); stars.scale = info.scale
        for obj in (one_level, stars), v in (:r_cylinder, :ϕ)
            whole = projection(obj, [:sd, v]; direction=dir, res=32, data_center=[0.47, 0.52, 0.55], quiet...)
            p = projection(obj, [:sd, v]; direction=dir, res=32, data_center=[0.47, 0.52, 0.55], a => [0.26, 0.77], b => [0.39, 0.61], quiet...)
            i, j = piece(p)
            @test p.maps[v] ≈ whole.maps[v][i, j] rtol = 1e-10
            # stars are points: those outside the range as given are not taken, also when they
            # lie in a border pixel, so only the pixels inside the range must agree
            e = obj === stars ? 1 : 0
            @test p.maps[:sd][1+e:end-e, 1+e:end-e] ≈ whole.maps[:sd][i, j][1+e:end-e, 1+e:end-e] rtol = 1e-10
        end
    end
end

# What was loaded from a part of the box stays a part of the box when a cuboid is cut out of it. The cut
# used to claim the whole box, and its picture showed an empty frame around the data. A sphere, a cylinder
# and a shell keep their own limits: their picture has the centre in the middle, also at an edge.
@testset "a cuboid keeps the limits of the data it was cut from (data-free)" begin
    info = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"), verbose=false)
    limits = (; xrange=[0.2, 0.7], yrange=[0.3, 0.9], zrange=[0.1, 0.6])
    middle = [0.5, 0.5, 0.5]
    for read in (gethydro, getparticles)                             # test 63 has gravity and RT data
        data = read(info; limits..., verbose=false, show_progress=false)
        cut(shape; kw...) = subregion(data, shape; verbose=false, kw...).ranges
        shell(shape; kw...) = shellregion(data, shape; verbose=false, center=middle, kw...).ranges
        @test cut(:cuboid; zrange=[0.2, 0.4]) ≈ [0.2, 0.7, 0.3, 0.9, 0.2, 0.4]
        @test cut(:cuboid; xrange=[0.5, 1.0]) ≈ [0.5, 0.7, 0.3, 0.9, 0.1, 0.6]
        @test cut(:sphere; radius=0.2, center=middle) ≈ [0.3, 0.7, 0.3, 0.7, 0.3, 0.7]
        @test cut(:cylinder; radius=0.2, height=0.1, center=middle) ≈ [0.3, 0.7, 0.3, 0.7, 0.4, 0.6]
        @test shell(:sphere; radius=[0.1, 0.4]) ≈ [0.1, 0.9, 0.1, 0.9, 0.1, 0.9]
        @test shell(:cylinder; radius=[0.1, 0.2], height=0.1) ≈ [0.3, 0.7, 0.3, 0.7, 0.4, 0.6]
        @test cut(:sphere; radius=0.1, center=middle, inverse=true) == data.ranges
    end
    # the picture of a slab is the same from the data and from the cut
    gas  = gethydro(info; limits..., verbose=false, show_progress=false)
    slab = subregion(gas, :cuboid; zrange=[0.2, 0.4], verbose=false)
    picture(data; kw...) = projection(data, :sd; verbose=false, show_progress=false, kw...)
    @test picture(slab).maps[:sd] ≈ picture(gas; zrange=[0.2, 0.4]).maps[:sd]
    @test picture(slab).extent == picture(gas).extent
    # a slice without thickness, and a region outside of the data
    @test Mera._ranges_within([0.2, 0.7, 0.3, 0.9, 0.1, 0.6], [0., 1., 0., 1., 0.3, 0.3]) == [0.2, 0.7, 0.3, 0.9, 0.3, 0.3]
    @test Mera._ranges_within([0.2, 0.7, 0.3, 0.9, 0.1, 0.6], [0., 1., 0., 1., 0.6, 0.8]) == [0., 1., 0., 1., 0.6, 0.8]
end
