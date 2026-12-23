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
            # a cell that sticks out of the picture is folded onto the border pixels, so with
            # pixels smaller than the cells the border is left out
            e = res > 32 ? 1 : 0
            for v in (:sd, :vx, :mass)
                @test p.maps[v][1+e:end-e, 1+e:end-e] ≈ whole.maps[v][i, j][1+e:end-e, 1+e:end-e] rtol = 1e-10
            end
            q = projection(two_levels, :sd; direction=dir, res=res, a => ra, b => rb, quiet...)
            e = res ÷ 16
            @test q.maps[:sd][1+e:end-e, 1+e:end-e] ≈ whole2.maps[:sd][i, j][1+e:end-e, 1+e:end-e] rtol = 1e-10
        end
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
