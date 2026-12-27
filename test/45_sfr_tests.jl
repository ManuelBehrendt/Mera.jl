# 45_sfr_tests.jl  --  sfr / sfr_snapshot (star-formation history & current SFR)
# ==============================================================================
# The binning kernel is a pure array op → tested data-free. The public sfr is then
# checked for RAMSES-version robustness on real data: a non-cosmological run whose
# star birth times are NEGATIVE (so the old `birth > 0` test dropped every star),
# and a cosmological run (formation time must be the physical cosmic time, not the
# raw super-conformal birth). Conservation: ∫ SFR dt == total stellar mass formed.

@testset verbose=true "sfr / sfr_snapshot" begin

    @testset "_sfr_history binning kernel (data-free)" begin
        # masses [M⊙] at formation times [Myr]; 10-Myr bins over [0,20]
        t, s = Mera._sfr_history([5.0, 15.0, 15.0], [1e6, 1e6, 2e6], 0.0, 20.0, 10.0, :none, :left)
        @test t == [0.0, 10.0]
        @test isapprox(s[1], 1e6/1e6/10)              # bin [0,10): 0.1 M⊙/yr
        @test isapprox(s[2], 3e6/1e6/10)              # bin [10,20): 0.3 M⊙/yr
        @test isapprox(sum(s) * 10 * 1e6, 4e6)        # ∫SFR dt = total mass
        # NEGATIVE formation times (offset time origin) bin just fine
        tn, sn = Mera._sfr_history([-15.0, -5.0], [2e6, 2e6], -20.0, 0.0, 10.0, :none, :left)
        @test length(sn) == 2 && all(>(0.0), sn)
        @test isapprox(sum(sn) * 10 * 1e6, 4e6)
        # REGRESSION: a span that is not a whole number of bins must not lose its remainder.
        # `t0:tbinsize:t1` stopped at or before t1, dropping the youngest stars; with 50 Myr
        # bins on a 444 Myr history that was 11.6 % of the mass. The integral must therefore be
        # independent of the bin width.
        tf = [1.0, 100.0, 200.0, 300.0, 440.0]          # span 439, divisible by none of the widths
        mf = [1e6, 2e6, 3e6, 4e6, 5e6]
        for bw in (2.0, 5.0, 10.0, 20.0, 50.0, 100.0)
            _, sb = Mera._sfr_history(tf, mf, minimum(tf), maximum(tf), bw, :none, :left)
            @test isapprox(sum(sb) * bw * 1e6, sum(mf); rtol=1e-9)   # nothing dropped, any width
        end

        # stars at the end of the range count, also when a bin ends exactly there: all stars of the
        # last time step share that birth time
        tl = [0.0, 10.0, 20.0, 30.0, 30.0, 30.0]; ml = fill(1e6, 6)
        for bw in (30.0, 15.0, 10.0, 7.0, 30.0 / 7), side in (:left, :right)
            _, sb = Mera._sfr_history(tl, ml, minimum(tl), maximum(tl), bw, :none, side)
            @test isapprox(sum(sb) * bw * 1e6, sum(ml); rtol=1e-9)
        end
        t, s = Mera._sfr_history([5.0, 5.0], [1e6, 1e6], 5.0, 5.0, 10.0, :none, :left)     # one burst: one bin
        @test t == [5.0] && isapprox(s[1], 2e6/1e6/10)

        # degenerate ranges → empty
        @test Mera._sfr_history(Float64[], Float64[], 0.0, 0.0, 10.0, :none, :left) == (Float64[], Float64[])
        @test Mera._sfr_history([1.0], [1.0], 5.0, 5.0, 1.0, :none, :left) == (Float64[], Float64[])
    end

    # RAMSES takes eta_sn of a star's mass when the star gets t_sne old, or at its birth if f_w > 0.
    # Eight stars of 1 (or, after that, 0.8) mass units, in a run that is 100 Myr old
    @testset "which stars have lost mass (data-free)" begin
        info = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"), verbose=false)
        parts = getparticles(info, verbose=false, show_progress=false)
        info = parts.info
        ages = [1.0, 7.0, 12.0, 60.0, 99.0, 103.0, 107.0, 300.0]              # the last three existed at the start
        info.time = 100 / info.scale.Myr
        info.part_info.eta_sn = 0.2
        birth = zeros(length(parts.data)); birth[1:8] = info.time .- ages ./ info.scale.Myr
        mass = ones(length(parts.data))
        parts.data = Mera.IndexedTables.transform(parts.data, :birth => birth, :mass => mass)
        settings(; kw...) = (info.namelist_content = Dict{Any,Any}("&FEEDBACK_PARAMS" => Dict{Any,Any}(string(k) => v for (k, v) in pairs(kw))))
        one = info.scale.Msol
        # the ages of the stars whose mass is scaled by 1/(1-0.2)
        scaled(; kw...) = ages[(x -> x > 1.1).(Mera._sn_correct_mass!(parts, mass, :mass, 0.2, Mera._sfr_sn_delay(info, get(kw, :t_sn_delay, :auto))))[1:8]]
        total(; kw...) = sfr_snapshot(parts; kw...).stellar_mass_Msol / one
        settings()                                                          # RAMSES's default, 10 Myr
        @test scaled() == [12.0, 60.0, 99.0, 103.0, 107.0]
        @test total() ≈ 3 + 5 / 0.8
        settings(t_sne="5. !10. !Myr")
        @test scaled() == [7.0, 12.0, 60.0, 99.0, 103.0]
        settings(T_SNE="5d0")                                               # a namelist knows no upper case
        @test scaled() == [7.0, 12.0, 60.0, 99.0, 103.0]
        settings(f_w="1.")                                                  # mass loading: at birth
        @test scaled() == [1.0, 7.0, 12.0, 60.0, 99.0]
        @test scaled(t_sn_delay=50) == [60.0, 99.0, 103.0, 107.0]           # a number wins
        settings()
        # the unit of the windows changes nothing, and the history holds the same mass
        a, b = sfr_snapshot(parts; windows=[10, 100]), sfr_snapshot(parts; windows=[0.01, 0.1], time_unit=:Gyr)
        @test a.sfr ≈ b.sfr && a.stellar_mass_Msol ≈ b.stellar_mass_Msol
        @test a.sfr ≈ [2, 2 + 3 / 0.8] .* one ./ [1e7, 1e8]
        _, history = sfr(parts; tbinsize=10)
        @test sum(history) * 1e7 ≈ a.stellar_mass_Msol
        @test_throws ArgumentError sfr(parts; t_sn_delay=:never)

        # getinfo keeps the settings of the run, the time in code units
        run = mktempdir(); out = joinpath(run, "output_00002")
        cp(joinpath(pkgdir(Mera), "assets", "mini_ramses", "output_00002"), out)
        namelist = joinpath(out, "namelist.txt"); chmod(namelist, 0o644)
        open(io -> println(io, "&FEEDBACK_PARAMS\neta_sn=0.1 ! comment\nt_sne=5.\nf_w=2\n/"), namelist, "a")
        i = getinfo(2, run, verbose=false)
        @test i.part_info.eta_sn == 0.1 && i.part_info.f_w == 2 && i.part_info.age_sn * i.scale.Myr ≈ 5
        @test getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"), verbose=false).part_info.age_sn * i.scale.Myr ≈ 10
    end

    # AREPO and GADGET store the scale factor at which a star formed, `:aform`, negative for wind
    @testset "formation as a scale factor (data-free)" begin
        info  = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"), verbose=false)
        parts = getparticles(info, verbose=false, show_progress=false)
        info, n = parts.info, length(parts.data)
        @test Mera._has_formation_times(parts)                              # RAMSES's :birth
        parts.data = Mera.IndexedTables.select(parts.data, Mera.IndexedTables.Not(:birth))
        @test !Mera._has_formation_times(parts)

        aform = zeros(n); aform[1:4] = [0.4999, 0.495, 0.2, -0.3]
        parts.data = Mera.IndexedTables.transform(parts.data, :aform => aform, :mass => ones(n), :family => fill(4, n))
        @test !Mera._has_formation_times(parts)                             # no scale factor without cosmology
        info.H0, info.omega_m, info.omega_l, info.omega_k, info.aexp = 70.0, 0.3, 0.7, 0.0, 0.5
        @test Mera._has_formation_times(parts)
        ages = age_from_aform(info, aform[1:3]; unit=:Myr)
        @test ages[1] < 10 < ages[2] < 100 < ages[3]
        now = sfr_snapshot(parts; windows=[10.0, 100.0])
        @test now.n_stars == 3 && now.sfr ≈ [1, 2] .* info.scale.Msol ./ [1e7, 1e8]
        census = Mera._quicklook_budget(1.0, parts)
        @test (census.sfr10, census.sfr100) == (now.sfr[1], now.sfr[2])
        t, s = sfr(parts; tbinsize=100.0)
        @test sum(s) * 1e8 ≈ 3 * info.scale.Msol
        @test t[1] ≈ cosmology(info).age_Gyr * 1000 - ages[3]
    end

    if !DATA_AVAILABLE
        @warn "Skipping data-backed sfr tests - simulation data not available"
        @test_skip "Simulation data not available"
    else
        @testset "non-cosmological run with NEGATIVE birth times (spiral_ugrid)" begin
            d = DATASETS[:spiral_ugrid]
            p = getparticles(getinfo(d.output, d.path, verbose=false), verbose=false, show_progress=false)
            b = getvar(p, :birth); star = b .!= 0.0
            @test count(star) > 0 && count(b .> 0.0) == 0      # regression: all stars have birth < 0
            mfield = Mera._sfr_mass_field(p, :auto)
            mst = getvar(p, mfield, :Msol)[star]
            ft  = getvar(p, :birth, :Myr)
            tb  = 50.0
            t, s = sfr(p; trange=[minimum(ft[star]), maximum(ft[star]) + 2tb], tbinsize=tb, eta_sn=0)
            @test !isempty(s) && any(>(0.0), s)                # stars ARE counted (was empty before the fix)
            @test all(>=(0.0), s) && length(t) == length(s)
            @test isapprox(sum(s) * tb * 1e6, sum(mst); rtol=1e-6)   # ∫SFR dt = total initial stellar mass
            # masking to half the stars halves the integrated mass
            half = star .& (axes(b,1) .<= length(b) ÷ 2)
            th, sh = sfr(p; mask=half, trange=[minimum(ft[star]), maximum(ft[star]) + 2tb], tbinsize=tb, eta_sn=0)
            @test isapprox(sum(sh) * tb * 1e6, sum(getvar(p, mfield, :Msol)[half]); rtol=1e-6)
        end

        @testset "cosmological run: physical formation time (yt_cosmo)" begin
            d = DATASETS[:yt_cosmo]
            if isdir(d.path)
                p = getparticles(getinfo(d.output, d.path, verbose=false), verbose=false, show_progress=false)
                @test iscosmological(p.info)
                star = getvar(p, :birth) .!= 0.0
                @test count(star) > 0
                mfield = Mera._sfr_mass_field(p, :auto)
                ft = getvar(p, :formation_time, :Myr)
                tb = 200.0
                t, s = sfr(p; trange=[minimum(ft[star]), maximum(ft[star]) + 2tb], tbinsize=tb)
                @test !isempty(s) && any(>(0.0), s)
                @test first(t) > 0.0                            # PHYSICAL cosmic time (not the negative conformal birth)
                @test isapprox(sum(s) * tb * 1e6, sum(getvar(p, mfield, :Msol)[star]); rtol=1e-6)
                # snapshot SFR is cosmology-correct too (uses :age via the Friedmann table)
                snap = sfr_snapshot(p)
                @test snap.n_stars == count(star) && all(>=(0.0), snap.sfr) && snap.oldest_age > 0.0
            else
                @test_skip "yt_cosmo dataset not available"
            end
        end

        @testset "SN mass-loss correction (eta_sn) + depletion_time" begin
            d = DATASETS[:spiral_clumps]
            info = getinfo(d.output, d.path, verbose=false)
            p = getparticles(info, verbose=false, show_progress=false)
            star = getvar(p, :birth) .!= 0.0; ft = getvar(p, :birth, :Myr)
            tb = 50.0; tr = [minimum(ft[star]), maximum(ft[star]) + 2tb]

            # Star formation makes stars of a multiple of one mass, so the rebuilt masses of all stars
            # formed in the run are multiples again. The stars of the initial conditions have one of two
            # masses: those that got 10 Myr old in the run have lost a part of it, the older ones have not.
            stored, rebuilt = getvar(p, :mass, :Msol), Mera._sn_correct_mass!(p, getvar(p, :mass, :Msol), :mass, 0.2, 10.0)
            formed = star .& (ft .> 0)
            unit = minimum(rebuilt[formed])
            @test all(m -> isapprox(m / unit, round(m / unit); rtol=1e-6), rebuilt[formed])
            initial = star .& .!formed; old = star .& (ft .< -10)
            @test count(old) == 5195 && rebuilt[old] == stored[old]
            @test count(initial .& (rebuilt .> stored)) == 5
            @test length(unique(round.(rebuilt[initial]; sigdigits=5))) == 2 && length(unique(round.(stored[initial]; sigdigits=5))) == 3
            # eta_sn forces the :mass fallback (so the reconstruction actually applies) and must RAISE
            # the SFR of stars older than t_sn_delay by exactly 1/(1-eta_sn); younger stars unchanged.
            t0, s0 = sfr(p; mass=:mass, trange=tr, tbinsize=tb, eta_sn=0)
            t2, s2 = sfr(p; mass=:mass, eta_sn=0.25, t_sn_delay=5.0, trange=tr, tbinsize=tb)
            @test all(s2 .>= s0 .- 1e-9)                       # never decreases
            @test sum(s2) > sum(s0)                            # old stars get rescaled up
            @test sum(s2) <= sum(s0)/(1-0.25) + 1e-6           # at most the full 1/(1-η) factor
            @test_throws ErrorException sfr(p; mass=:mass, eta_sn=1.5)   # invalid η
            # eta_sn=0 is a no-op (backward compatible)
            tz, sz = sfr(p; mass=:mass, eta_sn=0.0, trange=tr, tbinsize=tb)
            @test sz == s0

            # `:auto` (the default) takes the fraction the run itself recorded, so the
            # correction is applied without the caller having to look it up. spiral_clumps's
            # namelist carries eta_sn=0.2; asking for it explicitly must give the same answer,
            # and eta_sn=0 must reproduce the uncorrected baseline exactly.
            eta_run = info.part_info.eta_sn
            @test eta_run == 0.2
            ta, sa = sfr(p; mass=:mass, trange=tr, tbinsize=tb)                    # :auto
            te, se = sfr(p; mass=:mass, trange=tr, tbinsize=tb, eta_sn=eta_run)
            @test sa == se                                                          # auto == explicit
            @test sum(sa) > sum(s0)                                                 # and it is applied
            snap_a = sfr_snapshot(p; mass=:mass)
            @test snap_a.eta_sn == eta_run                                          # provenance reported
            @test sfr_snapshot(p; mass=:mass, eta_sn=0).eta_sn == 0
            # the shortest window is younger than t_sn_delay, so it must NOT move
            @test snap_a.sfr[1] == sfr_snapshot(p; mass=:mass, eta_sn=0).sfr[1]
            @test snap_a.sfr_mean > sfr_snapshot(p; mass=:mass, eta_sn=0).sfr_mean

            # depletion_time on the matching hydro region
            gas = gethydro(info, verbose=false, show_progress=false)
            dt = depletion_time(gas, 1.0)
            @test dt.M_gas_Msol > 0 && dt.t_depl_Gyr > 0 && isfinite(dt.t_ff_mw_Myr) && dt.t_ff_mw_Myr > 0
            @test isapprox(dt.t_depl_Gyr, dt.M_gas_Msol / 1.0 / 1e9; rtol=1e-10)   # M/SFR in Gyr
            @test 0.0 < dt.eps_ff < 1.0e3                      # SFE/t_ff dimensionless, sane magnitude
            # SFR scaling: doubling SFR halves the depletion time
            @test isapprox(depletion_time(gas, 2.0).t_depl_Gyr, dt.t_depl_Gyr/2; rtol=1e-10)
        end
    end
end
