# projection, profile and phase: checks that run before any work.
#
#   unit dimension   a unit must have the dimension of its quantity, in every mode, as in getvar
#   empty data       a clear ArgumentError instead of a BoundsError or "no finite values to bin"
#   log axis         every call says how many values of which quantity a log axis leaves out
#
# Public fixtures only (sedov3d_amr, sedov3d_grav_part, stromgren3d); every testset skips cleanly
# when they are absent.

using Test
using Mera

const _PC_KW = (verbose=false, show_progress=false, res=32)

_pc_load(key) = begin
    f = PUBLIC_FIXTURES[key]
    isdir(f.path) ? getinfo(f.outputs, f.path, verbose=false) : nothing
end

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
        @test projection(gas, :mach, :km_s; _PC_KW...) isa Mera.DataMapsType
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
