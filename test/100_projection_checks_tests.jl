# projection, profile and phase: checks that run before any work.
#
#   unit dimension   a unit must have the dimension of its quantity, in every mode, as in getvar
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
        # an unknown unit keeps its own message
        @test occursin("is not a known unit", _pc_err(() -> projection(gas, :sd, :Msol_pc_2; _PC_KW...)))

        # what was right before stays allowed
        p = projection(gas, [:sd, :T, :vx], [:Msol_pc2, :K, :km_s]; _PC_KW...)
        @test all(isfinite, p.maps[:sd])
        @test projection(gas, :rho, :g_cm3; _PC_KW...) isa Mera.DataMapsType
        @test projection(gas, :mass, :Msol; mode=:sum, _PC_KW...) isa Mera.DataMapsType
        @test projection(gas, [:sd, :T], [:Msol_pc2]; _PC_KW...) isa Mera.DataMapsType   # :T in :standard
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

