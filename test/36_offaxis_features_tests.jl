# 36_offaxis_features_tests.jl  --  Off-axis / LOS feature additions
# ==============================================================================
# Covers the post-review feature set built on the off-axis core:
#   slice (off-axis cutting plane; alias offaxis_slice), profile / phase.
# Each test is an analytic oracle or a conservation/identity check.
# Required datasets: :spiral_clumps (AMR) and :spiral_ugrid (uniform).

# Data-free profile/phase unit tests (pure-function kernels — run even without simulation data):
# binning input-validation guards and weighted-statistic oracles against hand-computed values.
using JLD2            # used below; do not rely on another test file importing it
using LinearAlgebra   # cross/dot/norm in the camera-basis tests
using Random          # a fixed stream of random spin axes
using Statistics      # mean, in the equal-count bin tests

# the mode metadata a projection records for one variable (field name is internal)
maps_mode_of(m, v) = m.maps_mode[v]

@testset "profile: binning guards + weighted-stat oracles (data-free)" begin
    # --- binning input validation (silent-mis-bin guards) ---
    @test_throws ArgumentError Mera._edges_by_step(10.0, 1.0, 1.0)               # reversed range (binsize)
    @test_throws ArgumentError Mera._edges_by_step(5.0, 5.0, 1.0)                # degenerate lo == hi
    @test_throws ArgumentError Mera._bin_edges([1.,2,3], (10.,1.), :linear, 5)   # reversed (count path)
    @test_throws ArgumentError Mera._bin_edges([1.,2,3], (5.,5.),  :linear, 5)   # lo == hi (count path)
    @test_throws ArgumentError Mera._bin_edges([1.,2,3], (1.,Inf), :linear, 5)   # non-finite explicit range
    @test_throws ArgumentError Mera._resolve_binsize(-1.0, nothing, :r, :standard, :linear)  # negative binsize
    # non-finite DATA is dropped (not a crash) on the auto-range path
    e = Mera._bin_edges([1.0, NaN, 3.0, Inf], nothing, :linear, 4)
    @test length(e) == 5 && first(e) ≈ 1.0 && last(e) ≈ 3.0

    # --- weighted-statistic oracle: two bins [0,1),[1,2], hand-computed ---
    x = [0.5, 0.5, 1.5, 1.5]; w = [1.0, 3.0, 2.0, 2.0]; y = [10.0, 20.0, 5.0, 15.0]
    r = Mera._profile1d(x, w, y, 2, (0.0, 2.0), :linear, [0.5]; edges=[0.0, 1.0, 2.0])
    @test r.mean[1]   ≈ 17.5 && r.mean[2]   ≈ 10.0   # Σ(w·y)/Σw  = (10+60)/4 , (10+30)/4
    @test r.median[1] ≈ 20.0 && r.median[2] ≈ 5.0    # weighted lower-convention median
    @test r.count[1]  == 2   && r.count[2]  == 2
    @test r.sum[1]    ≈ 4.0  && r.sum[2]    ≈ 4.0     # Σ weight per bin
    @test r.quantiles[1,1] ≈ r.median[1]             # the q=0.5 column equals the median
end

if !DATA_AVAILABLE
    @warn "Skipping off-axis feature tests - simulation data not available"
    @test_skip "Simulation data not available"
    return
end

@testset verbose=true "Off-axis feature additions" begin
    dc = DATASETS[:spiral_clumps]; gas = gethydro(getinfo(dc.output, dc.path, verbose=false), verbose=false, show_progress=false)
    du = DATASETS[:spiral_ugrid];  ug  = gethydro(getinfo(du.output, du.path, verbose=false), verbose=false, show_progress=false)
    mtot = sum(getvar(gas, :mass))

    @testset "savemap/loadmap round-trips a projection result" begin
        p = projection(gas, [:sd, :vx], verbose=false, show_progress=false)
        fn = tempname() * ".jld2"
        @test savemap(p, fn, verbose=false) == fn
        p2 = loadmap(fn, verbose=false)
        @test p2 isa Mera.DataMapsType
        @test collect(keys(p2.maps)) == collect(keys(p.maps))
        @test p2.maps[:sd] == p.maps[:sd] && p2.maps[:vx] == p.maps[:vx]
        @test p2.maps_unit == p.maps_unit && p2.extent == p.extent && p2.pixsize == p.pixsize
        @test provenance(p2).output == provenance(p).output         # info (provenance) survives
        rm(fn, force=true)
        # extension auto-added; wrong-type file rejected
        fn3 = tempname()
        @test endswith(savemap(p, fn3, verbose=false), ".jld2")
        rm(fn3 * ".jld2", force=true)
        bad = tempname() * ".jld2"; Mera.JLD2.jldsave(bad; meramap = [1,2,3])
        @test_throws ErrorException loadmap(bad, verbose=false)
        rm(bad, force=true)
    end

    @testset "slice (off-axis) fills the plane (nearest-cell)" begin
        # an off-axis view keyword routes slice() to the camera-plane cutting plane …
        sl = slice(gas, :rho, :nH; direction=:edgeon, center=[:bc], pxsize=[0.5,:kpc],
                   xrange=[-15,15], yrange=[-15,15], range_unit=:kpc, verbose=false)
        @test count(!isnan, sl.map) == length(sl.map)                  # every plane pixel sampled
        @test maximum(filter(!isnan, sl.map)) > 0 && length(sl.los) == 3
        # … and the explicit `offaxis_slice` name is the exact same call (no deprecation)
        sl2 = offaxis_slice(gas, :rho, :nH; direction=:edgeon, center=[:bc], pxsize=[0.5,:kpc],
                            xrange=[-15,15], yrange=[-15,15], range_unit=:kpc, verbose=false)
        @test isequal(sl.map, sl2.map)
        # axis-aligned keywords instead → slice() returns the covering-grid cut (CoveringGridResult)
        sa = slice(gas, :rho, :nH; slice_axis=:z, slice_pos=0.5, lmax=7, verbose=false)
        @test ndims(sa[:rho]) == 2
        # multi-variable off-axis is rejected with a clear message
        @test_throws ArgumentError slice(gas, [:rho,:T], [:nH,:K]; inclination=30, verbose=false)
        # uniform grid, windowed inside the box: fully gap-free across resolutions & views
        for px in ([0.5,:kpc],[0.2,:kpc]), dir in (:faceon,:edgeon)
            slu = slice(ug, :rho, :nH; direction=dir, center=[:bc],
                     xrange=[-12,12], yrange=[-12,12], range_unit=:kpc, pxsize=px, verbose=false)
            @test count(isnan, slu.map) == 0
        end
        # regression (projection.jl depth-slab rotation factor): a TILTED slice must have NO
        # interior holes. Before the fix the slab test |z_cam| ≤ 0.5·csize dropped cells the plane
        # actually crossed on tilted views, leaving scattered interior NaNs.
        for (inc,az) in ((45,30),(60,40))
            slt = slice(gas, :rho, :nH; inclination=inc, azimuth=az, center=[:bc],
                     xrange=[-10,10], yrange=[-10,10], range_unit=:kpc, pxsize=[0.1,:kpc], verbose=false)
            m = slt.map; nx,ny = size(m); interior_holes = 0
            for i in 2:nx-1, j in 2:ny-1
                (isnan(m[i,j]) && !isnan(m[i-1,j]) && !isnan(m[i+1,j]) &&
                 !isnan(m[i,j-1]) && !isnan(m[i,j+1])) && (interior_holes += 1)
            end
            @test interior_holes == 0
        end
    end

    @testset "profile: conservation + per-bin statistics" begin
        # weight profile (no yvar) → summed weight conserves the total mass
        pr = profile(gas, :r_cylinder; weight=:mass, nbins=40, center=[:bc], range_unit=:kpc, xunit=:kpc)
        @test isapprox(sum(pr.sum), mtot; rtol=1e-12)
        # yvar profile → per-bin weighted statistics, with the right ordering and shape
        pt = profile(gas, :r_cylinder, :T; weight=:mass, unit=:K, nbins=30, center=[:bc],
                     range_unit=:kpc, xunit=:kpc, quantiles=[0.16,0.5,0.84])
        pop = pt.count .> 0                                            # populated bins
        @test all(isfinite, pt.mean[pop]) && all(pt.std[pop] .>= 0)
        @test size(pt.quantiles) == (30, 3) && pt.qlevels == [0.16,0.5,0.84]
        @test all(pt.min[pop] .<= pt.median[pop] .<= pt.max[pop])      # extrema bracket the median
        @test all(pt.quantiles[pop,1] .<= pt.quantiles[pop,3])         # q16 ≤ q84
        @test all(pt.min[pop] .<= pt.mean[pop] .<= pt.max[pop])        # mean within range
        # :none weighting = equal cells (the count-weighted mean)
        pn = profile(gas, :r_cylinder, :T; weight=:none, nbins=10, center=[:bc], range_unit=:kpc, xunit=:kpc)
        @test all(isfinite, pn.mean[pn.count .> 0])
    end

    @testset "profile: the unit of the summed weight" begin
        kw = (center=[:bc], xunit=:kpc, nbins=10, geometry=:spherical, cumulative=:forward)
        Msol = gas.info.scale.Msol
        code = profile(gas, :r_sphere; kw...)
        @test code.weight_unit === :standard
        # without a yvar the sum is the result, so `unit` is its unit, as weight_unit always is
        for p in (profile(gas, :r_sphere; unit=:Msol, kw...), profile(gas, :r_sphere; weight_unit=:Msol, kw...))
            @test p.weight_unit === :Msol
            @test p.sum ≈ code.sum .* Msol && p.cumsum ≈ code.cumsum .* Msol && p.density ≈ code.density .* Msol
        end
        # with a yvar, `unit` belongs to it and leaves the sum alone
        t = profile(gas, :r_sphere, :T; unit=:K, kw...)
        @test t.weight_unit === :standard && t.sum ≈ code.sum
        t2 = profile(gas, :r_sphere, [:T]; unit=:K, weight_unit=:Msol, kw...)
        @test t2.weight_unit === :Msol && t2.sum ≈ code.sum .* Msol
        @test t2.fields.T.mean ≈ t.mean nans=true
        @test profile(gas, :r_sphere; weight=:none, unit=:Msol, kw...).weight_unit === :count
        @test profile(gas, :r_sphere; weight=getvar(gas, :mass), kw...).weight_unit === :unknown
        # no unit of a mass, meant for the axis: the sum stays as it is, and Mera says so once
        Mera.reset_hints()
        said = mktemp() do path, io
            p = redirect_stdout(() -> profile(gas, :rho; unit=:nH, nbins=10), io); flush(io)
            @test p.unit === p.weight_unit === :standard && p.sum == profile(gas, :rho; nbins=10).sum
            read(path, String)
        end
        @test occursin("xunit=:nH", said)
    end

    @testset "profile from a projected 2D map" begin
        m = projection(gas, :sd, :Msol_pc2; direction=:faceon, center=[:bc], range_unit=:kpc,
                       pxsize=[0.5,:kpc], binning=:overlap, verbose=false, show_progress=false)
        pR = profile(m, :sd; xvar=:r, xunit=:kpc, nbins=25)            # Σ(R) surface-brightness profile
        @test length(pR.x) == 25 && haskey(pR, :median) && pR.source == :map
        ok = isfinite.(pR.mean) .& (pR.count .> 0)
        @test pR.mean[findfirst(ok)] > pR.mean[findlast(ok)]          # centrally concentrated → declines
        # any map vs any map: bin one map by another
        pmm = profile(m, :sd; xvar=:sd, nbins=10)
        @test length(pmm.x) == 10
    end

    @testset "phase: conserves + colour-by-third-quantity" begin
        ph = phase(gas, :rho, :T; weight=:mass, nbins=(60,60), xscale=:log, yscale=:log)
        @test isapprox(sum(ph.H), mtot; rtol=1e-12)                    # phase diagram → total mass
        phc = phase(gas, :rho, :T, :vϕ_cylinder; weight=:mass, nbins=(40,40), xscale=:log, yscale=:log, cunit=:km_s)
        @test isapprox(sum(phc.H), mtot; rtol=1e-12) && any(isfinite, phc.mean)
    end

    @testset "phase: H is labelled — weight/weight_unit and the weight_unit rescale" begin
        kw = (nbins=(30,30), xscale=:log, yscale=:log)
        pc = phase(gas, :rho, :T; weight=:mass, kw...)                  # default = code units
        pm = phase(gas, :rho, :T; weight=:mass, weight_unit=:Msol, kw...)
        @test pc.weight === :mass && pc.weight_unit === :standard
        @test pm.weight === :mass && pm.weight_unit === :Msol
        # H really is summed in that unit — the ratio is exactly the scale factor, so a colour
        # bar can be labelled from .weight_unit instead of being assumed solar
        @test isapprox(sum(pm.H) / sum(pc.H), gas.info.scale.Msol; rtol=1e-10)
        @test isapprox(sum(pm.H), mtot * gas.info.scale.Msol; rtol=1e-12)
        # provenance for the non-getvar weights
        @test phase(gas, :rho, :T; weight=:none, kw...).weight_unit === :count
        @test isapprox(sum(phase(gas, :rho, :T; weight=:none, kw...).H), length(gas.data))
        wv = ones(length(gas.data))
        @test phase(gas, :rho, :T; weight=wv, kw...).weight_unit === :unknown
        # same contract in 3D
        p3 = Mera.profile3d(gas, :rho, :T, :r_cylinder; weight=:mass, weight_unit=:Msol,
                            nbins=(10,10,10), xscale=:log, yscale=:log)
        @test p3.weight === :mass && p3.weight_unit === :Msol
        @test isapprox(sum(p3.H), mtot * gas.info.scale.Msol; rtol=1e-10)
    end

    @testset "profile Tier-1: density / cumulative / statistic / sem / edges" begin
        kw = (weight=:mass, center=[:bc], range_unit=:kpc, xunit=:kpc)
        # shell-volume density: Σ(density·shell_volume) reconstructs the binned mass exactly
        pd = profile(gas, :r_sphere; nbins=40, geometry=:spherical, kw...)
        @test length(pd.density) == 40 && length(pd.shell_volume) == 40
        @test all(pd.shell_volume .> 0) && all(pd.density .>= 0)
        @test isapprox(sum(pd.density .* pd.shell_volume), sum(pd.sum); rtol=1e-12)
        @test isapprox(sum(pd.sum), mtot; rtol=1e-12)                  # full range → total mass
        # cumulative (enclosed mass): monotone, last bin = total
        pc = profile(gas, :r_sphere; nbins=40, cumulative=:forward, kw...)
        @test issorted(pc.cumsum) && pc.cumcount[end] == sum(pc.count)
        @test isapprox(pc.cumsum[end], sum(pc.sum); rtol=1e-12)
        pr = profile(gas, :r_sphere; nbins=40, cumulative=:reverse, kw...)
        @test isapprox(pr.cumsum[1], sum(pr.sum); rtol=1e-12) && issorted(pr.cumsum; rev=true)
        # custom statistic: a weight-agnostic callable reproduces the built-in max
        ps = profile(gas, :r_cylinder, :T; nbins=30, unit=:K, statistic=(y->maximum(y)), kw...)
        pop = ps.count .> 0
        @test all(ps.custom[pop] .≈ ps.max[pop])
        # standard error on the mean: sem = std/√neff, neff∈(0, count]
        @test all(ps.sem[pop] .≈ ps.std[pop] ./ sqrt.(ps.neff[pop]))
        @test all(0 .< ps.neff[pop] .<= ps.count[pop])
        # explicit custom edges override nbins/xrange/scale
        pe = profile(gas, :r_sphere; edges=[0.0,1.0,2.0,5.0,10.0], kw...)
        @test pe.edges == [0.0,1.0,2.0,5.0,10.0] && length(pe.sum) == 4
    end

    @testset "phase Tier-1: explicit xedges / yedges" begin
        xe = 10.0 .^ range(-30, -22, length=21); ye = 10.0 .^ range(1, 6, length=16)
        ph = phase(gas, :rho, :T; weight=:mass, xedges=xe, yedges=ye)
        @test size(ph.H) == (20, 15) && ph.xedges == xe && ph.yedges == ye
    end

    @testset "profile Tier-2: normalize + multiple y-fields" begin
        kw = (weight=:mass, center=[:bc], range_unit=:kpc, xunit=:kpc)
        # PDF normalization: fraction sums to 1, pdf integrates to 1
        pf = profile(gas, :r_sphere; nbins=40, normalize=:pdf, kw...)
        @test isapprox(sum(pf.fraction), 1.0; rtol=1e-12)
        @test isapprox(sum(pf.pdf .* diff(pf.edges)), 1.0; rtol=1e-12)
        # multiple y-fields in one pass == the single-field calls, on shared bins
        pm = profile(gas, :r_cylinder, [:T, :rho]; nbins=30, kw...)
        sT = profile(gas, :r_cylinder, :T;   nbins=30, kw...)
        sR = profile(gas, :r_cylinder, :rho; nbins=30, kw...)
        @test pm.yvars == [:T, :rho] && pm.x == sT.x
        @test all(isequal.(pm.fields[:T].mean, sT.mean)) && all(isequal.(pm.fields[:rho].std, sR.std))
        @test_throws ArgumentError profile(gas, :r_sphere; normalize=:bogus, kw...)
    end

    @testset "phase Tier-2: PDF normalization integrates to 1" begin
        ph = phase(gas, :rho, :T; weight=:mass, nbins=(50,50), xscale=:log, yscale=:log, normalize=:pdf)
        @test isapprox(sum(ph.fraction), 1.0; rtol=1e-12)
        @test isapprox(sum(ph.pdf .* (diff(ph.xedges) * diff(ph.yedges)')), 1.0; rtol=1e-10)
    end

    @testset "getparticlemask: select by type / family / tag" begin
        parts = getparticles(getinfo(du.output, du.path, verbose=false), verbose=false, show_progress=false)
        n = length(parts.data); fam = getvar(parts, :family)
        m_all = getparticlemask(parts, :all; verbose=false)
        @test length(m_all) == n && all(m_all)
        ms = getparticlemask(parts, :stars; verbose=false)               # family 2
        md = getparticlemask(parts, :dm;    verbose=false)               # family 1
        @test count(ms) == count(==(2), fam) && count(md) == count(==(1), fam)
        @test ms == .!md && (count(ms) + count(md) == n)                 # partition (this run has only fam 1,2)
        @test getparticlemask(parts, 2; verbose=false) == ms             # Int family code == :stars
        @test getparticlemask(parts, (family=2,); verbose=false) == ms   # NamedTuple == :stars
        # mask flows into profile: the stellar mass profile sums to the stellar mass only
        mstars = sum(getvar(parts, :mass)[ms])
        ps = profile(parts, :r_cylinder; weight=:mass, mask=ms, nbins=20, center=[:bc], range_unit=:kpc, xunit=:kpc)
        @test isapprox(sum(ps.sum), mstars; rtol=1e-10)
        @test isapprox(sum(ps.sum), sum(getvar(parts,:mass)) - sum(getvar(parts,:mass)[md]); rtol=1e-10)
        @test_throws ArgumentError getparticlemask(parts, :bogus; verbose=false)
    end

    @testset "phase Tier-3: cstat full statistic menu for cvar" begin
        kw = (weight=:mass, nbins=(40,40), xscale=:log, yscale=:log, cunit=:km_s)
        pm = phase(gas, :rho, :T, :vϕ_cylinder; kw...)                       # mean only (streaming)
        pf = phase(gas, :rho, :T, :vϕ_cylinder; cstat=:full, kw...)
        @test all(isequal.(pf.mean, pm.mean))                                # member path mean == streaming
        nz = pf.H .> 0
        @test all(pf.std[nz] .>= 0) && all(pf.min[nz] .<= pf.median[nz] .<= pf.max[nz])
        pc = phase(gas, :rho, :T, :vϕ_cylinder; cstat=(c->maximum(c)), kw...)
        @test all(isequal.(pc.custom[nz], pf.max[nz]))                       # custom callable == built-in max
        @test_throws ArgumentError phase(gas, :rho, :T, :vϕ_cylinder; cstat=:bogus, kw...)
    end

    @testset "profile3d: 3D weighted histogram marginalizes to phase" begin
        p3 = profile3d(gas, :rho, :T, :vz; weight=:mass, nbins=(20,20,8), xscale=:log, yscale=:log)
        @test size(p3.H) == (20,20,8) && isapprox(sum(p3.H), mtot; rtol=1e-12)   # conserves total mass
        # z auto-range covers all data ⇒ summing over z must equal the 2D phase on the same x/y edges
        ph = phase(gas, :rho, :T; weight=:mass, xedges=p3.xedges, yedges=p3.yedges)
        @test isapprox(dropdims(sum(p3.H, dims=3), dims=3), ph.H; rtol=1e-10)
        # colour-by-4th-field mean, and integer nbins → a cube
        p3c = profile3d(gas, :rho, :T, :vz, :vϕ_cylinder; weight=:mass, nbins=(15,15,6),
                        xscale=:log, yscale=:log, cunit=:km_s)
        @test all(isfinite, p3c.mean[p3c.H .> 0])
        @test size(profile3d(gas, :x, :y, :z; weight=:mass, nbins=12, range_unit=:kpc).H) == (12,12,12)
        # :pdf normalization integrates to 1 over the 3-D cell volumes
        pn = profile3d(gas, :rho, :T, :vz; weight=:mass, nbins=(15,15,6), xscale=:log, yscale=:log, normalize=:pdf)
        V = reshape(diff(pn.xedges),:,1,1) .* reshape(diff(pn.yedges),1,:,1) .* reshape(diff(pn.zedges),1,1,:)
        @test isapprox(sum(pn.pdf .* V), 1.0; rtol=1e-10)
    end

    @testset "profiletimeseries: stack a profile across snapshots" begin
        loadfn = out -> gethydro(getinfo(out, dc.path, verbose=false), verbose=false, show_progress=false)
        ts = profiletimeseries(loadfn, [dc.output, dc.output], :r_cylinder, :vϕ_cylinder;
                weight=:mass, unit=:km_s, nbins=25, xrange=(0,20), center=[:bc], range_unit=:kpc, xunit=:kpc)
        @test size(ts.M) == (25, 2) && length(ts.t) == 2 && length(ts.x) == 25
        @test ts.M[:,1] == ts.M[:,2] && ts.t[1] == ts.t[2]                   # same output twice ⇒ identical columns/time
        @test ts.field == :mean                                             # default field for a yvar profile
        # default field without yvar is :sum (a mass time-series)
        ts2 = profiletimeseries(loadfn, [dc.output], :r_cylinder; weight=:mass, nbins=10, xrange=(0,20),
                                center=[:bc], range_unit=:kpc, xunit=:kpc)
        @test ts2.field == :sum && size(ts2.M) == (10, 1)
    end

    @testset "center handling: non-mutating, unit-correct, faithful provenance" begin
        bl = gas.boxlen
        # the caller's center array must never be mutated in place (getvar reuses it across x/y/z)
        cc = [48.0, 50.0, 52.0]; before = copy(cc)
        projection(gas, :sd, :Msol_pc2; direction=:faceon, center=cc, range_unit=:kpc,
                   xrange=[-8,8], yrange=[-8,8], pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        @test cc == before
        # a physical center converts correctly regardless of length unit (kpc vs pc, same point)
        xk = getvar(gas, :x, :kpc, center=[48.0,50.0,52.0],          center_unit=:kpc)
        xp = getvar(gas, :x, :kpc, center=[48000.0,50000.0,52000.0], center_unit=:pc)
        @test xk ≈ xp
        @test Mera.center_in_standardnotation(gas.info, Any[48000.0,50000.0,52000.0], :pc) ≈
              Mera.center_in_standardnotation(gas.info, Any[48.0,50.0,52.0], :kpc)
        # m.center records the user's resolved centre — all three components, incl. the LOS axis
        c = collect(center_of_mass(gas, :kpc))
        m = projection(gas, :sd, :Msol_pc2; direction=:faceon, center=c, range_unit=:kpc,
                       xrange=[-10,10], yrange=[-10,10], pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        @test m.center ≈ c ./ bl
        mb = projection(gas, :sd, :Msol_pc2; direction=:faceon, center=[:bc], pxsize=[1.0,:kpc],
                        xrange=[-10,10], yrange=[-10,10], verbose=false, show_progress=false)
        @test mb.center ≈ [0.5, 0.5, 0.5]
        # data_center (cylindrical/spherical origin) is also unit-correct → fractional, :bc = 0.5
        dk = Mera.prepdatacenter(gas.info, [:bc], :kpc, [50.0,51.0,52.0],       :kpc)
        dp = Mera.prepdatacenter(gas.info, [:bc], :kpc, [50000.0,51000.0,52000.0], :pc)
        @test dk ≈ dp && dk ≈ Mera.center_in_standardnotation(gas.info, Any[50.0,51.0,52.0], :kpc)
        Adc = projection(gas, :vx, :km_s; direction=:z, center=[:bc], data_center=[50.0,50.0,50.0],
                         data_center_unit=:kpc, xrange=[-10,10], yrange=[-10,10], range_unit=:kpc,
                         pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        Bdc = projection(gas, :vx, :km_s; direction=:z, center=[:bc], data_center=[50000.0,50000.0,50000.0],
                         data_center_unit=:pc, xrange=[-10,10], yrange=[-10,10], range_unit=:kpc,
                         pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        @test Adc.maps[:vx] == Bdc.maps[:vx]                          # data_center unit-invariant
    end

    @testset "binning: :overlap is the default, converges to :exact, nmax is tunable" begin
        kw = (los=[0.3,0.2,1.0], center=[:bc], xrange=[-14,14], yrange=[-14,14],
              range_unit=:kpc, pxsize=[0.2,:kpc], verbose=false, show_progress=false)
        me = projection(gas, :sd, :Msol_pc2; binning=:exact,   kw...).maps[:sd]
        mo = projection(gas, :sd, :Msol_pc2; binning=:overlap, kw...).maps[:sd]
        md = projection(gas, :sd, :Msol_pc2;                   kw...).maps[:sd]   # no binning ⇒ default
        @test md == mo                                                # default off-axis binning is :overlap
        @test isapprox(sum(mo), sum(me); rtol=1e-9)                   # overlap conserves like exact
        @test sqrt(sum((mo .- me).^2) / sum(me.^2)) < 0.05            # overlap (nmax=64) ≈ analytic exact
        # nmax is a user knob: a low cap changes the deposit; both still conserve
        m6 = projection(gas, :sd, :Msol_pc2; binning=:overlap, nmax=6, kw...).maps[:sd]
        @test m6 != mo && isapprox(sum(m6), sum(mo); rtol=1e-9)
        @test projection(gas, :sd, :Msol_pc2; myargs=ArgumentsType(binning=:overlap, nmax=6), kw...).maps[:sd] == m6
    end

    # ----------------------------------------------------------------------------------------------
    # Regression tests for the audited bug fixes (P0/P1/P2). Each pins a confirmed defect so it
    # cannot silently return: stdlib-reducer dispatch, vector-yvar timeseries, zero-spread cubes,
    # cube/projection window parity, subregion conservation, NaN-safe quantiles, log guards, empty
    # masks, nmax floor, phase quantiles, and phase(map,…).
    # ----------------------------------------------------------------------------------------------
    @testset "regression: audited bug fixes" begin
        rckw = (center=[:bc], range_unit=:kpc, xunit=:kpc)

        @testset "P0-1 stdlib reducers as statistic=/cstat=" begin
            for f in (sum, maximum, minimum)        # stdlib reducers used to crash via applicable()
                ps = profile(gas, :r_cylinder, :rho; statistic=f,          nbins=15, rckw...)
                pw = profile(gas, :r_cylinder, :rho; statistic=(y->f(y)),  nbins=15, rckw...)
                ok = ps.count .> 0
                @test all(isapprox.(ps.custom[ok], pw.custom[ok]; rtol=1e-12))
            end
            # a genuine 2-arg (weighted) statistic still receives its weights
            pwm = profile(gas, :r_cylinder, :rho; statistic=((y,w)->sum(w.*y)/sum(w)), nbins=15, rckw...)
            ok = pwm.count .> 0
            @test all(isapprox.(pwm.custom[ok], pwm.mean[ok]; rtol=1e-10))
            # phase cstat with a stdlib reducer (Function path) must not crash
            ph = phase(gas, :rho, :T, :vx; cstat=maximum, nbins=(20,20))
            @test haskey(ph, :custom) && any(isfinite, ph.custom)
        end

        @testset "P0-2 profiletimeseries with a vector yvar" begin
            loadfn = out -> gethydro(getinfo(out, dc.path, verbose=false), verbose=false, show_progress=false)
            tv = profiletimeseries(loadfn, [dc.output], :r_cylinder, [:rho, :T];
                     field=(:T,:mean), weight=:mass, nbins=12, xrange=(0,20), rckw...)
            @test size(tv.M) == (12,1) && tv.field == (:T,:mean) && any(tv.M .> 0)
        end

        @testset "P1-1/P1-2 subregion conserves mass (off-axis & axis-:z)" begin
            sub  = subregion(gas, :cuboid, xrange=[-15,15], yrange=[-12,12], zrange=[-8,8], center=[:bc], range_unit=:kpc)
            Msub = sum(getvar(sub, :mass, :Msol))
            pzs  = projection(sub, :mass, :Msol; direction=:z, verbose=false, show_progress=false)
            @test abs(sum(pzs.maps[:mass]) - Msub)/Msub < 1e-3        # was ~0.5–1.2%
            for b in (:exact, :overlap)
                po = projection(sub, :mass, :Msol; los=[1.,1,1], binning=b, verbose=false, show_progress=false)
                @test abs(sum(po.maps[:mass]) - Msub)/Msub < 1e-3    # was ~0.4–0.9%
            end
        end

        @testset "P1-4 NaN in a bin does not poison the upper quantiles" begin
            @test Mera._wquantile([1.0, 2.0, 3.0, NaN], [1.0,1.0,1.0,1.0], 0.99) == 3.0
        end

        @testset "P1-5 log scale with a non-positive upper bound errors clearly" begin
            @test_throws ArgumentError Mera._bin_edges([1.0,2.0,3.0], (1.0,-1.0), :log, 4)
        end

        @testset "P1-6 slice (off-axis) with an all-excluding mask returns a map" begin
            me = falses(length(getvar(gas,:rho)))
            sl = slice(gas, :rho; los=[0.,0.,1.], mask=me, res=12, verbose=false)
            @test size(sl.map) == (12,12)
        end

        @testset "P1-7 binning=:overlap, nmax=0 is not an all-zero map" begin
            p0 = projection(gas, :sd, :Msol_pc2; los=[1.,1,1], binning=:overlap, nmax=0, verbose=false, show_progress=false)
            @test sum(p0.maps[:sd]) > 0
        end

        @testset "P2-2 phase emits per-bin quantiles (non-:mean cstat)" begin
            phq = phase(gas, :rho, :T, :vx; cstat=:full, nbins=(16,12), quantiles=[0.25,0.5,0.75])
            @test haskey(phq, :quantiles) && size(phq.quantiles) == (16,12,3) && phq.qlevels == [0.25,0.5,0.75]
        end

        @testset "phase(map,…) method" begin
            mp  = projection(gas, [:sd, :vlos], [:Msol_pc2, :km_s]; direction=:edgeon, center=[:bc],
                             res=64, verbose=false, show_progress=false)
            phm = phase(mp, :sd, :vlos; weight=:sd, nbins=(20,20))
            @test size(phm.H) == (20,20) && isfinite(sum(phm.H))
        end
    end

    @testset "getparticlemask: legacy (pversion=0) format" begin
        dl    = DATASETS[:manu_sf]
        partl = getparticles(getinfo(dl.output, dl.path, verbose=false), verbose=false, show_progress=false)
        bt = getvar(partl, :birth)
        ms = getparticlemask(partl, :stars; verbose=false)          # legacy stars: birth ≠ 0
        md = getparticlemask(partl, :dm;    verbose=false)          # legacy dm:    birth == 0
        @test count(ms) == count(!=(0), bt) && count(md) == count(==(0), bt)
        @test ms == .!md
        @test_throws ArgumentError getparticlemask(partl, :clouds; verbose=false)   # no families on legacy
        @test_throws ArgumentError getparticlemask(partl, 1;       verbose=false)   # Int code needs :family
    end

    @testset "profile: shape moments, equal-count bins, bootstrap CIs" begin
        kwp = (weight=:mass, center=[:bc], center_unit=:kpc, xunit=:kpc)
        # skewness & (excess) kurtosis are always returned, finite where the bin has spread
        p = profile(gas, :r_cylinder, :vz; nbins=20, xrange=(0,24), unit=:km_s, kwp...)
        @test haskey(p, :skewness) && haskey(p, :kurtosis)
        fok = (p.count .> 1) .& isfinite.(p.std) .& (p.std .> 0)
        @test all(isfinite, p.skewness[fok]) && all(isfinite, p.kurtosis[fok])
        # equal-count (quantile-spaced) bins hold ~the same number of points
        pe = profile(gas, :r_cylinder; nbins=10, scale=:equal, kwp...)
        @test issorted(pe.edges) && (maximum(pe.count) - minimum(pe.count)) / mean(pe.count) < 0.05
        # bootstrap CIs: correct shape, bracket the point estimate, deterministic (seeded), all methods run
        pb = profile(gas, :r_cylinder, :vz; nbins=12, xrange=(0,24), unit=:km_s, bootstrap=300, ci=:percentile, kwp...)
        ok = pb.count .> 5
        @test size(pb.mean_ci) == (12,2) && size(pb.median_ci) == (12,2) && haskey(pb, :median_se)
        @test all((pb.mean_ci[ok,1] .<= pb.mean[ok]) .& (pb.mean[ok] .<= pb.mean_ci[ok,2]))
        @test pb.mean_ci == profile(gas, :r_cylinder, :vz; nbins=12, xrange=(0,24), unit=:km_s,
                                    bootstrap=300, ci=:percentile, kwp...).mean_ci          # seeded ⇒ reproducible
        @test any(isfinite, profile(gas, :r_cylinder, :vz; nbins=12, xrange=(0,24), unit=:km_s,
                                    bootstrap=200, ci=:bca, kwp...).mean_ci)                 # BCa runs
        @test_throws ArgumentError profile(gas, :r_cylinder, :vz; bootstrap=10, ci=:bogus, kwp...)
        # multi-field path carries the shape moments AND bootstrap CIs per field
        pmf = profile(gas, :r_cylinder, [:vz, :T]; nbins=10, xrange=(0,24), bootstrap=100, kwp...)
        @test haskey(pmf.fields[:vz], :skewness) && haskey(pmf.fields[:T], :mean_ci)
    end

    @testset "center_unit is a back-compat alias of range_unit (profile family)" begin
        a = profile(gas, :r_cylinder; weight=:mass, nbins=20, xrange=(0,24), center=[:bc], range_unit=:kpc,  xunit=:kpc)
        b = profile(gas, :r_cylinder; weight=:mass, nbins=20, xrange=(0,24), center=[:bc], center_unit=:kpc, xunit=:kpc)
        @test a.x == b.x && a.sum == b.sum
        @test phase(gas, :rho, :T; nbins=(16,16), center=[:bc], range_unit=:kpc).H ==
              phase(gas, :rho, :T; nbins=(16,16), center=[:bc], center_unit=:kpc).H
        @test profile3d(gas, :x, :y, :z; nbins=8, center=[:bc], range_unit=:kpc).H ==
              profile3d(gas, :x, :y, :z; nbins=8, center=[:bc], center_unit=:kpc).H
    end

    # ----------------------------------------------------------------------------------------------
    # Roadmap features (D1–D11): physical bin size, map-profile centering, dispersion, cstat parity,
    # bootstrap math, vector weights — analytic oracles, not finiteness checks.
    # ----------------------------------------------------------------------------------------------
    @testset "roadmap features (D1–D11)" begin
        rk = (weight=:mass, center=[:bc], center_unit=:kpc, xunit=:kpc)

        @testset "D1 binsize: physical bin width" begin
            p = profile(gas, :r_cylinder; binsize=0.5, xrange=(0,20), rk...)
            @test all(isapprox.(diff(p.edges)[1:end-1], 0.5; atol=1e-9))            # uniform width
            @test isapprox(p.edges[1], 0.0; atol=1e-9) && isapprox(p.edges[end], 20.0; atol=1e-9)
            pl = profile(gas, :rho; scale=:log, binsize=0.25, xunit=:nH)
            @test all(isapprox.(diff(log10.(pl.edges))[1:end-1], 0.25; atol=1e-9))   # dex step
            @test_throws ArgumentError profile(gas, :r_cylinder; scale=:equal, binsize=0.5, rk...)
            pt = profile(gas, :r_cylinder; binsize=(500,:pc), xrange=(0,20), rk...)
            @test all(isapprox.(diff(pt.edges)[1:end-1], 0.5; atol=1e-9))            # 500 pc → 0.5 kpc
            @test length(profile(gas, :r_cylinder; binsize=0.5, nbins=3, xrange=(0,20), rk...).edges) == length(p.edges)  # binsize overrides nbins
            ps = profile(gas, :r_cylinder; binsize=0.3, xrange=(0,1), rk...)         # short final bin keeps hi
            @test isapprox(ps.edges[end], 1.0; atol=1e-9) && (ps.edges[end]-ps.edges[end-1]) < 0.3 + 1e-9
            ph = phase(gas, :rho, :T; xscale=:log, yscale=:log, xbinsize=0.5, ybinsize=0.5, xunit=:nH, yunit=:K)
            @test isapprox(diff(log10.(ph.xedges))[1], 0.5; atol=1e-9)               # per-axis phase binsize
        end

        @testset "D2 map-profile centering (off-axis + asymmetric FOV)" begin
            for dir in (:z, :faceon, :edgeon)
                m  = projection(gas, :sd, :Msol_pc2; direction=dir, center=[:bc], res=128, verbose=false, show_progress=false)
                pr = profile(m, :sd; xvar=:r, nbins=30, xunit=:kpc); fin = findall(isfinite, pr.mean)
                @test fin[argmax(pr.mean[fin])] == 1                                 # brightest annulus is innermost
                pe = profile(m, :sd; xvar=:r, nbins=30, xunit=:kpc, center=[0.0,0.0], center_unit=:standard)
                @test all(isequal.(pr.mean, pe.mean))                                # explicit [0,0] == default
            end
            ma = projection(gas, :sd, :Msol_pc2; direction=:z, xrange=[-6,18], yrange=[-4,16], center=[:bc],
                            range_unit=:kpc, res=96, verbose=false, show_progress=false)
            pa = profile(ma, :sd; xvar=:r, nbins=20, xunit=:kpc); fa = findall(isfinite, pa.mean)
            @test fa[argmax(pa.mean[fa])] <= 2                                       # asymmetric FOV centres on the object
        end

        @testset "D3 map-profile correctness oracles" begin
            m  = projection(gas, :sd, :Msol_pc2; direction=:z, center=[:bc], res=64, verbose=false, show_progress=false)
            pn = profile(m, :sd; xvar=:r, weight=:none, nbins=20, xunit=:kpc)
            pa = profile(m, :sd; xvar=:r, weight=:area, nbins=20, xunit=:kpc)
            @test all(isequal.(pn.mean, pa.mean))                                    # :area == :none
            @test sum(pn.count) == count(isfinite, vec(m.maps[:sd]))                 # every finite pixel binned once
        end

        @testset "D4 skewness/kurtosis analytic oracle" begin
            r = getvar(gas, :r_cylinder, :kpc, center=[:bc], center_unit=:kpc); ys = getvar(gas, :vz, :km_s)[r .< 5.0]
            p = profile(gas, :r_cylinder, :vz; weight=:none, edges=[0.0,5.0], unit=:km_s, center=[:bc], center_unit=:kpc, xunit=:kpc)
            m = mean(ys); s = std(ys; corrected=false)
            @test isapprox(p.skewness[1], mean(((ys .- m)./s).^3); rtol=1e-8)
            @test isapprox(p.kurtosis[1], mean(((ys .- m)./s).^4) - 3; rtol=1e-8)    # EXCESS kurtosis
        end

        @testset "D5 dispersion = weighted std (cross-validation)" begin
            r = getvar(gas,:r_cylinder,:kpc,center=[:bc],center_unit=:kpc); vz=getvar(gas,:vz,:km_s); w=getvar(gas,:mass)
            sel = (r .>= 5.0) .& (r .< 6.0); yy=vz[sel]; ww=w[sel]
            mu = sum(ww.*yy)/sum(ww); sd = sqrt(sum(ww.*(yy.-mu).^2)/sum(ww))
            p = profile(gas, :r_cylinder, :vz; weight=:mass, edges=[5.0,6.0], unit=:km_s, center=[:bc], center_unit=:kpc, xunit=:kpc)
            @test isapprox(p.std[1], sd; rtol=1e-10)                                 # profile std == weighted σ
            vd = velocitydispersion(gas; nbins=20, xrange=(0.5,20), center=[:bc], center_unit=:kpc)
            @test vd.sigma ≈ sqrt.(sum(vd.sigma_components.^2, dims=2)[:]) && length(vd.components) == 3
        end

        @testset "D5b velocitydispersion thermal + total + mach" begin
            vk = (nbins=10, xrange=(0.5,18), center=[:bc], center_unit=:kpc)
            v0 = velocitydispersion(gas; vk...)
            vt = velocitydispersion(gas; thermal=true, mu=1.0, vk...)
            @test vt.sigma == v0.sigma                                     # base kinematic σ unchanged (backward compat)
            fin = findall(isfinite, vt.sigma_total)
            @test isapprox(vt.sigma_turb_1d, vt.sigma ./ sqrt(3); rtol=1e-10)   # 1-D reduction √(Σσ²/n)
            @test all(isapprox.(vt.sigma_total[fin], sqrt.(vt.sigma_turb_1d[fin].^2 .+ vt.sigma_thermal[fin].^2); rtol=1e-10))
            @test all(vt.sigma_total[fin] .>= vt.sigma_turb_1d[fin] .- 1e-9)
            @test all(vt.sigma_total[fin] .>= vt.sigma_thermal[fin] .- 1e-9)
            @test all(vt.sigma_thermal[fin] .> 0)
            vh = velocitydispersion(gas; thermal=true, mu=2.33, vk...)     # heavier tracer ⇒ narrower thermal line
            fh = findall(i -> isfinite(vt.sigma_thermal[i]) && isfinite(vh.sigma_thermal[i]), eachindex(vt.sigma_thermal))
            @test all(vh.sigma_thermal[fh] .< vt.sigma_thermal[fh])
            @test all(isapprox.(vt.sigma_thermal[fh] ./ vh.sigma_thermal[fh], sqrt(2.33); rtol=1e-6))
            @test all(isapprox.(vt.mach[fin], vt.sigma_turb_1d[fin] ./ vt.cs[fin]; rtol=1e-10))   # mach = σ_turb_1d/⟨cs⟩
        end

        @testset "D5c localdispersion (patch de-streaming, Method B)" begin
            gsub = shellregion(gas, :cylinder, radius=[1.0,8.0], height=3.0, center=[:bc], range_unit=:kpc, verbose=false)
            ld = localdispersion(gsub; patchsize=[500.,:pc], thermal=true, mu=1.0, min_cells_per_patch=5)
            @test ld.sigma_turb_3d >= ld.sigma_turb_1d
            @test isapprox(ld.sigma_turb_1d, ld.sigma_turb_3d/sqrt(3); rtol=1e-10)
            @test isapprox(ld.sigma_total, sqrt(ld.sigma_turb_1d^2 + ld.sigma_thermal^2); rtol=1e-10)
            @test ld.n_cell > 0 && ld.n_patch >= 1 && ld.n_eff <= ld.n_cell
            @test length(ld.sigma_total_q) == 3 && issorted(filter(isfinite, ld.sigma_total_q))
            # de-streaming removes bulk rotation ⇒ σ_turb ≤ the single-annulus radial σ (which keeps shear)
            vd = velocitydispersion(gsub; nbins=1, xrange=(1.0,8.0), center=[:bc], center_unit=:kpc)
            @test ld.sigma_turb_3d <= vd.sigma[1] + 1e-6
            ld0 = localdispersion(gsub; patchsize=[500.,:pc], thermal=false, min_cells_per_patch=5)
            @test ld0.sigma_thermal == 0.0 && isapprox(ld0.sigma_total, ld0.sigma_turb_1d; rtol=1e-12)
        end

        @testset "D6 scale=:equal edge cases" begin
            e = Mera._bin_edges([1.0,1.0,1.0,1.0,2.0], nothing, :equal, 4)           # ties → strictly increasing
            @test issorted(e) && allunique(e)
            @test_throws ArgumentError Mera._bin_edges([1.0,2.0,3.0], (10.0,20.0), :equal, 3)   # no data in range
            pe = profile(gas, :r_cylinder; scale=:equal, nbins=8, rk...)
            @test (maximum(pe.count)-minimum(pe.count))/mean(pe.count) < 0.05
        end

        @testset "D7 phase↔profile marginal consistency" begin
            e = collect(range(0,24,length=21))
            pp = profile(gas, :r_cylinder; weight=:mass, edges=e, center=[:bc], center_unit=:kpc, xunit=:kpc)
            zall = getvar(gas, :z, :kpc, center=[:bc], center_unit=:kpc)
            ye = collect(range(minimum(zall)-1e-6, maximum(zall)+1e-6, length=8))
            ph = phase(gas, :r_cylinder, :z; weight=:mass, xedges=e, yedges=ye, center=[:bc], center_unit=:kpc, xunit=:kpc, yunit=:kpc)
            @test isapprox(sum(ph.H, dims=2)[:], pp.sum; rtol=1e-9)                  # marginal of joint == 1-D sum
        end

        @testset "D8 phase cstat oracle (pins the bin flattening)" begin
            vx = getvar(gas,:vx,:km_s); w = getvar(gas,:mass)
            mu = sum(w.*vx)/sum(w); sd = sqrt(sum(w.*(vx.-mu).^2)/sum(w))            # global weighted std
            rho = getvar(gas,:rho,:nH); T = getvar(gas,:T,:K)
            ph = phase(gas, :rho, :T, :vx; cstat=:std, xunit=:nH, yunit=:K, cunit=:km_s,
                       xedges=[0.0, maximum(rho)*10], yedges=[0.0, maximum(T)*10])   # ⇒ a single 1×1 bin
            @test isapprox(ph.std[1,1], sd; rtol=1e-9)
        end

        @testset "D9 bootstrap CI math (basic reflection)" begin
            bk = (weight=:mass, nbins=8, xrange=(2,18), unit=:km_s, center=[:bc], center_unit=:kpc, xunit=:kpc, bootstrap=500)
            pp = profile(gas, :r_cylinder, :vz; ci=:percentile, bk...)
            pb = profile(gas, :r_cylinder, :vz; ci=:basic,      bk...)               # same seed ⇒ same samples
            ok = pp.count .> 20
            @test all(isapprox.(pb.mean_ci[ok,1], 2 .*pp.mean[ok] .- pp.mean_ci[ok,2]; rtol=1e-9))
            @test all(isapprox.(pb.mean_ci[ok,2], 2 .*pp.mean[ok] .- pp.mean_ci[ok,1]; rtol=1e-9))
        end

        @testset "D10 vector weight == field weight" begin
            ck = (center=[:bc], center_unit=:kpc, xunit=:kpc)        # NB: no weight here (rk sets weight=:mass)
            a = profile(gas, :r_sphere; weight=getvar(gas,:mass), geometry=:spherical, nbins=15, ck...)
            b = profile(gas, :r_sphere; weight=:mass,             geometry=:spherical, nbins=15, ck...)
            @test a.density ≈ b.density && a.weight == :vector && b.weight == :mass
        end

        @testset "D11 _apply_stat: rethrow internal MethodError, keep stdlib fallback" begin
            @test_throws MethodError profile(gas, :r_cylinder, :rho; statistic=((y,w)->sqrt(y)), nbins=5, rk...)
            ps = profile(gas, :r_cylinder, :rho; statistic=maximum, nbins=8, rk...)
            @test all(isfinite, ps.custom[ps.count .> 0])
        end
    end

    @testset "project: high-level one-call verb" begin
        info = getinfo(dc.output, dc.path, verbose=false)
        # data form is identical to projection (same smart args)
        a = project(gas, :sd, :Msol_pc2; direction=:z, res=128, verbose=false, show_progress=false)
        b = projection(gas, :sd, :Msol_pc2; direction=:z, res=128, verbose=false, show_progress=false)
        @test a.maps[:sd] == b.maps[:sd]
        # info form loads + projects; off-axis (needs angular momentum → velocities) works via full read
        me = project(info, :sd, :Msol_pc2; direction=:edgeon, verbose=false)
        @test me isa Mera.AMRMapsType && haskey(me.maps, :sd)
        # `axis` alone: the view down the spin axis, for project, projection, slice and volumerender
        view = (axis=:angmom, center=[:bc], res=64, verbose=false)
        face = projection(gas, :sd, :Msol_pc2; direction=:faceon, center=[:bc], res=64, verbose=false, show_progress=false)
        @test projection(gas, :sd, :Msol_pc2; view..., show_progress=false).maps[:sd] ≈ face.maps[:sd]
        @test project(info, :sd, :Msol_pc2; view...).maps[:sd] ≈ face.maps[:sd]
        @test slice(gas, :rho; view...).los ≈ face.los
        @test volumerender(gas, :rho; axis=:angmom, center=[:bc], res=32, verbose=false).los ≈ face.los
        # the weighting needs its own variable; pxsize sets the pixels
        w = (weighting=[:T, missing], center=[:bc], verbose=false)
        @test project(info, :rho, :nH; w..., res=64).maps[:rho] == projection(gas, :rho, :nH; w..., res=64, show_progress=false).maps[:rho]
        @test project(info, :sd; pxsize=[2., :kpc], verbose=false).pixsize * info.scale.kpc ≤ 2
        # path+output one-call form, with the smart capped auto-resolution (= min(2^lmax, 1024))
        mp = project(dc.path, dc.output, :sd, :Msol_pc2; direction=:z, verbose=false)
        @test size(mp.maps[:sd]) == (min(2^info.levelmax, 1024), min(2^info.levelmax, 1024))
        # a mass-weighted velocity projection + a vars= restricted read both work
        @test haskey(project(info, :vz, :km_s; direction=:z, verbose=false).maps, :vz)
        @test haskey(project(info, :sd, :Msol_pc2; direction=:z, vars=[:rho], verbose=false).maps, :sd)
        # mass conserved through the one-call path
        @test isapprox(sum(mp.maps[:sd]) * (mp.pixsize*gas.scale.pc)^2, sum(getvar(gas,:mass,:Msol)); rtol=1e-6)
    end

    # ==============================================================================================
    # Camera-space and sampling features: depth, angmom_radius, asymmetric fov, and the count maps.
    # Each asserts behaviour, not just that the call returns: a depth cut must drop mass MONOTONICALLY
    # and keep everything when it is wider than the box, an angmom radius must change which cells are
    # summed, an asymmetric fov must produce an asymmetric frame, and a count map must sum to a known
    # multiple of the number of cells or particles.
    # ==============================================================================================
    @testset "depth: a line-of-sight cut in camera coordinates" begin
        M = msum(gas, :Msol)
        kw = (los=[1.,2.,3.], center=[:bc], pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        gm(m) = sum(m.maps[:mass])
        full = gm(projection(gas, :mass, :Msol; kw...))
        @test isapprox(full, M; rtol=1e-10)                      # no cut keeps everything

        fracs = [gm(projection(gas, :mass, :Msol; depth=d, depth_unit=:kpc, kw...)) / M
                 for d in (1.0, 3.0, 10.0, 1000.0)]
        @test issorted(fracs)                                     # wider window keeps more
        @test fracs[1] < 1.0                                      # a narrow cut really cuts
        @test isapprox(fracs[end], 1.0; rtol=1e-10)               # wider than the box keeps all

        # an asymmetric window is a window, not a half-width: it must differ from the symmetric one
        a = gm(projection(gas, :mass, :Msol; depth=[-1.0, 3.0], depth_unit=:kpc, kw...)) / M
        b = gm(projection(gas, :mass, :Msol; depth=2.0, depth_unit=:kpc, kw...)) / M
        @test a != b

        # REGRESSION: `fov` re-enters projection on the selected sphere, and a keyword that is not
        # handed on there is not rejected, it silently reverts to its default. `depth` and
        # `angmom_radius` were both dropped that way once; a demo built on them measured nothing.
        fkw = (los=[1.,2.,3.], center=[:bc], fov=8, fov_unit=:kpc, aperture=:circle,
               pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        with_fov    = gm(projection(gas, :mass, :Msol; fkw...))
        with_fov_d  = gm(projection(gas, :mass, :Msol; depth=1.0, depth_unit=:kpc, fkw...))
        @test with_fov_d < with_fov                      # depth must still bite under fov

        akw = (direction=:faceon, center=[:bc], range_unit=:kpc, fov=8, fov_unit=:kpc,
               aperture=:circle, pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        @test projection(gas, :sd, :Msol_pc2; akw...).los !=
              projection(gas, :sd, :Msol_pc2; angmom_radius=[2,:kpc], akw...).los

        # the same through `myargs`: it was read only after the `fov` branch, so a camera, centre
        # and pixel size given in the bundle never reached the sphere, and :vlos found no camera
        bkw = (inclination=0.0, azimuth=30.0, position_angle=10.0, center=[:bc],
               pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        bykw   = projection(gas, [:sd, :vlos], [:Msol_pc2, :km_s]; fov=8, fov_unit=:kpc, bkw...)
        byargs = projection(gas, [:sd, :vlos], [:Msol_pc2, :km_s]; fov=8, fov_unit=:kpc,
                            myargs=ArgumentsType(; bkw...))
        @test byargs.maps[:sd] == bykw.maps[:sd]
        @test byargs.maps[:vlos] == bykw.maps[:vlos]
        @test byargs.extent == bykw.extent

        # the slab must follow `center`, not the frame pivot. With los=+z the camera depth IS world
        # z, so moving the centre off the disc must empty the slab; it once did not, because the
        # cut was measured from the pivot and a full box puts that at the box centre.
        bc = gas.boxlen * gas.scale.kpc / 2
        on  = gm(projection(gas, :mass, :Msol; los=[0.,0.,1.], center=[bc,bc,bc], range_unit=:kpc,
                            depth=2, depth_unit=:kpc, pxsize=[2.0,:kpc], verbose=false, show_progress=false))
        off = gm(projection(gas, :mass, :Msol; los=[0.,0.,1.], center=[bc,bc,bc+10], range_unit=:kpc,
                            depth=2, depth_unit=:kpc, pxsize=[2.0,:kpc], verbose=false, show_progress=false))
        @test off < on / 10                       # 10 kpc above the disc holds far less

        # guards
        @test_throws ArgumentError projection(gas, :mass, :Msol; depth=[3.0,1.0], depth_unit=:kpc, kw...)
        @test_throws ArgumentError projection(gas, :mass, :Msol; depth=-1.0, depth_unit=:kpc, kw...)
        # depth is camera-space, so the axis-aligned path must refuse it and say what to use instead
        @test_throws ArgumentError projection(gas, :mass, :Msol; direction=:z, depth=1.0,
                                              depth_unit=:kpc, center=[:bc], pxsize=[1.0,:kpc],
                                              verbose=false, show_progress=false)
    end

    @testset "angmom_radius: orient on a region, not on everything loaded" begin
        L_all = angmom(gas; center=[:bc], range_unit=:kpc)
        L_in  = angmom(gas; center=[:bc], range_unit=:kpc, radius=[5,:kpc])
        @test length(L_all) == 3 && all(isfinite, L_all)
        @test all(isfinite, L_in)
        # the restricted sum is over strictly fewer cells, so the vectors cannot be identical
        inner = subregion(gas, :sphere, radius=5., center=[:bc], range_unit=:kpc, verbose=false)
        @test length(inner.data) < length(gas.data)
        @test L_all != L_in
        # and it flows through the public call
        pkw = (direction=:faceon, center=[:bc], range_unit=:kpc, pxsize=[1.0,:kpc],
               verbose=false, show_progress=false)
        m    = projection(gas, :sd, :Msol_pc2; angmom_radius=[5,:kpc], pkw...)
        mall = projection(gas, :sd, :Msol_pc2; pkw...)
        @test isapprox(sum(abs2, m.los), 1.0; rtol=1e-10)         # a unit line of sight
        # and it must be a DIFFERENT camera: asserting only that it is a unit vector passes for
        # any line of sight at all, including one where the keyword was ignored
        @test m.los != mall.los
        # a mask decides the axis too, as on particles: the camera follows the cells drawn
        hot  = getvar(gas, :T, :K) .> 1e4
        mhot = projection(gas, :sd, :Msol_pc2; mask=hot, pkw...)
        Lhot = angmom(gas; center=[:bc], range_unit=:kpc, mask=hot)
        @test mhot.los ≈ Lhot ./ norm(Lhot)
        @test mhot.los != mall.los
    end

    @testset "angmom: one vector, any camera, several components" begin
        dp = DATASETS[:spiral_ugrid]
        part = getparticles(getinfo(dp.output, dp.path, verbose=false), verbose=false,
                            show_progress=false)
        unitv(v) = v ./ norm(v)
        ang(a, b) = acosd(clamp(dot(unitv(a), unitv(b)), -1, 1))

        L = angmom(gas; center=[:bc], range_unit=:kpc)
        @test length(L) == 3 && all(isfinite, L) && norm(L) > 0

        # `radius=` must select exactly what an explicit subregion selects, and nothing else.
        # Asserting only "the vector changed" would pass for a radius read in the wrong unit.
        for R in (5, 10, 20)
            sub = subregion(gas, :sphere, radius=R, center=[:bc], range_unit=:kpc, verbose=false)
            @test angmom(gas; center=[:bc], range_unit=:kpc, radius=[R,:kpc]) ≈
                  angmom(sub; center=[:bc], range_unit=:kpc)
        end
        # a fractional centre with a radius in kpc must mean the same thing as a :bc centre
        @test angmom(gas; center=[0.5,0.5,0.5], range_unit=:standard, radius=[10,:kpc]) ≈
              angmom(gas; center=[:bc], range_unit=:kpc, radius=[10,:kpc])

        # SEVERAL COMPONENTS: the joint vector is the sum of the parts, exactly
        Lp = angmom(part; center=[:bc], range_unit=:kpc)
        J  = angmom([gas, part]; center=[:bc], range_unit=:kpc)
        @test J ≈ L .+ Lp
        @test ang(L, J) > 0.1          # and it is a genuinely different axis, not a rounding
        @test_throws ArgumentError angmom(Any[])

        # VELOCITY FRAME: `vcenter` reaches getvar, a zero boost is the box frame, and the quiet
        # default leaves the session's verbose setting as it found it
        @test angmom(gas; center=[:bc], range_unit=:kpc, vcenter=[0., 0., 0.]) ≈ L
        La = angmom(gas; center=[:bc], range_unit=:kpc, vcenter=:auto)
        @test La ≈ [sum(getvar(gas, c; center=[:bc], center_unit=:kpc, vcenter=:auto))
                    for c in (:lx, :ly, :lz)]
        vm = Mera.verbose_mode
        angmom(gas; center=[:bc], range_unit=:kpc)
        @test Mera.verbose_mode === vm

        # a mask restricts what defines the axis
        cold = getvar(gas, :T, :K) .< 1e4
        @test ang(L, angmom(gas; center=[:bc], range_unit=:kpc, mask=cold)) > 0.1
        # radius and mask together: the mask counts rows of the object passed in, the sphere has
        # fewer, so it must mean "mask first, then the sphere", exactly as a filtered object would
        coldobj = filterdata(gas, :T, x -> x < 1e4; unit=:K, verbose=false)
        @test angmom(gas; center=[:bc], range_unit=:kpc, radius=[5,:kpc], mask=cold) ≈
              angmom(coldobj; center=[:bc], range_unit=:kpc, radius=[5,:kpc])
        @test_throws ArgumentError angmom(gas; center=[:bc], range_unit=:kpc,
                                          radius=[5,:kpc], mask=cold[1:end-1])
        # NOTE a tiny radius does NOT raise: `subregion` keeps a cell whose boundary reaches the
        # sphere, so the cell holding the centre is always caught. The empty-selection error is
        # for a centre that misses the data, not for a small radius.
        @test norm(angmom(gas; center=[:bc], range_unit=:kpc, radius=[1e-9,:kpc])) >= 0

        # the refactor must not have moved any camera: :faceon is exactly angmom()
        pkw = (center=[:bc], range_unit=:kpc, pxsize=[2.0,:kpc], verbose=false, show_progress=false)
        @test ang(projection(gas, :sd, :Msol_pc2; direction=:faceon, pkw...).los, L) < 1e-8
        @test ang(projection(part, :sd, :Msol_pc2; direction=:faceon, pkw...).los, Lp) < 1e-8

        # and the vector drives any view, including one built from several components
        m = projection(gas, :sd, :Msol_pc2; axis=J, inclination=0, pkw...)
        @test ang(m.los, J) < 1e-8
        @test sum(m.maps[:sd]) > 0

        # particles gained angmom_radius, so both data types now offer it
        pa = projection(part, :sd, :Msol_pc2; direction=:faceon, pkw...)
        pb = projection(part, :sd, :Msol_pc2; direction=:faceon, angmom_radius=[5,:kpc], pkw...)
        @test ang(pa.los, pb.los) > 1e-3
        @test ang(pb.los, angmom(part; center=[:bc], range_unit=:kpc, radius=[5,:kpc])) < 1e-6
    end

    @testset "fov=[wx,wy]: a rectangular frame" begin
        kw = (center=[:bc], fov_unit=:kpc, pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        sq = projection(gas, :sd, :Msol_pc2; direction=:edgeon, fov=8, aperture=:square, kw...)
        re = projection(gas, :sd, :Msol_pc2; direction=:edgeon, fov=[8,2], aperture=:square, kw...)
        @test size(sq.maps[:sd], 1) == size(sq.maps[:sd], 2)      # scalar fov stays square
        nx, ny = size(re.maps[:sd])
        @test nx > ny                                             # [8,2] is wide and short
        ex = getextent(re, :kpc)
        @test isapprox((ex[2]-ex[1]) / (ex[4]-ex[3]), 4.0; rtol=0.15)   # about 8:2
        @test isapprox(re.ratio, (ex[2]-ex[1])/(ex[4]-ex[3]); rtol=1e-6)
        # the transpose is the transpose
        tr = projection(gas, :sd, :Msol_pc2; direction=:edgeon, fov=[2,8], aperture=:square, kw...)
        @test size(tr.maps[:sd], 2) > size(tr.maps[:sd], 1)
        # guards: a rectangle has no single radius, and a half-width must be positive
        @test_throws ArgumentError projection(gas, :sd, :Msol_pc2; fov=[8,2], aperture=:circle, kw...)
        @test_throws ArgumentError projection(gas, :sd, :Msol_pc2; fov=[8,2,1], aperture=:square, kw...)
        @test_throws ArgumentError projection(gas, :sd, :Msol_pc2; fov=[8,-2], aperture=:square, kw...)
    end

    @testset "a box-axis los reproduces the matching direction= preset" begin
        # WHY: with no `up=`, the camera used to pick the world axis LEAST parallel to the line of
        # sight, and ties broke to x. For los=[0,0,1] that gave right=[0,-1,0], an image rotated
        # 90 degrees from direction=:z. The up hint is now world +z, falling back to +y when the
        # line of sight is z itself, so the two agree.
        r, u, w = Mera.build_camera_basis([0.,0,1])
        @test r ≈ [1.,0,0] && u ≈ [0.,1,0] && w ≈ [0.,0,1]     # exactly direction=:z
        r2, u2, _ = Mera.build_camera_basis([1.,0,0])
        @test r2 ≈ [0.,1,0] && u2 ≈ [0.,0,1]                   # edge-on with z up
        # an explicit up= must give the same thing, not something different
        r3, u3, _ = Mera.build_camera_basis([0.,0,1], [0.,1,0])
        @test r3 ≈ r && u3 ≈ u
        # still orthonormal and right-handed for a general direction
        for los in ([1.,2,3], [-3.,1,2], [0.,1,0])
            a, b, c = Mera.build_camera_basis(los)
            @test cross(a, b) ≈ c atol=1e-12
            @test abs(dot(a,b)) < 1e-12 && isapprox(norm(a), 1; rtol=1e-12)
        end

        # NEAR THE POLE the +z hint is useless: its component perpendicular to the line of
        # sight is almost nothing, and the DIRECTION of that remainder is set by wherever the
        # small tilt happens to point. A face-on galaxy whose spin axis sits a hundredth of a
        # degree off z would otherwise get a roll chosen by that hundredth of a degree, and the
        # next snapshot, with the axis wobbled, a quite different one. Inside the cone the hint
        # is +y, which is stable and is what direction=:z uses.
        ups = [Mera.build_camera_basis(normalize([a, b, 1.0]))[2]
               for (a, b) in ((5.2e-4, 0.0), (0.0, 5.2e-4), (-5.2e-4, 0.0), (0.0, -5.2e-4))]
        for u in ups
            @test u ≈ ups[1] atol=1e-3          # a wobbling axis must not spin the image
            @test abs(dot(u, [0.,1,0])) > 0.999 # and it is the stable +y hint
        end
        # outside the cone the hint is +z again, so an inclined view keeps north up
        for i in (10, 30, 60)
            _, u, _ = Mera.build_camera_basis(normalize([sind(i), 0.0, cosd(i)]))
            @test u[3] > 0                       # +z component survives
            @test isapprox(u[3], sind(i); atol=1e-9)
        end

        # and it holds for a real map: the image centroid must land in the same place either way
        kw = (center=[:bc], range_unit=:kpc, pxsize=[1.0,:kpc], verbose=false, show_progress=false,
              xrange=[-10,10], yrange=[-10,10], zrange=[-10,10])
        function centroid(m)
            M = m.maps[:mass]; ex = getextent(m, :kpc); nx, ny = size(M)
            xs = range(ex[1], ex[2], length=nx+1)[1:end-1] .+ (ex[2]-ex[1])/(2nx)
            ys = range(ex[3], ex[4], length=ny+1)[1:end-1] .+ (ex[4]-ex[3])/(2ny)
            t = sum(M); (sum(M .* xs)/t, sum(M .* ys')/t)
        end
        half = gas.boxlen/2 * gas.info.scale.kpc          # axis-aligned extent is absolute
        for (dir, losv) in ((:z, [0.,0,1]), (:x, [1.,0,0]))
            ax = centroid(projection(gas, :mass, :Msol; direction=dir, kw...))
            ob = centroid(projection(gas, :mass, :Msol; los=losv, kw...))
            @test isapprox(ax[1] - half, ob[1]; atol=0.25)
            @test isapprox(ax[2] - half, ob[2]; atol=0.25)
        end
    end

    @testset "velocity dispersions off-axis: box frame and camera frame" begin
        kw = (center=[:bc], range_unit=:kpc, pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        BOX = [:σx, :σy, :σz, :σ, :σr_cylinder, :σϕ_cylinder]
        CAM = [:σlos, :σcamx, :σcamy]

        # all of them produce a finite, non-negative map off-axis (they used to be refused)
        for v in vcat(BOX, CAM)
            m = projection(gas, v, :km_s; los=[1.,2,3], kw...)
            M = m.maps[v]
            @test all(isfinite, M) && all(M .>= 0)
            @test any(M .> 0)
        end

        # THE ORACLE: the dispersion tensor's trace is rotation invariant, so the camera triple
        # and the box triple must agree pixel by pixel. This is what proves the camera-frame
        # components are really components of the same tensor and not a re-scaled copy.
        # Pixels fed by a single cell have zero spread in exact arithmetic, so the ratio of two
        # round-off values there is meaningless: :ncell is exactly how we exclude them.
        for b in (:ngp, :cic, :overlap, :exact)
            m = projection(gas, vcat(CAM, [:σx,:σy,:σz], [:ncell]), :km_s;
                           los=[1.,2,3], binning=b, kw...)
            cam = m.maps[:σcamx].^2 .+ m.maps[:σcamy].^2 .+ m.maps[:σlos].^2
            box = m.maps[:σx].^2    .+ m.maps[:σy].^2    .+ m.maps[:σz].^2
            ok  = (box .> 0) .& (m.maps[:ncell] .> 1)
            @test count(ok) > 1000
            @test median(abs.(cam[ok] .- box[ok]) ./ box[ok]) < 1e-12
        end

        # looking down z, the camera axes ARE the box axes, so the two must coincide exactly
        m = projection(gas, vcat(CAM, [:σx,:σy,:σz]), :km_s; los=[0.,0,1], binning=:ngp, kw...)
        for (c, b) in ((:σcamx,:σx), (:σcamy,:σy), (:σlos,:σz))
            B = m.maps[b]; ok = B .> 0
            @test maximum(abs.(m.maps[c][ok] .- B[ok]) ./ B[ok]) < 1e-12
        end

        # :σ is the spread of the SPEED, not the trace: sqrt(<|v|²>-<|v|>²) vs sqrt(<|v|²>-|<v>|²).
        # They are different numbers and the page must not equate them.
        m2 = projection(gas, [:σ, :σx, :σy, :σz], :km_s; los=[1.,2,3], binning=:ngp, kw...)
        tr = sqrt.(m2.maps[:σx].^2 .+ m2.maps[:σy].^2 .+ m2.maps[:σz].^2)
        ok = tr .> 0
        @test median(m2.maps[:σ][ok] ./ tr[ok]) < 0.99      # strictly smaller, by Jensen

        # camera-frame names are refused where there is no camera, with a message that says so
        for v in (:vlos, :σlos, :vcamx, :σcamx, :vcamy, :σcamy)
            e = try projection(gas, v, :km_s; direction=:z, center=[:bc], pxsize=[2.,:kpc],
                               verbose=false, show_progress=false); nothing catch err; err end
            @test e isa ArgumentError
            @test occursin("CAMERA-frame", sprint(showerror, e))
        end

        # and the same for particles, including the trace identity
        dp = DATASETS[:spiral_ugrid]
        part = getparticles(getinfo(dp.output, dp.path, verbose=false), verbose=false,
                            show_progress=false)
        pm = projection(part, vcat(CAM, [:σx,:σy,:σz], [:npart]), :km_s; los=[1.,2,3], kw...)
        pcam = pm.maps[:σcamx].^2 .+ pm.maps[:σcamy].^2 .+ pm.maps[:σlos].^2
        pbox = pm.maps[:σx].^2    .+ pm.maps[:σy].^2    .+ pm.maps[:σz].^2
        pok  = (pbox .> 0) .& (pm.maps[:npart] .> 1)
        @test count(pok) > 100
        @test median(abs.(pcam[pok] .- pbox[pok]) ./ pbox[pok]) < 1e-12
        @test_throws ArgumentError projection(part, :σcamx, :km_s; direction=:z, center=[:bc],
                                              pxsize=[2.,:kpc], verbose=false, show_progress=false)
    end

    @testset "a dispersion is a width whatever mode says" begin
        # With mode=:sum the box-frame σ maps used to be sqrt(Σv²w - (Σvw)²), the root of two sums,
        # which is the width of nothing. They must equal the mode=:standard maps on every path,
        # while the velocity components themselves stay sums.
        kw = (center=[:bc], range_unit=:kpc, pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        vars = [:σx, :σz, :σr_cylinder, :vx]
        dp = DATASETS[:spiral_ugrid]
        part = getparticles(getinfo(dp.output, dp.path, verbose=false), verbose=false,
                            show_progress=false)
        for (obj, path) in ((gas, (direction=:z,)), (gas, (los=[1.,2,3],)),
                            (part, (direction=:z,)), (part, (los=[1.,2,3],)))
            st = projection(obj, vars, :km_s; mode=:standard, path..., kw...)
            sm = projection(obj, vars, :km_s; mode=:sum,      path..., kw...)
            for v in (:σx, :σz, :σr_cylinder)
                # axis-aligned particle maps are NaN where a pixel is empty, in both modes
                @test isequal(isnan.(sm.maps[v]), isnan.(st.maps[v]))
                @test filter(!isnan, sm.maps[v]) ≈ filter(!isnan, st.maps[v])
                @test any(st.maps[v] .> 0)
            end
            @test !(sm.maps[:vx] ≈ st.maps[:vx])      # the component is still a sum
        end
    end

    @testset "one rule for up: every spelling of face-on and edge-on agrees" begin
        # Three pieces of code used to choose the roll of a view by three different rules: the
        # camera's up hint, the `inclination`/`azimuth` reference, and `face_on`/`edge_on`. So
        # `direction=:faceon`, `inclination=0, axis=:angmom` and `face_on` could each give a
        # differently rolled image, and near the pole which way the spin axis leaned decided
        # whether two of them agreed. There is now one rule, and these pin it.
        R(; kw...) = Mera.resolve_los(; los=nothing, theta=nothing, phi=nothing, direction=:z,
                                       inclination=nothing, azimuth=nothing, axis=nothing,
                                       angle_unit=:deg, up=nothing, L=nothing, kw...)
        cam(x) = Mera.build_camera_basis(x...)
        rng = Random.MersenneTwister(7)
        axes = [randn(rng, 3) for _ in 1:40]
        append!(axes, [[a, b, 1.0] for (a, b) in ((3e-5, 6.3e-4), (6.3e-4, 3e-5), (-6e-4, 1e-4), (0.0, 0.0))])
        for L in axes
            f1, f2 = cam(R(direction=:faceon, L=L)), cam(R(inclination=0,  axis=:angmom, L=L))
            e1, e2 = cam(R(direction=:edgeon, L=L)), cam(R(inclination=90, axis=:angmom, L=L))
            @test all(isapprox.(f1, f2; atol=1e-9))      # :faceon IS inclination=0
            @test all(isapprox.(e1, e2; atol=1e-9))      # :edgeon IS inclination=90
        end

        # near the pole the lean of the axis no longer decides the roll
        ups = [cam(R(inclination=0, axis=:angmom, L=L))[2] for L in axes[end-3:end]]
        @test all(u -> isapprox(u, ups[1]; atol=1e-3), ups)

        # about the default box axis nothing moved: the documented convention holds
        r0, u0, w0 = cam(R(inclination=0, axis=:z))
        @test r0 ≈ [1., 0, 0] && u0 ≈ [0., 1, 0] && w0 ≈ [0., 0, 1]      # same as direction=:z
        @test R(inclination=60, azimuth=0, axis=:z)[1] ≈ [0., -sind(60), cosd(60)]
        for (th, ph) in ((30, 0), (60, 45), (80, 200))                  # azimuth = phi + 90
            @test normalize(R(inclination=th, azimuth=ph + 90, axis=:z)[1]) ≈
                  Mera._los_from_angles(th, ph, :deg)
        end
        # and about the box y axis z is now up, as for every other axis (it used to be -z)
        @test cam(R(inclination=0, axis=:y))[2] ≈ [0., 0, 1]

        # face_on / edge_on frames, splatted into projection, give the preset's camera exactly
        kw = (center=[0.5,0.5,0.5], range_unit=:standard, pxsize=[2.,:kpc], verbose=false,
              show_progress=false)
        fr, er = face_on(gas; center=[0.5,0.5,0.5]), edge_on(gas; center=[0.5,0.5,0.5])
        pf = projection(gas, :sd, :Msol_pc2; direction=:faceon, kw...)
        pe = projection(gas, :sd, :Msol_pc2; direction=:edgeon, kw...)
        @test fr.los ≈ pf.los atol=1e-9
        @test fr.up  ≈ pf.up  atol=1e-9
        @test er.los ≈ pe.los atol=1e-9
        @test er.up  ≈ pe.up  atol=1e-9
    end

    @testset "guards that used to fail silently or unhelpfully" begin
        pkw = (center=[:bc], pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        # The three spherical sigmas were missing from the off-axis guard list, so they fell
        # through to getvar and died with "not a column of this object". Now that dispersions
        # run off-axis they must simply WORK, which is the stronger check: the drift that caused
        # the bad error message is gone because all paths read one shared list of names.
        @test Set(Mera._SIGMA_NAMES) == Set(keys(Mera._SIGMA_TO_V))
        for v in (:σr_sphere, :σθ_sphere, :σϕ_sphere)
            m = projection(gas, [:sd, v], [:Msol_pc2, :km_s]; los=[1.,2,3], pkw...)
            @test all(isfinite, m.maps[v]) && any(m.maps[v] .> 0)
        end
        # radius and angle maps are still refused, and say why
        for v in (:r_cylinder, :r_sphere, :ϕ)
            e = try projection(gas, [:sd, v]; los=[1.,2,3], pkw...); nothing catch err; err end
            @test e !== nothing
            @test occursin("slanted column", sprint(showerror, e))
        end

        # particles: :npart on the axis-aligned path returned a map of ones that looks like a count
        dp = DATASETS[:spiral_ugrid]
        part = getparticles(getinfo(dp.output, dp.path, verbose=false), verbose=false,
                            show_progress=false)
        @test_throws ArgumentError projection(part, [:sd, :npart]; direction=:z, pkw...)
        @test sum(projection(part, [:sd, :npart]; los=[1.,2,3], pkw...).maps[:npart]) > 0

        # parttypes must set the CAMERA too, not only what is drawn: orienting :faceon on the dark
        # matter gave the stars+DM axis, so parttypes=[:dm] and [:stars] shared one camera.
        dmsel = Mera._parttype_select(part, [:dm]); stsel = Mera._parttype_select(part, [:stars])
        @test count(dmsel) > 0 && count(stsel) > 0
        Ldm = projection(part, :sd, :Msol_pc2; parttypes=[:dm],    direction=:faceon, pkw...).los
        Lst = projection(part, :sd, :Msol_pc2; parttypes=[:stars], direction=:faceon, pkw...).los
        Lal = projection(part, :sd, :Msol_pc2; parttypes=[:all],   direction=:faceon, pkw...).los
        @test Ldm != Lst                       # two components, two axes
        @test Ldm != Lal
        for L in (Ldm, Lst, Lal)
            @test isapprox(sum(abs2, L), 1.0; rtol=1e-10)
        end
    end

    @testset "fov fixes the frame, whatever the selection fills" begin
        # `fov` promises a fixed camera-plane window. The frame used to be fitted to the data
        # that survived the sphere, so a star disc that does not fill it came back smaller than
        # the window and off-centre, and aperture=:square then cropped stars away (reported:
        # ±7 kpc of stars at fov=12, gas correctly ±12). The frame is now built from `fov`.
        dp   = DATASETS[:spiral_ugrid]
        finfo = getinfo(dp.output, dp.path, verbose=false)
        fgas  = gethydro(finfo, verbose=false, show_progress=false)
        fpart = getparticles(finfo, verbose=false, show_progress=false)
        fstars = getparticlemask(fpart, :stars; verbose=false)
        fkw = (los=[1.,2,3], center=[:bc], range_unit=:kpc, fov=12, fov_unit=:kpc,
               pxsize=[0.2,:kpc], verbose=false, show_progress=false)
        starmass(m) = sum(m.maps[:sd]) * (m.pixsize * m.scale.pc)^2

        sq_gas  = projection(fgas,  :sd, :Msol_pc2; aperture=:square, fkw...)
        sq_star = projection(fpart, :sd, :Msol_pc2; aperture=:square, mask=fstars, fkw...)
        for m in (sq_gas, sq_star)
            e = getextent(m, :kpc)
            @test all(isapprox.(abs.(e), 12; atol=0.2))          # ±fov on both axes
            @test isapprox(e[1] + e[2], 0; atol=1e-9)            # centred on `center`
            @test isapprox(e[3] + e[4], 0; atol=1e-9)
        end
        @test size(sq_gas.maps[:sd]) == size(sq_star.maps[:sd])  # one window, one pixel grid

        # nothing of this disc lies outside the square, so the square keeps what the circle keeps
        ci_star = projection(fpart, :sd, :Msol_pc2; aperture=:circle, mask=fstars, fkw...)
        @test isapprox(starmass(sq_star), starmass(ci_star); rtol=1e-12)
        # and the circle frame keeps every selected star: the total is the sphere's total
        insph = subregion(fpart, :sphere, radius=12., center=[:bc], range_unit=:kpc, verbose=false)
        smask = getparticlemask(insph, :stars; verbose=false)
        @test isapprox(starmass(ci_star), sum(getvar(insph, :mass, :Msol)[smask]); rtol=1e-10)

        # the same frame at every viewing angle, for points as for cells
        sizes = Set(size(projection(fpart, :sd, :Msol_pc2; inclination=55, azimuth=az, axis=:z,
                                    aperture=:circle, mask=fstars, center=[:bc], range_unit=:kpc,
                                    fov=12, fov_unit=:kpc, pxsize=[0.2,:kpc], verbose=false,
                                    show_progress=false).maps[:sd]) for az in 0:60:300)
        @test length(sizes) == 1
        # and rotation_sequence, which cuts its own sphere, holds the star frame too
        seq = rotation_sequence(fpart, :sd, :Msol_pc2; angles=0:60:300, inclination=55, axis=:z,
                                center=[:bc], fov=12, fov_unit=:kpc, aperture=:circle,
                                pxsize=[0.2,:kpc], mask=fstars)
        @test length(Set(size(m.maps[:sd]) for m in seq)) == 1
        @test size(seq[1].maps[:sd]) == first(sizes)
        # a mask must not move the frame either, also for :circle, where a grid frame keeps a
        # margin for its cells: masked and unmasked maps have to share one pixel grid
        dense = getvar(fgas, :rho) .> median(getvar(fgas, :rho))
        ci_all  = projection(fgas, :sd, :Msol_pc2; aperture=:circle, fkw...)
        ci_mask = projection(fgas, :sd, :Msol_pc2; aperture=:circle, mask=dense, fkw...)
        @test size(ci_all.maps[:sd]) == size(ci_mask.maps[:sd])
        @test ci_all.extent == ci_mask.extent
        # a sparse GAS selection had the same flaw: a thin depth slab still gets the whole window
        slab = projection(fgas, :sd, :Msol_pc2; aperture=:square, depth=0.5, depth_unit=:kpc, fkw...)
        @test size(slab.maps[:sd]) == size(sq_gas.maps[:sd])
    end

    @testset "gas and stars with the same fov share one pixel grid" begin
        # Under aperture=:circle the gas frame keeps a margin for its edge cells, so it is larger
        # than the star frame. Both frames now have an even pixel count about `center`, so their
        # pixel edges line up and matchframe puts one on the other exactly. With odd counts the
        # two grids could sit half a pixel apart.
        dp = DATASETS[:spiral_ugrid]
        finfo = getinfo(dp.output, dp.path, verbose=false)
        fgas  = gethydro(finfo, verbose=false, show_progress=false)
        fpart = getparticles(finfo, verbose=false, show_progress=false)
        for fov in (5.0, 5.07, 6.3), incl in (0, 37)
            kw = (inclination=incl, center=[:bc], fov=fov, fov_unit=:kpc, pxsize=[0.2, :kpc],
                  verbose=false, show_progress=false)
            g = projection(fgas,  :sd, :Msol_pc2; kw...)
            s = projection(fpart, :sd, :Msol_pc2; kw...)
            @test all(iseven, size(g.maps[:sd])) && all(iseven, size(s.maps[:sd]))
            d = (g.extent[1] - s.extent[1]) / s.pixsize
            @test isapprox(d, round(d); atol=1e-9)                 # the pixel edges line up
            sg = matchframe(s, g)
            @test size(sg.maps[:sd]) == size(g.maps[:sd])
            @test sg.extent == g.extent
            @test isapprox(sum(sg.maps[:sd]), sum(s.maps[:sd]); rtol=1e-12)   # nothing lost
            @test matchframe(sg, s).maps[:sd] == s.maps[:sd]       # and back again, exactly
            # the star pixels sit in the middle of the gas frame, unchanged
            oi = round(Int, (s.extent[1] - g.extent[1]) / s.pixsize)
            oj = round(Int, (s.extent[3] - g.extent[3]) / s.pixsize)
            ni, nj = size(s.maps[:sd])
            @test sg.maps[:sd][oi+1:oi+ni, oj+1:oj+nj] == s.maps[:sd]
            @test oi == size(g.maps[:sd], 1) - ni - oi                # as much margin on each side
        end

        kw = (inclination=37, center=[:bc], fov=5, fov_unit=:kpc, pxsize=[0.2, :kpc],
              verbose=false, show_progress=false)
        g = projection(fgas,  :sd, :Msol_pc2; kw...)
        s = projection(fpart, :sd, :Msol_pc2; kw...)
        # gas mass in the margin is outside the star frame: cutting it off warns
        @test_logs (:warn, r"dropped") matchframe(g, s)
        @test_logs matchframe(s, g)
        shifted = deepcopy(s); shifted.extent .+= s.pixsize / 2; shifted.cextent .+= s.pixsize / 2
        @test_throws ArgumentError matchframe(shifted, g)        # half a pixel apart
        coarse = projection(fpart, :sd, :Msol_pc2; kw..., pxsize=[0.4, :kpc])
        @test_throws ArgumentError matchframe(coarse, g)          # other pixel size
        tilted = projection(fpart, :sd, :Msol_pc2; kw..., inclination=50)
        @test_throws ArgumentError matchframe(tilted, g)          # other camera
        axis = projection(fpart, :sd, :Msol_pc2; pxsize=[0.2, :kpc], verbose=false, show_progress=false)
        @test_throws ArgumentError matchframe(axis, g)            # axis view vs camera view

        # the square crop cuts the same number of pixels from both sides, so the extent it reports
        # is where the kept pixels are; an odd difference used to shift them by half a pixel
        nx = size(g.maps[:sd], 1)
        for ntx_wanted in (nx - 7, nx - 10)
            c = deepcopy(g); c.maps[:sd] = Float64[i for i in 1:nx, j in 1:nx]
            Mera._rotseq_crop_square!(c, ntx_wanted * c.pixsize / 2)
            kept = c.maps[:sd][:, 1]
            @test kept[1] - 1 == nx - kept[end]                   # as many cut left as right
            @test isapprox(c.extent[2] - c.extent[1], length(kept) * c.pixsize; rtol=1e-12)
            @test isapprox(c.extent[1] + c.extent[2], g.extent[1] + g.extent[2]; atol=1e-12)
        end
    end

    @testset "slice: what a depth-buffer painter can honestly report per pixel" begin
        # A slice is NOT a deposit. Cells tile space, exactly one owns the point where the plane
        # crosses, and that one cell wins the pixel. So a cell COUNT is not available here and
        # would read 1 everywhere: asking for it would be asking the wrong question. What the
        # algorithm does know is which pixels it reached and how big the winning cell was.
        sl = slice(gas, :rho, :g_cm3; los=[1.,2,3], center=[:bc], pxsize=[1.0,:kpc], verbose=false)
        @test size(sl.coverage) == size(sl.map)
        @test size(sl.cellsize) == size(sl.map)
        @test sl.coverage == .!isnan.(sl.map)              # painted exactly where there is a value
        @test any(sl.coverage) && !all(sl.coverage)        # a tilted plane leaves corners empty
        @test all(isnan, sl.cellsize[.!sl.coverage])       # no winner, no cell size
        @test all(sl.cellsize[sl.coverage] .> 0)
        @test all(isfinite, sl.depth[sl.coverage])

        # the winning cell sizes must be real AMR cell sizes of this object
        levels = sort(unique(getvar(gas, :cellsize)))
        @test all(c -> any(isapprox(c, l; rtol=1e-9) for l in levels), unique(sl.cellsize[sl.coverage]))

        # AND THE POINT OF IT: comparing cellsize with pixsize says whether the map is
        # over-sampled. Shrink the pixel and the fraction of pixels finer than their own cell
        # has to rise, because the cells do not get any smaller.
        fine = Float64[]
        for px in (2.0, 1.0, 0.25)
            s2 = slice(gas, :rho, :g_cm3; los=[1.,2,3], center=[:bc], pxsize=[px,:kpc],
                       verbose=false)
            c = s2.cellsize[s2.coverage]
            push!(fine, count(c .> px) / length(c))
        end
        @test fine[1] < fine[2] < fine[3]
        @test fine[3] > 0.99            # at a quarter kpc every pixel is finer than its cell
    end

    @testset "particles: mode=:sum gives the total in each pixel" begin
        dp = DATASETS[:spiral_ugrid]
        part = getparticles(getinfo(dp.output, dp.path, verbose=false), verbose=false,
                            show_progress=false)
        Mtot = msum(part, :Msol)
        kw = (center=[:bc], pxsize=[1.0,:kpc], verbose=false, show_progress=false)

        # A particle has no volume, so projection(part, :mass) is the mass-weighted MEAN particle
        # mass, not a total. There was no way to ask for the total; now there is.
        for view in ((; direction=:z), (; los=[1.,2,3]))
            mean_map = projection(part, :mass, :Msol; view..., kw...)
            sum_map  = projection(part, :mass, :Msol; mode=:sum, view..., kw...)
            @test maps_mode_of(sum_map, :mass) == :sum
            @test sum(sum_map.maps[:mass]) > sum(filter(isfinite, mean_map.maps[:mass]))

            # ORACLE: it must equal the route the hint used to send people down, :sd times the
            # pixel area. Comparing to msum alone would hide a shared edge effect.
            p = projection(part, :sd, :Msol_pc2; view..., kw...)
            sd_mass = sum(p.maps[:sd]) * (p.pixsize * p.scale.pc)^2
            @test isapprox(sum(sum_map.maps[:mass]), sd_mass; rtol=1e-9)
            @test isapprox(sum(sum_map.maps[:mass]), Mtot; rtol=1e-3)
        end

        # off-axis it conserves exactly
        om = projection(part, :mass, :Msol; mode=:sum, los=[1.,2,3], kw...)
        @test isapprox(sum(om.maps[:mass]), Mtot; rtol=1e-9)

        # the default is untouched, and a typo is refused rather than read as :standard
        @test maps_mode_of(projection(part, :mass, :Msol; direction=:z, kw...), :mass) !=
              :sum
        @test_throws ArgumentError projection(part, :mass, :Msol; mode=:average,
                                              direction=:z, kw...)
    end

    @testset "split=true: partial cells carry their fraction" begin
        kw = (los=[1.,2,3], center=[:bc], pxsize=[1.0,:kpc], verbose=false, show_progress=false)

        # --- the fraction kernel, against a case with an exact answer --------------------------
        # Looking down z, a plane cutting a cube at height f leaves exactly f of its volume below.
        for f in (0.0, 0.25, 0.5, 0.75, 1.0)
            @test Mera._slab_fractions([0.0], [1.0], [0.,0,1], -10.0, -0.5 + f; nsub=64)[1] ≈ f atol=1e-9
        end
        # and it is a fraction for any tilt
        for w in ([1.,0,0], [1.,1,0]./sqrt(2), [1.,2,3]./sqrt(14))
            fr = Mera._slab_fractions([0.0, 0.0], [1.0, 1.0], w, -10.0, 0.0)
            @test all(0 .<= fr .<= 1)
            # exactly a half, for any tilt: a sub-point landing on the mid-plane counts half
            # to each side, which is what keeps this unbiased AND the slabs additive
            @test fr[1] ≈ 0.5 atol=1e-12
        end

        # --- depth: ADDITIVITY, the property a hard cut cannot have ---------------------------
        # Cut one slab into N adjacent pieces and re-sum. Each cell must be counted once in
        # total, no matter how many faces cross it.
        #
        # This is not a hypothetical: on a regular grid with a rational line of sight, whole
        # lattices of cells land EXACTLY on a face, and a closed cell-centre test counts every
        # one of them twice. On this galaxy that inflates the re-summed partition by 4 percent.
        ref_split = sum(projection(gas, :mass, :Msol; depth=[-40.,40.], depth_unit=:kpc,
                                   split=true, kw...).maps[:mass])
        ref_hard  = sum(projection(gas, :mass, :Msol; depth=[-40.,40.], depth_unit=:kpc,
                                   kw...).maps[:mass])
        for N in (2, 3, 4, 8)
            e = range(-40, 40, length=N+1)
            tot_s = sum(sum(projection(gas, :mass, :Msol; depth=[e[i],e[i+1]], depth_unit=:kpc,
                                       split=true, kw...).maps[:mass]) for i in 1:N)
            @test isapprox(tot_s, ref_split; rtol=1e-9)        # exactly additive
        end
        e2 = range(-40, 40, length=3)
        tot_h = sum(sum(projection(gas, :mass, :Msol; depth=[e2[i],e2[i+1]], depth_unit=:kpc,
                                   kw...).maps[:mass]) for i in 1:2)
        @test tot_h > ref_hard * 1.01          # the hard cut really does double-count the face

        # a thin slab must hold less than a thick one, either way round
        for sp in (false, true)
            m = [sum(projection(gas, :mass, :Msol; depth=d, depth_unit=:kpc, split=sp,
                                kw...).maps[:mass]) for d in (1, 4, 16)]
            @test m[1] < m[2] < m[3]
        end

        # --- fov: the map must equal the mass of the split sphere it selected ------------------
        for R in (5, 10, 20)
            t = msum(subregion(gas, sphere(float(R); center=[:bc], range_unit=:kpc);
                               split=true, verbose=false), :Msol)
            b = sum(projection(gas, :mass, :Msol; fov=R, fov_unit=:kpc, aperture=:circle,
                               split=true, kw...).maps[:mass])
            @test isapprox(b, t; rtol=1e-9)
            # whole cells at the rim overstate it, and most at the smallest radius
            a = sum(projection(gas, :mass, :Msol; fov=R, fov_unit=:kpc, aperture=:circle,
                               kw...).maps[:mass])
            @test a > b
        end

        # --- refine: the total must not move, only where the mass sits ----------------------
        # `split` gets the number right with a staircase edge; `refine` subdivides the cells the
        # sphere crosses so the edge sharpens. Refining resolves the boundary better, so the
        # selected mass converges; it must converge to what the same refined subregion holds.
        base = sum(projection(gas, :mass, :Msol; fov=5, fov_unit=:kpc, aperture=:circle,
                              split=true, kw...).maps[:mass])
        prev = base
        for R in (1, 2)
            got = sum(projection(gas, :mass, :Msol; fov=5, fov_unit=:kpc, aperture=:circle,
                                 split=true, refine=R, kw...).maps[:mass])
            truth = msum(subregion(gas, sphere(5.0; center=[:bc], range_unit=:kpc);
                                   split=true, refine=R, verbose=false), :Msol)
            @test isapprox(got, truth; rtol=1e-9)      # same answer as the explicit subregion
            @test abs(got - base) / base < 0.01        # it converges, it does not jump
            prev = got
        end
        # refine_to reaches the same place as the refine depth it implies
        @test isapprox(sum(projection(gas, :mass, :Msol; fov=5, fov_unit=:kpc, aperture=:circle,
                                      split=true, refine_to=[0.2,:kpc], kw...).maps[:mass]),
                       prev; rtol=1e-6)
        # and it is refused where it would mean nothing
        @test_throws ArgumentError projection(gas, :mass, :Msol; fov=5, fov_unit=:kpc,
                                              refine=2, kw...)                    # no split
        @test_throws ArgumentError projection(gas, :mass, :Msol; split=true, refine=2, kw...)  # no fov

        # split must keep working alongside the other fov keywords
        cold = getvar(gas, :T, :K) .< 1e4
        for extra in ((; ), (; mask=cold), (; depth=4, depth_unit=:kpc), (; aperture=:square))
            m = projection(gas, :mass, :Msol; fov=10, fov_unit=:kpc, split=true, extra..., kw...)
            @test sum(m.maps[:mass]) > 0 && all(isfinite, m.maps[:mass])
        end
        # and default off, so nothing already measured moves
        @test sum(projection(gas, :mass, :Msol; fov=10, fov_unit=:kpc, aperture=:circle,
                             kw...).maps[:mass]) !=
              sum(projection(gas, :mass, :Msol; fov=10, fov_unit=:kpc, aperture=:circle,
                             split=true, kw...).maps[:mass])
    end

    @testset "mask under fov: the two combine" begin
        kw = (los=[1.,2.,3.], center=[:bc], fov_unit=:kpc, pxsize=[1.0,:kpc],
              verbose=false, show_progress=false)
        cold = getvar(gas, :T, :K) .< 1e4
        @test 0 < count(cold) < length(cold)        # a mask that actually removes something

        # THE BUG: `fov` projects a subregion, so a mask cut for the full object has the wrong
        # length inside. It used to stop with "array-mask length does not match".
        full = projection(gas, :mass, :Msol; fov=8, aperture=:circle, kw...)
        cut  = projection(gas, :mass, :Msol; fov=8, aperture=:circle, mask=cold, kw...)
        # `fov` fixes the frame, so the mask does not change it: the two maps share one pixel
        # grid and can be compared pixel by pixel. (Without `fov` a mask still shrinks the frame.)
        @test size(cut.maps[:mass]) == size(full.maps[:mass])
        @test cut.extent == full.extent
        Mf, Mc = sum(full.maps[:mass]), sum(cut.maps[:mass])
        @test Mc < Mf                                # the mask removed mass
        @test Mc > 0                                 # but not all of it

        # and it is the RIGHT mass. Independent oracle: filter the object through the public
        # `filterdata` and project that, which must land on the same total as the mask keyword.
        pre = filterdata(gas, Below(:T, 1e4; unit=:K))
        @test length(pre.data) == count(cold)
        ref = projection(pre, :mass, :Msol; fov=8, aperture=:circle, kw...)
        @test isapprox(sum(ref.maps[:mass]), Mc; rtol=1e-9)

        # a mask must not silently disappear when it rides along with the other fov keywords
        rect = projection(gas, :mass, :Msol; fov=[8.,3.], aperture=:square, mask=cold, kw...)
        @test sum(rect.maps[:mass]) < sum(projection(gas, :mass, :Msol; fov=[8.,3.],
                                                     aperture=:square, kw...).maps[:mass])
        deep = projection(gas, :mass, :Msol; fov=8, aperture=:circle, depth=2, depth_unit=:kpc,
                          mask=cold, kw...)
        @test sum(deep.maps[:mass]) < Mc             # depth still bites through the mask

        # a wrong-length mask must still be refused rather than quietly truncated
        @test_throws ArgumentError projection(gas, :mass, :Msol; fov=8, aperture=:circle,
                                              mask=cold[1:end-1], kw...)

        # points carry the same bug and the same fix
        dp = DATASETS[:spiral_ugrid]
        part = getparticles(getinfo(dp.output, dp.path, verbose=false), verbose=false,
                            show_progress=false)
        young = getvar(part, :age, :Myr) .< 100
        if 0 < count(young) < length(young)
            pfull = projection(part, :mass, :Msol; fov=8, aperture=:circle, kw...)
            pcut  = projection(part, :mass, :Msol; fov=8, aperture=:circle, mask=young, kw...)
            @test sum(pcut.maps[:mass]) < sum(pfull.maps[:mass])
            @test sum(pcut.maps[:mass]) > 0
        end
    end

    @testset ":ncell / :npart count what fed each pixel" begin
        N = length(gas.data)
        kw = (los=[1.,2.,3.], center=[:bc], pxsize=[1.0,:kpc], verbose=false, show_progress=false)
        M = msum(gas, :Msol)
        # What the count MEANS depends on the kernel, and the test says so rather than assuming:
        #   :ngp       one event per cell, so the map sums to exactly the cell count
        #   :cic       up to four, the stencil pixels
        #   :overlap   one per SUB-POINT deposit, so a cell spread over many pixels counts many times
        #   :exact     one per pixel its footprint touches
        # Only :ngp has an exact identity; the others are sampling density and are bounded below.
        for b in (:ngp, :cic, :overlap, :exact)
            m = projection(gas, [:mass, :ncell], [:Msol, :standard]; binning=b, kw...)
            C = m.maps[:ncell]
            @test size(C) == size(m.maps[:mass])
            @test all(C .>= 0)
            @test sum(C) >= N - 1                 # every cell is deposited at least once
            b === :ngp && @test isapprox(sum(C), N; rtol=1e-9)
            b === :cic && @test sum(C) <= 4N + 1
            # and the counter must not have disturbed the value it rode along with
            @test isapprox(sum(m.maps[:mass]), M; rtol=1e-9)
        end

        # the counter belongs to the off-axis deposit. On the axis-aligned path there is none, and
        # returning a map of ones would look like a count, so it must refuse instead.
        @test_throws ArgumentError projection(gas, [:sd, :ncell]; direction=:z, center=[:bc],
                                              pxsize=[1.0,:kpc], verbose=false, show_progress=false)

        # ORDERING: :vlos and :σlos are handled in their own branch and never reach the deposit,
        # so allocating the counter on `first(selected_vars)` left it empty and :ncell came back a
        # ones-mask. Asking for :ncell second, behind :vlos, must still give a real count.
        mv = projection(gas, [:vlos, :ncell], [:km_s, :standard]; binning=:cic, kw...)
        @test sum(mv.maps[:ncell]) > N          # a count, not a 0/1 mask
        @test maximum(mv.maps[:ncell]) > 1

        # points: the same idea, and the count is what tells you a pixel holds a single particle
        dp = DATASETS[:spiral_ugrid]
        part = getparticles(getinfo(dp.output, dp.path, verbose=false), verbose=false, show_progress=false)
        Np = length(part.data); Mp = msum(part, :Msol)
        for b in (:ngp, :cic)
            m = projection(part, [:sd, :npart], [:Msol_pc2, :standard]; binning=b, kw...)
            C = m.maps[:npart]
            @test all(C .>= 0)
            # points have no footprint, so both kernels have an exact identity here
            b === :ngp && @test isapprox(sum(C), Np; rtol=1e-9)
            b === :cic && @test sum(C) <= 4Np + 1
            @test isapprox(sum(m.maps[:sd]) * (m.pixsize * part.scale.pc)^2, Mp; rtol=1e-6)
        end
    end

end
