# Every scale field must carry a real conversion factor.
#
# 16 of ScalesType003's 134 fields were declared but never assigned, so they held whatever
# memory was there: subnormals near 1e-314 that differed between processes. Nothing in Mera
# read them, but `getunit` finds a unit by its name: an unknown one is an error, while
# these existed and returned garbage SILENTLY. A user converting a
# potential with `info.scale.epot` got plausible-looking numbers that were meaningless.
#
# Data-free: createscales takes the four RAMSES unit constants directly, so this needs no
# simulation output and runs anywhere.

@testset "scales completeness" begin
    # representative RAMSES unit system (mw_L10)
    unit_l = 3.085677581282e21
    unit_d = 6.76838218451376e-23
    unit_t = 4.70554946422349e14
    unit_m = unit_d * unit_l^3

    scale = Mera.createscales(unit_l, unit_d, unit_t, unit_m, Mera.createconstants())

    # A new unit is computed from the stored ones (`_COMPUTED_UNITS`) and gets no field: the scales are part of
    # every Mera file, and older versions cannot open a file with another layout (test 22 counts the fields).
    @testset "stored and computed units" begin
        @test propertynames(scale) == (fieldnames(Mera.ScalesType003)..., keys(Mera._COMPUTED_UNITS)...)
        @test allunique(propertynames(scale))
        read_unit(s) = s.kpc * s.kg_m3
        @test @inferred(read_unit(scale)) isa Float64
        @test_throws "no field" scale.not_a_unit
    end

    @testset "no field holds uninitialized memory" begin
        suspect = Symbol[]
        for f in fieldnames(typeof(scale))
            v = getfield(scale, f)
            # a real factor is finite and not subnormal; 0.0 would also be wrong here
            (isfinite(v) && v != 0.0 && abs(v) > 1e-300) || push!(suspect, f)
        end
        @test isempty(suspect)
    end

    @testset "gravity names match their documented units" begin
        # types.jl documents the intended unit for each of these
        @test scale.ax           == scale.cm_s2      # [cm/s²]
        @test scale.ay           == scale.cm_s2
        @test scale.az           == scale.cm_s2
        @test scale.a_mag        == scale.cm_s2
        @test scale.a_magnitude  == scale.cm_s2
        @test scale.v_esc        == scale.cm_s       # [cm/s]
        @test scale.escape_speed == scale.cm_s
        @test scale.epot         == scale.erg_g      # [erg/g]
        @test scale.Fg           == scale.dyne       # [dyne]
        # A force is mass times acceleration. `dyne` was density times acceleration, a force
        # DENSITY, which agrees with the truth only when unit_l == 1 cm. The single gravity
        # fixture has exactly that, so the tautology `Fg == dyne` above passed while the factor
        # was wrong by unit_l^3. Pin the dimension, not the alias.
        @test scale.dyne         ≈ scale.g * scale.cm_s2   rtol=1e-12
        @test scale.erg_cell     ≈ scale.g * scale.erg_g   rtol=1e-12

        # Dimensional guards for the scales that were found wrong on 2026-08-31. Each is written
        # as a RELATION between scales, never as a restatement of the assignment, so a change to
        # the formula has to keep the physics rather than just keep matching itself.
        @test scale.J_s       ≈ scale.g_cm2_s * 1e-7    rtol=1e-12   # J*s = kg*m^2/s
        @test scale.kg_m2_s   ≈ scale.g_cm2_s * 1e-7    rtol=1e-12
        @test scale.J_kg      ≈ scale.erg_g   * 1e-4    rtol=1e-12   # erg/g -> J/kg
        @test scale.J_K       ≈ scale.erg_K   * 1e-7    rtol=1e-12   # erg -> J
        @test scale.J_m3_K    ≈ scale.erg_cm3_K * 1e-1  rtol=1e-12   # erg/cm^3 -> J/m^3
        # a flux and a volumetric rate differ by exactly one length
        @test scale.erg_cm2_s / scale.erg_cm3_s ≈ scale.cm   rtol=1e-12
        # an acceleration expressed per pc and per Myr must still scale with the simulation
        @test scale.pc_Myr2   ≈ scale.pc / scale.Myr^2  rtol=1e-12
        # :g_cms2 is a PRESSURE despite the name; pin that so nobody "fixes" it into a force
        @test scale.g_cms2    ≈ scale.Ba                rtol=1e-12
        @test scale.gravitational_energy_density == scale.u_grav    # [erg/cm³]
        @test scale.gravitational_binding_energy == scale.u_grav
        @test scale.total_binding_energy         == scale.erg_cell  # [erg]
        @test scale.gravitational_work           == scale.erg
        @test scale.delta_rho              == scale.dimensionless
        @test scale.gravitational_redshift == scale.dimensionless
        @test scale.poisson_source ≈ 1.0 / unit_t^2                 # [s⁻²]
    end

    # Every unit against its definition, written down here a second time: how many cm^l g^m s^t one unit
    # is. The tests above compare units with each other; :kB_per_particle (k_B in place of 1/k_B) and
    # :NH_cm2 (all the mass counted as hydrogen) passed them.
    @testset "the size of every unit" begin
        c = Mera.createconstants()
        X, B = 0.76, 1 / sqrt(4π)                      # Mera's field is B/sqrt(4π), so that B²/2 is a pressure
        K = c.kB / c.mH                                # p/ρ of 1 K, for μ = 1
        lengths = (Mpc=1e6c.pc, kpc=1e3c.pc, pc=c.pc, mpc=1e-3c.pc, ly=c.ly, Au=c.Au, km=1e5, m=1e2, cm=1, mm=0.1, μm=1e-4)
        ones(names...) = map(_ -> 1, NamedTuple{names}(names))
        units = [
            (1, 0, 0)   => (; lengths..., ones(:lambda_J, :jeans_length_gravity, :r_cylinder, :r_sphere)...),
            (3, 0, 0)   => NamedTuple{Symbol.(keys(lengths), 3)}(values(lengths) .^ 3),
            (0, 1, 0)   => (; kg=1e3, Msol=c.Msol, Msun=c.Msol, Mearth=c.Mearth, Mjupiter=c.Mjupiter, erg_K=1, J_K=1e7,
                              ones(:g, :M_J, :jeans_mass_gravity, :jeansmass)...),
            (0, 0, 1)   => (Gyr=1e9c.yr, Myr=1e6c.yr, yr=c.yr, s=1, ms=1e-3, t_ff=1, freefall_time_gravity=1),
            (-3, 1, 0)  => (Msol_pc3=c.Msol / c.pc^3, Msun_pc3=c.Msol / c.pc^3, g_cm3=1, kg_m3=1e-3, nH=c.mH / X, n_e=c.mH / X,
                            erg_cm3_K=1, J_m3_K=10),
            (-2, 1, 0)  => (Msol_pc2=c.Msol / c.pc^2, Msun_pc2=c.Msol / c.pc^2, g_cm2=1, kg_m2=0.1, atoms_cm2=c.mH, NH_cm2=c.mH / X),
            (-3, 0, 0)  => (cm_3=1, m_3=1e-6, pc_3=c.pc^-3),
            (-6, 0, 0)  => (cm_6=1, m_6=1e-12),
            (0, 0, -1)  => (s_1=1,),
            (-2, 0, -1) => (cm_2_s_1=1, m_2_s_1=1e-4),
            (-3, 0, -1) => (cm_3_s_1=1, m_3_s_1=1e-6),
            (2, 0, -1)  => (cm2_s=1, m2_s=1e4),
            (1, 0, -1)  => (km_s=1e5, m_s=1e2, cm_s=1, v_esc=1, escape_speed=1),
            (1, 0, -2)  => (; cm_s2=1, m_s2=1e2, km_s2=1e5, pc_Myr2=c.pc / (1e6c.yr)^2, ones(:ax, :ay, :az, :a_mag,
                              :a_magnitude, :ar_cylinder, :aϕ_cylinder, :ar_sphere, :aθ_sphere, :aϕ_sphere)...),
            (1, 1, -2)  => (dyne=1, N=1e5, Fg=1),
            (2, 1, -2)  => (; J=1e7, eV=c.eV, keV=1e3c.eV, MeV=1e6c.eV, ones(:erg, :erg_cell, :ekin, :etherm,
                              :total_binding_energy, :gravitational_work)...),
            (2, 0, -2)  => (erg_g=1, J_kg=1e4, km2_s2=1e10, m2_s2=1e4, cm2_s2=1, epot=1, specific_gravitational_energy=1, T_mu=K, K_mu=K, T=K * X, K=K * X),
            (-1, 1, -2) => (; Pa=10, J_m3=10, p_kB=c.kB, K_cm3=c.kB, ones(:erg_cm3, :Ba, :g_cm_s2, :g_cms2, :u_grav, :gravitational_energy_density,
                              :gravitational_binding_energy)...),
            (2, 1, -1)  => (g_cm2_s=1, J_s=1e7, kg_m2_s=1e7),
            (-1//2, 1//2, -1) => (Gauss=B, muG=1e-6B, microG=1e-6B, nG=1e-9B, Tesla=1e4B),
            (2, 1, -3)  => (erg_s=1, W=1e7, Lsol=c.Lsol, Lsun=c.Lsol),
            (2, 0, -3)  => (erg_g_s=1,),
            (-1, 1, -3) => (erg_cm3_s=1,),
            (0, 1, -3)  => (erg_cm2_s=1,),
            (0, 1, -2)  => (Jy=1e-23, mJy=1e-26, microJy=1e-29),
            (0, 0, -2)  => (s_2=1, poisson_source=1),
            (0, 0, 0)   => (; deg=π / 180, kB_per_particle=c.k_B, J_kg_K=1e4, ones(:rad, :ϕ, :dimensionless, :alpha_vir, :erg_g_K, :keV_cm2,
                              :virial_parameter_local, :delta_rho, :gravitational_redshift)...),
        ]
        sizes = Dict(name => size / (unit_l^l * unit_m^float(m) * unit_t^t) for ((l, m, t), group) in units for (name, size) in pairs(group))
        @test isempty(symdiff(keys(sizes), propertynames(scale)))
        @test isempty([name => getproperty(scale, name) * size for (name, size) in sizes if !(getproperty(scale, name) * size ≈ 1)])
    end

    @testset "getunit rejects an impossible factor" begin
        # simulate the old bug: a field that exists but was never assigned
        broken = Mera.ScalesType003()
        broken.kpc = 2.7586484107e-314          # the shape the garbage actually took
        @test_throws ErrorException Mera._check_unit_factor(getfield(broken, :kpc), :kpc)
        # a real factor passes untouched
        @test Mera._check_unit_factor(scale.kpc, :kpc) === nothing
        # NaN/Inf are rejected too
        @test_throws ErrorException Mera._check_unit_factor(NaN, :kpc)
        @test_throws ErrorException Mera._check_unit_factor(Inf, :kpc)
    end
end

# ---------------------------------------------------------------------------------
# Row-wise `filter(p -> …, table)` falls off a cliff at 11 columns: StructArrays has to
# materialise a NamedTuple per row and Julia stops inlining it, costing ~50-100
# allocations PER ROW. Measured: 10 cols -> 0.001/row, 11 -> 50.8, 16 -> 68.8.
#
# This is invisible on the :spiral_clumps fixture, which has exactly 10 columns and sits
# just under the cliff, so the region tests cannot catch a regression here. Real data
# does: a RAMSES MHD run carries ~16 columns (level, cx/cy/cz, rho, v, p, metallicity and
# six B faces), and AREPO gas 12. Hence a synthetic wide table, checked directly.
# ---------------------------------------------------------------------------------
@testset "X_N means X^-N, and equals 1/X^N" begin
    # `scale.pc_3` was `cm_3 / pc^3`, divided where it must multiply, leaving it wrong by
    # pc^6 ~ 8.6e110. Nothing caught it because the result is finite and positive:
    # getvar(gas, :volume, :pc_3) returned 5.5e-119 for cells of ~6.6e7 pc^3 and plotted
    # without complaint. This property covers every such pair at once.
    c = Mera.createconstants()
    for ul in (3.7 * c.kpc, c.kpc, 100 * c.pc)          # not a single scale, so no luck
        s = Mera.createscales(ul, 1e-24, 1e15, 1e40, c)
        names = string.(collect(propertynames(s)))
        pairs = 0
        for nm in names
            m = match(r"^(.+)_(\d)$", nm)
            m === nothing && continue
            partner = m.captures[1] * m.captures[2]
            partner in names || continue
            pairs += 1
            @test getproperty(s, Symbol(nm)) ≈ 1 / getproperty(s, Symbol(partner)) rtol=1e-12
        end
        @test pairs >= 3                                 # cm_3/cm3, m_3/m3 and pc_3/pc3 at least
    end
end

@testset "an unknown unit is refused, with a usable message" begin
    # The FIELD namespace has said "did you mean" for a while; the UNIT namespace raised a
    # bare FieldError naming the symbol and nothing else.
    info = Mera.InfoType(); info.boxlen = 1.0
    info.constants = Mera.createconstants()
    info.scale = Mera.createscales(3.7 * info.constants.kpc, 1e-24, 1e15, 1e40, info.constants)
    @test_throws ArgumentError getunit(info, :pc_e3)
    @test_throws ArgumentError getunit(info, :not_a_unit_at_all)
    err = try; getunit(info, :pc_e3); "no error"; catch e; sprint(showerror, e); end
    @test occursin("is not a known unit", err)
    @test occursin("Did you mean", err) && occursin(":pc3", err)
    @test occursin(":pc3 is pc³ but :pc_3 is pc⁻³", err)     # the trap in the names
    # a real unit still resolves
    @test getunit(info, :pc3) ≈ info.scale.pc3
end


# getunit(dataobject, quantity, vars, units) only reads dataobject.info.scale
struct _DimCheckStub; info; end
_dimcheck_stub(info) = _DimCheckStub(info)

@testset "unit dimensions are derived, and checked when both sides are known" begin
    # `getvar` multiplies by whatever factor a unit names, so :mass in :pc3 returned a finite,
    # plausible, meaningless number. Unit dimensions are DERIVED by doubling unit_l/unit_d/unit_t
    # and reading how each scale field responds, so they cannot be mistagged; quantities name a
    # canonical unit instead of raw exponents.
    d = Mera._unit_dims()
    @test length(d) > 120                         # essentially the whole scale struct
    # lengths, volumes and their inverse must come out distinct; this is the pc3/pc_3 case
    @test d[:pc] == d[:kpc] == d[:cm]
    @test d[:pc3] == d[:cm3] == d[:kpc3]
    @test d[:pc] != d[:pc3] != d[:pc_3]
    @test d[:pc_3] == d[:cm_3]
    @test d[:g] == d[:Msol]                       # masses agree
    @test d[:g] != d[:cm3]                        # …and are not volumes

    # every canonical unit named for a quantity must actually exist in the derived table,
    # or the check would silently never fire for it
    for (q, ref) in Mera._QTY_REF_UNIT
        @test haskey(d, ref)
    end

    info = Mera.InfoType(); info.boxlen = 1.0
    info.constants = Mera.createconstants()
    info.scale = Mera.createscales(3.7 * info.constants.kpc, 1e-24, 1e15, 1e40, info.constants)

    # WRONG dimension -> rejected
    @test_throws ArgumentError Mera._check_unit_dimension(:volume, :pc_3)
    @test_throws ArgumentError Mera._check_unit_dimension(:mass,   :pc3)
    @test_throws ArgumentError Mera._check_unit_dimension(:volume, :Msol)
    @test_throws ArgumentError Mera._check_unit_dimension(:cellsize, :pc3)
    # RIGHT dimension -> silent
    for (q, u) in ((:volume,:pc3), (:volume,:cm3), (:cellsize,:pc), (:mass,:Msol),
                   (:rho,:g_cm3), (:rho,:nH), (:T,:K), (:cs,:km_s), (:x,:kpc))
        @test Mera._check_unit_dimension(q, u) === nothing
    end
    # FAILS OPEN: an untagged quantity, or a unit outside the struct, is allowed through as
    # before, so the table can grow without ever breaking a call that works today
    @test Mera._check_unit_dimension(:some_untagged_quantity, :pc3) === nothing
    @test Mera._check_unit_dimension(nothing, :pc3) === nothing
    @test Mera._check_unit_dimension(:volume, :a_unit_that_does_not_exist) === nothing

    # `getunit` without a quantity cannot check, so it stays permissive. The check runs where a quantity meets
    # its unit: getunit(info, quantity, unit), getvar, and the start of projection (tested in 06_projections.jl).
    @test_throws ArgumentError getunit(info, :rho, :Msol_pc2)
    @test getunit(info, :Msol_pc2) ≈ info.scale.Msol_pc2
    @test Mera.getunit(_dimcheck_stub(info), :rho, [:rho], [:Msol_pc2]) ≈ info.scale.Msol_pc2

    err = try; Mera._check_unit_dimension(:mass, :pc3); "none"; catch e; sprint(showerror, e); end
    @test occursin("wrong dimension for :mass", err)
    @test occursin(":Msol", err)                  # says what IS valid
    @test occursin("pc_3", err)                   # and repeats the naming trap
end

@testset "wide tables: row selection stays O(1) per row" begin
    IT = Mera.IndexedTables
    n = 20_000
    mk(k) = IT.table(NamedTuple{Tuple(Symbol("c", i) for i in 1:k)}(
                     Tuple(rand(n) .* 100 for _ in 1:k)); copy=false)

    for k in (10, 16)                       # one below the cliff, one well above
        d = mk(k)
        pred_row(p) = p.c1 > 10 && p.c2 > 10
        want = filter(pred_row, d)          # the reference: what the row-wise form gives
        got  = Mera._subset_table(d, Mera._mask_rows(d, (c, i) -> c.c1[i] > 10 && c.c2[i] > 10))
        # same rows, same order, same type; this is the correctness half
        @test length(got) == length(want)
        @test typeof(got) == typeof(want)
        for col in propertynames(IT.columns(want))
            @test IT.columns(got)[col] == IT.columns(want)[col]
        end
        # ...and the performance half: constant allocations, not proportional to rows
        f() = Mera._subset_table(d, Mera._mask_rows(d, (c, i) -> c.c1[i] > 10 && c.c2[i] > 10))
        f(); GC.gc()
        r = @timed f()
        @test Base.gc_alloc_count(r.gcstats) / n < 1.0
    end

    # Row by row it costs no more. With StructArrays 0.4.2, which Julia takes for the package IndexedTables beside
    # CairoMakie, each row of more than 10 columns took about 80 allocations.
    d16 = mk(16)
    g() = filter(p -> p.c1 > 10 && p.c2 > 10, d16)
    g(); GC.gc(); rg = @timed g()
    @test Base.gc_alloc_count(rg.gcstats) / n < 1.0
end

# The same for a new InfoType: its plain fields start at false and zero, not at leftover memory.
# The readers of other codes leave some unset (`namelist`, `rt`, ...), and a random `true` there
# once made a GADGET snapshot claim a parameter file it did not have.
@testset "a new InfoType starts with false and zero" begin
    for _ in 1:50
        i = Mera.InfoType()
        @test i.namelist === false && i.rt === false && i.sinks === false && i.hydro === false
        @test i.ncpu == 0 && i.levelmax == 0 && i.boxlen == 0.0 && i.gamma == 0.0 && i.mtime == i.ctime == Mera.DateTime(0)
        @test !isdefined(i, :path)                          # references are still filled by the readers
        parts = (Mera.GridInfoType(), Mera.PartInfoType(), Mera.DescriptorType())
        @test all(iszero(getfield(x, f)) for x in parts for (f, T) in zip(fieldnames(typeof(x)), fieldtypes(typeof(x))) if T <: Number)
    end
end
