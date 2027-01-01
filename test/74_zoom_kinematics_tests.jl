# 74_zoom_kinematics_tests.jl: Zoom-simulation and rest-frame kinematics helpers (data-free)
# =======================================================================# ==============================================================================

using Mera.IndexedTables, Random   # used below; do not rely on another test file importing it

# A minimal AREPO-like info: a scale where NO unit factor is 1, so a dropped or doubled
# conversion cannot pass by coincidence (scale.kpc == 1 has hidden real bugs in this repo).
# boxlen is deliberately NOT 1. With boxlen == 1 a radius expressed as a box fraction and the
# same radius in code units are numerically identical, which is exactly why the contamination
# unit bug (a :standard radius never scaled to code units) passed every test here while
# reporting a contaminated halo as CLEAN on real data.
function _zoom_info(; boxlen::Float64=100.0)
    info = Mera.InfoType()
    info.boxlen    = boxlen
    info.constants = Mera.createconstants()
    info.scale     = Mera.createscales(3.7 * info.constants.kpc, 1e-24, 1e15, 1e40, info.constants)
    info.simcode   = "AREPO"
    return info
end

# A PartDataType from plain column vectors, the data-free equivalent of getparticles.
function _zoom_particles(info; kwargs...)
    cols = Dict{Symbol,Any}(kwargs)
    n    = length(first(values(cols)))
    names = Symbol[:id, :level]
    vals  = Any[collect(1:n), fill(1, n)]
    for k in (:x, :y, :z, :vx, :vy, :vz, :mass, :rho, :volume, :u, :coolrate,
              :family, :aform, :subfind_hsml, :sfr)
        haskey(cols, k) || continue
        v = cols[k]                                   # an integer column (family) stays integer
        push!(names, k); push!(vals, collect(eltype(v) <: Integer ? v : Float64.(v)))
    end
    p = Mera.PartDataType()
    p.data  = IndexedTables.table(vals...; names=names, pkey=[:id])
    p.info  = info; p.lmin = 1; p.lmax = 1; p.boxlen = info.boxlen
    p.ranges = [0., 1., 0., 1., 0., 1.]
    p.selected_partvars = filter(!in((:id, :level)), names)
    p.used_descriptors  = Dict(); p.scale = info.scale
    return p
end

@testset verbose=true "zoom + rest-frame kinematics (data-free)" begin

    # ==========================================================================
    # :cellsize (for a moving mesh the resolution IS the cell size)
    # ==========================================================================
    @testset ":cellsize = volume^(1/3), unit-aware" begin
        info = _zoom_info()
        n    = 8
        vols = [Float64(k)^3 for k in 1:n]          # V = k³ ⟹ cellsize = k exactly
        p = _zoom_particles(info;
                x=fill(0.5, n), y=fill(0.5, n), z=fill(0.5, n),
                rho=fill(2.0, n), mass=2.0 .* vols, volume=vols)

        cs = getvar(p, :cellsize)
        @test cs ≈ Float64.(1:n)                     rtol=1e-12

        # unit-aware exactly like any other length. scale.kpc is 3.7 here, not 1, so a
        # missing conversion would show up rather than cancel.
        @test getvar(p, :cellsize, :kpc) ≈ cs .* info.scale.kpc  rtol=1e-12
        @test getvar(p, :cellsize, :pc)  ≈ getvar(p, :cellsize, :kpc) .* 1000  rtol=1e-9

        # registered as a real derived field, so it is discoverable and resolves its deps
        @test :cellsize in list_fields(:particles; builtin=true)
        @test Mera.getvar_requirements(:particles, :cellsize) == [:rho]
        entry = only(filter(x -> x.name === :cellsize, list_fields(p; io=nothing)))
        @test entry.available && isempty(entry.missing)

        # A median cell size must be taken of THIS field, not by cube-rooting a median
        # volume: the cube root commutes with order statistics but not with the averaging
        # the even-n median does. Guard the distinction so nobody "simplifies" it away.
        @test median(vols)^(1/3) ≉ median(cs)        # n = 8: 4.5549 vs 4.5
        odd = [Float64(k)^3 for k in 1:7]
        @test median(odd)^(1/3) ≈ median(odd .^ (1/3)) rtol=1e-12

        # THE CROSS-QUANTITY INVARIANT: volume in u³ must equal cellsize in u, cubed, for every
        # length unit u. One property covers the whole length-unit table for these two, and it
        # is what would have caught `getvar(gas, :volume, :pc_3)` returning 5.5e-119 pc³ for
        # cells of 6.6e7 pc³: finite, positive, and it plotted without complaint.
        for u in (:pc, :kpc, :Mpc, :cm, :m, :km)
            u3 = Symbol(string(u), "3")
            @test getvar(p, :volume, u3) ≈ getvar(p, :cellsize, u) .^ 3  rtol=1e-6
        end
        # …and an inverse-volume unit is a DIFFERENT unit, not an alias: :pc_3 == 1/:pc3
        @test info.scale.pc_3 ≈ 1 / info.scale.pc3  rtol=1e-12
        # a misspelling is refused rather than silently resolved
        @test_throws ArgumentError getvar(p, :volume, :pc_e3)

        # A Voronoi cell has no single size. Mera derives THREE lengths from the same V, and
        # they differ by up to 1.6x; pin the conventions so they cannot drift apart silently,
        # and so the published-"cell radius" conversion stays documented in executable form.
        @test cs ≈ vols .^ (1/3)                           rtol=1e-12   # cube side (this field)
        sph_h   = 1.5 .* (3 .* vols ./ (4π)) .^ (1/3)                   # :sph smoothing length
        vor_r   = (sqrt(3)/2) .* vols .^ (1/3)                          # :voronoi reach cap
        sphere  = (3 .* vols ./ (4π)) .^ (1/3)                          # sphere-equiv RADIUS
        @test sph_h[1]  / cs[1] ≈ 1.5 * (3/(4π))^(1/3)     rtol=1e-12   # 0.9306
        @test all(isapprox.(sph_h ./ cs, 0.9306; rtol=1e-3))
        @test vor_r[1]  / cs[1] ≈ sqrt(3)/2                rtol=1e-12
        # the one a reader is most likely to conflate with :cellsize
        @test sphere[1] / cs[1] ≈ 0.6204                   rtol=1e-3
    end

    # ==========================================================================
    # :t_cool / :l_cool: the cooling length is the IGM convergence diagnostic
    # ==========================================================================
    @testset ":t_cool and :l_cool from the net cooling rate" begin
        info = _zoom_info()
        n    = 6
        rho  = collect(range(1.0, 3.0, length=n))
        u    = fill(2.0, n)
        lam  = fill(-1.0e-23, n)                 # erg cm³ s⁻¹, negative = net cooling
        p = _zoom_particles(info; x=fill(0.5,n), y=fill(0.5,n), z=fill(0.5,n),
                            rho=rho, mass=rho, u=u, coolrate=lam)

        sc   = info.scale
        nH   = rho .* sc.nH
        e_th = (rho .* sc.g_cm3) .* (u .* sc.cm_s^2)
        t_s  = e_th ./ (abs.(lam) .* nH .^ 2)          # seconds, by hand

        @test getvar(p, :t_cool, :s)  ≈ t_s            rtol=1e-10
        @test getvar(p, :t_cool, :yr) ≈ t_s ./ (sc.s / sc.yr)  rtol=1e-9

        # l_cool = c_s · t_cool, with c_s the adiabatic sound speed of the same cells
        cs_cgs = sqrt.((5/3)*(2/3) .* u) .* sc.cm_s
        @test getvar(p, :l_cool, :cm) ≈ cs_cgs .* t_s  rtol=1e-10
        # sc.cm and sc.pc both convert CODE length, so cm-per-pc is their ratio sc.cm/sc.pc
        @test getvar(p, :l_cool, :pc) ≈ getvar(p, :l_cool, :cm) ./ (sc.cm / sc.pc)  rtol=1e-9

        # t_cool ∝ 1/ρ at fixed u and Λ (e_th ∝ ρ, cooling ∝ ρ²), so it must FALL with density
        tc = getvar(p, :t_cool, :yr)
        @test issorted(tc; rev=true)
        @test tc[1] / tc[end] ≈ (rho[end]/rho[1])  rtol=1e-9

        # NEGATIVE IS NET COOLING (measured: 98.5 % of cells on a real AREPO zoom, none
        # exactly zero). A net-HEATED cell has no cooling time and must get Inf; using |Λ|
        # handed it a finite, entirely plausible number (median 19.4 Myr on the affected
        # cells), i.e. a heating time wearing a cooling time's label.
        q = _zoom_particles(info; x=fill(0.5,n), y=fill(0.5,n), z=fill(0.5,n),
                            rho=rho, mass=rho, u=u, coolrate=-lam)          # Λ > 0
        @test all(isinf, getvar(q, :t_cool, :s))
        @test all(isinf, getvar(q, :l_cool, :pc))

        # The sentinel is honest about the VALUE and useless as a FILTER: Inf > anything, so a
        # `cellsize < l_cool` convergence test counts every heated cell as resolved. On a real
        # IPM box that is 20.4 % of cells / 46.4 % of the mass, which roughly doubled the
        # apparent resolved fraction in the cold phase. Callers must select :coolrate .< 0.
        mixed = _zoom_particles(info; x=fill(0.5,4), y=fill(0.5,4), z=fill(0.5,4),
                                rho=fill(1.0,4), mass=fill(1.0,4), u=fill(2.0,4),
                                volume=fill(1.0,4),
                                coolrate=[-1e-23, 1e-23, -1e-23, 1e-23])
        lc = getvar(mixed, :l_cool, :pc); csz = getvar(mixed, :cellsize, :pc)
        cooling  = getmask(mixed, :coolrate, <(0))
        resolved = csz .< lc
        @test count(cooling) == 2
        @test all(isfinite, lc[cooling]) && all(isinf, lc[.!cooling])
        # heated cells pass unconditionally, because Inf beats any cell size
        @test all(resolved[.!cooling])
        # here the COOLING cells are genuinely unresolved, so the naive statistic reports
        # 50 % resolved and the honest one 0 %, the inflation, in miniature
        @test mean(resolved) == 0.5
        @test mean(resolved[cooling]) == 0.0

        # Λ = 0 is likewise not a cooling cell, and must not divide by zero
        z = _zoom_particles(info; x=fill(0.5,3), y=fill(0.5,3), z=fill(0.5,3),
                            rho=fill(1.0,3), mass=fill(1.0,3), u=fill(2.0,3),
                            coolrate=[0.0, -1.0e-23, 1.0e-23])
        tz = getvar(z, :t_cool, :s)
        @test isinf(tz[1]) && isfinite(tz[2]) && isinf(tz[3])

        # and the μ-free claim, which is why :ne is NOT an optional dependency here: u already
        # encodes μ, so c_s = √(γ(γ-1)u) and everything downstream is identical with or without
        # it. Only :T moves, because T is where μ enters.
        wne = _zoom_particles(info; x=fill(0.5,n), y=fill(0.5,n), z=fill(0.5,n),
                              rho=rho, mass=rho, u=u, coolrate=lam)
        wne.data = IndexedTables.transform(wne.data, :ne => fill(1.16, n))
        @test getvar(wne, :t_cool, :s)  == getvar(p, :t_cool, :s)
        @test getvar(wne, :l_cool, :pc) == getvar(p, :l_cool, :pc)
        @test getvar(wne, :cs, :km_s)   == getvar(p, :cs, :km_s)
        @test getvar(wne, :T, :K)       != getvar(p, :T, :K)      # …but T does depend on μ

        # registered, and refuses clearly when the column was not loaded
        @test Set(Mera.getvar_requirements(:particles, :l_cool)) == Set([:rho, :u, :coolrate])
        nocool = _zoom_particles(info; x=fill(0.5,n), y=fill(0.5,n), z=fill(0.5,n),
                                 rho=rho, mass=rho, u=u)
        err = try; getvar(nocool, :t_cool); "no error"; catch e; sprint(showerror, e); end
        @test occursin("coolrate", err) && occursin("GFM_CoolingRate", err)
    end

    @testset "gas particles use the adiabatic index of their run" begin
        info = _zoom_info(); sc = info.scale
        rho, u = [1.0, 2.0, 5.0], [3.0, 0.5, 7.0]
        gas = _zoom_particles(info; x=fill(0.5,3), y=fill(0.5,3), z=fill(0.5,3),
                              rho=rho, mass=rho, u=u, coolrate=fill(-1e-23, 3))
        # p/(ρu), c_s²/u for a monatomic, a diatomic and an isothermal gas (:u is then c_s²);
        # an object without an index (0, as in old Mera files) counts as monatomic
        for (γ, p_ρu, cs2_u) in ((5/3, 2/3, 10/9), (1.4, 0.4, 0.56), (1.0, 1.0, 1.0), (0.0, 2/3, 10/9))
            info.gamma = γ
            @test getvar(gas, :p) ≈ p_ρu .* rho .* u                    rtol=1e-14
            @test getvar(gas, :cs) ≈ sqrt.(cs2_u .* u)                  rtol=1e-14
            @test getvar(gas, :T, :K) ≈ p_ρu .* u .* sc.K               rtol=1e-14   # μ of the object
            @test getvar(gas, :l_cool, :cm) ≈
                  sqrt.(cs2_u .* u) .* sc.cm_s .* getvar(gas, :t_cool, :s)  rtol=1e-12
            # the thermal energy m·u; an isothermal gas has none
            γ == 1 ? (@test_throws "γ = 1.0" getvar(gas, :etherm)) : (@test getvar(gas, :etherm, :erg) ≈ rho .* u .* sc.erg rtol=1e-14)
        end
    end

    # ==========================================================================
    # bulk_velocity + vcenter=: `center=` fixes the origin, `vcenter=` the frame
    # ==========================================================================
    # A rigidly rotating ring about +z, centred at `cen`, with every particle given the same
    # additional bulk velocity `drift`. Angular momentum is then known in closed form.
    # `cen` and `R` are box FRACTIONS (what a caller passes with range_unit=:standard); the
    # columns are built in CODE units, so both are scaled by boxlen here. Velocities use the
    # code-unit radius too, or v = Ω × r would not hold and the closed-form Lz would be wrong.
    _codeR(info, R) = R * info.boxlen
    # A bulk motion ~10 % of the rotation speed, the regime a streaming halo is actually in.
    # It MUST scale with the geometry: Lz grows as boxlen² while the spurious [Σm(r−r₀)]×v₀
    # term grows only as boxlen¹, so a drift fixed in absolute terms silently stops being a
    # meaningful perturbation as soon as the box is not of order unity.
    _drift(info; R=0.2, Ω=3.0) = [-0.37, 0.21, 0.44] .* (Ω * R * info.boxlen / 10)
    function _rotator(info; n=64, R=0.2, Ω=3.0, cen=[0.5,0.5,0.5], drift=[0.,0.,0.], m=2.0)
        bl = info.boxlen
        Rc = R * bl;  cc = cen .* bl
        θ  = range(0, 2π, length=n+1)[1:n]
        x  = cc[1] .+ Rc .* cos.(θ);  y = cc[2] .+ Rc .* sin.(θ);  z = fill(cc[3], n)
        vx = -Ω .* Rc .* sin.(θ) .+ drift[1]     # v = Ω ẑ × (r − r₀)  +  v₀
        vy =  Ω .* Rc .* cos.(θ) .+ drift[2]
        vz = fill(drift[3], n)
        return _zoom_particles(info; x=x, y=y, z=z, vx=vx, vy=vy, vz=vz, mass=fill(m, n))
    end

    @testset "bulk_velocity recovers the frame" begin
        info  = _zoom_info()
        drift = _drift(info)
        p     = _rotator(info; drift=drift)

        # the rotation averages to zero around a closed ring, so the mean IS the drift
        @test collect(bulk_velocity(p)) ≈ drift                     rtol=1e-12
        @test collect(bulk_velocity(p; weighting=:no)) ≈ drift       rtol=1e-12

        # unit-aware, and scale.km_s is not 1 here
        @test collect(bulk_velocity(p; unit=:km_s)) ≈ drift .* info.scale.km_s  rtol=1e-12

        # mass weighting must actually weight: give one half of the ring 100x the mass and
        # the answer must move toward that half's velocity
        n  = 64
        mm = [i <= n÷2 ? 100.0 : 1.0 for i in 1:n]
        q  = _rotator(info; n=n, drift=drift)
        q.data = IndexedTables.transform(q.data, :mass => mm)
        @test !isapprox(collect(bulk_velocity(q)), drift; rtol=1e-6)          # weighting is not ignored
        @test collect(bulk_velocity(q; weighting=:no)) ≈ drift    rtol=1e-12   # …but unweighted still is

        # refuse rather than return NaN
        @test_throws Exception bulk_velocity(p; weighting=:bogus)
    end

    @testset "vcenter= restores the rest-frame angular momentum" begin
        info = _zoom_info()
        n, R, Ω, m = 64, 0.2, 3.0, 2.0
        cen   = [0.5, 0.5, 0.5]
        drift = _drift(info)

        rest   = _rotator(info; n=n, R=R, Ω=Ω, cen=cen, m=m)                 # v₀ = 0
        moving = _rotator(info; n=n, R=R, Ω=Ω, cen=cen, m=m, drift=drift)    # same, boosted

        Rc = _codeR(info, R)               # the ring radius in CODE units
        Lz_true = n * m * Ω * Rc^2         # Σ m (x v_y − y v_x) for a rigid ring

        # the reference object: no boost, so box frame == rest frame
        @test sum(getvar(rest, :lz; center=cen)) ≈ Lz_true   rtol=1e-10

        # WITHOUT vcenter the boosted ring must still give the right answer here, because a
        # closed uniform ring has Σm(r−r₀) = 0 exactly: the spurious term vanishes. This is
        # the case that lulls people; assert it so the next test's contrast is unambiguous.
        @test sum(getvar(moving, :lz; center=cen)) ≈ Lz_true  rtol=1e-10

        # Break that symmetry the way a real halo does: keep only 3/4 of the ring, so the
        # selection's centre of mass is NOT the centre it is measured about. Now the box-frame
        # answer is wrong, and by the predictable amount [Σm(r−r₀)] × v₀.
        keep  = 1:(3n÷4)
        part  = _zoom_particles(info;
                    x=collect(IndexedTables.select(moving.data, :x))[keep],
                    y=collect(IndexedTables.select(moving.data, :y))[keep],
                    z=collect(IndexedTables.select(moving.data, :z))[keep],
                    vx=collect(IndexedTables.select(moving.data, :vx))[keep],
                    vy=collect(IndexedTables.select(moving.data, :vy))[keep],
                    vz=collect(IndexedTables.select(moving.data, :vz))[keep],
                    mass=fill(m, length(keep)))
        Lz_arc = length(keep) * m * Ω * Rc^2

        box  = sum(getvar(part, :lz; center=cen))
        @test !isapprox(box, Lz_arc; rtol=1e-3)              # silently wrong, as advertised

        # the analytic size of the error: [Σ m (r − r₀)] × v₀, z-component
        # cen is a box fraction; the columns are code units, so compare against cen*boxlen
        cc = cen .* info.boxlen
        sx = sum(m .* (collect(IndexedTables.select(part.data, :x)) .- cc[1]))
        sy = sum(m .* (collect(IndexedTables.select(part.data, :y)) .- cc[2]))
        @test box - Lz_arc ≈ sx * drift[2] - sy * drift[1]    rtol=1e-9

        # Passing the KNOWN boost removes exactly the spurious term and nothing else.
        @test sum(getvar(part, :lz; center=cen, vcenter=drift)) ≈ Lz_arc  rtol=1e-10

        # vunit= converts a physical velocity back to code units
        @test sum(getvar(part, :lz; center=cen,
                         vcenter=drift .* info.scale.km_s, vunit=:km_s)) ≈ Lz_arc rtol=1e-8

        # `:auto` is NOT the same thing here, and that is correct rather than a bug: it is the
        # mass-weighted mean of THIS SELECTION, and a 3/4 arc's rotational velocities do not
        # cancel, so its rest frame legitimately includes that net streaming. It therefore
        # removes the drift *and* the arc's bulk rotation. For a real (closed, roughly
        # symmetric) halo the two coincide; for a lopsided selection they do not.
        v0 = collect(bulk_velocity(part))
        @test !isapprox(v0, drift; rtol=1e-3)
        @test sum(getvar(part, :lz; center=cen, vcenter=:auto)) ≈
              sum(getvar(part, :lz; center=cen, vcenter=v0))    rtol=1e-12   # :auto == explicit
        @test sum(getvar(part, :lz; center=cen, vcenter=:auto)) < Lz_arc     # rotation removed too
    end

    @testset "vcenter= reaches every velocity-derived field" begin
        info  = _zoom_info()
        cen   = [0.5, 0.5, 0.5]
        drift = _drift(info)
        rest   = _rotator(info; cen=cen)
        moving = _rotator(info; cen=cen, drift=drift)

        # The frame shift is applied once to the columns, so anything downstream of :vx/:vy/:vz
        # is covered: the recursive-getvar fields and the select(masked_data,…) fields alike.
        for (v, u) in ((:vϕ_cylinder, :standard), (:vr_sphere, :standard), (:vr_cylinder, :standard),
                       (:v, :km_s), (:v2, :standard), (:vx2, :standard),
                       (:lx, :standard), (:ly, :standard), (:lz, :standard),
                       (:hx, :standard), (:hz, :standard), (:ekin, :standard))
            a = getvar(rest,   v, u; center=cen)
            b = getvar(moving, v, u; center=cen, vcenter=:auto)
            # atol as well as rtol: several of these are identically zero in the rest frame
            # (:hz on a planar ring, :vr_*), where a bare rtol can never be satisfied.
            @test isapprox(a, b; rtol=1e-9, atol=1e-12)
        end

        # v_φ is constant around a ring in the rest frame, and demonstrably not in the box frame
        vphi_ok  = getvar(moving, :vϕ_cylinder; center=cen, vcenter=:auto)
        vphi_bad = getvar(moving, :vϕ_cylinder; center=cen)
        @test std(vphi_ok)  < 1e-10
        @test std(vphi_bad) > 0.1

        # center= and vcenter= compose: displaced AND drifting
        off = [0.3, 0.62, 0.45]
        d2  = _rotator(info; cen=off, drift=drift)
        @test sum(getvar(d2, :lz; center=off, vcenter=:auto)) ≈
              sum(getvar(rest, :lz; center=cen))  rtol=1e-10
    end

    @testset "vcenter= defaults to current behaviour and refuses bad input" begin
        info = _zoom_info()
        p    = _rotator(info; drift=_drift(info))

        # the whole point: omitting it, or passing an exact zero, must not change any answer
        base = getvar(p, :lz; center=[0.5,0.5,0.5])
        @test getvar(p, :lz; center=[0.5,0.5,0.5], vcenter=nothing)      == base
        @test getvar(p, :lz; center=[0.5,0.5,0.5], vcenter=[0.,0.,0.])   == base

        @test_throws ErrorException getvar(p, :lz; vcenter=[1.0, 2.0])          # not 3 components
        @test_throws ErrorException getvar(p, :lz; vcenter=[NaN, 0.0, 0.0])     # non-finite

        @test_throws ":bulk is not known. Give :auto" getvar(p, :lz; vcenter=:bulk)

        # a frame that differs from place to place, with a mask: first the frame, then the selection
        flow(x, y, z) = (y, -x, 2z)
        still = getvar(p, :vx, :km_s; vcenter=flow)
        @test still ≈ (getvar(p, :vx) .- getvar(p, :y)) .* info.scale.km_s
        sel = isodd.(1:length(p.data))
        @test getvar(p, :vx, :km_s; vcenter=flow, mask=sel) == still[sel]
        @test getvar(p, :vz, :km_s; vcenter=flow, vunit=:km_s) ≈ getvar(p, :vz, :km_s) .- 2 .* getvar(p, :z)

        # an object with no velocity columns must say so, not quietly do nothing
        novel = _zoom_particles(info; x=[0.5,0.6], y=[0.5,0.5], z=[0.5,0.5], mass=[1.0,1.0])
        @test_throws ErrorException getvar(novel, :mass; vcenter=[1.,0.,0.])
        @test_throws Exception bulk_velocity(novel)
    end

    @testset "the box-frame hint fires once, and not misleadingly" begin
        info = _zoom_info()
        p    = _rotator(info; drift=_drift(info))
        cen  = [0.5, 0.5, 0.5]
        # forgetting the frame says so, once
        Mera.reset_hints()
        out = capture_stdout() do; getvar(p, :lz; center=cen); end
        @test occursin("[Mera] Hint:", out) && occursin("BOX frame", out)
        @test occursin("restframe(data; vcenter=:auto)", out)      # what works before a projection, which has no vcenter
        @test !occursin("BOX frame", capture_stdout() do; getvar(p, :lz; center=cen); end)

        # ONE message per session, naming only fields the caller wrote. Keying the hint per
        # field made a single getvar([:lx,:ly,:lz]) emit SIX: the three requested plus the
        # internal :hx/:hy/:hz, which the user never wrote and could not place.
        Mera.reset_hints()
        out3 = capture_stdout() do; getvar(p, [:lx,:ly,:lz]; center=cen); end
        @test count(_ -> true, eachmatch(r"\[Mera\] Hint:", out3)) == 1
        @test !occursin(":hx", out3) && !occursin(":hy", out3) && !occursin(":hz", out3)
        @test occursin(":lx", out3)                       # names what was actually asked for

        # a second quantity in the same session stays silent rather than repeating
        @test !occursin("BOX frame",
                        capture_stdout() do; getvar(p, :vr_sphere; center=cen); end)

        # supplying it must stay silent, including for a field that recomputes another
        # frame-relative field underneath (:vϕ_cylinder2 → :vϕ_cylinder), which would
        # otherwise report a missing vcenter the user did in fact pass.
        Mera.reset_hints()
        @test !occursin("BOX frame",
                        capture_stdout() do; getvar(p, :lz; center=cen, vcenter=:auto); end)
        Mera.reset_hints()
        @test !occursin("BOX frame",
                        capture_stdout() do; getvar(p, :vϕ_cylinder2; center=cen, vcenter=:auto); end)

        # a dispersion along a box axis is the same in every frame, so its map does not mention one
        Mera.reset_hints()
        quiet = (res=8, verbose=false, show_progress=false)
        @test !occursin("BOX frame", capture_stdout() do; projection(p, :σz; quiet...); end)
        @test occursin("BOX frame", capture_stdout() do; projection(p, :ekin; quiet...); end)

        # and the boosted object records the frame it is in
        q = Mera._apply_vframe(p, [1.0, 2.0, 3.0])
        @test q.used_descriptors[:vframe] == [1.0, 2.0, 3.0]
        @test !haskey(p.used_descriptors, :vframe)      # the caller's object is untouched
    end

    # ==========================================================================
    # contamination: has the low-resolution boundary reached the object?
    # ==========================================================================
    # A synthetic zoom: a high-resolution family (PartType1, one mass) inside the region, and
    # a heavier boundary family (PartType3, 43x) placed at a known distance, the mass ratio
    # and the ~2–3 R200c clearance both mirror the real AREPO run.
    # `cen` and `radius` are returned as box FRACTIONS (what a caller passes with
    # range_unit=:standard), while the columns are built in CODE units (× boxlen). Keeping the
    # two spaces distinct is the whole point: it is what makes a missing boxlen factor visible.
    # `m_lo_spread` gives the boundary family PER-PARTICLE masses, so it has no single table
    # mass, the case that used to be misclassified as baryonic and silently dropped.
    function _zoom_snapshot(info; d_boundary=2.85, radius=0.05, n_hi=200, n_lo=30,
                            m_hi=1.0, m_lo=43.0, lo_family=3, contaminate=0,
                            m_lo_spread=0.0)
        bl  = info.boxlen
        cen = [0.5, 0.5, 0.5];  cc = cen .* bl
        rc  = radius * bl
        θ = range(0, 2π, length=n_hi+1)[1:n_hi]
        r = rc .* range(0.05, 0.9, length=n_hi)
        x = cc[1] .+ r .* cos.(θ);  y = cc[2] .+ r .* sin.(θ);  z = fill(cc[3], n_hi)
        m = fill(m_hi, n_hi);       f = fill(1, n_hi)
        # boundary shell at d_boundary × radius
        if n_lo > 0
            φ = range(0, 2π, length=n_lo+1)[1:n_lo]
            R = d_boundary * rc
            append!(x, cc[1] .+ R .* cos.(φ)); append!(y, cc[2] .+ R .* sin.(φ))
            append!(z, fill(cc[3], n_lo))
            mlo = m_lo_spread == 0 ? fill(m_lo, n_lo) :
                  m_lo .* (1 .+ m_lo_spread .* range(-1, 1, length=n_lo))
            append!(m, mlo);        append!(f, fill(lo_family, n_lo))
        end
        # optionally push some boundary particles INSIDE the radius
        for k in 1:contaminate
            push!(x, cc[1] + 0.3rc*k/max(contaminate,1)); push!(y, cc[2]); push!(z, cc[3])
            push!(m, m_lo); push!(f, lo_family)
        end
        p = _zoom_particles(info; x=x, y=y, z=z,
                            vx=zeros(length(x)), vy=zeros(length(x)), vz=zeros(length(x)),
                            mass=m)
        p.data = IndexedTables.transform(p.data, :family => f)
        return (part = p, center = cen, radius = radius)
    end

    @testset "contamination: a clean halo" begin
        info = _zoom_info()
        S = _zoom_snapshot(info; d_boundary=2.85)
        c = contamination(S.part, S.center, S.radius; verbose=false)

        @test c.clean
        @test c.n_lowres == 0
        @test c.d_over_radius ≈ 2.85          rtol=1e-9    # the headline clearance
        @test c.distinct_masses == 1                       # high-res family is uniform
        @test c.mass_fraction_lowres == 0.0

        # families are DERIVED from the mass table, not assumed to be 2 and 3
        @test c.families.highres == 1
        @test c.families.lowres  == [3]

        @test_throws "is not a known unit" contamination(S.part, S.center, S.radius; range_unit=:kpcc, verbose=false)
        for (system, unit) in (:SI => :m, :cgs => :cm)
            box = info.boxlen * getunit(info, unit)
            named = contamination(S.part, S.center .* box, S.radius * box; range_unit=unit, verbose=false)
            @test named.d_nearest ≈ 2.85 * S.radius * box
            @test isequal(contamination(S.part, S.center .* box, S.radius * box; range_unit=system, verbose=false).d_nearest, named.d_nearest)
        end
        middle = contamination(S.part, [:bc], 0.1; verbose=false)              # the box centre by its name
        @test isequal(contamination(S.part, :bc, 0.1; verbose=false).d_nearest, middle.d_nearest)
    end

    @testset "contamination: a contaminated region is loud" begin
        info = _zoom_info()
        S = _zoom_snapshot(info; d_boundary=2.35, contaminate=4)
        c = contamination(S.part, S.center, S.radius; verbose=false)

        @test !c.clean                                     # the field the caller must read
        @test c.n_lowres == 4
        @test c.d_over_radius < 1.0                        # nearest is now inside
        @test c.mass_fraction_lowres > 0                   # boundary mass has entered

        # and it must actually SAY so rather than bury it in a NamedTuple
        out = capture_stdout() do; contamination(S.part, S.center, S.radius); end
        @test occursin("NOT CLEAN", out)
    end

    @testset "contamination: family classification is derived, not hard-coded" begin
        info = _zoom_info()
        # a zoom whose boundary family is PartType2 rather than the classic 3, which of the
        # collisionless types is high-res and which is boundary is derived from mass, so
        # neither numbering is privileged
        S = _zoom_snapshot(info; lo_family=2, d_boundary=1.7)
        c = contamination(S.part, S.center, S.radius; verbose=false)
        @test c.families.lowres == [2]
        @test c.d_over_radius ≈ 1.7  rtol=1e-9

        # a boundary family only 1.5x heavier is NOT flagged at the default 2x threshold,
        # but is at ratio=1.2: the cut is explicit rather than magic
        T = _zoom_snapshot(info; m_lo=1.5, d_boundary=1.7)
        @test isempty(contamination(T.part, T.center, T.radius; verbose=false).families.lowres)
        @test contamination(T.part, T.center, T.radius; ratio=1.2, verbose=false
                            ).families.lowres == [3]

        # an explicit override is honoured, and REPORTED: families.lowres is what was used,
        # families.derived is what the automatic rule would have picked
        o = contamination(S.part, S.center, S.radius; lowres_families=[5], verbose=false)
        @test o.families.lowres  == [5]        # what the caller asked for
        @test o.families.derived == [2]        # what the rule found on its own

        # A VARIABLE-MASS boundary family must still be caught. Multi-level zoom ICs give
        # successive boundary shells different masses, so such a family has no MassTable entry
        # at all: the old "must have exactly one mass" rule dropped a real 933 435-particle
        # boundary family as if it were baryonic, under-counting contamination.
        V = _zoom_snapshot(info; lo_family=2, d_boundary=1.9, m_lo=43.0, m_lo_spread=0.35)
        cV = contamination(V.part, V.center, V.radius; verbose=false)
        @test length(unique(getvar(V.part, :mass))) > 2       # genuinely variable masses
        @test cV.families.lowres == [2]                       # …and still classified boundary
        @test cV.d_over_radius ≈ 1.9  rtol=1e-9

        # PartType5 is excluded as BARYONIC (black holes), not by mass: a BH seed is heavier
        # than a high-res DM particle and would otherwise be flagged as a boundary family.
        B = _zoom_snapshot(info; lo_family=5, d_boundary=1.7, m_lo=43.0)
        @test isempty(contamination(B.part, B.center, B.radius; verbose=false).families.lowres)
        # …but a run that really does use type 5 for boundary can say so, and then it is found
        @test contamination(B.part, B.center, B.radius; verbose=false,
                            candidate_families=(1,2,3,5)).families.lowres == [5]
    end

    @testset "contamination says so when it found nothing to conclude from" begin
        info = _zoom_info()
        # a snapshot with NO low-resolution family present at all
        S = _zoom_snapshot(info; d_boundary=2.85, n_lo=0)
        c = contamination(S.part, S.center, S.radius; verbose=false)
        @test c.n_lowres_seen == 0
        @test !c.conclusive                     # "none found" is not "none present"
        @test c.clean                           # …clean is still true, but must not be read alone
        out = capture_stdout() do; contamination(S.part, S.center, S.radius); end
        @test occursin("INCONCLUSIVE", out)

        # whereas a real clean halo, with boundary particles visible further out, IS conclusive
        T = _zoom_snapshot(info; d_boundary=2.85)
        ct = contamination(T.part, T.center, T.radius; verbose=false)
        @test ct.clean && ct.conclusive && ct.n_lowres_seen > 0
    end

    @testset "contamination: an object at a face of a periodic box" begin
        # The same halo twice: in the middle of the box, and so close to a face that the boundary
        # particles inside its radius lie at the other end of the box. The answer must be the same.
        info = _zoom_info()
        info.aexp = 0.5; info.omega_l = 0.7                   # a cosmological run: its box is periodic
        S = _zoom_snapshot(info; d_boundary=2.35, contaminate=4)
        moved(by) = begin
            part = deepcopy(S.part)
            part.data = IndexedTables.transform(part.data,
                [axis => mod.(getvar(S.part, axis) .+ b * info.boxlen, info.boxlen) for (axis, b) in zip((:x, :y, :z), by)])
            (part, mod.(S.center .+ by, 1))
        end
        middle = contamination(S.part, S.center, S.radius; verbose=false)
        @test !middle.clean && middle.n_lowres == 4
        for by in ([0.499, 0.0, 0.0], [0.0, -0.499, 0.0], [0.499, 0.499, -0.4999])
            part, center = moved(by)
            c = contamination(part, center, S.radius; verbose=false)
            @test (c.clean, c.n_lowres, c.distinct_masses) == (middle.clean, middle.n_lowres, middle.distinct_masses)
            @test c.d_nearest ≈ middle.d_nearest
            @test c.mass_fraction_lowres ≈ middle.mass_fraction_lowres
        end

        # the wrap can be set by hand, for all axes or for one; without it this halo looks clean
        part, center = moved([0.499, 0.0, 0.0])
        check(periodic) = contamination(part, center, S.radius; periodic, verbose=false)
        @test check(false).clean && check((false, true, true)).clean
        @test check(true).n_lowres == check((true, false, false)).n_lowres == 4
        # an idealised run says nothing about its faces, so nothing wraps by itself
        part.info = deepcopy(info); part.info.aexp = 1.0; part.info.omega_l = 0.0
        @test contamination(part, center, S.radius; verbose=false).clean
    end

    @testset "contamination: units and refusals" begin
        info = _zoom_info()
        S = _zoom_snapshot(info; d_boundary=2.85)

        # THE REGRESSION THAT MATTERED. :standard takes box fractions, :kpc takes kpc; both
        # describe the SAME physical sphere, so every dimensionless answer must agree. It did
        # not: the :standard radius was never scaled to code units, the search region collapsed
        # by a factor boxlen, and a contaminated halo came back clean=true. A safety check that
        # fails toward "fine" is the one failure direction that must never survive.
        kpc_per_code = info.scale.kpc
        a = contamination(S.part, S.center, S.radius; verbose=false)
        b = contamination(S.part, S.center .* info.boxlen .* kpc_per_code,
                          S.radius * info.boxlen * kpc_per_code;
                          range_unit=:kpc, verbose=false)
        @test a.clean == b.clean
        @test a.n_lowres == b.n_lowres
        @test a.d_over_radius ≈ b.d_over_radius  rtol=1e-10
        @test a.mass_fraction_lowres ≈ b.mass_fraction_lowres  rtol=1e-10

        # d_nearest is reported in the unit that was asked for, not in code units
        @test a.d_nearest ≈ S.radius * 2.85                       rtol=1e-9   # box fractions
        @test b.d_nearest ≈ a.d_nearest * info.boxlen * kpc_per_code rtol=1e-9  # kpc

        # and :standard genuinely finds the boundary shell rather than reporting an empty region
        @test a.d_over_radius ≈ 2.85  rtol=1e-9
        @test a.conclusive

        # no :family column ⇒ say so, rather than silently treating everything as one family
        nofam = _zoom_particles(info; x=[0.5,0.6], y=[0.5,0.5], z=[0.5,0.5], mass=[1.0,1.0])
        @test_throws ErrorException contamination(nofam, [0.5,0.5,0.5], 0.1; verbose=false)
    end

    @testset "ASCII spellings of the Greek components, and a useful unknown-var error" begin
        info = _zoom_info()
        p    = _rotator(info)
        cen  = [0.5, 0.5, 0.5]

        # :vtheta_sphere used to die with a bare KeyError from inside get_data, the natural
        # ASCII guess for a name whose canonical form carries a Greek letter.
        for (ascii, greek) in ((:vtheta_sphere, :vθ_sphere), (:vphi_sphere, :vϕ_sphere),
                               (:vphi_cylinder, :vϕ_cylinder))
            @test getvar(p, ascii; center=cen) == getvar(p, greek; center=cen)
        end

        # a call for several quantities gives each value under the name asked for and under the Greek one
        d = getvar(p, [:vtheta_sphere, :vphi_sphere, :mass]; center=cen)
        @test Set(keys(d)) == Set([:vtheta_sphere, :vphi_sphere, :vθ_sphere, :vϕ_sphere, :mass])
        @test d[:vtheta_sphere] == d[:vθ_sphere] == getvar(p, :vθ_sphere; center=cen)
        @test d[:vphi_sphere] == d[:vϕ_sphere] == getvar(p, :vϕ_sphere; center=cen)

        # and a genuinely unknown name says what is valid instead of naming a missing key
        err = try; getvar(p, :v_theta_sphere; center=cen); "no error"
              catch e; sprint(showerror, e); end
        @test occursin("is not a column of this object", err)
        @test occursin("Did you mean", err) && occursin("vtheta_sphere", err)
        @test occursin("Greek letters", err)      # the actual cause, named
        @test occursin("list_fields", err)        # and where to look next
    end

    @testset "weighting=:sph works for collisionless particles via :subfind_hsml" begin
        info = _zoom_info(boxlen=1.0)          # projection works in box fractions here
        rng  = Random.MersenneTwister(3)
        n    = 4000
        base = (x = 0.5 .+ 0.08 .* randn(rng, n), y = 0.5 .+ 0.08 .* randn(rng, n),
                z = 0.5 .+ 0.08 .* randn(rng, n))
        mkp(extra...) = begin
            p = _zoom_particles(info; x=base.x, y=base.y, z=base.z,
                                vx=zeros(n), vy=zeros(n), vz=zeros(n), mass=fill(1.0, n))
            for (k, v) in extra
                p.data = IndexedTables.transform(p.data, k => v)
            end
            p
        end
        dm  = mkp()                                        # no volume, no hsml
        dmh = mkp((:subfind_hsml, fill(0.02, n)))          # SUBFIND smoothing length

        res = 64; pa = (1/res)^2
        sph  = projection(dmh, :sd; weighting=:sph, res=res, verbose=false, show_progress=false)
        pt   = projection(dmh, :sd;                 res=res, verbose=false, show_progress=false)

        # deposition is mass-conserving for ANY h (the kernel is renormalised discretely), so
        # smoothing must not move the total off the analytic n*m
        @test sum(sph.maps[:sd]) * pa ≈ Float64(n)  rtol=1e-10
        @test sum(sph.maps[:sd]) * pa ≈ sum(pt.maps[:sd]) * pa  rtol=1e-10

        # …and it must actually smooth: fewer empty pixels than nearest-pixel deposition, which
        # is the shot noise this exists to remove for sparse particles
        @test count(iszero, sph.maps[:sd]) < count(iszero, pt.maps[:sd])

        # without either column the smoothing length comes from the 32 nearest neighbours:
        # smoother than nearest-pixel deposition, and mass-conserving up to the sliver that the
        # kernel of a particle near the map edge places outside it (≈ 2e-9 here)
        knn = projection(dm, :sd; weighting=:sph, res=res, verbose=false, show_progress=false)
        @test sum(knn.maps[:sd]) * pa ≈ Float64(n)  rtol=1e-6
        @test sum(knn.maps[:sd]) * pa <= Float64(n) * (1 + 1e-12)
        @test count(iszero, knn.maps[:sd]) < count(iszero, pt.maps[:sd])
        hk = Mera._knn_smoothing(base.x, base.y, base.z)
        @test all(hk .> 0) && Mera._knn_smoothing([0.5], [0.5], [0.5]) == [Inf]
        # half the distance to the 32nd neighbour, checked against the distances to all particles
        # (entry 1 of the sorted list is the particle itself)
        for i in (1, n ÷ 2, n)
            d = sort!(hypot.(base.x .- base.x[i], base.y .- base.y[i], base.z .- base.z[i]))
            @test hk[i] ≈ d[33] / 2  rtol=1e-12
        end
        # the grid estimate used above a million particles agrees with the neighbour search
        hg = Mera._knn_smoothing(base.x, base.y, base.z; exact_limit=0)
        @test 0.5 < median(hg) / median(hk) < 2
        # a mixed file (AREPO: gas cells with a :volume, collisionless particles with NaN there):
        # the particles without a valid volume take the neighbour length
        mix = mkp((:volume, [isodd(i) ? 1e-6 : NaN for i in 1:n]))
        mx = projection(mix, :sd; weighting=:sph, res=res, verbose=false, show_progress=false)
        @test all(isfinite, mx.maps[:sd])
        @test sum(mx.maps[:sd]) * pa ≈ Float64(n)  rtol=1e-6

        # particles on a lattice (a cosmological run at high redshift): nearest-pixel deposition
        # leaves a moiré of empty pixels, the neighbour kernel a smooth map
        g = range(0.0, 1.0; length=17)[1:16] .+ 1/32
        lx = vec([a for a in g, b in g, c in g]); ly = vec([b for a in g, b in g, c in g])
        lz = vec([c for a in g, b in g, c in g]); nl = length(lx)
        lat = _zoom_particles(info; x=lx, y=ly, z=lz, vx=zeros(nl), vy=zeros(nl), vz=zeros(nl),
                              mass=fill(1.0, nl))
        lpt  = projection(lat, :sd; res=40, verbose=false, show_progress=false)
        lsph = projection(lat, :sd; weighting=:sph, res=40, verbose=false, show_progress=false)
        @test count(iszero, lpt.maps[:sd]) > 0.3 * length(lpt.maps[:sd])     # the moiré
        inner = lsph.maps[:sd][5:36, 5:36]                                    # away from the edges
        @test maximum(inner) / minimum(inner) < 1.5                           # smooth

        # :voronoi is NOT relaxed the same way: it is a nearest-GENERATOR rule, undefined for a
        # particle that owns no cell, so :subfind_hsml does not make it meaningful
        @test_throws "needs a :volume column" projection(dmh, :sd; weighting=:voronoi, res=16,
                                                         verbose=false, show_progress=false)
    end

    @testset "weighting=:auto smooths gas with a size, leaves point particles alone" begin
        info = _zoom_info(boxlen=1.0)
        rng  = Random.MersenneTwister(7)
        n    = 2000
        x = 0.5 .+ 0.08 .* randn(rng, n); y = 0.5 .+ 0.08 .* randn(rng, n); z = 0.5 .+ 0.08 .* randn(rng, n)
        V = fill(4π / 3 * 0.01^3, n)
        mk(; kw...) = _zoom_particles(info; x=x, y=y, z=z, vx=zeros(n), vy=zeros(n), vz=zeros(n),
                                      mass=fill(1.0, n), kw...)
        gas = mk(rho=1.0 ./ V, volume=V)                    # moving-mesh cells
        sph = mk(); sph.data = IndexedTables.transform(sph.data, :hsml => fill(0.04, n))   # SPH gas
        pts = mk()                                          # stars, dark matter, RAMSES particles
        map(p; kw...) = projection(p, :sd; res=64, verbose=false, show_progress=false, kw...).maps[:sd]
        @test Mera._auto_particle_weighting(gas; verbose=false) === :sph
        @test Mera._auto_particle_weighting(sph; verbose=false) === :sph
        @test Mera._auto_particle_weighting(pts; verbose=false) === :mass
        @test map(gas) == map(gas; weighting=:sph)          # the default smooths the gas
        @test map(sph) == map(sph; weighting=:sph)
        @test map(pts) == map(pts; weighting=:mass)         # point particles do not change
        @test sum(map(gas)) * (1/64)^2 ≈ Float64(n) rtol=1e-10
        # the choice is said once, and an explicit weighting overrides it
        Mera.reset_hints()
        msg = capture_stdout() do
            projection(gas, :sd; res=16, show_progress=false); projection(gas, :sd; res=16, show_progress=false)
        end
        @test count("weighting=:sph", msg) >= 1 && count("[Mera] Hint", msg) == 1
        @test map(gas; weighting=:mass) != map(gas)
    end

    # The stars of a moving mesh stand in one table with its gas. They have the column :volume too, without a value.
    @testset "weighting=:auto asks the particles on the map, not the table" begin
        info = _zoom_info(boxlen=1.0); info.simcode = "MESHTOY"
        Mera._FAMILY_CODES["MESHTOY"] = (stars=[4], dm=[1])
        try
            rng = Random.MersenneTwister(11); ng, ns, nd = 600, 400, 300; n = ng + ns + nd
            part(rows; kw...) = _zoom_particles(info; map(c -> c[rows], columns)..., kw...)
            place() = clamp.(0.5 .+ 0.1 .* randn(rng, n), 0.01, 0.99)
            columns = (x=place(), y=place(), z=place(), vx=randn(rng, n), vy=randn(rng, n), vz=randn(rng, n), mass=rand(rng, n),
                       family=[fill(0, ng); fill(4, ns); fill(1, nd)])
            volume = [fill(1e-5, ng); fill(NaN, ns); zeros(nd)]                       # no value: NaN in one case, 0 in the other
            all_of_them = part(1:n; volume=volume, rho=columns.mass ./ 1e-5)
            gas, stars, dm = columns.family .== 0, columns.family .== 4, columns.family .== 1
            only_stars, only_dm = part(findall(stars)), part(findall(dm))             # tables without gas have no column :volume
            maps(p, vars=[:sd, :vz, :rho]; kw...) = projection(p, vars; res=32, verbose=false, show_progress=false, kw...).maps
            same(a, b) = all(isequal(a[v], b[v]) for v in keys(b))

            for view in ((;), (direction=:x,), (theta=30, phi=40), (fov=0.3, center=[:bc]), (xrange=[-0.1, 0.1], center=[:bc]))
                @test same(maps(all_of_them; parttypes=[:stars], view...), maps(only_stars; view...))
                @test same(maps(all_of_them; parttypes=[:dm], view...), maps(only_dm; view...))
                @test same(maps(all_of_them; mask=stars, view...), maps(only_stars; view...))
                @test same(maps(all_of_them; mask=stars .| gas, parttypes=[:stars], view...), maps(only_stars; view...))
                # as soon as gas is on the map, all of it is smoothed
                for which in ((;), (parttypes=[:gas],), (parttypes=[:stars, :gas],), (mask=gas,))
                    @test same(maps(all_of_them; which..., view...), maps(all_of_them; weighting=:sph, which..., view...))
                end
            end
            @test same(maps(filterdata(all_of_them, :family, ==(4)), [:sd]), maps(only_stars, [:sd]))     # the column stays in the table
            # the window does not decide: gas outside of it counts, so all zooms of a map are drawn in the same way
            corner = (xrange=[0.0, 0.02], yrange=[0.0, 0.02], zrange=[0.0, 0.02])
            @test same(maps(all_of_them, [:sd]; corner...), maps(all_of_them, [:sd]; weighting=:sph, corner...))
            @test_throws Exception maps(all_of_them; mask=trues(3))
            @test maps(all_of_them, [:sd]; mask=falses(n)) == maps(all_of_them, [:sd]; mask=falses(n), weighting=:sph)
        finally
            delete!(Mera._FAMILY_CODES, "MESHTOY")
        end
    end

    # "Simulation min." used to print boxlen/2^levelmax for every particle object. Particle codes
    # have no grid (levelmax 1), so a GADGET or AREPO map reported half the box as the finest scale.
    @testset "Simulation min. of a particle projection" begin
        info = _zoom_info(boxlen=1.0)
        n  = 50
        mk(; kw...) = _zoom_particles(info; x=fill(0.5, n), y=fill(0.5, n), z=fill(0.5, n),
                                      vx=zeros(n), vy=zeros(n), vz=zeros(n), mass=ones(n), kw...)
        h = fill(0.04, n); h[3] = 0.01; h[4] = 0.0                   # a zero size is ignored
        sph = mk(); sph.data = IndexedTables.transform(sph.data, :hsml => h)
        V = fill(1e-6, n); V[5] = 8e-9
        gas = mk(rho=1.0 ./ V, volume=V)
        pts = mk()
        @test Mera._particle_resolution(sph) == (0.01, "  (smallest :hsml)")
        @test Mera._particle_resolution(gas)[1] ≈ 2e-3
        @test Mera._particle_resolution(pts) === nothing            # no grid, no size
        pts.lmax = 8                                                 # particles of a grid code
        @test Mera._particle_resolution(pts) == (1/256, "")
        pts.lmax = 1
        out(p) = capture_stdout() do
            projection(p, :sd; res=16, show_progress=false)
        end
        @test occursin("Simulation min.", out(sph)) && occursin("smallest :hsml", out(sph))
        @test occursin("smallest cell", out(gas))
        @test !occursin("Simulation min.", out(pts))

        # the SPH setup is printed: the kernel and why, and where every length comes from
        o = out(gas)
        @test occursin("SPH kernel: cubic  (the run records none", o)
        @test occursin("from each cell's :volume", o) && !occursin("nearest neighbour", o)
        o = capture_stdout() do
            projection(gas, :sd; res=16, show_progress=false, sph_kernel=:wendland4, sph_scale=2.0)
        end
        @test occursin("SPH kernel: wendland4  (sph_kernel=)", o) && occursin("sph_scale = 2.0", o)
        Vm = copy(V); Vm[1:10] .= NaN                                # 10 particles without a cell
        mix = mk(rho=ones(n), volume=Vm)
        o = capture_stdout() do
            projection(mix, :sd; res=16, show_progress=false, sph_neighbours=8)
        end
        @test occursin(":volume  [40 of 50; 100 % below one pixel]", o)
        @test occursin("from the 8 nearest neighbours (sph_neighbours)  [10 of 50]", o)
        o = capture_stdout() do                                      # pixels finer than the cells
            projection(gas, :sd; res=1024, show_progress=false)
        end
        @test occursin("from each cell's :volume", o) && !occursin("below one pixel", o)
        @test !occursin("SPH kernel", out(pts))                      # point deposit, no kernel
        o = capture_stdout() do                                      # the off-axis path says it too
            projection(gas, :sd; res=16, show_progress=false, los=[1, 1, 1])
        end
        @test occursin("SPH kernel: cubic", o) && occursin("from each cell's :volume", o)
    end

    @testset "sph_kernel, sph_scale, sph_neighbours" begin
        # every kernel: positive at the centre, falling, zero from the support q = 2 on; its
        # column through the line of sight falls too and integrates to one over the plane
        qs = collect(0.0:0.05:1.95)
        for k in Mera._SPH_KERNELS
            K = Mera._sph_kernel(k)
            f(q) = kernel_shape(K, q)
            @test f(0.0) > 0 && f(2.0) == 0 && f(2.5) == 0
            @test all(diff(f.(qs)) .< 0)
            tab = Mera._column_table(K)
            col = [Mera._column(tab, q^2) for q in qs]
            @test all(diff(col) .< 0) && Mera._column(tab, 4.0) == 0 && Mera._column(tab, 9.0) == 0
            b = range(0, 2; length=4001)                          # ∫ F 2πb db by Simpson
            @test 2π * sum((iseven(i) ? 4 : i == 1 || i == length(b) ? 1 : 2) * b[i] *
                           Mera._column(tab, b[i]^2) for i in eachindex(b)) * step(b) / 3 ≈ 1 rtol=1e-4
        end
        # the cubic spline, normalised to 1/π: its central column is 1.5/π in closed form
        @test Mera._column(Mera._column_table(CubicKernel()), 0.0) ≈ 1.5 / π rtol=1e-6
        # a column keeps two of the three directions: on the map ⟨b²⟩ = ⅔ ⟨r²⟩ of the 3-D shape,
        # for every kernel. The shape laid flat (what Mera did before) is about 3 % too wide.
        qq = range(0, 2; length=20001)
        for k in Mera._SPH_KERNELS
            K = Mera._sph_kernel(k); tab = Mera._column_table(K)
            r2 = sum(kernel_shape(K, q) * q^4 for q in qq) / sum(kernel_shape(K, q) * q^2 for q in qq)
            b2 = sum(Mera._column(tab, q^2) * q^3 for q in qq) / sum(Mera._column(tab, q^2) * q for q in qq)
            @test b2 ≈ 2 / 3 * r2 rtol=1e-4
        end
        @test_throws ArgumentError Mera._sph_kernel(:gaussian)

        info = _zoom_info(boxlen=1.0)
        rng  = Random.MersenneTwister(11)
        n    = 2000
        x = 0.5 .+ 0.08 .* randn(rng, n); y = 0.5 .+ 0.08 .* randn(rng, n); z = 0.5 .+ 0.08 .* randn(rng, n)
        V = fill(4π / 3 * 0.01^3, n)
        gas = _zoom_particles(info; x=x, y=y, z=z, vx=zeros(n), vy=zeros(n), vz=zeros(n),
                              mass=fill(1.0, n), rho=1.0 ./ V, volume=V)
        sd(p; kw...) = projection(p, :sd; weighting=:sph, res=64, verbose=false,
                                  show_progress=false, kw...).maps[:sd]
        pa = (1/64)^2

        # each kernel keeps the mass; the shapes differ, the default is the cubic spline
        maps = Dict(k => sd(gas; sph_kernel=k) for k in Mera._SPH_KERNELS)
        for k in Mera._SPH_KERNELS
            @test sum(maps[k]) * pa ≈ Float64(n) rtol=1e-10
        end
        @test sd(gas) == maps[:cubic]                     # RAMSES-style info: :auto is :cubic
        @test maps[:wendland2] != maps[:cubic]
        @test_throws ArgumentError projection(gas, :sd; weighting=:sph, sph_kernel=:gaussian,
                                              res=16, verbose=false, show_progress=false)
        @test sd(gas; sph_kernel=WendlandC4Kernel()) == maps[:wendland4]   # type or name

        # a kernel defined outside Mera: one method of kernel_shape is enough
        @eval struct _TestConeKernel <: Mera.SPHKernel end
        @eval Mera.kernel_shape(::_TestConeKernel, q) = max(1 - q / 2, 0.0)
        cone = sd(gas; sph_kernel=_TestConeKernel())
        @test sum(cone) * pa ≈ Float64(n) rtol=1e-10
        @test cone != maps[:cubic]
        # a shape that does not end at q = 2 is refused before any work
        @eval struct _TestWideKernel <: Mera.SPHKernel end
        @eval Mera.kernel_shape(::_TestWideKernel, q) = exp(-q^2)
        @test_throws ArgumentError sd(gas; sph_kernel=_TestWideKernel())

        # sph_scale multiplies every length: on gas cells it acts like a larger sph_alpha
        @test sd(gas; sph_scale=2.0) ≈ sd(gas; sph_alpha=5.0) rtol=1e-12
        @test maximum(sd(gas; sph_scale=2.0)) < maximum(sd(gas))
        @test_throws ArgumentError sd(gas; sph_scale=0.0)

        # sph_neighbours sets the length of particles that carry none
        dm = _zoom_particles(info; x=x, y=y, z=z, vx=zeros(n), vy=zeros(n), vz=zeros(n), mass=fill(1.0, n))
        @test all(Mera._knn_smoothing(x, y, z; k=8) .< Mera._knn_smoothing(x, y, z; k=64))
        m8 = sd(dm; sph_neighbours=8)
        @test m8 != sd(dm)
        @test sum(m8) * pa ≈ Float64(n) rtol=1e-10
        @test_throws ArgumentError sd(dm; sph_neighbours=0)

        # :auto follows the kernel a reader records in the physics record
        Mera.register_reader!(:sphtest; simcodes=["SPHTEST"],
            physics = _ -> Dict("summary" => Dict("hydro" => Dict("on" => true, "kernel" => "wendland4"))))
        try
            g2 = deepcopy(gas); g2.info.simcode = "SPHTEST"
            @test Mera._run_sph_kernel(g2.info) === :wendland4
            @test sd(g2) == sd(g2; sph_kernel=:wendland4)
        finally
            Mera.unregister_reader!(:sphtest)
        end
        @test Mera._run_sph_kernel(gas.info) === :cubic
    end

    @testset "sph_alpha sets the :sph kernel size; the deposit matches a direct sum" begin
        info = _zoom_info(boxlen=1.0)
        rng  = Random.MersenneTwister(5)
        n    = 2000
        x = 0.5 .+ 0.08 .* randn(rng, n); y = 0.5 .+ 0.08 .* randn(rng, n); z = 0.5 .+ 0.08 .* randn(rng, n)
        V = fill(4π / 3 * 0.01^3, n)                        # r_eff = 0.01, pixel = 1/64
        gas = _zoom_particles(info; x=x, y=y, z=z, vx=zeros(n), vy=zeros(n), vz=zeros(n),
                              mass=fill(1.0, n), rho=1.0 ./ V, volume=V)
        res = 64; pa = (1/res)^2
        sd(a; kw...) = projection(gas, :sd; weighting=:sph, sph_alpha=a, res=res,
                                  verbose=false, show_progress=false, kw...).maps[:sd]

        # the default is 2.5, and every α conserves mass while the data sit well inside the frame
        @test projection(gas, :sd; weighting=:sph, res=res, verbose=false,
                         show_progress=false).maps[:sd] == sd(2.5)
        maps = [sd(a) for a in (1.5, 3.0, 6.0)]
        for m in maps
            @test sum(m) * pa ≈ Float64(n)  rtol=1e-10
        end
        # a larger kernel spreads the same mass wider: lower peak, fewer empty pixels
        @test maximum(maps[1]) > maximum(maps[2]) > maximum(maps[3])
        @test count(iszero, maps[1]) > count(iszero, maps[2]) > count(iszero, maps[3])

        # the off-axis route honours it too. Its frame hugs the data, so the widest kernels lose
        # their outer wings off the map (see the `:sph` note in the docstring): allow 1 %.
        off(a) = projection(gas, :sd; weighting=:sph, sph_alpha=a, los=[0, 0, 1], up=[0, 1, 0],
                            res=res, verbose=false, show_progress=false)
        o1, o6 = off(1.5), off(6.0)
        @test maximum(o6.maps[:sd]) < maximum(o1.maps[:sd])
        @test sum(o6.maps[:sd]) * o6.pixsize^2 ≈ Float64(n)  rtol=1e-2

        # :subfind_hsml is already a smoothing length, so α does not touch it
        dmh = _zoom_particles(info; x=x, y=y, z=z, vx=zeros(n), vy=zeros(n), vz=zeros(n), mass=fill(1.0, n))
        dmh.data = IndexedTables.transform(dmh.data, :subfind_hsml => fill(0.02, n))
        hs(a) = projection(dmh, :sd; weighting=:sph, sph_alpha=a, res=res,
                           verbose=false, show_progress=false).maps[:sd]
        @test hs(6.0) == hs(1.5)

        withenv("MERA_PROJECTION_STRICT" => "1") do
            for bad in (0.0, -1.0, Inf)
                @test_throws ArgumentError projection(gas, :sd; weighting=:sph, sph_alpha=bad,
                                                      res=16, verbose=false, show_progress=false)
            end
        end

        # the deposit visits only the circular support, row by row. Check it against a direct sum
        # over the whole grid, with particles inside, on the edge, outside and spanning many pixels
        e  = collect(range(0.0, 10.0; length=33)); d = 10.0 / 32
        xs = [5.0, 0.0, 10.0, -0.4, 3.3, 7.77]; ys = [5.0, 5.0, 10.0, 2.0, 9.9, 1.23]
        ws = [1.0, 2.0, 3.0, 1.5, 0.7, 4.0];   hs_ = [0.5, 1.0, 0.8, 0.6, 2.5, d]
        g = Mera._sph_deposit(xs, ys, ws, hs_, e, e; max_threads=1)
        ref = zeros(32, 32)
        for p in eachindex(xs)
            k(i, j) = Mera._column(Mera._column_table(CubicKernel()),
                                   (hypot(e[1] + (i - 0.5)d - xs[p], e[1] + (j - 0.5)d - ys[p]) / hs_[p])^2)
            r = ceil(Int, 2hs_[p] / d) + 2                   # full footprint, also off the grid
            ic = floor(Int, (xs[p] - e[1]) / d) + 1; jc = floor(Int, (ys[p] - e[1]) / d) + 1
            tot = sum(k(i, j) for i in ic-r:ic+r, j in jc-r:jc+r)
            for i in 1:32, j in 1:32
                ref[i, j] += ws[p] * k(i, j) / tot
            end
        end
        @test g ≈ ref  rtol=1e-12
        @test Mera._sph_deposit(xs, ys, ws, hs_, e, e; max_threads=4) ≈ g  rtol=1e-12
    end

    # Cells 4 times wider than thick fill the box, like the background of ArepoBullet. The true
    # column is uniform. The :voronoi reach limit used to cut the corners of every cell (38 %
    # ripple), and :sph at the old α = 1.5 showed the lattice (20 %).
    @testset "flat cells: :voronoi and :sph give a uniform column" begin
        info = _zoom_info(boxlen=1.0)
        n, nz = 12, 48
        pts = vec([((i - 0.5) / n, (j - 0.5) / n, (k - 0.5) / nz) for i in 1:n, j in 1:n, k in 1:nz])
        N = length(pts); V = fill(1.0 / N, N)
        lattice(keep) = _zoom_particles(info; x=first.(pts)[keep], y=getindex.(pts, 2)[keep],
                                        z=last.(pts)[keep], vx=zeros(count(keep)), vy=zeros(count(keep)),
                                        vz=zeros(count(keep)), mass=V[keep], rho=ones(count(keep)), volume=V[keep])
        box = lattice(trues(N))
        ripple(m) = (c = m[end÷4:3end÷4, end÷4:3end÷4]; std(c) / mean(c))
        sd(p; kw...) = projection(p, :sd; res=96, verbose=false, show_progress=false, kw...).maps[:sd]
        @test Mera._cells_fill_region(box)
        @test ripple(sd(box; weighting=:voronoi)) < 0.01
        @test ripple(sd(box)) < 0.01                                 # :sph at the default α
        @test ripple(sd(box; sph_alpha=1.5)) > 0.1                   # the old default
        # off-axis the tilted frame reaches past the box corners: the unlimited reach must not
        # paint that empty space (it gave 4x the mass), so the column still holds the box's mass
        tilt = projection(box, :sd; res=96, los=[0.3, 0.4, sqrt(0.75)], weighting=:voronoi,
                          verbose=false, show_progress=false)
        @test isapprox(sum(tilt.maps[:sd]) * tilt.pixsize^2 / sum(V), 1.0; atol=0.05)
        # a cutout keeps the limit: the space around it stays empty
        ball = [hypot(p[1] - 0.5, p[2] - 0.5, p[3] - 0.5) < 0.25 for p in pts]
        cut = lattice(ball)
        @test !Mera._cells_fill_region(cut)
        m = sd(cut; weighting=:voronoi)
        far = [hypot((i - 0.5) / 96 - 0.5, (j - 0.5) / 96 - 0.5) > 0.3 for i in 1:96, j in 1:96]
        @test all(iszero, m[far]) && sum(m) > 0
    end

    @testset "clumping: C = <n²>/<n>², and cell-vs-grid are different quantities" begin
        info = _zoom_info(boxlen=1.0)

        # A uniform medium is C = 1 exactly, whatever the weighting, the one value that
        # cannot be produced by a units or weighting mistake.
        nu = 24
        uni = _zoom_particles(info; x=fill(0.5,nu), y=fill(0.5,nu), z=fill(0.5,nu),
                              rho=fill(2.0,nu), mass=fill(2.0,nu), volume=fill(1.0,nu))
        for w in (:volume, :mass, :none)
            @test clumping(uni; weight=w, verbose=false).C ≈ 1.0  rtol=1e-12
        end

        # Two equal-VOLUME phases at densities a and b: the volume-weighted C is known in
        # closed form, C = <n²>/<n>² = ((a²+b²)/2) / ((a+b)/2)².
        a, b = 1.0, 99.0
        n2 = 40
        rho2 = [i <= n2÷2 ? a : b for i in 1:n2]
        two = _zoom_particles(info; x=fill(0.5,n2), y=fill(0.5,n2), z=fill(0.5,n2),
                              rho=rho2, mass=rho2, volume=fill(1.0,n2))
        Cexp = ((a^2 + b^2)/2) / (((a + b)/2)^2)
        @test clumping(two; weight=:volume, verbose=false).C ≈ Cexp  rtol=1e-12

        # …and MASS weighting is NOT simply larger. It answers a different question, and for a
        # two-phase medium whose mass sits overwhelmingly in the dense phase the weighted
        # distribution is NARROW, so C tends toward 1: here 1.01 against 1.96.
        Cm = clumping(two; weight=:mass, verbose=false).C
        @test Cm < Cexp
        @test Cm ≈ 1.0  atol=0.02

        # mean_n is reported in cm^-3, i.e. it went through the unit system
        r = clumping(two; weight=:volume, verbose=false)
        @test r.mean_n ≈ ((a + b)/2) * info.scale.nH  rtol=1e-12

        # --- the grid path -------------------------------------------------------------
        # Sub-grid structure must AVERAGE AWAY. A PAIR of cells sits at each lattice point,
        # separated by L/50, far closer than the bin, so both land in the same bin whatever
        # the grid anchors on, with different densities but the same pair mass everywhere.
        # Cell-by-cell that is C > 1; binned it is exactly 1. The cell-vs-grid distinction
        # in its purest form.
        L = 0.25
        xs = Float64[]; ys = Float64[]; zs = Float64[]; ms = Float64[]; vs = Float64[]
        for ix in 0:3, iy in 0:3, iz in 0:3, k in 1:2
            off = (k == 1 ? -L/50 : L/50)
            push!(xs, (ix + 0.5) * L + off)
            push!(ys, (iy + 0.5) * L)
            push!(zs, (iz + 0.5) * L)
            push!(ms, k == 1 ? 1.0 : 3.0)                  # 4.0 per bin, always
            push!(vs, 0.5)                                 # equal volumes -> n = 2 and 6
        end
        gp = _zoom_particles(info; x=xs, y=ys, z=zs, rho=ms ./ vs, mass=ms, volume=vs)

        cell = clumping(gp; weight=:volume, verbose=false)
        gcl  = clumping(gp; grid=L, verbose=false)
        @test cell.C ≈ ((2.0^2 + 6.0^2)/2) / (((2.0 + 6.0)/2)^2)  rtol=1e-12   # = 1.25
        @test gcl.grid_cells == 64                 # 4x4x4, the pairs never straddle a bin
        @test gcl.C ≈ 1.0    rtol=1e-12            # every bin holds the same mass
        @test gcl.C < cell.C                       # …so the sub-bin structure is gone
        @test gcl.grid ≈ L   rtol=1e-12
        @test gcl.empty_fraction == 0.0

        # a grid finer than the cells measures the deposition, not the gas: warn, loudly
        @test_logs (:warn,) match_mode=:any clumping(gp; grid=0.02, verbose=false)

        # …and an absurd grid is REFUSED before allocating, rather than dying in the allocator
        @test_throws ArgumentError clumping(gp; grid=1e-6, verbose=false)

        # refuse a weighting that does not exist rather than silently picking one
        @test_throws ArgumentError clumping(uni; weight=:bogus, verbose=false)
        @test_throws ArgumentError clumping(uni; grid=-1.0, verbose=false)
    end

    @testset "getmask(obj, region): geometry as a composable mask" begin
        F = synthetic_clumps(lmax=5)
        sph  = sphere(0.25, center=[:bc], range_unit=:standard)
        cub  = cuboid(xrange=[-0.2,0.2], yrange=[-0.2,0.2], zrange=[-0.2,0.2],
                      center=[:bc], range_unit=:standard)

        # THE CONTRACT: a mask and a subregion must never disagree about which rows are in.
        # `subregion(split=false)` is the centre-inside test a mask expresses; the default
        # split=true admits boundary cells fractionally, which a Bool mask cannot represent.
        for (obj, kind) in ((F.gas, "hydro"), (F.particles, "particles")), r in (sph, cub)
            m = getmask(obj, r)
            s = subregion(obj, r, split=false, verbose=false)
            @test count(m) == length(s.data)
            @test m isa BitVector && length(m) == length(obj.data)
        end

        # …and the masked reduction equals the subregion reduction exactly, not approximately
        m = getmask(F.gas, sph)
        @test msum(F.gas, :Msol, mask=m) == msum(subregion(F.gas, sph, split=false,
                                                           verbose=false), :Msol)

        # composes with region algebra …
        both = getmask(F.gas, sph | sphere(0.15, center=[0.8,0.5,0.5], range_unit=:standard))
        @test count(both) >= count(m)
        @test count(getmask(F.gas, !sph)) == length(F.gas.data) - count(m)

        # … and with value-space conditions through plain broadcasting
        hot = getmask(F.gas, :rho, >(5.0))
        @test count(m .& hot) <= min(count(m), count(hot))
        @test all((m .& hot) .<= m)
    end

    @testset "cosmic_time / lookback_time / age_of_universe at arbitrary a" begin
        info = Mera.InfoType(); info.constants = Mera.createconstants()
        info.H0 = 67.74; info.omega_m = 0.3089; info.omega_l = 0.6911; info.omega_k = 0.0
        info.aexp = 0.22762315212396259; info.boxlen = 1.0
        info.scale = Mera.createscales(info.constants.kpc, 1e-24, 1e15, 1e40, info.constants)

        # A Planck-like ΛCDM must give ~13.8 Gyr. This is the check that catches a header whose
        # parameters are not what you assumed, and it is why the function exists.
        @test age_of_universe(info) ≈ 13.8027  rtol=1e-4

        # It must agree with the EXISTING integrator in this library. Two answers to the same
        # question from one package disagreeing at a visible level is its own kind of bug: at
        # the first grid I tried they differed in the fifth digit.
        c = cosmology(info)
        @test cosmic_time(info, info.aexp)   ≈ c.age_Gyr       rtol=1e-5
        @test lookback_time(info, info.aexp) ≈ c.lookback_Gyr  rtol=1e-5

        # vectorised over a, and monotone: time runs forward with the scale factor
        av = [0.0477, 0.1, 0.2276, 0.2503]        # the span of one run's 37 catalogues
        t  = cosmic_time(info, av)
        @test length(t) == length(av) && issorted(t)
        @test all(0 .< t .< age_of_universe(info))
        @test cosmic_time(info, av[3]) ≈ t[3]  rtol=1e-12      # scalar == elementwise

        # lookback is measured from `from`, and the two conventions differ by construction
        @test lookback_time(info, av) ≈ age_of_universe(info) .- t   rtol=1e-10
        @test lookback_time(info, 0.1; from=info.aexp) ≈
              cosmic_time(info, info.aexp) - cosmic_time(info, 0.1)  rtol=1e-10
        @test lookback_time(info, info.aexp; from=info.aexp) ≈ 0.0   atol=1e-12

        # units are honoured, not assumed
        @test cosmic_time(info, 0.5, unit=:Myr) ≈ cosmic_time(info, 0.5) * 1000  rtol=1e-6

        # non-physical scale factors are NaN rather than a plausible extrapolation
        @test isnan(cosmic_time(info, -0.1))
        @test isnan(cosmic_time(info, 0.0))
    end

    # ==========================================================================
    # getgroups / groupinfo without a snapshot
    # ==========================================================================
    # Runs routinely keep more catalogues than snapshots (37 vs 10 on the run this came from),
    # and merger trees need exactly the case where the snapshot is absent. The catalogue files
    # carry their own Header, so only the entry point was missing.
    @testset "getgroups works on a catalogue-only output" begin
        dir = mktempdir()
        gdir = joinpath(dir, "groups_033"); mkpath(gdir)
        Mera.HDF5.h5open(joinpath(gdir, "fof_subhalo_tab_033.0.hdf5"), "w") do f
            hg = Mera.HDF5.create_group(f, "Header")
            at = Mera.HDF5.attributes(hg)
            at["BoxSize"] = 35000.0
            at["Ngroups_Total"] = Int32(3);  at["Ngroups_ThisFile"] = Int32(3)
            at["Time"] = 0.227623;           at["Redshift"] = 3.3934
            at["HubbleParam"] = 0.6774
            at["Omega0"] = 0.3089;           at["OmegaLambda"] = 0.6911
            at["UnitLength_in_cm"] = 3.085678e21
            at["UnitMass_in_g"] = 1.989e43
            at["UnitVelocity_in_cm_per_s"] = 1.0e5
            gg = Mera.HDF5.create_group(f, "Group")
            # (ntypes, ngroups) as the catalogue stores it; the reader permutedims it to
            # (ngroups, ntypes). Written in this shape rather than as an adjoint, which HDF5
            # refuses outright ("different stride than Array").
            gg["GroupMassType"] = Float32[1 4 7; 2 5 8; 0 0 0; 0 0 0; 3 6 9; 0 0 0]
            gg["Group_R_Crit200"] = Float32[100.0, 200.0, 300.0]
            gg["GroupPos"] = Float32[1 2 3; 4 5 6; 7 8 9]
        end

        # NO snapshot anywhere: getinfo cannot work here, which is the whole point
        info = groupinfo(dir, 33; verbose=false)
        @test info.output == 33
        @test info.aexp ≈ 0.227623   rtol=1e-9        # cosmological: Time IS the scale factor
        @test info.H0 ≈ 67.74        rtol=1e-9
        @test info.omega_m ≈ 0.3089  rtol=1e-9

        # the units are the real ones, not placeholders: length carries a/h
        @test info.unit_l ≈ 3.085678e21 * 0.227623 / 0.6774  rtol=1e-9
        @test info.scale.kpc > 0 && isfinite(info.scale.Msol)
        # The a and h factors cancel in the mass: unit_m = unit_d·unit_l³ = UnitMass_in_g/h.
        # So scale.Msol is 1e10/h here: exactly the 1.48x that `.* 1e10` leaves behind.
        @test info.scale.Msol ≈ 1e10 / 0.6774  rtol=1e-3

        gc = getgroups(dir, 33; verbose=false)
        @test gc.n == 3

        # the two-argument form must carry the EPOCH: its reason to exist is tracking across
        # outputs, and a catalogue with no scale factor cannot be placed in time
        @test gc.aexp ≈ 0.227623  rtol=1e-9
        @test gc.redshift ≈ 1/0.227623 - 1  rtol=1e-9
        @test gc.output == 33
        @test gc.info.scale.kpc > 0          # …and the unit machinery comes with it
        @test size(gc.GroupMassType) == (3, 6)
        @test gc.Group_R_Crit200 ≈ Float32[100, 200, 300]

        # and the two spellings agree
        gc2 = getgroups(groupinfo(dir, 33; verbose=false); verbose=false)
        @test gc2.n == gc.n
        @test gc2.Group_R_Crit200 == gc.Group_R_Crit200

        rm(dir; recursive=true, force=true)
    end

    # Off-axis camera-frame velocities with weighting=:sph used to fail ("not a column of this
    # object"): the :sph branch only knew getvar quantities, while :vlos/:σlos are built from the
    # camera. With every particle moving the same way, the map must be that one velocity's
    # line-of-sight part wherever there is mass, and the dispersion zero.
    @testset "off-axis :vlos / :σlos with weighting=:sph" begin
        info = _zoom_info(boxlen=1.0)
        rng  = Random.MersenneTwister(5)
        n    = 500
        p = _zoom_particles(info; x=0.5 .+ 0.02 .* randn(rng, n), y=0.5 .+ 0.02 .* randn(rng, n),
                            z=0.5 .+ 0.02 .* randn(rng, n), vx=fill(3.0, n), vy=fill(-2.0, n),
                            vz=fill(7.0, n), mass=fill(1.0, n))
        p.data = IndexedTables.transform(p.data, :subfind_hsml => fill(0.01, n))
        v = (inclination=30, azimuth=20, center=[0.5, 0.5, 0.5], fov=0.1, fov_unit=:standard,
             res=100, verbose=false, show_progress=false)
        for w in (:mass, :sph)
            m  = projection(p, :vlos; weighting=w, v...)
            sd = projection(p, :sd;   weighting=w, v...).maps[:sd]
            expected = -sum([3.0, -2.0, 7.0] .* m.los)               # receding counts positive
            vals = m.maps[:vlos][sd .> 0]
            @test !isempty(vals) && all(isapprox.(vals, expected; atol=1e-8))
        end
        σ = filter(isfinite, projection(p, :σlos; weighting=:sph, v...).maps[:σlos])
        @test !isempty(σ) && maximum(σ) < 1e-6
    end


    # ==========================================================================
    # Found in a real AREPO zoom analysis (November 2026)
    # ==========================================================================
    @testset ":stars and :dm follow the code's own family numbers" begin
        info = _zoom_info(); info.simcode = "FAMTOY"
        Mera._FAMILY_CODES["FAMTOY"] = (stars=[4], dm=[1, 2, 3])   # a cosmological AREPO zoom
        try
            fam = [1, 2, 3, 4, 4, 0]
            n = length(fam)
            p = _zoom_particles(info; x=fill(50.0, n), y=fill(50.0, n), z=fill(50.0, n),
                                mass=[1.0, 2.0, 4.0, 8.0, 16.0, 32.0], family=fam)
            @test getparticlemask(p, :stars, verbose=false) == (fam .== 4)
            @test getparticlemask(p, :dm, verbose=false) == in.(fam, Ref([1, 2, 3]))
            @test_throws ArgumentError getparticlemask(p, :debris, verbose=false)   # RAMSES's family 4
            @test_throws ArgumentError getparticlemask(p, :tracer, verbose=false)   # family 0 is the gas here
            @test getparticlemask(p, :gas, verbose=false) == (fam .== 0)
            sd(pt) = sum(projection(p, :sd; parttypes=pt, res=4, verbose=false,
                                    show_progress=false).maps[:sd])
            @test sd([:stars]) / sd([:all]) ≈ 24 / 63
            @test sd([:dm]) / sd([:all]) ≈ 7 / 63
            @test sd([:stars, :dm]) / sd([:all]) ≈ 31 / 63                         # without the gas
            @test sd([:dm, :gas]) / sd([:all]) ≈ 39 / 63
            @test sd([:all, :dm]) == sd([:all])
            @test_throws ArgumentError sd([:stars, :bogus])
            # every way to name the quantity takes the choice
            stars = (parttypes=[:stars], res=4, verbose=false, show_progress=false)
            maps = [projection(p, :sd; stars...), projection(p, :sd, :standard; stars...), projection(p, [:sd]; stars...),
                    projection(p, [:sd], :standard; stars...), projection(p, [:sd], [:standard]; stars...)]
            @test all(m -> m.maps[:sd] == maps[1].maps[:sd], maps) && sum(maps[1].maps[:sd]) == sd([:stars])
        finally
            delete!(Mera._FAMILY_CODES, "FAMTOY")
        end
    end

    @testset "NaN stays NaN in stored columns and formation redshifts" begin
        info = _zoom_info()
        # a gas cell, a star and a wind particle loaded together: the gas columns are NaN on the
        # particle rows, and the wind has a negative formation scale factor
        p = _zoom_particles(info; x=fill(50.0, 3), y=fill(50.0, 3), z=fill(50.0, 3),
                            vx=ones(3), vy=zeros(3), vz=zeros(3), mass=ones(3),
                            rho=[1.0, NaN, NaN], aform=[NaN, 0.5, -0.01])
        @test isnan(getvar(p, :rho)[2])                  # not a density of 0
        zf = getvar(p, :zform)
        @test zf[2] ≈ 1.0 && isnan(zf[3])                # the wind has no formation redshift
        @test getvar(p, :vr_sphere; center=[:bc]) == zeros(3)   # r = 0 still gives 0
        @test eltype(getvar(p, :id)) <: Integer          # labels keep their type
    end

    @testset "integer :family stays integer" begin
        p = _zoom_particles(_zoom_info(); x=fill(50.0, 2), y=fill(50.0, 2), z=fill(50.0, 2),
                            mass=ones(2), family=[1, 4])
        @test getvar(p, :family) == [1, 4] && eltype(getvar(p, :family)) <: Integer
    end

    @testset ":sph: a zero SubfindHsml falls back to the neighbours" begin
        # SUBFIND leaves 0 for the particles it did not reach (the low-resolution DM of a zoom);
        # they used to get a one-pixel kernel
        rng = MersenneTwister(1); n = 200
        x, y, z = rand(rng, n), rand(rng, n), rand(rng, n)
        hs = vcat(fill(0.05, 100), zeros(100))
        get = k -> (x=x, y=y, z=z, subfind_hsml=hs)[k]
        px = 1e-3
        h = Mera._sph_smoothing_lengths((:x, :y, :z, :subfind_hsml), get, px)
        @test h[1:100] == fill(0.05, 100)
        @test h[101:end] ≈ Mera._neighbour_lengths(get, px)[101:end]
        @test all(h[101:end] .> px)
    end

    @testset "a small window does not allocate a grid over the whole box" begin
        # 4 code lengths in a box of 1e5, at 0.1 per pixel: the old code built a 1e6 × 1e6 grid
        info = _zoom_info(; boxlen=1.0e5)
        rng = MersenneTwister(2); n = 50
        p = _zoom_particles(info; x=5e4 .+ rand(rng, n), y=5e4 .+ rand(rng, n),
                            z=5e4 .+ rand(rng, n), mass=ones(n))
        w = [-2e-5, 2e-5]
        m = projection(p, :sd; pxsize=[0.1, :standard], xrange=w, yrange=w, zrange=w,
                       center=[:bc], range_unit=:standard, verbose=false, show_progress=false)
        @test all(size(m.maps[:sd]) .< 100)
        @test sum(m.maps[:sd]) > 0
        @test_throws ArgumentError projection(p, :sd; pxsize=[0.0, :standard], verbose=false,
                                              show_progress=false)
    end

    @testset "a range in code units with range_unit=:standard warns" begin
        info = _zoom_info()
        @test_logs (:warn, r"BOX FRACTIONS") match_mode=:any Mera.prepranges(info, :standard,
            false, [-5.5, 5.5], [missing, missing], [missing, missing], [0.5, 0.5, 0.5])
        @test_logs min_level=Base.CoreLogging.Warn Mera.prepranges(info, :standard,
            false, [-0.1, 0.1], [missing, missing], [missing, missing], [0.5, 0.5, 0.5])
    end

    @testset "metallicity has no physical unit; pdf and phase take verbose" begin
        @test_throws ArgumentError Mera._check_unit_dimension(:metallicity, :Msol)
        @test Mera._check_unit_dimension(:metallicity, :standard) === nothing
        p = _zoom_particles(_zoom_info(); x=collect(10.0:10.0:50.0), y=fill(50.0, 5),
                            z=fill(50.0, 5), mass=collect(1.0:5.0))
        @test length(pdf(p, :mass; verbose=false).pdf) > 0
        @test size(phase(p, :x, :mass; nbins=(4, 4), verbose=false).H) == (4, 4)
    end


    @testset "a stored :sfr reads in :Msol_yr; a missing :coolrate says why" begin
        info = _zoom_info()
        p = _zoom_particles(info; x=fill(50.0, 2), y=fill(50.0, 2), z=fill(50.0, 2),
                            mass=ones(2), rho=ones(2), u=ones(2), sfr=[0.0, 2.5])
        @test getvar(p, :sfr, :Msol_yr) == [0.0, 2.5]     # stored in M⊙/yr already
        msg(e) = sprint(showerror, e)
        info.particles_variable_list = [:rho, :u, :coolrate]  # the snapshot has it: reload
        e = try; getvar(p, :t_cool); nothing; catch err; err; end
        @test e isa ArgumentError && occursin("Reload", msg(e))
        info.particles_variable_list = [:rho, :u]             # it does not: reloading cannot help
        e = try; getvar(p, :t_cool); nothing; catch err; err; end
        @test e isa ArgumentError && occursin("does not store it", msg(e))
    end

end
