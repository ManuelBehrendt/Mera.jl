# 54_clumpfind_synthetic_tests.jl  --  Structure finder on a synthetic ground-truth field
# ==============================================================================
# Builds the fully synthetic, data-free clump field from examples/synthetic_clumps.jl
# (a real Mera HydroDataType + PartDataType, no simulation files) whose clump population
# is known exactly, and scores every finder + feature against that ground truth. Runs in
# CI everywhere — no MERA_TEST_DATA required. This is the accuracy harness behind the
# documentation example (docs/src/clumpfind_synthetic.md).
# ==============================================================================

# `synthetic_clumps` / `save_`/`load_synthetic_clumps` are exported by Mera (src/functions/synthetic_clumps.jl).

@testset verbose=true "clumpfind on synthetic ground truth (data-free)" begin
    F   = synthetic_clumps()
    gas = F.gas; part = F.particles; truth = F.truth
    ll  = 2.0 / 2^7                     # ~2 cell widths
    thr = 5.0
    fof()  = ThresholdFoF(:rho;      threshold=thr, linking_length=ll)
    ws()   = DensityWatershed(:rho;  threshold=thr, linking_length=ll, persistence=30.0)
    pers() = PersistenceFinder(:rho; threshold=thr, linking_length=ll, persistence=30.0)

    @testset "the synthetic field is well-formed" begin
        @test gas isa Mera.HydroDataType && part isa Mera.PartDataType
        @test length(truth) == 8
        @test maximum(getvar(gas, :rho, :nH)) > 100        # dense cores present
        @test all(t -> t.mass > 0, truth)
        # positions recoverable in kpc (box = 1 kpc)
        xr = extrema(getvar(gas, :x, :kpc));  @test 0.0 < xr[1] && xr[2] < 1.0
    end

    @testset "recovery vs ground truth (ARI / completeness / purity)" begin
        P    = Mera._make_points(gas, :rho; threshold=thr, threshold_unit=:standard)
        tlab = [F.true_label(P.x[i], P.y[i], P.z[i]) for i in eachindex(P.x)]
        for fdr in (fof(), ws(), pers(), Dendrogram(:rho; threshold=thr, linking_length=ll, min_delta=30.0))
            flab, _ = Mera._label(fdr, P)
            rec = clump_recovery(flab, tlab)
            @test rec.ari > 0.85               # strong agreement with the injected clumps
            @test rec.completeness > 0.9
            @test rec.purity > 0.8
        end
    end

    @testset "FoF recovers the isolated clumps and conserves mass" begin
        cat = clumpfind(gas, fof())
        @test cat isa ClumpCatalog
        @test 6 <= cat.nclumps <= 8                          # 8 truth clumps, pair may merge
        @test issorted([c.mass for c in cat]; rev=true)
        # every selected cell is accounted for: Σ clump mass == selected mass
        sel = getvar(gas, :rho, :standard) .>= thr
        @test isapprox(sum(c.mass for c in cat),
                       sum(getvar(gas, :mass, :Msol)[sel]); rtol=1e-6)
        # the most massive recovered clump sits on truth clump A (0.25,0.25,0.5)
        c1 = cat[1]
        @test all(abs.(c1.com .- (0.25,0.25,0.5)) .< 0.03)
    end

    @testset "a linking length in the wrong unit is pointed out" begin
        function printed(f)
            Mera.reset_hints()
            mktemp() do file, io
                redirect_stdout(f, io); flush(io); read(file, String)
            end
        end
        wrong = "reaches across the whole selection"
        @test !occursin(wrong, printed(() -> clumpfind(gas, fof())))
        # 0.2 kpc, but the same box is only 1 pc wide: everything is within reach of everything
        small = deepcopy(gas); small.info.scale.kpc /= 1000
        for find in (o -> clumpfind(o, :rho; threshold=thr, linking_length=0.2),
                     o -> clumpfind([(obj=o, field=:rho, threshold=thr, name=:gas)]; linking_length=0.2))
            catalog = Ref{ClumpCatalog}()
            @test occursin(wrong, printed(() -> catalog[] = find(small)))
            @test length(catalog[]) == 1 && catalog[][1].n_members == count(>=(thr), getvar(gas, :rho))
        end
    end

    @testset "3-D: clumps overlapping in projection are separated by depth" begin
        # clump E (z=0.25) sits almost directly under the G1/G2 pair (z=0.75); they overlap
        # in the x-y projection (Δxy ≈ 0.02 kpc) but the 3-D finder separates them by z.
        d3(a,b)   = sqrt(sum((a .- b).^2))
        cat       = clumpfind(gas, fof())
        nearE(c)  = d3(c.com, (0.50,0.50,0.25)) < 0.05                       # the low clump
        nearTop(c)= 0.40<c.com[1]<0.62 && 0.45<c.com[2]<0.60 && 0.68<c.com[3]<0.82  # pair, z≈0.75
        @test count(nearE, cat.clumps) == 1                                 # E is its own clump…
        @test any(nearTop, cat.clumps)                                      # …distinct from the pair above
        @test maximum(c.com[3] for c in cat.clumps) - minimum(c.com[3] for c in cat.clumps) > 0.4  # spread in z
        # a 2-D projection collapses the depth → E and the pair land on the same sky pixel
        sd = projection(gas, :sd, :Msol_pc2; res=128, center=[:bc], verbose=false, show_progress=false)
        @test sd.maps[:sd][64, 64] > 0      # the stacked column at (x,y)≈(0.5,0.5) is non-empty
    end

    @testset "boundedness separates cold (bound) from hot (unbound)" begin
        cat = clumpfind(gas, fof(); boundedness=true, egrav=:tree)
        @test all(haskey(c, :alpha_vir) && haskey(c, :bound) for c in cat)
        # the hot clump (truth :Fhot at ~0.5,0.18,0.78, vsig=28) must be unbound...
        hot = argmin([sum((c.com .- (0.5,0.18,0.78)).^2) for c in cat.clumps])
        @test cat[hot].bound == false && cat[hot].alpha_vir > 2
        # ...and every cold clump bound with a much smaller virial parameter
        cold = [c for c in cat.clumps if c !== cat[hot]]
        @test all(c.bound for c in cold)
        @test maximum(c.alpha_vir for c in cold) < cat[hot].alpha_vir
    end

    @testset "bound_only needs no other keyword" begin
        every = clumpfind(gas, fof(); boundedness=true, egrav=:tree)
        bound = clumpfind(gas, fof(); bound_only=true, egrav=:tree)
        @test 0 < bound.nclumps == count(c -> c.bound, every) < every.nclumps
        @test [c.mass for c in bound] == [c.mass for c in every if c.bound]
        # the same with several components, where unbinding adds the energies as well
        several(; kw...) = clumpfind([(name=:gas, obj=gas, field=:rho, threshold=thr)]; linking_length=ll, egrav=:tree, kw...)
        @test several(bound_only=true).nclumps == bound.nclumps
        @test all(haskey(c, :alpha_vir) for c in several(iterative_unbinding=true))
    end

    @testset "validator chain drops the unbound clump" begin
        nall   = clumpfind(gas, fof()).nclumps
        nbound = clumpfind(gas, fof(); validators=[Bound(:tree)]).nclumps
        nvir   = clumpfind(gas, fof(); validators=[Bound(:tree), VirialBelow(2.0)]).nclumps
        @test nbound == nall - 1                 # exactly the hot clump removed
        @test nvir <= nbound
        @test all(c.alpha_vir < 2.0 for c in clumpfind(gas, fof(); validators=[Bound(:tree), VirialBelow(2.0)]))
    end

    @testset "deblending: watershed/persistence split the touching pair, FoF merges it" begin
        near(c) = 0.40 < c.com[1] < 0.62 && 0.45 < c.com[2] < 0.60 && 0.68 < c.com[3] < 0.82
        @test count(near, clumpfind(gas, fof()).clumps)  == 1     # G1+G2 merged
        @test count(near, clumpfind(gas, ws()).clumps)   == 2     # split along the saddle
        @test count(near, clumpfind(gas, pers()).clumps) == 2
    end

    @testset "substructure tree finds the two cores inside the merged pair" begin
        csub = clumpfind(gas, :rho; threshold=thr, linking_length=ll, substructure=true)
        @test any(get(c, :n_subclumps, 0) == 2 for c in csub.clumps)
    end

    @testset "parameter sensitivity: linking length, persistence, threshold" begin
        h  = 1/128
        Pf = Mera._make_points(gas, :rho; threshold=5.0, threshold_unit=:standard)
        tl = [F.true_label(Pf.x[i], Pf.y[i], Pf.z[i]) for i in eachindex(Pf.x)]
        ari(llen) = clump_recovery(first(Mera._label(ThresholdFoF(:rho; threshold=5.0, linking_length=llen), Pf)), tl).ari
        nfof(llen; thr2=5.0) = clumpfind(gas, ThresholdFoF(:rho; threshold=thr2, linking_length=llen); min_members=3).nclumps
        # linking length: below the cell size nothing links; a wide stable plateau; then over-merging
        @test nfof(0.5h) == 0                          # < cell spacing → all singletons, filtered out
        @test ari(2h) > 0.8                            # stable plateau (robust to the exact value)
        @test ari(2h) > ari(0.5)                       # a too-large ll fuses clumps and destroys the partition
        @test nfof(0.5) < nfof(2h)                     # … collapsing the catalog toward one blob
        # persistence: small contrast splits the touching pair, large contrast merges it
        near(c) = 0.40 < c.com[1] < 0.62 && 0.45 < c.com[2] < 0.60 && 0.68 < c.com[3] < 0.82
        wpers(p) = count(near, clumpfind(gas, DensityWatershed(:rho; threshold=5.0, linking_length=2h, persistence=p)).clumps)
        @test wpers(50.0)  == 2                        # below the saddle prominence (~150) → split
        @test wpers(250.0) == 1                        # above it → merged
        # threshold: raising it sharpens purity but drops the low-mass clumps (completeness falls)
        @test nfof(2h; thr2=150.0) < nfof(2h; thr2=5.0)
    end

    @testset "dendrogram hierarchy attaches a merge tree" begin
        ch = clumpfind(gas, Dendrogram(:rho; threshold=thr, linking_length=ll, min_delta=20.0); hierarchy=true)
        @test ch.tree !== nothing
        @test length(ch.tree) > ch.nclumps                # internal nodes + leaves
        @test length(Mera.leaves(ch.tree)) == ch.nclumps
    end

    @testset "mass function is monotone and spans the injected range" begin
        cat = clumpfind(gas, fof())
        m, n = clump_massfunction(cat; cumulative=true)
        @test length(m) == cat.nclumps
        @test issorted(m)                                  # ascending mass
        @test issorted(n; rev=true)                        # N(≥M) non-increasing
    end

    @testset "phase-space FoF splits the kinematic stream" begin
        cps = clumpfind(part, PhaseSpaceFoF(:mass; threshold=0.0,
                        linking_length_pos=0.12, linking_length_vel=40.0))
        @test cps.nclumps >= 2                             # the ±120 km/s clouds separate
    end

    @testset "2D connected components on a projection map" begin
        sd = projection(gas, :sd, :Msol_pc2; res=128, center=[:bc], verbose=false, show_progress=false)
        c2d = clumpfind(sd, :sd; threshold=maximum(sd.maps[:sd])/20, connectivity=8)
        @test c2d isa ClumpCatalog && c2d.meta.dim == Symbol("2D")
        @test c2d.nclumps >= 4
        # getextent on a projection result: .extent/.cextent are code length units; getextent scales them
        @test getextent(sd) == sd.extent                                    # :standard == code units
        @test getextent(sd, :kpc) ≈ sd.extent .* sd.scale.kpc               # physical axes for an Msol/pc² map
        @test getextent(sd, :pc)  ≈ getextent(sd, :kpc) .* 1e3              # pc = 1000 × kpc
        @test getextent(sd, :kpc; center=true) ≈ sd.cextent .* sd.scale.kpc # centre-relative
    end

    @testset "multi-field gas + particles" begin
        cmf = clumpfind([(name=:gas, obj=gas, field=:rho, threshold=thr),
                         (name=:stars, obj=part, field=:mass, threshold=0.0)]; linking_length=4*ll)
        @test cmf isa ClumpCatalog && cmf.meta.dim == Symbol("3D-multi")
        @test cmf.nclumps >= 1
    end

    # ----- backgrounds & noise: distinguishing clumps from a structured ISM floor -----
    dist(a,b) = sqrt(sum((a .- b).^2))
    detected(cat, tr) = count(t -> any(dist(c.peak_pos, t.pos) < 0.05 for c in cat.clumps), tr)

    @testset "noisy floor: turbulent ISM below the threshold is rejected" begin
        Gn  = synthetic_clumps(noise=0.35, lmax=6)            # 35% log-normal density noise on a flat floor
        cat = clumpfind(Gn.gas, ThresholdFoF(:rho; threshold=5.0, linking_length=2.0/2^6); min_members=15)
        fp  = count(c -> all(dist(c.peak_pos, t.pos) >= 0.05 for t in Gn.truth), cat.clumps)
        @test detected(cat, Gn.truth) >= 6                   # resolved clumps recovered despite the noise
        @test fp == 0                                        # floor (≪ threshold) yields no spurious clumps
    end

    @testset "structured ISM disk: contrast finders beat a fixed threshold" begin
        G    = synthetic_clumps(background=:galaxy, noise=0.2, lmax=6)  # clumps embedded in an exp. disk
        gasg = G.gas; tr = G.truth; thr2 = 4.0; llg = 2.0/2^6
        nsel = count(>=(thr2), getvar(gasg, :rho, :standard))
        # a fixed low threshold fuses the diffuse disk + clumps into a couple of giant blobs
        cfof = clumpfind(gasg, ThresholdFoF(:rho; threshold=thr2, linking_length=llg); min_members=20)
        @test detected(cfof, tr) <= 3
        @test maximum(c.n_members for c in cfof.clumps) > 0.5*nsel        # one blob dominates the field
        # density-contrast finders separate the clumps from the smooth floor (prominence pruning)
        for fdr in (DensityWatershed(:rho;  threshold=thr2, linking_length=llg, persistence=20.0),
                    Dendrogram(:rho;        threshold=thr2, linking_length=llg, min_delta=20.0),
                    PersistenceFinder(:rho; threshold=thr2, linking_length=llg, persistence=20.0))
            cat = clumpfind(gasg, fdr; min_members=20)
            @test detected(cat, tr) >= 7                     # ≥7/8 clumps recovered from the disk
            @test detected(cat, tr) > detected(cfof, tr)     # strictly better than the fixed threshold
        end
    end

    @testset "the dataset round-trips (save -> load)" begin
        dir = mktempdir()
        fn  = save_synthetic_clumps(dir)
        @test isfile(fn)
        D = load_synthetic_clumps(dir)
        @test length(D.gas.data) == length(gas.data)
        @test length(D.particles.data) == length(part.data)
        # the reloaded object behaves identically under clumpfind
        @test clumpfind(D.gas, fof()).nclumps == clumpfind(gas, fof()).nclumps
        # download=true makes a missing file without a network, in a folder or under a name of its own
        for place in (mktempdir(), joinpath(mktempdir(), "new", "field.jld2"))
            @test load_synthetic_clumps(place; download=true).gas.data == gas.data
        end
        @test_throws "not found" load_synthetic_clumps(mktempdir())
    end

    @testset "HDBSCAN runs with noise labels (no out-of-bounds)" begin
        # HDBSCAN is the only finder that emits noise labels (== 0). The main labelling loop must
        # skip them — otherwise `members[0]` was an out-of-bounds write masked by `@inbounds`,
        # corrupting an adjacent array → a cryptic ConcurrencyViolationError. Guard the regression.
        cat = clumpfind(gas, HDBSCANFinder(:rho; threshold=thr, linking_length=ll, min_cluster_size=8))
        @test cat isa ClumpCatalog                           # returns a catalog instead of throwing
        @test all(c -> c.n_members >= 1, cat.clumps)         # member lists well-formed (no corruption)
        @test cat.nclumps >= 1                               # finds at least one cluster on the synthetic field
    end
end
