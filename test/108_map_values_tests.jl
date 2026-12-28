# 108_map_values_tests.jl: what the pixels of a map hold (DATA-FREE)
# ==================================================================================================
# Every number is compared with a sum over the cells or particles, written out here, or with a call
# that must give the same. The box is 10 code units or 20 kpc long, and a code velocity is not one
# km/s, so a unit that is dropped, doubled or not squared shows.

using Test, Mera, Random, Statistics

@testset "what a map holds (data-free)" begin
    info = Mera.InfoType()
    info.output = 1; info.boxlen = 10.0; info.time = 0.0; info.simcode = "AREPO"
    info.levelmin = 3; info.levelmax = 3; info.gamma = 5/3; info.aexp = 1.0
    info.descriptor = Mera.DescriptorType(); info.descriptor.rt = Dict()
    info.constants = Mera.createconstants()
    info.unit_l = 2 * info.constants.kpc; info.unit_d = 1e-24; info.unit_t = 1e15
    info.unit_m = info.unit_d * info.unit_l^3; info.unit_v = info.unit_l / info.unit_t
    info.scale = Mera.createscales(info)
    L = info.boxlen; kpc = info.scale.kpc; km_s = info.scale.km_s
    quiet = (verbose=false, show_progress=false)
    rng = MersenneTwister(1)
    same(a, b) = size(a) == size(b) && isnan.(a) == isnan.(b) && isapprox(a[.!isnan.(a)], b[.!isnan.(b)]; rtol=1e-9)

    cells = [(x, y, z) for x in 1:8 for y in 1:8 for z in 1:8]; n = length(cells)
    column(i) = Int32[c[i] for c in cells]
    gas = Mera.HydroDataType()
    gas.data = Mera.IndexedTables.table(fill(Int32(3), n), column(1), column(2), column(3), 1 .+ rand(rng, n),
        randn(rng, n), randn(rng, n), randn(rng, n), ones(n);
        names=[:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p], pkey=[:level, :cx, :cy, :cz])
    gas.info = info; gas.lmin = 3; gas.lmax = 3; gas.boxlen = L; gas.ranges = [0., 1., 0., 1., 0., 1.]
    gas.selected_hydrovars = [1, 2, 3, 4, 5]; gas.used_descriptors = Dict(); gas.smallr = 0.0; gas.smallc = 0.0
    gas.scale = info.scale

    # cells of two levels: the half of the box with x < L/2 is refined
    amr = deepcopy(gas); amr.info.levelmin = 2; amr.lmin = 2
    cell_key = [:level, :cx, :cy, :cz]
    two_levels = sort(vcat([(3, x, y, z) for x in 1:4 for y in 1:8 for z in 1:8], [(2, x, y, z) for x in 3:4 for y in 1:4 for z in 1:4]))
    amr.data = Mera.IndexedTables.table((Int32[c[i] for c in two_levels] for i in 1:4)..., 1 .+ rand(rng, length(two_levels)),
                                        ones(length(two_levels)); names=[cell_key; :rho; :p], pkey=cell_key)

    function particles(; kw...)
        names = Symbol[:id, :level]; local N = length(first(values(kw))); cols = Any[collect(1:N), fill(1, N)]
        for (k, v) in pairs(kw); push!(names, k); push!(cols, v); end
        p = Mera.PartDataType()
        p.data = Mera.IndexedTables.table(cols...; names=names, pkey=[:id])
        p.info = info; p.lmin = 1; p.lmax = 1; p.boxlen = L; p.ranges = [0., 1., 0., 1., 0., 1.]
        p.selected_partvars = names[3:end]; p.used_descriptors = Dict(); p.scale = info.scale
        return p
    end
    N = 3000
    kw = (x=L .* rand(rng, N), y=L .* rand(rng, N), z=L .* rand(rng, N), vx=1 .+ randn(rng, N), vy=randn(rng, N),
          vz=randn(rng, N), mass=1 .+ rand(rng, N))
    stars = particles(; kw...)
    V = 0.1 .+ rand(rng, N)
    cellgas = particles(; kw..., rho=kw.mass ./ V, volume=V)            # gas cells of a moving mesh
    mass(p) = getvar(p, :mass)

    @testset "every way to write a call gives the same map" begin
        k = (res=6, quiet...)
        for d in (gas, stars)
            one, two = projection(d, [:sd], [:Msol_pc2]; k...).maps[:sd], projection(d, [:sd, :vx], [:kg_m2, :m_s]; k...).maps
            for m in (projection(d, :sd, :Msol_pc2; k...), projection(d, :sd; unit=:Msol_pc2, k...), projection(d, :sd; units=[:Msol_pc2], k...),
                      projection(d, [:sd], :Msol_pc2; k...), projection(d, [:sd]; unit=:Msol_pc2, k...), projection(d, [:sd]; units=[:Msol_pc2], k...))
                @test m.maps[:sd] == one && m.maps_unit[:sd] === :Msol_pc2
            end
            for m in (projection(d, [:sd, :vx], :SI; k...), projection(d, [:sd, :vx]; unit=:SI, k...), projection(d, [:sd, :vx]; units=[:kg_m2, :m_s], k...))
                @test m.maps[:sd] == two[:sd] && m.maps[:vx] == two[:vx]
            end
            @test projection(d, :sd; k...).maps[:sd] == projection(d, [:sd]; k...).maps[:sd] == projection(d, :sd, :standard; k...).maps[:sd]
            # a unit as an argument and as a keyword: refused, neither of the two is ignored
            @test_throws MethodError projection(d, :sd, :Msol_pc2; unit=:kg_m2, k...)
            @test_throws MethodError projection(d, [:sd], [:Msol_pc2]; units=[:kg_m2], k...)
        end
        # gravity on the cells of the gas: in either order, or as a keyword
        grav = Mera.GravDataType(); c = Mera.IndexedTables.columns(gas.data)
        grav.data = Mera.IndexedTables.table(c.level, c.cx, c.cy, c.cz, -1 .- rand(rng, n); names=[:level, :cx, :cy, :cz, :epot], pkey=[:level, :cx, :cy, :cz])
        grav.info = info; grav.lmin = 3; grav.lmax = 3; grav.boxlen = L; grav.ranges = gas.ranges; grav.selected_gravvars = [1]
        grav.used_descriptors = Dict(); grav.scale = info.scale
        epot = projection(gas, grav, [:epot], [:km2_s2]; k...).maps[:epot]
        @test all(<(0), epot)
        for m in (projection(gas, grav, :epot, :km2_s2; k...), projection(grav, gas, :epot, :km2_s2; k...), projection(gas, grav, :epot; unit=:km2_s2, k...),
                  projection(grav, gas, [:epot]; units=[:km2_s2], k...), projection(gas, grav, [:epot], :km2_s2; k...), projection(gas, :epot, :km2_s2; gravity_data=grav, k...),
                  projection(gas, :epot; unit=:km2_s2, gravity_data=grav, k...), projection(gas, [:epot], :km2_s2; gravity_data=grav, k...))
            @test m.maps[:epot] == epot
        end
    end

    @testset "radius and angle belong to the pixel centre" begin
        for d in (gas, stars), direction in (:x, :y, :z)
            m = projection(d, [:r_cylinder, :ϕ], [:kpc, :standard]; center=[:bc], direction=direction, res=6, quiet...)
            # the box centre is a pixel corner: the four pixels around it share one radius
            a = [(i - 3.5) * L / 6 for i in 1:6]
            @test m.maps[:r_cylinder] ≈ [hypot(x, y) * kpc for x in a, y in a]
            @test m.maps[:ϕ] ≈ [mod2pi(atan(y, x)) for x in a, y in a]
            @test (m.maps_unit[:r_cylinder], m.maps_unit[:ϕ]) == (:kpc, :radian)
        end
        m = projection(stars, :r_cylinder; center=[0.2, 0.7, 0.], res=10, quiet...)        # not in the middle
        @test m.maps[:r_cylinder] ≈ [hypot(i - 2.5, j - 7.5) for i in 1:10, j in 1:10]
    end

    @testset "data_center is the origin of radii, velocity components and axes" begin
        from = [0.3, 0.45, 0.5]                                                     # fractions of the box
        for d in (gas, stars), view in ((;), (los=[0.3, 0.2, 1.],)), v in (:vr_cylinder, :vϕ_cylinder, :vr_sphere, :σr_cylinder)
            map_of(; kw...) = projection(d, v; res=8, view..., quiet..., kw...)
            m = map_of(center=[:bc], data_center=from)
            @test same(m.maps[v], map_of(center=from).maps[v]) && m.cextent ≈ map_of(center=from).cextent
            @test !same(m.maps[v], map_of(center=[:bc]).maps[v])
            @test m.extent ≈ map_of(center=[:bc]).extent                            # the picture does not move
            @test same(m.maps[v], map_of(center=[:bc], data_center=20 .* from, data_center_unit=:kpc).maps[v])
        end
        # against the sum over the eight cells behind each pixel
        x, y = getvar(gas, :x) .- 3, getvar(gas, :y) .- 4.5
        vr = (x .* getvar(gas, :vx) .+ y .* getvar(gas, :vy)) ./ hypot.(x, y); m = getvar(gas, :mass)
        behind(i, j) = (column(1) .== i) .& (column(2) .== j)
        @test projection(gas, :vr_cylinder; res=8, center=[:bc], data_center=from, quiet...).maps[:vr_cylinder] ≈
              [sum((vr .* m)[behind(i, j)]) / sum(m[behind(i, j)]) for i in 1:8, j in 1:8]
    end

    @testset "slices, grids and volume images measure from center" begin
        at = [0.3, 0.45, 0.5]; column_at(v; kw...) = getvar(gas, v; kw...)
        for v in (:vr_cylinder, :r_sphere, :vϕ_cylinder, :x)
            values = zeros(8, 8, 8); foreach((c, q) -> values[c...] = q, cells, column_at(v; center=at))
            @test covering_grid(gas, v; center=at, verbose=false)[v] ≈ values
            @test covering_grid(gas, v; center=20 .* at, range_unit=:kpc, verbose=false)[v] ≈ values
            @test slice(gas, v; slice_axis=:z, slice_pos=0.3, center=at, verbose=false)[v] ≈ values[:, :, 3]
            foreach((c, q) -> values[c...] = q, cells, column_at(v))                  # without one: from the corner
            @test covering_grid(gas, v; verbose=false)[v] ≈ values
        end
        look(; kw...) = volumelook(gas, :vr_sphere; scale=:linear, percentiles=(0, 100), kw...).colorrange
        @test all(look(center=at) .≈ extrema(getvar(gas, :vr_sphere; center=at)))
        picture(; kw...) = volumerender(gas, :vr_sphere; scale=:linear, colorrange=(-2, 2), res=16, verbose=false, kw...).image
        @test picture(center=at) == picture(center=20 .* at, range_unit=:kpc) != picture()
    end

    @testset "a weight counts its distance from the centre too" begin
        r = getvar(gas, :r_sphere; center=[:bc]); vz = getvar(gas, :vz)
        above(q) = (s = zeros(8, 8); foreach((c, x) -> s[c[1], c[2]] += x, cells, q); s)
        for view in ((;), (los=[0., 0., 1.], up=[0., 1., 0.]))
            m = projection(gas, :vz; weighting=[:r_sphere], center=[:bc], res=8, view..., quiet...).maps[:vz]
            box = size(m, 1) ÷ 2 .+ (-3:4)                                                   # a tilted map has a margin
            @test m[box, box] ≈ above(r .* vz) ./ above(r)
        end
    end

    @testset "a bundle does the same as the keywords" begin
        # `field => value` or `(field => value, other keywords that it needs)`: each one changes the result, and the
        # bundle changes it as the keyword does
        function bundle_like_keywords(f, fields)
            result(; kw...) = try f(; kw...) catch e; e isa Union{ArgumentError, ErrorException} || rethrow(); :refused end
            for given in fields
                (field, value), needs = given isa Pair ? (given, (;)) : given
                all_of_it = merge(needs, NamedTuple{(field,)}((value,)))
                by_keyword = f(; all_of_it...)
                @test (field, isequal(f(; myargs=ArgumentsType(; all_of_it...)), by_keyword)) == (field, true)
                @test (field, isequal(result(; needs...), by_keyword)) == (field, false)
            end
        end
        map_of(d; kw...) = (m = projection(d, [:sd, :vr_cylinder]; quiet..., kw...); (m.maps[:sd], m.maps[:vr_cylinder], m.extent))
        tilt = (inclination=30,)
        view = [:res => 16, :pxsize => [2., :kpc], :xrange => [0.2, 0.7], :yrange => [0.2, 0.7], :zrange => [0.2, 0.7],
                :center => [0.4, 0.5, 0.5], :data_center => [0.4, 0.5, 0.5], :direction => :x, :los => [1., 0.3, 0.2],
                (:up => [1., 0., 0.], (los=[0.2, 0.1, 1.],)), :inclination => 30, (:azimuth => 30, tilt),
                (:position_angle => 20, tilt), (:axis => [0., 1., 1.], tilt), (:angle_unit => :rad, (inclination=0.5,)),
                :theta => 40, (:phi => 30, (theta=40,)), (:range_unit => :kpc, (xrange=[2., 12.],)),
                (:data_center_unit => :kpc, (data_center=[0.4, 0.5, 0.5],))]
        bundle_like_keywords((; kw...) -> map_of(gas; kw...), [view; :lmax => 2; (:binning => :cic, (tilt..., res=16)); (:nmax => 1, (tilt..., res=40))])
        bundle_like_keywords((; kw...) -> map_of(stars; kw...), [view; (:binning => :ngp, tilt); (:thickness => 0.1, (zrange=[0.2, 0.7],))])
        part_of(shape; kw...) = sum(getvar(subregion(gas, shape; verbose=false, kw...), :mass))
        bundle_like_keywords((; kw...) -> part_of(:cuboid; kw...), [:xrange => [0.2, 0.7], :yrange => [0.2, 0.7], :zrange => [0.2, 0.7],
                (:center => [:bc], (xrange=[0., 0.3],)), (:range_unit => :kpc, (xrange=[2., 12.],))])
        ball = (center=[:bc], radius=0.2); disk = (ball..., height=0.1)
        bundle_like_keywords((; kw...) -> part_of(:sphere; kw...), [(:radius => 0.2, (center=[:bc],)), (:center => [:bc], (radius=0.2,)), (:range_unit => :kpc, (center=[:bc], radius=7.))])
        bundle_like_keywords((; kw...) -> part_of(:cylinder; kw...), [(:radius => 0.2, (center=[:bc], height=0.1)), (:height => 0.1, ball)])
        shell_of(shape; kw...) = sum(getvar(shellregion(gas, shape; verbose=false, kw...), :mass))
        bundle_like_keywords((; kw...) -> shell_of(:sphere; kw...), [(:radius => [0.1, 0.3], (center=[:bc],))])
        bundle_like_keywords((; kw...) -> shell_of(:cylinder; kw...), [(:height => 0.1, (center=[:bc], radius=[0.1, 0.3]))])
        @test_throws "one radius" subregion(gas, :sphere; center=[:bc], myargs=ArgumentsType(radius=[0.1, 0.3]), verbose=false)
        @test_throws "[inner, outer]" shellregion(gas, :sphere; center=[:bc], myargs=ArgumentsType(radius=0.3), verbose=false)
        @test part_of(:cuboid; xrange=[0.2, 0.7], myargs=ArgumentsType(radius=[0.1, 0.3])) == part_of(:cuboid; xrange=[0.2, 0.7])
    end

    @testset "the unit of a squared velocity is squared" begin
        for d in (gas, stars), view in ((;), (los=[0.3, 0.2, 1.],)), v in (:vx2, :v2, :vr_cylinder2)
            code = projection(d, v; res=8, view..., quiet...).maps[v]
            @test same(projection(d, v, :km_s; res=8, view..., quiet...).maps[v], code .* km_s^2)
            @test same(projection(d, [v, :vx, :σx, :σ], :km_s; res=8, view..., quiet...).maps[v], code .* km_s^2)
        end
        @test getvar(stars, :vx2, :km_s) ≈ getvar(stars, :vx2) .* km_s^2                  # as getvar does
    end

    @testset "the thermal energy is p·V/(γ-1)" begin
        diatomic, isothermal = deepcopy(gas), deepcopy(gas)
        diatomic.info.gamma, isothermal.info.gamma = 1.4, 1.0
        pV = getvar(gas, :p) .* getvar(gas, :volume)
        @test getvar(gas, :etherm) ≈ 1.5 .* pV && getvar(diatomic, :etherm, :erg) ≈ 2.5 .* pV .* info.scale.erg
        @test sum(projection(diatomic, :etherm, :erg; mode=:sum, res=8, quiet...).maps[:etherm]) ≈ 2.5 * sum(pV) * info.scale.erg
        @test_logs (:info, r"Up to Mera 1.12 it was p·V, here 1.5 times smaller") match_mode=:any getvar(gas, :etherm)
        half = getvar(gas, :x) .< L / 2
        @test getvar(gas, :etherm; mask=half) ≈ 1.5 .* pV[half]
        # an isothermal gas has neither a thermal energy nor an entropy, but its thermal motion counts for a clump
        for quantity in (:etherm, :entropy_specific, :entropy_density, :entropy_per_particle, :entropy_total)
            @test_throws "γ = 1.0" getvar(isothermal, quantity)
        end
        clump(g) = only(clumpfind(g, :rho; threshold=0, linking_length=2, pos_unit=:standard, boundedness=true).clumps)
        @test clump(isothermal).e_therm ≈ clump(diatomic).e_therm ≈ 1.5 * sum(pV) * info.scale.erg
    end

    @testset "a dispersion does not depend on the units of its velocity" begin
        for d in (gas, stars), view in ((;), (los=[0.3, 0.2, 1.],)), mode in (:standard, :sum)
            alone = projection(d, :σx, :km_s; res=6, mode=mode, view..., quiet...).maps[:σx]
            for unit in (:standard, :km_s, :m_s, :cm_s), vars in ([:vx, :vx2, :σx], [:σx, :vx, :vx2])
                units = [v === :σx ? :km_s : unit for v in vars]
                @test projection(d, vars, units; res=6, mode=mode, view..., quiet...).maps[:σx] ≈ alone
            end
        end
        # and it is the width of the velocities in the pixel
        p = projection(stars, :σx; res=2, quiet...).maps[:σx][1, 2]
        k = findall(@. kw.x < L/2 && kw.y >= L/2); w = kw.mass[k]; v = kw.vx[k]
        @test p ≈ sqrt(sum(w .* v .^ 2) / sum(w) - (sum(w .* v) / sum(w))^2)
    end

    @testset "the density of particles is the surface density over the depth of the region" begin
        content(m, depth) = sum(m.maps[:rho]) * m.pixsize^2 * depth
        window = (center=[:bc], xrange=[-0.25, 0.25], yrange=[-0.25, 0.25], res=8)
        inside(lo, hi) = @. abs(kw.x / L - 0.5) < 0.25 && abs(kw.y / L - 0.5) < 0.25 && lo <= kw.z / L <= hi
        @test content(projection(stars, :rho; res=8, quiet...), L) ≈ sum(kw.mass)
        @test content(projection(stars, :rho; window..., quiet...), L) ≈ sum(kw.mass[inside(0, 1)])
        thin = projection(stars, :rho; window..., zrange=[-0.05, 0.05], quiet...)            # a tenth of the box
        @test content(thin, 0.1L) ≈ sum(kw.mass[inside(0.45, 0.55)])
        @test 0.5 < mean(thin.maps[:rho]) / (sum(kw.mass) / L^3) < 2                          # not 0.1
        tilted = (los=[0.3, 0.2, 1.], center=[:bc], res=8)
        for weighting in (:mass, :sph)
            slab = (thickness=2., thickness_unit=:kpc, weighting=weighting)                   # one code unit
            @test projection(stars, :rho; tilted..., slab..., quiet...).maps[:rho] ≈
                  projection(stars, :sd;  tilted..., slab..., quiet...).maps[:sd] ./ 1.0
        end
        layer = projection(stars, [:rho, :sd]; center=[:bc], thickness=0.1, res=8, quiet...)  # along a box axis
        @test layer.maps[:rho] ≈ layer.maps[:sd] ./ 0.1L
        ball = projection(stars, [:rho, :sd]; fov=0.3, tilted..., quiet...)                   # 0.3 of the box: the radius
        @test ball.maps[:rho] ≈ ball.maps[:sd] ./ (2 * 0.3L)
        # A box filled evenly has the same density from every side: in the middle of the map, where the
        # line of sight runs through the middle of the region.
        n = 48; at = L .* ((1:n) .- 0.5) ./ n; sites = vec(collect(Iterators.product(at, at, at)))
        even = particles(x=getindex.(sites, 1), y=getindex.(sites, 2), z=getindex.(sites, 3), mass=ones(n^3))
        middle(m) = (half = size(m) .÷ 2; mean(m[half[1] .+ (0:1), half[2] .+ (0:1)]))
        flat = (xrange=[-0.4, 0.4], yrange=[-0.4, 0.4], zrange=[-0.125, 0.125])
        for view in ((;), (inclination=35, axis=:z), (inclination=60, axis=:z), (inclination=35, azimuth=20, axis=:z)),
            region in ((;), flat, (fov=0.3,), (thickness=0.125,), (; flat..., thickness=0.125))
            m = projection(even, :rho; center=[:bc], res=16, view..., region..., quiet...)
            @test middle(m.maps[:rho]) ≈ n^3 / L^3 rtol=0.05
        end
        # gas that stores its density gives the mean of that density where it is smoothed
        m = projection(cellgas, [:rho, :sd]; res=4, quiet...).maps[:rho]
        @test all(minimum(kw.mass ./ V) .<= m .<= maximum(kw.mass ./ V))
    end

    @testset "an unknown name stops the call, a quantity that is missing gives NaN" begin
        for view in ((;), (direction=:x,), (los=[0.3, 0.2, 1.],)), names in ([:vxx], [:sd, :vxx])
            @test_throws "Did you mean: :vx" projection(stars, names; res=4, view..., quiet...)
        end
        still = particles(; (k => kw[k] for k in (:x, :y, :z, :mass))...)                 # no velocities
        lacking = [:metals, :vx, :σx, :entropy_per_particle, :T_rt]                       # the last two exist for gas only
        m = projection(still, [:sd; lacking]; res=4, quiet...)
        @test all(isfinite, m.maps[:sd])
        for v in lacking
            @test all(isnan, m.maps[v]) && m.maps_mode[v] === :failed
        end
        add_field(:stopped, (o, d) -> throw(InterruptException()); datatypes=:particles)          # Ctrl-C is no failed map
        @test_throws InterruptException projection(stars, :stopped; res=4, quiet...)
        delete_field(:stopped)
    end

    @testset "a slab along the line of sight lies about `center`" begin
        total(d; kw...) = sum(filter(isfinite, projection(d, :mass; mode=:sum, res=8, kw..., quiet...).maps[:mass]))
        c = [0.3, 0.6, 0.35]
        for (k, direction) in enumerate((:x, :y, :z)), view in ((los=Float64.(1:3 .== k),), (direction=direction,))
            slab(middle) = sum(kw.mass[abs.(kw[k] ./ L .- middle) .<= 0.1])
            @test total(stars; center=c, thickness=0.2, view...) ≈ slab(c[k])
            @test total(stars; center=20c, range_unit=:kpc, thickness=4., view...) ≈ slab(c[k])
            @test total(stars; center=c, thickness=0.2, offset=0.15, view...) ≈ slab(c[k] + 0.15)
            # without a centre it lies in the middle of the box, or of the window
            @test total(stars; thickness=4., thickness_unit=:kpc, offset=-2., offset_unit=:kpc, view...) ≈ slab(0.4)
        end
        window = (xrange=[0., 1.], yrange=[0., 1.], zrange=[0.2, 0.6])
        @test total(stars; window..., thickness=0.2) ≈ total(stars; window..., thickness=0.2, los=[0., 0., 1.]) ≈
              sum(kw.mass[abs.(kw.z ./ L .- 0.4) .<= 0.1])
        # `depth` of the gas is measured from the same point; it is half as deep as `thickness`
        layer(middle) = sum(getvar(gas, :mass)[abs.(getvar(gas, :z) ./ L .- middle) .<= 0.1])
        @test total(gas; los=[0., 0., 1.], center=c, depth=0.1, binning=:ngp) ≈ layer(c[3])
        @test total(gas; los=[0., 0., 1.], depth=0.1, binning=:ngp) ≈ layer(0.5) > 0
        for view in ((direction=:z,), (los=[0.3, 0.2, 1.],))
            @test_throws "must be positive" projection(stars, :sd; thickness=0, view..., quiet...)
            @test_throws "needs `thickness` too" projection(stars, :sd; offset=0.1, view..., quiet...)
        end
    end

    @testset "a slab thinner than a cell" begin
        block = deepcopy(gas)                                       # the 4³ cells in the middle, all of the same density
        block.data = Mera.IndexedTables.filter(r -> all(in(3:6), (r.cx, r.cy, r.cz)), gas.data)
        block.data.columns.rho .= 1.0
        # the part of a cube between two planes at ±t/2 from its middle, t in units of its side
        for (los, part) in ([0., 0., 1.] => t -> t, [0., 1., 1.] => t -> √2 * t - t^2 / 2, [1., 1., 1.] => t -> √3 * (3t - t^3) / 4),
            t in (0.002, 0.03, 0.1, 0.4)
            m = projection(block, :mass; mode=:sum, los=los, depth=t / 4, center=[0.5, 0.5, 0.5], split=true, res=32, quiet...)
            @test sum(m.maps[:mass]) ≈ part(t) * msum(block) rtol=1e-9
        end
    end

    @testset "a tilted view is measured from `center`" begin
        # the middle of what a map holds, in the coordinates that belong to `edges`
        function middle(A, edges, px)
            a = [edges[1] + (i - 0.5) * px for i in axes(A, 1)]; b = [edges[3] + (j - 0.5) * px for j in axes(A, 2)]
            return (sum(a .* A), sum(b' .* A)) ./ sum(A)
        end
        at_zero(A, edges, px) = maximum(abs, middle(A, edges, px)) < 0.06
        tilt = (inclination=50, axis=:z); fine = (pxsize=[0.1, :standard],)
        window = (xrange=[-0.2, 0.2], yrange=[-0.2, 0.2])
        # one cell and one particle outweigh all others: inside of the box, and in a corner of it
        for cell in ((6, 2, 7), (8, 8, 1))
            c = collect((cell .- 0.5) ./ 8)
            heavy = deepcopy(gas); getproperty(heavy.data.columns, :rho)[findfirst(==(cell), cells)] = 1e6
            one = particles(; x=[c[1] * L; kw.x], y=[c[2] * L; kw.y], z=[c[3] * L; kw.z], mass=[1e6; kw.mass])
            for d in (heavy, one), view in (tilt, (los=[0.3, 0.2, 1.],)), frame in ((;), window, (; window..., zrange=[-0.2, 0.2]))
                m = projection(d, :sd; center=c, fine..., view..., frame..., quiet...)
                @test at_zero(m.maps[:sd], m.cextent, m.pixsize) && m.center ≈ c
                @test argmax(profile(m, :sd; nbins=5).mean) == 1           # the profile is that around the centre
            end
            # with `fov` the centre is also the middle of the picture, with whole and with cut cells
            for d in (heavy, one), split in (d === one ? (false,) : (false, true)), aperture in (:circle, :square), view in (tilt, (direction=:y,))
                cells_cut = split ? (split=true,) : (;)
                m = projection(d, :sd; center=c, fov=0.2, aperture=aperture, fine..., view..., cells_cut..., quiet...)
                nx, ny = size(m.maps[:sd]); px = m.pixsize
                @test at_zero(m.maps[:sd], m.cextent, px) && at_zero(m.maps[:sd], (-nx, nx, -ny, ny) .* px ./ 2, px)
            end
            # a cutting plane goes through the centre, and `offset` takes it away from there
            cut(; frame...) = slice(heavy, :rho; center=c, fine..., tilt..., verbose=false, frame...)
            for frame in ((;), window)
                s = cut(; frame...)
                @test s.center ≈ c .* L && maximum(abs, middle(s.map .== 1e6, s.extent, s.pixsize)) < s.pixsize
                @test !any(==(1e6), cut(; frame..., offset=0.15).map)
            end
            @test cut(; window...).extent ≈ [-2, 2, -2, 2]                  # as asked, also where the box ends
            # two maps of the same centre share a frame with `fov`, and say so without it
            both(; frame...) = [projection(d, :sd; center=c, fine..., tilt..., frame..., quiet...) for d in (one, heavy)]
            @test at_zero(matchframe(both(fov=0.2)...).maps[:sd], last(both(fov=0.2)).cextent, 0.1)
            @test_throws "tilted view `fov`" matchframe(both()...)
        end
        # without a centre everything is measured from the middle of the data
        part = subregion(gas, :cuboid; xrange=[0.5, 1.], verbose=false)
        m = projection(part, :sd; tilt..., res=8, quiet...)
        @test m.cextent == m.extent && m.center == [0.75, 0.5, 0.5]
        @test slice(part, :rho; tilt..., res=8, verbose=false).center == [7.5, 5., 5.]
    end

    @testset "a pixel of a cutting plane shows the cell it lies in" begin
        rows = Dict(zip(two_levels, getvar(amr, :rho)))
        value(p) = something((get(rows, (l, (floor.(Int, p ./ L .* 2^l) .+ 1)...), nothing) for l in (3, 2))..., NaN)
        inside(p, margin) = all(x -> margin < x < L - margin, p)
        for px in (0.7, 0.3, 0.05), window in ((;), (xrange=[-0.3, 0.3], yrange=[-0.1, 0.2])),
            view in ((los=[0.3, 0.2, 1.],), (inclination=70, azimuth=130, axis=:z))

            s = slice(amr, :rho; center=[0.47, 0.52, 0.41], pxsize=[px, :standard], view..., window..., verbose=false)
            nx, ny = size(s.map)
            # the points of the plane that the pixels show, with one more row on each side
            points = [s.center .+ (s.extent[1] + (i - 0.5) * s.pixsize) .* s.cam_right .+
                      (s.extent[3] + (j - 0.5) * s.pixsize) .* s.up for i in 0:nx+1, j in 0:ny+1]
            shown = points[2:end-1, 2:end-1]; held = inside.(shown, 0)
            @test any(held) && s.map[held] == value.(shown[held])
            @test all(isnan, s.map[.!inside.(shown, -px)])                   # empty beyond the box
            # without a window the picture ends where the plane leaves the box
            @test isempty(window) == (count(p -> inside(p, 0), points) == count(held))
        end
    end

    @testset "sums and means over the particles of a pixel" begin
        # which pixel of the map `m` holds a particle: the map says how its camera stood
        function pixels(m)
            r = hcat(kw.x, kw.y, kw.z) .- m.center' .* L
            index(axis, from) = floor.(Int, (r * axis .- from) ./ m.pixsize) .+ 1
            return CartesianIndex.(index(m.cam_right, m.cextent[1]), index(m.up, m.cextent[3]))
        end
        total(m, q) = (s = zeros(size(first(values(m.maps)))); foreach((i, x) -> s[i] += x, pixels(m), q); s)
        view = (los=[0.3, 0.2, 1.], binning=:ngp, res=5, quiet...)
        for (weighting, w) in ((:mass, kw.mass), (:volume, V))
            m = projection(cellgas, :vx; view..., weighting=weighting)
            filled = total(m, w) .> 0
            @test m.maps[:vx][filled] ≈ (total(m, w .* kw.vx) ./ total(m, w))[filled]
            s = projection(cellgas, [:vx, :mass]; view..., weighting=weighting, mode=:sum)
            @test s.maps[:vx] ≈ total(s, kw.vx) && s.maps[:mass] ≈ total(s, kw.mass)
            @test s.maps_mode[:vx] === :sum
        end
        # kernels spread a particle over several pixels; far from the edge nothing is lost
        ball() = L .* (0.4 .+ 0.2 .* rand(rng, N))
        middle = particles(; kw..., x=ball(), y=ball(), z=ball(), rho=kw.mass ./ (V ./ 1000), volume=V ./ 1000)
        for view in ((;), (inclination=30, axis=:z, center=[:bc], fov=0.4))
            m = projection(middle, [:mass, :vx], [:Msol, :standard]; weighting=:sph, mode=:sum, res=50, view..., quiet...)
            @test sum(m.maps[:mass]) ≈ msum(middle, :Msol) rtol=1e-6
            @test sum(m.maps[:vx]) ≈ sum(kw.vx) rtol=1e-6
        end
        m = projection(cellgas, [:npart, :sd]; view..., weighting=:sph)
        @test m.maps[:npart] == total(m, ones(N))

        @test_throws "needs a :volume column" projection(stars, :vx; view..., weighting=:volume)
        for along in ((;), view)                 # along a box axis this gave an empty map with a warning
            @test_throws "needs a :volume column" projection(stars, :sd; along..., weighting=:voronoi, quiet...)
        end
        @test_throws "mode=:sum adds up particles" projection(cellgas, :mass; weighting=:voronoi, mode=:sum, quiet...)
    end

    @testset "a mask is the same as leaving the particles out" begin
        keep = kw.vx .> 1; part = particles(; map(c -> c[keep], kw)...)
        for weighting in (:mass, :sph), view in ((;), (los=[0.3, 0.2, 1.],))
            a = projection(stars, [:sd, :vx, :σx]; mask=keep, weighting=weighting, res=8, view..., quiet...)
            b = projection(part,  [:sd, :vx, :σx]; weighting=weighting, res=8, view..., quiet...)
            @test all(same(a.maps[v], b.maps[v]) for v in (:sd, :vx, :σx))
        end
        before = propertynames(stars.data.columns)
        @test_throws "array-mask length" projection(stars, :sd; mask=trues(3), quiet...)
        @test propertynames(stars.data.columns) == before
    end

    @testset "stars beside the cells of a moving mesh do not own space" begin
        g = 12; at(i) = (i - 0.5) * L / g
        lattice = vec([(at(i), at(j), at(k)) for i in 1:g, j in 1:g, k in 1:g]); M = length(lattice)
        position(i, extra) = vcat(getindex.(lattice, i), extra)
        v = randn(rng, M); q = L .* (0.2 .+ 0.6 .* rand(rng, 200, 3)); none = fill(NaN, 200)
        table(stars) = particles(; x=position(1, stars ? q[:, 1] : Float64[]), y=position(2, stars ? q[:, 2] : Float64[]),
            z=position(3, stars ? q[:, 3] : Float64[]), vx=vcat(v, stars ? zeros(200) : Float64[]), mass=fill((L/g)^3, M + 200stars),
            rho=vcat(ones(M), stars ? none : Float64[]), volume=vcat(fill((L/g)^3, M), stars ? none : Float64[]))
        for view in ((;), (los=[0.3, 0.2, 1.],))
            alone = projection(table(false), [:sd, :vx]; weighting=:voronoi, res=24, view..., quiet...)
            mixed = projection(table(true),  [:sd, :vx]; weighting=:voronoi, res=24, view..., quiet...)
            @test sum(alone.maps[:sd]) * alone.pixsize^2 ≈ L^3 rtol=0.05
            @test all(same(alone.maps[k], mixed.maps[k]) for k in (:sd, :vx))
            meanv(stars) = projection(table(stars), :vx; weighting=:volume, binning=:ngp, res=6, view..., quiet...).maps[:vx]
            @test same(meanv(false), meanv(true)) && any(isfinite, meanv(true))
        end
    end

    @testset "list_fields says what getvar can derive" begin
        works(d, v) = try getvar(d, v; center=[:bc]) isa AbstractVector catch; false end
        for d in (gas, stars, cellgas)
            wrong = [f.name for f in list_fields(d) if f.available != works(d, f.name)]
            @test isempty(wrong)
        end
        field(d, name) = only(f for f in list_fields(d) if f.name === name)
        @test field(gas, :delta).missing == [:cosmological_run] && :birth in field(stars, :zform).missing
        @test field(particles(; mass=ones(2), aform=[0.5, 0.9]), :zform).available
    end

    @testset "a region that reaches around the box" begin
        grav = Mera.GravDataType()
        grav.data = Mera.IndexedTables.table((getproperty(amr.data.columns, k) for k in cell_key)..., randn(rng, length(amr.data));
                                             names=[cell_key; :epot], pkey=cell_key)
        for field in (:info, :lmin, :lmax, :boxlen, :ranges, :used_descriptors, :scale)
            setfield!(grav, field, getfield(amr, field))
        end
        grav.selected_gravvars = [1]

        shapes = ((subregion, :cuboid, (xrange=[-0.2, 0.13], yrange=[-0.1, 0.2], zrange=[-0.15, 0.1])),
                  (subregion, :sphere, (radius=0.3,)), (subregion, :cylinder, (radius=0.3, height=0.2)),
                  (shellregion, :sphere, (radius=[0.1, 0.35],)), (shellregion, :cylinder, (radius=[0.1, 0.35], height=0.2)))
        for d in (gas, amr, grav, stars), (region, shape, size) in shapes, center in ([0., 0., 0.], [0.95, 0.5, 0.1]),
            cell in (d === stars ? (true,) : (true, false))
            select(; kw...) = region(d, shape; center=center, periodic=true, cell=cell, size..., verbose=false, kw...)
            inside = select()
            # with its inverse it is the whole box, no cell twice
            @test 0 < length(inside.data) == length(d.data) - length(select(inverse=true).data)
            # and a map of it, asked for without ranges, shows both ends of the box
            d === grav || @test sum(projection(inside, :mass; mode=:sum, res=16, quiet...).maps[:mass]) ≈ msum(inside)
        end
        near(v, c, wraps) = (s = v ./ L .- c; abs.(wraps ? s .- round.(s) : s))
        for wraps in ((true, true, true), (true, false, true))
            ball = subregion(stars, :sphere; radius=0.3, center=[0.95, 0.9, 0.1], periodic=wraps, verbose=false)
            @test length(ball.data) == count(<=(0.3), hypot.(near.((kw.x, kw.y, kw.z), (0.95, 0.9, 0.1), wraps)...))
            @test ball.ranges ≈ [0, 1, (wraps[2] ? (0, 1) : (0.6, 1.2))..., 0, 1]
        end
        # only a map of the whole box can be rolled around it
        whole = projection(amr, :mass; res=16, quiet...)
        rolled = periodic_recenter(whole; center=[0., 0., 0.], verbose=false)
        @test rolled.maps[:mass] == circshift(whole.maps[:mass], (8, 8))
        part = projection(amr, :mass; res=16, xrange=[0.2, 0.6], quiet...)
        @test_throws "covers only" periodic_recenter(part; center=[0., 0., 0.], verbose=false)
        # the call of the docs, without `verbose`, which had a default that failed
        @test redirect_stdout(() -> periodic_recenter(whole; center=[:bc]), devnull).maps == whole.maps
    end

    @testset "a region cuts the cells of a moving mesh" begin
        g = 20; at(i) = (i - 0.5) * L / g; V = (L / g)^3                     # cubes with a density of 1
        lattice = vec([(at(i), at(j), at(k)) for i in 1:g, j in 1:g, k in 1:g]); M = length(lattice)
        extra = 5 .+ 1.5 .* randn(rng, 100, 3); none = fill(NaN, 100)       # and stars of mass 2V in the same file
        position(i) = vcat(getindex.(lattice, i), extra[:, i])
        file = particles(; x=position(1), y=position(2), z=position(3), vx=randn(rng, M + 100), mass=vcat(fill(V, M), fill(2V, 100)),
                         rho=vcat(ones(M), none), volume=vcat(fill(V, M), none))
        cells = deepcopy(file); cells.data = file.data[1:M]                  # without the stars
        ball = sphere(6.); split = (split=true, verbose=false)              # 6 kpc are 3 code units
        cut  = subregion(cells, ball; split...)
        @test msum(cut) ≈ 4/3 * π * 3^3 rtol=0.01                            # the mass inside, not that of the cells
        @test sum(getvar(cut, :volume)) ≈ msum(cut)
        @test msum(cut) + msum(subregion(cells, ball; inverse=true, split...)) ≈ msum(cells)
        @test all(≈(L / g), getvar(cut, :cellsize))                          # a cut cell keeps its size
        # a second cut counts on top of the first
        @test msum(subregion(cut, sphere(9.); split...)) ≈ msum(cut)
        slab(from, to) = cuboid(xrange=[from, to], yrange=[-20, 20], zrange=[-20, 20])
        parts = [msum(subregion(cut, slab(a, a + 3.3); split...)) for a in -9.9:3.3:6.6]
        @test sum(parts) ≈ msum(cut) rtol=1e-3
        # a layer much thinner than the cells, which count as balls of radius r: the ball between its two planes
        r = (3V / 4π)^(1/3); below(u) = π * (r^2 * u - u^3 / 3)
        for H in (0.02, 0.1, 0.4) .* r
            layer(z) = cuboid(xrange=[-1, 1], yrange=[-1, 1], zrange=[-H, H] ./ L; center=[0.5, 0.5, z / L], range_unit=:standard)
            exact(z) = sum(below(clamp(z + H - at(k), -r, r)) - below(clamp(z - H - at(k), -r, r)) for k in 1:g) * g^2
            places = 5 .+ (0:19) ./ 20 .* L ./ g                             # of the layer, all over a cell
            @test sum(msum(subregion(cells, layer(z); split...)) for z in places) ≈ sum(exact, places) rtol=0.05
        end
        # stars have no volume: a point is inside or not
        mixed = subregion(file, ball; split...)
        star(p) = isnan.(getvar(p, :rho))
        @test count(star(mixed)) == count(<=(3), hypot.((extra[:, i] .- 5 for i in 1:3)...)) == count(star(subregion(file, ball; verbose=false)))
        @test msum(mixed) ≈ msum(cut) + 2V * count(star(mixed))
        # And every map holds the mass inside; kernels reach over the edge of a tilted map, and the
        # outermost cells of a cutout, without a neighbour there, a little too far. Whole cells hold 1.4 times as much.
        for view in ((;), (los=[0.3, 0.2, 1.],)), (weighting, rtol) in ((:mass, 1e-9), (:volume, 1e-9), (:sph, 0.01), (:voronoi, 0.15))
            m = projection(cut, [:sd, :vx]; weighting=weighting, res=40, view..., quiet...)
            @test sum(m.maps[:sd]) * m.pixsize^2 ≈ msum(cut) rtol=rtol
        end
    end
end
