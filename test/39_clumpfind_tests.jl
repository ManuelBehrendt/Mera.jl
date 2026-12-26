# 39_clumpfind_tests.jl  --  Density-threshold clumpfinder (v1)
# ==============================================================================
# The FoF (3D) and connected-component (2D) kernels are tested on synthetic data
# (no simulation needed); the public clumpfind methods are exercised on :spiral_ugrid.

@testset verbose=true "clumpfind" begin

    @testset "FoF / connected-component kernels (data-free)" begin
        # two well-separated 1D point groups → two clumps at small linking length
        x = [0.0, 0.1, 0.2, 10.0, 10.1]; y = zeros(5); z = zeros(5)
        lbl, k = Mera._fof3d(x, y, z, 0.5)
        @test k == 2
        @test lbl[1] == lbl[2] == lbl[3] && lbl[4] == lbl[5] && lbl[1] != lbl[4]
        # a large linking length merges everything into one
        @test Mera._fof3d(x, y, z, 100.0)[2] == 1
        # isolated points (tiny linking length) → each its own clump
        @test Mera._fof3d(x, y, z, 0.01)[2] == 5

        # 2D connected components: two separated blobs (8-connectivity)
        mask = falses(10, 10); mask[2:3, 2:3] .= true; mask[7:8, 7:8] .= true
        parent, lin = Mera._cc2d(mask, 8)
        roots = unique([Mera._uf_find(parent, lin(i, j)) for j in 1:10 for i in 1:10 if mask[i, j]])
        @test length(roots) == 2
        # a diagonal touch is one region under 8-connectivity but two under 4
        md = falses(5, 5); md[2, 2] = true; md[3, 3] = true
        p8, l8 = Mera._cc2d(md, 8)
        @test Mera._uf_find(p8, l8(2, 2)) == Mera._uf_find(p8, l8(3, 3))
        p4, l4 = Mera._cc2d(md, 4)
        @test Mera._uf_find(p4, l4(2, 2)) != Mera._uf_find(p4, l4(3, 3))
    end

    if !DATA_AVAILABLE
        @warn "Skipping data-backed clumpfind tests - simulation data not available"
        @test_skip "Simulation data not available"
    else
        dc = DATASETS[:spiral_ugrid]
        info = getinfo(dc.output, dc.path, verbose=false)
        gas = gethydro(info, verbose=false, show_progress=false)

        @testset "3D hydro FoF + catalog" begin
            thr = maximum(getvar(gas, :rho, :nH)) / 10
            cat = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=0.5)
            @test cat isa ClumpCatalog && length(cat) == cat.nclumps
            @test cat.meta.dim == Symbol("3D")
            if cat.nclumps > 0
                c = cat[1]
                @test c.mass > 0 && c.n_members >= 1 && c.peak >= thr && c.radius >= 0
                @test length(c.com) == 3 && c.id == 1
                @test issorted([cl.mass for cl in cat]; rev=true)            # most-massive first
                # every member accounted for: Σ clump mass == selected mass
                selmask = getvar(gas, :rho, :nH) .>= thr
                @test isapprox(sum(cl.mass for cl in cat),
                               sum(getvar(gas, :mass, :Msol)[selmask]); rtol=1e-6)
            end
            # empty result when threshold above the maximum
            @test clumpfind(gas, :rho; threshold=1e30, threshold_unit=:nH, linking_length=0.5).nclumps == 0
            # min_members filters singletons
            cbig = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=0.5, min_members=3)
            @test all(cl.n_members >= 3 for cl in cbig)
        end

        @testset "validator chain == boundedness kwargs (+ predicate cuts)" begin
            fdr() = DensityWatershed(:rho; threshold=maximum(getvar(gas,:rho,:nH))/10, threshold_unit=:nH, linking_length=0.5)
            # a Bound+MinMembers chain reproduces the equivalent boundedness kwargs byte-for-byte
            ckw = clumpfind(gas, fdr(); boundedness=true, bound_only=true, egrav=:tree,
                            iterative_unbinding=true, min_members=3)
            cval = clumpfind(gas, fdr(); validators=[MinMembers(3), Bound(:tree; iterative=true)])
            @test cval.nclumps == ckw.nclumps
            @test Float64[cl.mass for cl in cval] ≈ Float64[cl.mass for cl in ckw]
            @test all(cl.n_members >= 3 && cl.bound for cl in cval)
            # predicate validators only shrink the catalog (AND-chain), and respect the cut
            cmass = clumpfind(gas, fdr(); validators=[Bound(:tree), MassAbove(0.0)])
            @test cmass.nclumps <= clumpfind(gas, fdr(); validators=[Bound(:tree)]).nclumps
            cvir = clumpfind(gas, fdr(); validators=[Bound(:tree), VirialBelow(2.0)])
            @test all(cl.alpha_vir < 2.0 for cl in cvir)
            # VirialBelow with no Bound/boundedness ⇒ no alpha_vir ⇒ clear error
            @test_throws ArgumentError clumpfind(gas, fdr(); validators=[VirialBelow(2.0)])
        end

        @testset "3D particle FoF" begin
            p = getparticles(info, verbose=false, show_progress=false)
            cat = clumpfind(p, :mass; threshold=0.0, linking_length=1.0)
            @test cat isa ClumpCatalog && cat.meta.n_selected == length(p.data)
        end

        @testset "2D connected components on a projection map" begin
            sd = projection(gas, :sd, :Msol_pc2; res=128, center=[:bc], verbose=false, show_progress=false)
            pk = maximum(sd.maps[:sd])
            cat = clumpfind(sd, :sd; threshold=pk/5, connectivity=8)
            @test cat isa ClumpCatalog && cat.meta.dim == Symbol("2D")
            if cat.nclumps > 0
                @test cat[1].n_members >= 1 && cat[1].mass > 0 && cat[1].peak >= pk/5
                @test length(cat[1].com) == 2
            end
            @test_throws ArgumentError clumpfind(sd, :not_a_field; threshold=1.0)
        end

        @testset "mass function + ClumpCard" begin
            thr = maximum(getvar(gas, :rho, :nH)) / 50
            cat = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=3.0)
            mc, N = clump_massfunction(cat; nbins=6)
            @test sum(N) == cat.nclumps && length(mc) == 6
            ms, Ngt = clump_massfunction(cat; cumulative=true)
            @test Ngt[1] == cat.nclumps && issorted(ms)
            # ClumpCard inside a report
            rep = report(ReportPlan(dc.output; path=dc.path, cards=[
                ClumpCard(:hydro, :rho; threshold=thr, threshold_unit=:nH, linking_length=3.0, label="cl")
            ]); output=:none, verbose=false)
            @test rep.cards[1].func == :clumps
            @test rep.cards[1].data.nclumps == cat.nclumps
            @test rep.cards[1].data.catalog isa ClumpCatalog
            # columnar export
            tbl = clumptable(cat)
            @test length(tbl.id) == cat.nclumps && haskey(tbl, :mass) && haskey(tbl, :com_x)
            @test tbl.mass == [c.mass for c in cat.clumps]
            @test clumptable(clumpfind(gas, :rho; threshold=1e30, threshold_unit=:nH, linking_length=1.0)).id == Int[]
        end

        @testset "gravitational boundedness" begin
            thr = maximum(getvar(gas, :rho, :nH)) / 30
            cat = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=4.0,
                            boundedness=true)
            @test cat.meta.boundedness
            for c in cat
                @test haskey(c, :e_kin) && haskey(c, :e_grav) && haskey(c, :bound)
                @test c.e_kin >= 0 && c.e_therm >= 0 && c.e_grav >= 0
                @test c.bound == ((c.e_kin + c.e_therm) < c.e_grav)
                c.e_grav > 0 && @test isapprox(c.alpha_vir, 2c.e_kin / c.e_grav; rtol=1e-9)
            end
            # direct vs approx both produce positive binding energy
            cd = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=4.0,
                           boundedness=true, egrav=:direct)
            @test all(c.e_grav >= 0 for c in cd)
            # bound_only is a subset selected by the bound flag
            ball = cat; bonly = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH,
                           linking_length=4.0, boundedness=true, bound_only=true)
            @test bonly.nclumps == count(c -> c.bound, ball.clumps)
        end

        @testset "multi-field (gas + stars + dm)" begin
            parts = getparticles(info, verbose=false, show_progress=false)
            thr = maximum(getvar(gas, :rho, :nH)) / 50
            cat = clumpfind([
                (obj=gas,   field=:rho,  threshold=thr, threshold_unit=:nH, name=:gas),
                (obj=parts, field=:mass, threshold=0.0, name=:stars, mask=o->getvar(o,:birth) .> 0),
                (obj=parts, field=:mass, threshold=0.0, name=:dm,    mask=o->getvar(o,:birth) .<= 0),
            ]; linking_length=3.0)
            @test cat.meta.dim == Symbol("3D-multi") && cat.meta.components == (:gas, :stars, :dm)
            c = cat[1]
            @test haskey(c.components, :gas) && haskey(c.components, :dm)
            @test isapprox(c.mass, c.components.gas.mass + c.components.stars.mass + c.components.dm.mass; rtol=1e-6)
            @test c.n_members == c.components.gas.n + c.components.stars.n + c.components.dm.n
        end

        @testset "overlap deblending" begin
            # synthetic two-peak blob joined by a saddle → splits in two
            xs = Float64[]; ys = Float64[]; zs = Float64[]; fs = Float64[]
            for (cx, pk) in [(0.0, 10.0), (5.0, 9.0)], d in -0.3:0.15:0.3
                push!(xs, cx + d); push!(ys, 0.0); push!(zs, 0.0); push!(fs, pk - abs(d) * 3)
            end
            for x in 0.6:0.4:4.4
                push!(xs, x); push!(ys, 0.0); push!(zs, 0.0); push!(fs, 1.0 + abs(x - 2.5))
            end
            mem = collect(1:length(xs))
            @test length(Mera._peaks3d(mem, xs, ys, zs, fs, 2.0)) == 2
            @test length(Mera._deblend3d(mem, xs, ys, zs, fs, 2.0)) == 2
            # on data: deblend never reduces clump count and conserves total mass
            thr = maximum(getvar(gas, :rho, :nH)) / 50
            c0 = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=4.0)
            c1 = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=4.0, deblend=true)
            @test c1.nclumps >= c0.nclumps && c1.meta.deblend
            @test isapprox(sum(c.mass for c in c0), sum(c.mass for c in c1); rtol=1e-6)
            # 2D map deblend
            sd = projection(gas, :sd, :Msol_pc2; res=128, center=[:bc], verbose=false, show_progress=false)
            pk = maximum(sd.maps[:sd])
            m1 = clumpfind(sd, :sd; threshold=pk/20, deblend=true)
            @test m1.meta.deblend && m1.nclumps >= clumpfind(sd, :sd; threshold=pk/20).nclumps
        end

        @testset "watershed deblending + bound-substructure trees" begin
            # synthetic: density-descending watershed partitions a two-peak+saddle blob into 2 basins
            xs = Float64[]; ys = Float64[]; zs = Float64[]; fs = Float64[]
            for (cx, pk) in [(0.0, 10.0), (5.0, 9.0)], d in -0.3:0.15:0.3
                push!(xs, cx + d); push!(ys, 0.0); push!(zs, 0.0); push!(fs, pk - abs(d) * 3)
            end
            for x in 0.6:0.4:4.4
                push!(xs, x); push!(ys, 0.0); push!(zs, 0.0); push!(fs, 1.0 + abs(x - 2.5))
            end
            mem = collect(1:length(xs))
            ws = Mera._watershed3d(mem, xs, ys, zs, fs, 0.6)
            @test length(ws) == 2 && sum(length, ws) == length(mem)          # partition, no members lost
            @test sort(vcat(ws...)) == sort(mem)

            thr = maximum(getvar(gas, :rho, :nH)) / 50
            # 3D watershed deblend: mass-conserving, never fewer clumps than no-deblend
            c0 = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=4.0)
            cw = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=4.0, deblend=:watershed)
            @test cw.meta.deblend == :watershed && cw.nclumps >= c0.nclumps
            @test isapprox(sum(c.mass for c in c0), sum(c.mass for c in cw); rtol=1e-6)
            # 2D watershed deblend conserves the area-integral (Meyer flood + nearest-seed fallback)
            sd = projection(gas, :sd, :Msol_pc2; res=128, center=[:bc], verbose=false, show_progress=false)
            pk = maximum(sd.maps[:sd])
            mw = clumpfind(sd, :sd; threshold=pk/20, deblend=:watershed)
            @test mw.meta.deblend == :watershed
            @test isapprox(sum(c.mass for c in clumpfind(sd, :sd; threshold=pk/20)),
                           sum(c.mass for c in mw); rtol=1e-6)

            # bound-substructure tree: top clumps gain bound fields + nested bound subclumps
            ct = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=4.0, substructure=true)
            @test ct.meta.substructure
            for c in ct
                @test haskey(c, :bound) && haskey(c, :n_subclumps) && haskey(c, :subclumps)
                @test c.n_subclumps == length(c.subclumps)
                for sc in c.subclumps
                    @test sc.bound                                            # only self-bound kept
                    @test sc.n_members <= c.n_members && sc.mass <= c.mass * (1 + 1e-9)
                end
            end
            # n_subclumps surfaces in the columnar table
            @test haskey(clumptable(ct), :n_subclumps)
        end

        @testset "all 7 finders via the public clumpfind(obj, finder) API" begin
            thr = maximum(getvar(gas, :rho, :nH)) / 10
            ll = 0.5
            finders = (
                ThresholdFoF(:rho; threshold=thr, threshold_unit=:nH, linking_length=ll),
                DensityWatershed(:rho; threshold=thr, threshold_unit=:nH, linking_length=ll, persistence=0.0),
                Mera.Dendrogram(:rho; threshold=thr, threshold_unit=:nH, linking_length=ll, min_delta=0.0),
                GraphSegFinder(:rho; threshold=thr, threshold_unit=:nH, linking_length=ll, scale=1.0),
                HDBSCANFinder(:rho; threshold=thr, threshold_unit=:nH, linking_length=ll, min_cluster_size=5),
                PhaseSpaceFoF(:rho; threshold=thr, threshold_unit=:nH, linking_length_pos=ll, linking_length_vel=100.0),
                PersistenceFinder(:rho; threshold=thr, threshold_unit=:nH, linking_length=ll, persistence=0.0),
            )
            for fdr in finders
                cat = clumpfind(gas, fdr)                                     # public finder-object API
                @test cat isa ClumpCatalog
                @test cat.meta.finder == nameof(typeof(fdr))                  # the finder actually dispatched
                @test cat.meta.dim == Symbol("3D")
                @test all(cl.mass > 0 && cl.n_members >= 1 for cl in cat)
            end
            # Dendrogram hierarchy=true returns the merger tree
            dcat = clumpfind(gas, Mera.Dendrogram(:rho; threshold=thr, threshold_unit=:nH, linking_length=ll); hierarchy=true)
            @test dcat.tree isa StructureTree

            # boundedness options through the public API (previously only private kernels tested)
            ftf = ThresholdFoF(:rho; threshold=thr, threshold_unit=:nH, linking_length=ll)
            @test clumpfind(gas, ftf; boundedness=true, egrav=:tree).nclumps >= 0          # Barnes-Hut path
            @test clumpfind(gas, ftf; boundedness=true, softening=0.05).nclumps >= 0       # softened kernel
            cu = clumpfind(gas, ftf; iterative_unbinding=true)                              # SUBFIND unbinding
            @test cu isa ClumpCatalog && all(haskey(c, :bound) for c in cu)
        end

        @testset "validation guards fail loudly (not silently)" begin
            thr = maximum(getvar(gas, :rho, :nH)) / 10
            f = ThresholdFoF(:rho; threshold=thr, threshold_unit=:nH, linking_length=0.5)
            # tidal without substructure → clear error (was an opaque merge(nothing,...) MethodError)
            @test_throws ArgumentError clumpfind(gas, f; tidal=true)
            @test_throws ArgumentError clumpfind(gas, f; tidal=:tensor)        # also needs gravity + substructure
            # PhaseSpaceFoF as a deblender → rejected (deblending is position-only)
            @test_throws ArgumentError clumpfind(gas, f; substructure=false,
                deblend=PhaseSpaceFoF(:rho; threshold=thr, threshold_unit=:nH, linking_length_pos=0.5, linking_length_vel=100.0))
            # field=:rho on particles → targeted hint, not a cryptic getvar error
            p = getparticles(info, verbose=false, show_progress=false)
            @test_throws ArgumentError clumpfind(p, :rho; threshold=1.0, linking_length=0.5)
        end

        @testset "clumpplot / massfunctionplot recipes (graceful without Makie)" begin
            thr = maximum(getvar(gas, :rho, :nH)) / 1000
            cat = clumpfind(gas, :rho; threshold=thr, threshold_unit=:nH, linking_length=2.0, min_members=3)
            @test cat.nclumps > 0
            if Base.find_package("CairoMakie") === nothing
                @test_throws Exception clumpplot(cat)                          # friendly "load a backend" error
                @test_throws Exception massfunctionplot(cat)
                @test_throws Exception overviewplot(gas)
            else
                @eval using CairoMakie
                f1 = clumpplot(cat); @test occursin("Figure", string(typeof(f1)))
                f2 = massfunctionplot(cat; cumulative=true); @test occursin("Figure", string(typeof(f2)))
                # visual statistics overview (AMR cells + particles)
                fo = overviewplot(gas); @test occursin("Figure", string(typeof(fo)))
                po = getparticles(info, verbose=false, show_progress=false)
                fp = overviewplot(po); @test occursin("Figure", string(typeof(fp)))
                # isothermal gas fills one row of the phase diagram, not the whole axis with rounding noise
                ext = Base.get_extension(Mera, :MeraMakieExt)
                x = 10.0 .^ range(-2, 2, length=1000); T = (x .* 0.7 ./ 3) ./ x
                _, _, H = ext._ov_hist2d(x, T, nothing, 60; log=(true, true))
                @test length(unique(T)) > 1 && sum(H) == 1000 && count(>(0), sum(H; dims=1)) == 1
                # a clump is drawn where its mass lies on the map, in the unit of the catalog and from any side
                dense = getvar(gas, :rho, :nH) .>= thr
                one = (clumps=[(com=center_of_mass(gas, :pc; mask=dense),)],)
                for view in ((;), (los=[1, 0, 0],), (inclination=60, azimuth=40), (inclination=30, center=[0.45, 0.5, 0.55]))
                    m = projection(gas, :mass; mode=:sum, res=128, mask=dense, view..., verbose=false, show_progress=false)
                    w = m.maps[:mass]; ex = getextent(m, :pc)
                    px, py = (ex[2] - ex[1]) / size(w, 1), (ex[4] - ex[3]) / size(w, 2)
                    x = sum(w .* (ex[1] .+ px .* ((1:size(w, 1)) .- 0.5))) / sum(w)
                    y = sum(w .* (ex[3] .+ py .* ((1:size(w, 2)) .- 0.5))') / sum(w)
                    cx, cy = ext._clump_places(one, m, :pc)
                    @test only(cx) ≈ x atol=px
                    @test only(cy) ≈ y atol=py
                end
                top = projection(gas, :sd; res=64, verbose=false, show_progress=false)
                @test clumpplot(cat; background=top) isa CairoMakie.Figure
            end
            # empty catalog refuses to plot with a clear message
            empty = clumpfind(gas, :rho; threshold=1e30, threshold_unit=:nH, linking_length=0.5)
            @test_throws Exception clumpplot(empty)
        end
    end
end
