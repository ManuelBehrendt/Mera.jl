# 103_defaults_tests.jl: what a call takes when a keyword is left out (DATA-FREE)
# ==================================================================================================
# docs/src/llms.txt lists these defaults for AI assistants ("What a call assumes when you leave
# something out"). A wrong line there turns into wrong analysis code, so each one is measured here;
# radiation needs a real run and is in test 32. If a test fails because a default was changed on
# purpose, change the list as well. A centre has several forms, so they are compared here too.
#
# The box is 10 code units or 20 kpc long: a fraction of the box, a code unit and a kpc all differ.

using Statistics

@testset "defaults of the main functions, as llms.txt lists them (data-free)" begin
    info = Mera.InfoType()
    info.output = 1; info.boxlen = 10.0; info.time = 0.0; info.simcode = "RAMSES"
    info.levelmin = 3; info.levelmax = 4; info.gamma = 5/3
    info.constants = Mera.createconstants()
    info.unit_l = 2 * info.constants.kpc; info.unit_d = 1e-24; info.unit_t = 1e15
    info.unit_m = info.unit_d * info.unit_l^3; info.unit_v = info.unit_l / info.unit_t
    info.scale = Mera.createscales(info)
    # density 1 in the coarse half of the box, 5 in the fine half, seen one behind the other along x
    cells = [(l, x, y, z) for l in (3, 4) for x in 1:2^l for y in 1:2^l for z in 1:2^l if (x <= 2^(l-1)) == (l == 3)]
    col(i) = Int32[c[i] for c in cells]
    gas = Mera.HydroDataType()
    gas.data = Mera.IndexedTables.table(col(1), col(2), col(3), col(4), [c[1] == 3 ? 1.0 : 5.0 for c in cells],
        Float64.(col(2)), zeros(length(cells)), zeros(length(cells)), ones(length(cells));
        names=[:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p], pkey=[:level, :cx, :cy, :cz])
    gas.info = info; gas.lmin = 3; gas.lmax = 4; gas.boxlen = 10.0; gas.ranges = [0., 1., 0., 1., 0., 1.]
    gas.selected_hydrovars = [1, 2, 3, 4, 5]; gas.used_descriptors = Dict(); gas.smallr = 0.0; gas.smallc = 0.0
    gas.scale = info.scale
    quiet = (verbose=false, show_progress=false)
    ncells(obj) = length(obj.data)
    middle = [0.5, 0.5, 0.5]; middle_kpc = [10., 10., 10.]

    @testset "ranges, radii and centres are fractions of the box, from its corner" begin
        inbox = subregion(gas, :cuboid; xrange=[0.2, 0.6], yrange=[0.1, 0.7], verbose=false)
        inkpc = subregion(gas, :cuboid; xrange=[4., 12.], yrange=[2., 14.], range_unit=:kpc, verbose=false)
        @test 0 < ncells(inbox) == ncells(inkpc) < ncells(gas)
        for (shape, size, size_kpc) in ((:sphere, (radius=0.2,), (radius=4.,)),
                                        (:cylinder, (radius=0.2, height=0.1), (radius=4., height=2.)))
            a = subregion(gas, shape; size..., center=middle, verbose=false)
            b = subregion(gas, shape; size_kpc..., center=middle_kpc, range_unit=:kpc, verbose=false)
            @test 0 < ncells(a) == ncells(b) < ncells(gas)
        end
        window = projection(gas, :sd; xrange=[0.2, 0.6], yrange=[0.2, 0.6], res=64, quiet...)
        @test window.maps[:sd] ≈ projection(gas, :sd; xrange=[4., 12.], yrange=[4., 12.], center=[0., 0., 0.], range_unit=:kpc, res=64, quiet...).maps[:sd]
        frame = projection(gas, :sd; fov=0.2, center=[:bc], res=64, quiet...)
        @test frame.maps[:sd] ≈ projection(gas, :sd; fov=4., fov_unit=:kpc, center=[:bc], res=64, quiet...).maps[:sd]
        @test projection(gas, :sd; fov=0.2, res=64, quiet...).maps[:sd] ==
              projection(gas, :sd; fov=0.2, center=[0., 0., 0.], res=64, quiet...).maps[:sd] != frame.maps[:sd]

        # and so is the origin of the axes (code units up to Mera 1.12, so numbers outside the box are an error)
        from(; kw...) = (m = projection(gas, [:sd, :vr_cylinder]; center=[:bc], res=16, quiet..., kw...); (m.cextent, m.maps[:vr_cylinder]))
        @test from(data_center=[0.4, 0.5, 0.6]) == from(data_center=[8., 10., 12.], data_center_unit=:kpc) != from()
        @test_throws "fractions of the box" from(data_center=[4., 5., 6.])
        @test_logs (:info, r"without a unit counts in fractions of the box") match_mode=:any from(data_center=[0.4, 0.5, 0.6])
        @test from() == from(data_center=middle_kpc, data_center_unit=:kpc)
        @test all(from(data_center=bc) == from() for bc in (:bc, [:bc], [:boxcenter], [:bc, 0.5, :bc], [missing, :bc, 0.5]))
        @test_throws "data_center must be" from(data_center=[1., 2.])

        slab(; kw...) = projection(gas, :mass; los=[0., 0., 1.], center=[:bc], res=64, quiet..., kw...).maps[:mass]
        @test sum(slab(depth=0.2)) ≈ sum(slab(depth=4., depth_unit=:kpc)) < msum(gas)

        @test getvar(gas, :r_sphere) ≈ getvar(gas, :r_sphere; center=[0., 0., 0.])
        @test getvar(gas, :r_sphere; center=middle) ≈ getvar(gas, :r_sphere; center=middle_kpc, center_unit=:kpc)
        @test getmask(gas, Below(:r_sphere, 6., unit=:kpc)) == (getvar(gas, :r_sphere, :kpc) .< 6)
        @test ncells(filterdata(gas, Below(:r_sphere, 6., unit=:kpc); verbose=false)) == count(getvar(gas, :r_sphere, :kpc) .< 6)
        # velocities are those of the box frame
        @test getvar(gas, :v) == getvar(gas, :v; vcenter=[0., 0., 0.]) != getvar(gas, :v; vcenter=:auto)
    end

    # `center_of_mass` without a unit gives code units, a region counts in fractions of the box: with the name of a unit in
    # both places a measured centre fits. This is the example in the help of both.
    @testset "a measured centre for a region" begin
        c = center_of_mass(gas, :kpc)
        @test collect(c) ≈ 2 .* collect(center_of_mass(gas)) ≈ 20 .* center_of(gas) ≈ center_of(gas; unit=:kpc)
        x, y, z = (getvar(gas, q, :kpc) for q in (:x, :y, :z))
        near = (x .- c[1]).^2 .+ (y .- c[2]).^2 .+ (z .- c[3]).^2 .<= 5^2
        ball = sphere(5; center=center_of_mass(gas, :kpc), range_unit=:kpc)
        @test 0 < msum(subregion(gas, ball; split=false, verbose=false)) ≈ msum(gas; mask=near) < msum(gas)
        same(a, b) = subregion(gas, a; verbose=false).data == subregion(gas, b; verbose=false).data
        @test msum(subregion(gas, ball; verbose=false)) ≈
              msum(subregion(gas, sphere(0.25; center=center_of(gas), range_unit=:standard); verbose=false))
        k, v = (center=c, range_unit=:kpc), (center=collect(c), range_unit=:kpc)
        sides = (xrange=[-5, 5], yrange=[-5, 5], zrange=[-1, 1])
        @test same(sphere(5; k...), sphere(5; v...)) && same(cylinder(5, 1; k...), cylinder(5, 1; v...)) &&
              same(cuboid(; sides..., k...), cuboid(; sides..., v...)) &&
              same(sphericalshell(5, 9; k...), sphericalshell(5, 9; v...)) &&
              same(cylindricalshell(5, 9, 1; k...), cylindricalshell(5, 9, 1; v...))
        # the functions that take the centre themselves need a vector
        @test ncells(subregion(gas, :sphere; radius=5, cell=false, v..., verbose=false)) == count(near)
        @test getmask(gas, Below(:r_sphere, 5; unit=:kpc); center=collect(c), center_unit=:kpc) ==
              (getvar(gas, :r_sphere, :kpc; center=collect(c), center_unit=:kpc) .< 5)
        @test ncells(shellregion(gas, :sphere; radius=[5, 9], v..., verbose=false)) > 0
    end

    @testset "a centre means the same in every form" begin
        same(f) = all(isequal(f(c), f(middle)) for c in (:bc, [:bc], :boxcenter, [:boxcenter], [:bc, 0.5, :boxcenter]))
        window = (xrange=[-0.2, 0.2], res=16)
        @test same(c -> getvar(gas, :r_sphere; center=c))
        @test same(c -> ncells(subregion(gas, :sphere; radius=0.2, center=c, verbose=false)))
        @test same(c -> msum(subregion(gas, sphere(0.2; center=c, range_unit=:standard); verbose=false)))
        @test same(c -> projection(gas, :sd; center=c, window..., quiet...).maps[:sd])
        @test same(c -> projection(gas, :sd; center=c, inclination=30, window..., quiet...).maps[:sd])
        @test same(c -> projection(gas, :sd; myargs=ArgumentsType(; center=c, window...), quiet...).maps[:sd])
        @test same(c -> projection(gas, :vr_cylinder; myargs=ArgumentsType(; data_center=c, res=16), quiet...).maps[:vr_cylinder])
        @test same(c -> slice(gas, :rho; center=c, inclination=30, res=16).map)
        @test same(c -> covering_grid(gas, :rho; center=c, xrange=[-0.2, 0.2], verbose=false).grid)
        @test same(c -> profile(gas, :r_sphere, :rho; center=c).mean)
        half = subregion(gas, :cuboid; yrange=[0.5, 1.], verbose=false)                # the whole box does not turn
        @test same(c -> face_on(half; center=c).los) && same(c -> face_on(half; center=c).center)
        # without a centre a tilted view looks at the middle of the data
        @test slice(half, :rho; inclination=30, res=16, verbose=false).center ==
              projection(half, :sd; inclination=30, res=16, quiet...).center .* half.boxlen ==
              [half.ranges[2k-1] + half.ranges[2k] for k in 1:3] ./ 2 .* half.boxlen
        @test same(c -> periodic_recenter(projection(gas, :sd; res=16, quiet...); center=c, verbose=false).maps[:sd])
        @test same(c -> volumerender(gas, :rho; center=c, res=16, verbose=false).image)
        # and a wrong one says what is expected
        for wrong in ([1., 2.], [:middle], :middle, [:middle, 0.5, 0.5], [0.5, missing, 0.5])
            @test_throws "center must be [:bc] or a 3-element [x, y, z]" getvar(gas, :r_sphere; center=wrong)
            @test_throws "center must be [:bc] or a 3-element [x, y, z]" projection(gas, :sd; center=wrong, quiet...)
        end
        # a zero in one coordinate is a coordinate like any other
        @test ncells(subregion(gas, :sphere; radius=0.2, center=[0., 0.5, 0.5], verbose=true)) > 0
    end

    @testset "the getters and loaddata do the same, and read every level" begin
        run = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"), verbose=false)
        run.boxlen = 10.0; run.scale.kpc = 2.0                     # as above, to tell the units apart
        hydro(; kw...) = gethydro(run; quiet..., kw...)
        @test 0 < ncells(hydro(xrange=[0.2, 0.6])) == ncells(hydro(xrange=[4., 12.], center=[0., 0., 0.], range_unit=:kpc)) < ncells(hydro())
        @test hydro().lmax == run.levelmax
        reload(; kw...) = loaddata(2, joinpath(@__DIR__, "fixtures", "mera_1.7"), :hydro; verbose=false, kw...)
        @test ncells(reload(xrange=[0.2, 0.6])) == ncells(hydro(xrange=[0.2, 0.6]))

        series = timeseries(joinpath(pkgdir(Mera), "assets", "mini_ramses"), o -> (cells=ncells(o),); xrange=[0.2, 0.6], verbose=false)
        @test only(series).cells == ncells(hydro(xrange=[0.2, 0.6]))
        @test only(series).time ≈ gettime(run, :Myr) != gettime(run) == run.time
    end

    @testset "region values are in kpc about the box centre, and share the cells they cut" begin
        ball = subregion(gas, sphere(4.); verbose=false)
        @test msum(ball) ≈ msum(subregion(gas, sphere(0.2; center=middle, range_unit=:standard); verbose=false))
        @test :fraction in propertynames(ball.data.columns)
        @test !(:fraction in propertynames(subregion(gas, :sphere; radius=0.2, center=middle, verbose=false).data.columns))
        inframe(; kw...) = sum(projection(gas, :mass; fov=0.2, center=[:bc], res=64, quiet..., kw...).maps[:mass])
        @test inframe() ≈ inframe(split=false) > inframe(split=true) ≈ msum(ball)      # `fov` keeps cut cells whole
        # these start from the box centre as well
        @test angmom(gas) ≈ angmom(gas; center=middle) != angmom(gas; center=[0., 0., 0.])
        @test isequal(velocitydispersion(gas).x, velocitydispersion(gas; center=middle).x)
        # nothing wraps around the faces of the box
        corner(; kw...) = ncells(subregion(gas, :sphere; radius=0.2, verbose=false, kw...))
        @test corner() == corner(periodic=false) < corner(periodic=true)
    end

    @testset "results are in code units, with a few exceptions" begin
        @test getvar(gas, :x) .* 2 ≈ getvar(gas, :x, :kpc)
        @test msum(gas) ≈ sum(getvar(gas, :mass))
        radial = profile(gas, :r_sphere, :rho)
        @test (radial.xunit, radial.unit) == (:standard, :standard)
        # the exceptions
        @test collect(center_of_mass(gas)) ≈ 10 .* center_of(gas) && maximum(center_of(gas)) < 1
        σ = velocitydispersion(gas)
        @test (σ.vunit, σ.xunit) == (:km_s, :kpc)
        dense(; kw...) = length(clumpfind(gas, :rho; linking_length=1.5, kw...))
        @test dense(threshold=2.) == dense(threshold=2., threshold_unit=:standard, pos_unit=:kpc) == 1
        @test dense(threshold=2., threshold_unit=:g_cm3) == 0
        @test dense(threshold=2., pos_unit=:pc) > 1                                    # 1.5 pc links no cells
    end

    @testset "means are weighted by mass, wstat counts every cell once" begin
        ρ, m, vol = getvar(gas, :rho), getvar(gas, :mass), getvar(gas, :volume)
        mean_map(; kw...) = projection(gas, :rho; direction=:x, res=8, quiet..., kw...).maps[:rho]
        @test all(≈(sum(ρ .* m) / sum(m)), mean_map())
        @test all(≈(sum(ρ .* vol) / sum(vol)), mean_map(weighting=[:volume]))
        @test isequal(profile(gas, :r_sphere, :rho).mean,
                      profile(gas, :r_sphere, :rho; weight=:mass, nbins=50, scale=:linear, center=[:bc]).mean)
        @test isequal(phase(gas, :rho, :r_sphere).H,
                      phase(gas, :rho, :r_sphere; weight=:mass, nbins=(100, 100), xscale=:linear, yscale=:linear, center=[:bc]).H)
        densities = Mera.pdf(gas, :rho)
        @test densities.pdf == Mera.pdf(gas, :rho; weight=:mass, bins=60, logbins=true).pdf != Mera.pdf(gas, :rho; weight=:volume).pdf
        @test wstat(ρ).mean ≈ mean(ρ)
        map = projection(gas, [:sd, :rho]; quiet...)
        @test isequal(profile(map, :sd).mean, profile(map, :sd; weight=:none).mean)
        @test sum(phase(map, :sd, :rho).H) == length(map.maps[:sd])
        @test bulk_velocity(gas)[1] ≈ sum(getvar(gas, :vx) .* m) / sum(m)
    end

    @testset "a map without pxsize or res has 2^lmax pixels across the box" begin
        @test size(projection(gas, :sd; quiet...).maps[:sd]) == (16, 16)
    end

    @testset "the composition is X = 0.76 and mu = 1/X in every cell" begin
        per_mu = getvar(gas, :T, :K_mu)
        @test getvar(gas, :rho, :nH) ≈ getvar(gas, :rho, :g_cm3) .* 0.76 ./ info.constants.mH
        @test getvar(gas, :T, :K) ≈ per_mu ./ 0.76
        setcomposition!(gas; X_frac=0.711, mu=0.614)
        @test getvar(gas, :T, :K) ≈ per_mu .* 0.614
    end
end
