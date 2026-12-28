# projection, profile and phase: checks that run before any work.
#
#   unit dimension   a unit must have the dimension of its quantity, in every mode, as in getvar
#   unit factor      squared velocities, quantities in physical units and fields of the user get it once
#   length units     a typo in the unit of an extent, a grid or a slice is named, and own units work
#   empty data       a clear ArgumentError instead of a BoundsError or "no finite values to bin"
#   log axis         every call says how many values of which quantity a log axis leaves out
#   size of the map  a map that this computer cannot hold is refused before any work
#
# Public fixtures only (sedov3d_amr, sedov3d_grav_part, stromgren3d); every testset skips cleanly
# when they are absent. The last testset needs no data.

using Test
using Mera

const _PC_KW = (verbose=false, show_progress=false, res=32)

_pc_load(key) = begin
    f = PUBLIC_FIXTURES[key]
    isdir(f.path) ? getinfo(f.outputs, f.path, verbose=false) : nothing
end

const _PC_ERR_KW = Dict(getvar => (;), projection => _PC_KW)

# the text of the error a call throws, or "none"
_pc_err(f) = try; f(); "none"; catch e; sprint(showerror, e); end

@testset "projection: unit dimension" begin
    info = _pc_load(:sedov3d_amr)
    if info === nothing
        @test_skip "sedov3d_amr not available"
    else
        gas = gethydro(info, verbose=false, show_progress=false)

        # a wrong dimension is the getvar error, word for word
        for (v, u) in ((:sd, :K), (:T, :km_s), (:rho, :kpc), (:vx, :Msol))
            e = _pc_err(() -> projection(gas, v, u; _PC_KW...))
            @test occursin("has the wrong dimension for :$v", e)
            @test occursin("Valid here", e)
            @test e == _pc_err(() -> Mera._check_unit_dimension(v, u))
        end
        @test_throws ArgumentError projection(gas, :sd, :K; los=[1, 1, 1], _PC_KW...)
        @test_throws ArgumentError projection(gas, :sd, :K; myargs=ArgumentsType(res=32, verbose=false, show_progress=false))
        # mode=:sum keeps the dimension of the quantity: :mass sums to a mass, :rho is no surface density
        @test_throws ArgumentError projection(gas, :rho, :Msol_pc2; mode=:sum, _PC_KW...)
        @test_throws ArgumentError projection(gas, :sd, :Msol; mode=:sum, _PC_KW...)
        @test_throws ArgumentError projection(gas, :rho; unit=:Msol_pc2, _PC_KW...)
        # several quantities: one unit each, or one unit for all of them
        @test_throws ArgumentError projection(gas, [:sd, :T, :vx], :km_s; _PC_KW...)
        @test_throws ArgumentError projection(gas, [:sd, :T], [:Msol_pc2, :km_s]; _PC_KW...)
        @test_throws ArgumentError projection(gas, [:sd, :T]; units=[:Msol_pc2, :km_s], _PC_KW...)
        # another number of units: the rest came in code units, and the unit too many went to :sd
        @test_throws "2 quantities but 1 unit" projection(gas, [:sd, :T], [:Msol_pc2]; _PC_KW...)
        @test_throws "2 quantities but 3 unit" projection(gas, [:vx, :vy], [:km_s, :km_s, :km_s]; _PC_KW...)
        # an unknown unit keeps its own message
        @test occursin("is not a known unit", _pc_err(() -> projection(gas, :sd, :Msol_pc_2; _PC_KW...)))

        # what was right before stays allowed
        p = projection(gas, [:sd, :T, :vx], [:Msol_pc2, :K, :km_s]; _PC_KW...)
        @test all(isfinite, p.maps[:sd])
        @test projection(gas, :rho, :g_cm3; _PC_KW...) isa Mera.DataMapsType
        @test projection(gas, :mass, :Msol; mode=:sum, _PC_KW...) isa Mera.DataMapsType
        # quantities outside the table, and user units, pass as before
        @test projection(gas, :hz, :km_s; _PC_KW...) isa Mera.DataMapsType
        Mera.USER_UNITS[:_pc_test_unit] = 2.0
        try
            @test projection(gas, :T, :_pc_test_unit; _PC_KW...) isa Mera.DataMapsType
        finally
            delete!(Mera.USER_UNITS, :_pc_test_unit)
        end
    end

    info = _pc_load(:sedov3d_grav_part)
    if info === nothing
        @test_skip "sedov3d_grav_part not available"
    else
        part = getparticles(info, verbose=false, show_progress=false)
        @test occursin("has the wrong dimension for :sd",
                       _pc_err(() -> projection(part, :sd, :K; _PC_KW...)))
        @test_throws ArgumentError projection(part, :sd, :K; los=[1, 1, 1], _PC_KW...)
        @test_throws ArgumentError projection(part, [:sd, :vx], :Msol_pc2; _PC_KW...)
        @test projection(part, :sd, :Msol_pc2; _PC_KW...) isa Mera.DataMapsType
        @test projection(part, :mass, :Msol; mode=:sum, _PC_KW...) isa Mera.DataMapsType
        # a name that is no unit gave a map of NaN and only a warning
        for view in ((;), (los=[1, 1, 1],))
            @test_throws "is not a known unit" projection(part, :sd, :Msol_kpc2; view..., _PC_KW...)
            @test_throws "is not a known unit" projection(part, [:sd, :vx], [:Msol_pc2, :km_h]; view..., _PC_KW...)
        end

        gas  = gethydro(info, verbose=false, show_progress=false)
        grav = getgravity(info, verbose=false, show_progress=false)
        @test_throws ArgumentError projection(gas, grav, :rho, :K; _PC_KW...)
        @test projection(gas, grav, :rho, :g_cm3; _PC_KW...) isa Mera.DataMapsType
    end

    info = _pc_load(:stromgren3d)
    if info === nothing || !info.rt
        @test_skip "stromgren3d with RT data not available"
    else
        rt = getrt(info, verbose=false, show_progress=false)
        @test occursin("has the wrong dimension for :x", _pc_err(() -> projection(rt, :x, :K; _PC_KW...)))
    end
end

# Quantities for which the unit alone does not give the factor
@testset "the factor of a unit is applied once" begin
    info = _pc_load(:sedov3d_amr)
    if info === nothing
        @test_skip "sedov3d_amr not available"
    else
        gas = gethydro(info, verbose=false, show_progress=false)
        map(v, u=:standard; kw...) = projection(gas, v, u; center=[:bc], _PC_KW..., kw...).maps[v]
        same(a, b) = isapprox(a, b; rtol=1e-12, nans=true)

        # a squared velocity: in the unit of a velocity, which is squared, or in a squared unit
        km2 = info.scale.km_s^2
        for v in (:vx2, :v2, :vr_cylinder2, :vϕ_sphere2), u in (:km_s, :km2_s2)
            code = getvar(gas, v; center=[:bc])
            @test getvar(gas, v, u; center=[:bc]) ≈ code .* km2
            @test getvar(gas, [:rho, v, :T], [:nH, u, :K]; center=[:bc])[v] ≈ code .* km2
            @test same(map(v, u), map(v) .* km2)
        end
        @test getvar(gas, :v2, :erg_g) ≈ getvar(gas, :v, :cm_s) .^ 2
        @test same(map(:vx2, :km2_s2; los=[1, 1, 1]), map(:vx2; los=[1, 1, 1]) .* km2)
        @test length(filterdata(gas, Above(:v2, 0.5 * km2 * maximum(getvar(gas, :v2)), :km2_s2), verbose=false).data) ==
              count(>(0.5 * maximum(getvar(gas, :v2))), getvar(gas, :v2))
        @test_throws "a squared velocity" getvar(gas, :vx2, :Msol)

        # an energy is no temperature, but a pressure is an energy per volume
        @test_throws "wrong dimension for :T" getvar(gas, :T, :keV)
        @test getvar(gas, :p, :u_grav) ≈ getvar(gas, :p, :Ba)
        for (v, u) in ((:etherm, :Msol), (:jeansmass, :kpc), (:entropy_total, :K)), f in (getvar, projection)
            @test_throws "wrong dimension for :$v" f(gas, v, u; _PC_ERR_KW[f]...)
        end
        for (v, u) in ((:mach, :km_s), (:cx, :kpc), (:level, :pc)), f in (getvar, projection)
            @test_throws "no physical unit" f(gas, v, u; _PC_ERR_KW[f]...)
        end

        # a field of the user comes in its own unit, or in the one of the call
        add_field(:_pc_speed, (o, d) -> abs.(d[:vx]); depends_on=[:vx], unit=:km_s)
        add_field(:mach, (o, d) -> d[:vx]; depends_on=[:vx])         # the name of a quantity without a unit
        try
            speed = projection(gas, :_pc_speed; _PC_KW...)
            @test speed.maps_unit[:_pc_speed] === :km_s
            @test same(map(:_pc_speed, :km_s), map(:_pc_speed))
            @test same(map(:_pc_speed, :cm_s), map(:_pc_speed) .* 1e5)
            @test same(map(:_pc_speed, :cm_s; los=[1, 1, 1]), map(:_pc_speed; los=[1, 1, 1]) .* 1e5)
            @test_throws "is not a known unit" getvar(gas, :_pc_speed, :kms)
            @test getvar(gas, :mach, :km_s) ≈ getvar(gas, :vx, :km_s)
            @test same(map(:mach, :km_s), map(:vx, :km_s))
        finally
            delete_field(:_pc_speed); delete_field(:mach)
        end
    end

    info = _pc_load(:stromgren3d)
    if info === nothing || !info.rt
        @test_skip "stromgren3d with RT data not available"
    else
        gas = gethydro(info, verbose=false, show_progress=false)
        rt  = getrt(info, verbose=false, show_progress=false)
        # quantities in a physical unit: its name changes nothing, any other unit is refused
        for (obj, v, u) in ((gas, :n_HI, :cm_3), (gas, :n_HII, :nH), (gas, :n_e, :cm_3), (gas, :T_rt, :K),
                            (rt, :Np1_cgs, :cm_3), (rt, :rad_energy_density, :u_grav), (rt, :photoheating_HI1, :erg_s))
            @test getvar(obj, v, u) == getvar(obj, v)
            @test isequal(projection(obj, v, u; _PC_KW...).maps[v], projection(obj, v; _PC_KW...).maps[v])
            @test_throws "already, so :kpc does not apply" getvar(obj, v, :kpc)
            @test_throws "already, so :kpc does not apply" projection(obj, v, :kpc; _PC_KW...)
        end
        @test maximum(getvar(gas, :T_rt, :K)) ≈ maximum(getvar(gas, :T, :K))
        @test_throws "Leave the unit out, or give :cm_6 or :m_6." getvar(gas, :em_recomb, :cm_3)
        @test_throws "Leave the unit out, or give :s_1." getvar(rt, :Gamma_HI1, :Myr)
        @test_throws ":Np1_cgs is the photon density" getvar(rt, :Np1, :cm_3)
        @test_throws "no physical unit" getvar(rt, :reducedflux1, :km_s)
        add_unit(:_pc_per_litre, 1e3)
        try
            @test getvar(gas, :n_HII, :_pc_per_litre) ≈ getvar(gas, :n_HII) .* 1e3
        finally
            delete_unit(:_pc_per_litre)
        end
    end
end

# The extent of a map or a grid, the place of a slice, a cell of `clumping`: these units took no unit
# of the user, and a typo gave "ScalesType003 has no field".
@testset "units of lengths" begin
    info = _pc_load(:sedov3d_amr)
    if info === nothing
        @test_skip "sedov3d_amr not available"
    else
        gas = gethydro(info, verbose=false, show_progress=false)
        map = projection(gas, :sd; _PC_KW...)
        box = info.boxlen
        calls = Dict(
            "getextent"     => u -> getextent(map, u)[2],
            "volumerender"  => u -> getextent(volumerender(gas, :rho; res=16, verbose=false), u)[2],
            "covering_grid" => u -> covering_grid(gas, :rho; lmax=3, pos_unit=u, verbose=false).extent[2],
            "slice"         => u -> sum(slice(gas, :rho; lmax=3, slice_pos=0.25box * getunit(info, u), slice_unit=u, verbose=false).grid[:rho]),
            "clumping"      => u -> clumping(gas; grid=0.25box * getunit(info, u), grid_unit=u, verbose=false).C,
            "profile"       => u -> maximum(profile(map, :sd; xunit=u).x))
        add_unit(:_two_kpc, 0.5info.scale.kpc)
        try
            for (name, f) in calls
                @test_throws "is not a known unit" f(:kpcc)
                scales = name in ("slice", "clumping") ? 1 : 0.5           # these two take a length, the others give one
                @test f(:_two_kpc) ≈ scales * f(:kpc)
            end
        finally
            delete_unit(:_two_kpc)
        end
    end
end

@testset "empty data: projection, profile, phase" begin
    # the binning helper itself names the case
    @test occursin("there are no values", _pc_err(() -> Mera._bin_edges(Float64[], nothing, :linear, 4)))
    @test occursin("all 2 values are NaN or Inf", _pc_err(() -> Mera._bin_edges([NaN, Inf], nothing, :linear, 4)))

    info = _pc_load(:sedov3d_amr)
    if info === nothing
        @test_skip "sedov3d_amr not available"
    else
        gas  = gethydro(info, verbose=false, show_progress=false)
        leer = filterdata(gas, Above(:rho, 1e9))
        @test isempty(leer.data)
        for kw in ((;), (los=[1, 1, 1],), (weighting=[:volume],))
            e = _pc_err(() -> projection(leer, :sd; _PC_KW..., kw...))
            @test occursin("projection: the data hold no cells", e)
        end
        @test_throws ArgumentError projection(leer, :sd, :Msol_pc2; _PC_KW...)
        # a wrong unit is reported before the empty data
        @test occursin("wrong dimension", _pc_err(() -> projection(leer, :sd, :K; _PC_KW...)))

        @test occursin("profile: the data hold no cells or particles",
                       _pc_err(() -> profile(leer, :r_sphere, :rho)))
        @test occursin("phase: the data hold no cells or particles",
                       _pc_err(() -> phase(leer, :rho, :T)))
        @test occursin("profile3d: the data hold no cells or particles",
                       _pc_err(() -> profile3d(leer, :x, :y, :z)))
        # data, but a mask that keeps nothing
        @test occursin("the mask selects no cells",
                       _pc_err(() -> profile(gas, :r_sphere, :rho; mask=falses(length(gas.data)))))

        # these already handle empty data and stay so
        @test getvar(leer, :rho) == Float64[]
        @test msum(leer) == 0
        @test isempty(subregion(leer, :sphere, center=[:bc], radius=0.1, verbose=false).data)
    end

    info = _pc_load(:sedov3d_grav_part)
    if info === nothing
        @test_skip "sedov3d_grav_part not available"
    else
        part = getparticles(info, verbose=false, show_progress=false)
        leer = filterdata(part, Above(:mass, 1e99))
        @test isempty(leer.data)
        @test occursin("projection: the data hold no particles",
                       _pc_err(() -> projection(leer, :sd, :Msol_pc2; _PC_KW...)))
        @test occursin("projection: the data hold no particles",
                       _pc_err(() -> projection(leer, :sd, :Msol_pc2; los=[1, 1, 1], _PC_KW...)))
    end
end

@testset "log axis: every call says what it leaves out" begin
    info = _pc_load(:sedov3d_amr)
    if info === nothing
        @test_skip "sedov3d_amr not available"
    else
        gas = gethydro(info, verbose=false, show_progress=false)
        vx, vy = getvar(gas, :vx), getvar(gas, :vy)
        n = length(vx); kx = count(<=(0), vx); ky = count(<=(0), vy)
        @test 0 < kx < n
        msgx = Regex("scale=:log: $kx of $n values of :vx are not positive")
        msgy = Regex("scale=:log: $ky of $n values of :vy are not positive")

        # every call, not once per session
        for _ in 1:2
            @test_logs (:warn, msgx) match_mode=:any profile(gas, :vx, :rho; scale=:log)
        end
        # phase reports each axis, also right after a profile
        @test_logs (:warn, msgx) (:warn, msgy) match_mode=:any phase(gas, :vx, :vy; xscale=:log, yscale=:log)
        @test_logs (:warn, msgy) match_mode=:any phase(gas, :rho, :vy; xscale=:log, yscale=:log)
        # nothing left out, nothing said
        @test_logs min_level=Base.CoreLogging.Warn profile(gas, :rho, :T; scale=:log)
        # silenced by phase's verbose=false, and by verbose(false) for every function
        @test_logs min_level=Base.CoreLogging.Warn phase(gas, :vx, :vy; xscale=:log, yscale=:log, verbose=false)
        old = Mera.verbose_mode
        try
            verbose(false)
            @test_logs min_level=Base.CoreLogging.Warn profile(gas, :vx, :rho; scale=:log)
            @test_logs min_level=Base.CoreLogging.Warn profile3d(gas, :vx, :y, :z; xscale=:log)
        finally
            verbose(old)
        end
        @test_logs (:warn, msgx) match_mode=:any profile3d(gas, :vx, :y, :z; xscale=:log)
        # the result itself is unchanged: the same bins as before
        pr = profile(gas, :vx, :rho; scale=:log)
        @test sum(pr.count) == n - kx
    end
end

@testset "a map that this computer cannot hold is refused" begin
    s = synthetic_clumps(lmax=5)
    kw = (verbose=false, show_progress=false)
    slip = [1e-3, :pc]                                  # :pc for :kpc
    calls = (
        () -> projection(s.gas, :sd; pxsize=slip, kw...),
        () -> projection(s.gas, :sd; pxsize=slip, inclination=30, kw...),
        () -> projection(s.gas, :sd; pxsize=slip, inclination=30, center=[:bc], fov=1.0, fov_unit=:kpc, kw...),
        () -> projection(s.gas, :sd; res=2^40, kw...),
        () -> projection(s.particles, :sd; pxsize=slip, kw...),
        () -> projection(s.particles, :sd; pxsize=slip, inclination=30, kw...),
        () -> slice(s.gas, :rho; pxsize=slip, inclination=30, verbose=false),
        () -> volumerender(s.gas, :rho; pxsize=slip, inclination=30, verbose=false),
        () -> projection(s.gas, :sd; pxsize=[1e-20, :pc], kw...),        # more pixels than an Int can count
        () -> projection(s.particles, :sd; pxsize=[1e-20, :pc], kw...),
        () -> volumerender(s.gas, :rho; pxsize=[1e-20, :pc], inclination=30, verbose=false))
    for call in calls
        e = _pc_err(call)
        @test startswith(e, "ArgumentError") && occursin("of memory", e) && occursin("unit of the pixel size", e)
    end
    @test occursin("The map is 1000.0 pc wide, a pixel 0.001 pc:", _pc_err(first(calls)))

    # the size of the map counts, not that of the pixel: a small region with the same pixels is fine
    w = 32 * slip[1]
    m = projection(s.gas, :sd, :Msol_pc2; pxsize=slip, xrange=[-w, w], yrange=[-w, w], center=[:bc], range_unit=:pc, kw...)
    @test size(m.maps[:sd]) in ((64, 64), (65, 65), (66, 66)) && all(>(0), m.maps[:sd])
end
