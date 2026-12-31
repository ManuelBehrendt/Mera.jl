# 55_region_algebra_tests.jl: Composable regions with exact edge-cell splitting
# ==============================================================================
# Phase 1 of the region-algebra work: AbstractRegion value types (Sphere/Cuboid/
# Cylinder/SphericalShell) selected by subregion(obj, region; split), with an exact
# per-cell :fraction honoured by getvar(:mass)/:volume/msum. Validated data-free against
# analytic volumes on a full uniform grid built by synthetic_clumps (no simulation data).
# ==============================================================================

using Mera.IndexedTables, Random   # used below; do not rely on another test file importing them
@testset verbose=true "region algebra and cell splitting (data-free)" begin
    # full uniform 32³ grid in a 1 kpc box (background=:galaxy populates every cell; the
    # density field is irrelevant for the geometric volume tests).
    F   = synthetic_clumps(background=:galaxy, lmax=5)
    gas = F.gas
    box = gas.boxlen * gas.scale.kpc
    Vbox = sum(getvar(gas, :volume, :kpc3))
    R    = 0.30 * box

    vol(s) = sum(getvar(s, :volume, :kpc3))
    cases = (
        ("sphere",  sphere(R; range_unit=:kpc),                                (4/3)*pi*R^3,            0.02),
        ("shell",   sphericalshell(0.15box, R; range_unit=:kpc),               (4/3)*pi*(R^3-(0.15box)^3), 0.02),
        ("cylinder",cylinder(R, 0.20box; range_unit=:kpc),                     pi*R^2*(2*0.20box),     0.02),
        ("cuboid",  cuboid(xrange=[-0.2box,0.2box], yrange=[-0.2box,0.2box], zrange=[-0.2box,0.2box], range_unit=:kpc),
                    (0.4box)^3,  1e-4),
    )

    @testset "classic shellregion: cell=true keeps the cells of both surfaces" begin
        rin, rout = 0.15box, 0.30box
        cellset(o) = Set(zip(select(o.data, :cx), select(o.data, :cy), select(o.data, :cz)))
        for (shape, kw, reg) in ((:sphere,   (;),              sphericalshell(rin, rout; range_unit=:kpc)),
                                 (:cylinder, (height=0.2box,), cylindricalshell(rin, rout, 0.2box; range_unit=:kpc)))
            opts    = (radius=[rin, rout], center=[:bc], range_unit=:kpc, verbose=false, kw...)
            whole   = shellregion(gas, shape; opts..., cell=true)
            centre  = shellregion(gas, shape; opts..., cell=false)
            outside = shellregion(gas, shape; opts..., cell=true, inverse=true)
            exact   = subregion(gas, reg; verbose=false)
            # every cell the exact shell touches, on the inner surface too, is kept whole
            @test issubset(cellset(exact), cellset(whole))
            @test vol(whole) >= vol(exact)                       # so whole cells are an upper bound
            @test issubset(cellset(centre), cellset(whole))
            # shell and inverse divide the box: nothing counted twice, nothing lost
            @test length(whole.data) + length(outside.data) == length(gas.data)
            @test isempty(intersect(cellset(whole), cellset(outside)))
        end
    end

    @testset "exact volumes vs analytic ($name)" for (name, reg, Vexact, tol) in cases
        s = subregion(gas, reg; split=true, verbose=false)
        w = subregion(gas, reg; split=false, verbose=false)
        @test isapprox(vol(s), Vexact; rtol=tol)               # split ≈ analytic
        @test abs(vol(s)/Vexact - 1) <= abs(vol(w)/Vexact - 1) + 1e-9  # split no worse than whole-cell
        fr = Mera.select(s.data, :fraction)
        @test all(0.0 .< fr .<= 1.0 + 1e-9)                     # valid fractions
        if name != "cuboid"
            @test any(x -> 1e-6 < x < 1 - 1e-6, fr)            # genuine edge cells were split
        end
    end

    @testset "centre test (split=false) vs split" begin
        s = subregion(gas, sphere(R; range_unit=:kpc); split=true,  verbose=false)
        w = subregion(gas, sphere(R; range_unit=:kpc); split=false, verbose=false)
        # the centre test keeps whole cells, so its volume misses the analytic value by more
        # than the split does, but its SIGN is not guaranteed (kept straddlers over-count,
        # discarded ones under-count, and the two nearly cancel); assert only what holds:
        @test abs(vol(w)/((4/3)*pi*R^3) - 1) >= abs(vol(s)/((4/3)*pi*R^3) - 1)
        @test length(w.data) <= length(s.data)                  # centre-inside cells ⊆ touched cells
        @test !in(:fraction, propertynames(Mera.columns(w.data)))   # split=false attaches no :fraction
        @test in(:fraction, propertynames(Mera.columns(s.data)))
    end

    @testset "getvar honours :fraction for :volume and :mass" begin
        s  = subregion(gas, sphere(R; range_unit=:kpc); split=true, verbose=false)
        fr = Mera.select(s.data, :fraction)
        # :volume == cellsize³ · fraction  (cellsize itself is geometric, NOT weighted)
        @test getvar(s, :volume, :kpc3) ≈ getvar(s, :cellsize, :kpc).^3 .* fr
        # :mass == ρ · cellsize³ · fraction
        @test getvar(s, :mass, :Msol) ≈ getvar(s, :rho, :Msol_pc3) .* getvar(s, :cellsize, :pc).^3 .* fr
        # the centre test carries whole-cell masses, so it disagrees with the split value
        # at the boundary-cell level (sign not guaranteed, see the centre-test testset)
        w = subregion(gas, sphere(R; range_unit=:kpc); split=false, verbose=false)
        @test !isapprox(msum(s, :Msol), msum(w, :Msol); rtol=1e-6)
        @test isapprox(msum(s, :Msol), msum(w, :Msol); rtol=5e-2)
    end

    @testset "inverse selects the complement (split volumes are partitioned exactly)" begin
        s   = subregion(gas, sphere(R; range_unit=:kpc); split=true, verbose=false)
        inv = subregion(gas, sphere(R; range_unit=:kpc); split=true, inverse=true, verbose=false)
        @test isapprox(vol(s) + vol(inv), Vbox; rtol=1e-6)      # region + complement = whole box
    end

    @testset "shell value types (spherical + cylindrical)" begin
        rin, rout = 0.12box, 0.28box
        ss = subregion(gas, sphericalshell(rin, rout; range_unit=:kpc); verbose=false)
        @test isapprox(vol(ss), (4/3)*pi*(rout^3 - rin^3); rtol=1e-3)
        # a cylindrical shell of half-height H
        H = 0.20box
        cs = subregion(gas, cylindricalshell(rin, rout, H; range_unit=:kpc); verbose=false)
        @test isapprox(vol(cs), pi*(rout^2 - rin^2)*(2H); rtol=1e-10)
        # a tilted cylindrical shell has the same volume (orientation-invariant)
        cst = subregion(gas, cylindricalshell(rin, rout, H; axis=[1.,1.,1.], range_unit=:kpc); verbose=false)
        @test isapprox(vol(cst), pi*(rout^2 - rin^2)*(2H); rtol=1e-3)
        # the spherical shell equals a concentric Sphere-difference
        @test isapprox(vol(ss), vol(subregion(gas, sphere(rout; range_unit=:kpc) \ sphere(rin; range_unit=:kpc); verbose=false)); rtol=1e-6)
    end

    @testset "boolean combinators (∩ ∪ \\ !)" begin
        A = sphere(R; range_unit=:kpc)
        B = cylinder(0.18box, 0.5box; range_unit=:kpc)
        # set identities hold on the sampled fractions
        @test isapprox(vol(subregion(gas, A ∪ B; verbose=false)),
                       vol(subregion(gas, A; verbose=false)) + vol(subregion(gas, B; verbose=false))
                       - vol(subregion(gas, A ∩ B; verbose=false)); rtol=1e-6)         # inclusion–exclusion
        @test isapprox(vol(subregion(gas, A ∩ B; verbose=false)) + vol(subregion(gas, A \ B; verbose=false)),
                       vol(subregion(gas, A; verbose=false)); rtol=1e-12)              # partition of A
        @test isapprox(vol(subregion(gas, !A; verbose=false)), Vbox - vol(subregion(gas, A; verbose=false)); rtol=1e-6)  # complement
        # a concentric difference reproduces the analytic spherical shell
        diff = subregion(gas, sphere(R; range_unit=:kpc) \ sphere(0.15box; range_unit=:kpc); verbose=false)
        @test isapprox(vol(diff), (4/3)*pi*(R^3 - (0.15box)^3); rtol=1e-3)
        # operator and explicit-constructor forms agree
        @test vol(subregion(gas, A ∩ B; verbose=false)) == vol(subregion(gas, Mera.RegionIntersection(A,B); verbose=false))
        @test (A & B) isa Mera.RegionIntersection && (A | B) isa Mera.RegionUnion
    end

    @testset "error quantification: split beats whole-cell and converges" begin
        Vsphere(Rk) = (4/3)*pi*Rk^3
        relerr(g, Rk) = abs(sum(getvar(g, :volume, :kpc3)) / Vsphere(Rk) - 1)
        serr = Float64[]
        for lmax in (4, 5, 6)
            g  = synthetic_clumps(background=:galaxy, lmax=lmax).gas
            bx = g.boxlen * g.scale.kpc; Rk = 0.30*bx
            es = relerr(subregion(g, sphere(Rk; range_unit=:kpc); split=true,  verbose=false), Rk)
            ew = relerr(subregion(g, sphere(Rk; range_unit=:kpc); split=false, verbose=false), Rk)
            @test es < 0.3*ew + 1e-6        # exact splitting is far more accurate than whole cells
            @test es < 0.01                 # and well under 1% even on a coarse grid
            push!(serr, es)
        end
        @test serr[end] < serr[1]           # split error shrinks with resolution (converges)

        # the nsub knob trades cost for accuracy: more sub-samples ⇒ smaller boundary error
        g  = synthetic_clumps(background=:galaxy, lmax=5).gas
        bx = g.boxlen * g.scale.kpc; Rk = 0.30*bx
        e_coarse = relerr(subregion(g, sphere(Rk; range_unit=:kpc); nsub=2, verbose=false), Rk)
        e_fine   = relerr(subregion(g, sphere(Rk; range_unit=:kpc); nsub=8, verbose=false), Rk)
        @test e_fine < e_coarse
    end

    @testset "projection honours :fraction (exact region-clipped maps)" begin
        # projection routes mass through getvar(:mass), which honours :fraction, so a projection
        # of a split subregion is region-clipped, and its :sd map integrates to the EXACT enclosed mass.
        pixmass(g) = begin
            p = projection(g, :sd, :Msol_pc2; res=128, center=[:bc], verbose=false, show_progress=false)
            (box*1000/128)^2 * sum(p.maps[:sd])          # Σ(Σ_d · pixarea) in Msol (box kpc → pc)
        end
        sph = subregion(gas, sphere(R; range_unit=:kpc); split=true,  verbose=false)
        whl = subregion(gas, sphere(R; range_unit=:kpc); split=false, verbose=false)
        @test isapprox(pixmass(sph), msum(sph, :Msol); rtol=1e-3)   # map integrates to exact in-region mass
        @test isapprox(pixmass(whl), msum(whl, :Msol); rtol=1e-3)   # centre-test map carries ITS mass too
        # a composite region projects too (sphere with a cylinder drilled out)
        comp = subregion(gas, sphere(R; range_unit=:kpc) \ cylinder(0.1box, 0.5box; range_unit=:kpc); verbose=false)
        @test isapprox(pixmass(comp), msum(comp, :Msol); rtol=1e-3)
        @test pixmass(comp) < pixmass(sph)                          # the drilled hole removes mass
    end

    @testset "tilted cylinder: volume invariant under axis direction" begin
        Rc = 0.12*box; Hc = 0.18*box; Vc = pi*Rc^2*(2Hc)     # fits inside the box
        v(ax) = vol(subregion(gas, cylinder(Rc, Hc; axis=ax, range_unit=:kpc); verbose=false))
        for ax in ([0.,0.,1.], [1.,0.,0.], [0.,1.,0.], [1.,1.,1.], [1.,2.,3.])
            @test isapprox(v(ax), Vc; rtol=1e-3)             # same volume for any orientation
        end
        # default axis == the classic z-aligned cylinder (backward compatible)
        @test v([0.,0.,1.]) == vol(subregion(gas, cylinder(Rc, Hc; range_unit=:kpc); verbose=false))
        # geometry actually tilts: a thin disk flat in z spans little z; tilted into the x-axis it stands up
        thin = 0.03*box
        zext(g) = (z = getvar(g, :z, :kpc); maximum(z) - minimum(z))
        flat = subregion(gas, cylinder(0.2box, thin; axis=[0.,0.,1.], range_unit=:kpc); split=false, verbose=false)
        vert = subregion(gas, cylinder(0.2box, thin; axis=[1.,0.,0.], range_unit=:kpc); split=false, verbose=false)
        @test zext(flat) < zext(vert)
    end

    @testset "particles: point-membership region selection" begin
        part = F.particles
        ball = subregion(part, sphere(R; range_unit=:kpc); verbose=false)
        p = getvar(part, [:x,:y,:z], :kpc); bc = box/2
        manual = count(i -> (p[:x][i]-bc)^2 + (p[:y][i]-bc)^2 + (p[:z][i]-bc)^2 <= R^2, 1:length(part.data))
        @test ball isa Mera.PartDataType
        @test length(ball.data) == manual                       # exact membership, no fractional volume
        @test !in(:fraction, propertynames(Mera.columns(ball.data)))
        inv = subregion(part, sphere(R; range_unit=:kpc); inverse=true, verbose=false)
        @test length(ball.data) + length(inv.data) == length(part.data)   # region + complement = all
        # combinators work on particles too
        comp = subregion(part, sphere(R; range_unit=:kpc) \ cylinder(0.1box, 0.5box; range_unit=:kpc); verbose=false)
        @test length(comp.data) <= length(ball.data)
    end

    @testset "gravity (AMR cells): exact volume splitting, returns GravDataType" begin
        gd = Mera.GravDataType()
        gd.data = gas.data; gd.info = gas.info; gd.lmin = gas.lmin; gd.lmax = gas.lmax
        gd.boxlen = gas.boxlen; gd.ranges = gas.ranges; gd.selected_gravvars = [1]
        gd.used_descriptors = Dict(); gd.scale = gas.scale
        gs = subregion(gd, sphere(R; range_unit=:kpc); split=true, verbose=false)
        @test gs isa Mera.GravDataType
        @test in(:fraction, propertynames(Mera.columns(gs.data)))
        @test isapprox(sum(getvar(gs, :volume, :kpc3)), (4/3)*pi*R^3; rtol=0.02)   # getvar :volume honours :fraction
    end

    @testset "chained split cuts COMBINE fractions (do not overwrite)" begin
        # A second split cut used to replace the first cut's :fraction, so a cell half inside the
        # sphere but wholly inside the slab came back as 1.0 and was counted whole, a silent
        # over-count (measured +9 % here before the fix).
        bl = gas.boxlen
        sph  = Mera.Sphere(0.3bl; center=[:bc], range_unit=:standard)
        slab = Mera.Cuboid(xrange=[-0.3bl, 0.3bl], yrange=[-0.3bl, 0.3bl],
                           zrange=[-0.05bl, 0.05bl], center=[:bc], range_unit=:standard)

        a    = subregion(gas, sph, verbose=false)
        ab   = subregion(a, slab, verbose=false)
        both = subregion(gas, sph ∩ slab, verbose=false)
        V(o) = sum(getvar(o, :volume))

        # the same cells either way, up to cells where less than one of the 512 points of the
        # joint cut lies in both: the chained product keeps them with a tiny fraction
        kab = Dict(zip(zip(Mera.select(ab.data, :cx), Mera.select(ab.data, :cy), Mera.select(ab.data, :cz)),
                       Mera.select(ab.data, :fraction)))
        kboth = Set(zip(Mera.select(both.data, :cx), Mera.select(both.data, :cy), Mera.select(both.data, :cz)))
        @test issubset(kboth, keys(kab))
        @test all(kab[c] < 5e-3 for c in setdiff(keys(kab), kboth))
        @test V(ab) < V(a)                                   # the second cut can only remove volume
        @test V(ab) <= V(both) * 1.02                        # no longer over-counts (was 1.09x)
        @test V(both) ≈ 2π * (0.3^2 * 0.05 - 0.05^3 / 3) * bl^3 rtol=1e-3      # the layer of the ball
        # every combined fraction is bounded by each factor
        fab = Mera.select(ab.data, :fraction)
        @test all(0 .< fab .<= 1 .+ 1e-12)

        # order cannot matter: f1*f2 == f2*f1
        ba = subregion(subregion(gas, slab, verbose=false), sph, verbose=false)
        @test isapprox(V(ba), V(ab); rtol=1e-12)

        # EXACT when one region contains the cells outright: a box covering everything leaves
        # fraction 1, so chaining it with the sphere must reproduce the sphere bit for bit
        allbox = Mera.Cuboid(xrange=[-bl, bl], yrange=[-bl, bl], zrange=[-bl, bl],
                             center=[:bc], range_unit=:standard)
        chained_trivial = subregion(subregion(gas, allbox, verbose=false), sph, verbose=false)
        @test length(chained_trivial.data) == length(a.data)
        @test Mera.select(chained_trivial.data, :fraction) == Mera.select(a.data, :fraction)
        @test V(chained_trivial) == V(a)

        # the refine path carries the prior fraction too
        ar = subregion(a, slab; refine=1, verbose=false)
        @test isapprox(V(ar), V(ab); rtol=1e-6)

        # split=false keeps the parent's fractions untouched (they describe the FIRST region)
        ac = subregion(a, slab; split=false, verbose=false)
        @test in(:fraction, propertynames(Mera.columns(ac.data)))
        @test maximum(Mera.select(ac.data, :fraction)) <= 1.0
    end

    @testset "symbol API still works (backward compatible)" begin
        old = subregion(gas, :sphere; radius=R, center=[:bc], range_unit=:kpc, verbose=false)
        @test old isa Mera.HydroDataType && length(old.data) > 0
        @test !in(:fraction, propertynames(Mera.columns(old.data)))   # legacy path unchanged
    end

    @testset "legacy symbol API prints a one-shot value-type hint" begin
        Mera.reset_hints()
        out = capture_stdout() do
            Mera._region_value_type_hint(:sphere; radius=10.0, center=[:bc], range_unit=:kpc)
        end
        @test occursin("sphere(10.0", out)                 # shows the equivalent value-type call
        @test occursin("split=false", out)                 # and how to keep the classic behaviour
        out2 = capture_stdout() do                          # only once per session
            Mera._region_value_type_hint(:sphere; radius=10.0, center=[:bc], range_unit=:kpc)
        end
        @test isempty(out2)
        Mera.reset_hints()                                  # reset so other tests/sessions can see it
    end

    @testset "symbol-form subregion: physical units match :standard" begin
        # Regression: subregion(:sphere/:cylinder; range_unit≠:standard) collapsed to 0 cells because
        # prepranges multiplied by selected_unit/boxlen instead of dividing by boxlen·selected_unit
        # (cuboids used the correct form, so the bug hid). A physical-unit selection must match the
        # equivalent :standard one cell-for-cell. The value-type sphere(...) path (above) was fine;
        # this guards the legacy symbol path.
        sph_std = subregion(gas, :sphere; center=[:bc], radius=0.3,      range_unit=:standard, verbose=false)
        sph_kpc = subregion(gas, :sphere; center=[:bc], radius=0.3box,   range_unit=:kpc,      verbose=false)
        @test length(sph_kpc.data) > 0                      # was 0 before the fix
        @test length(sph_kpc.data) == length(sph_std.data)  # physical == standard, cell-for-cell

        cyl_std = subregion(gas, :cylinder; center=[:bc], radius=0.3,    height=0.2,    range_unit=:standard, verbose=false)
        cyl_kpc = subregion(gas, :cylinder; center=[:bc], radius=0.3box, height=0.2box, range_unit=:kpc,      verbose=false)
        @test length(cyl_kpc.data) > 0 && length(cyl_kpc.data) == length(cyl_std.data)

        # an off-centre sphere exercises the cx/cy/cz shift conversion too
        off_std = subregion(gas, :sphere; center=[0.6, 0.6, 0.6],          radius=0.15,    range_unit=:standard, verbose=false)
        off_kpc = subregion(gas, :sphere; center=[0.6box, 0.6box, 0.6box], radius=0.15box, range_unit=:kpc,      verbose=false)
        @test length(off_kpc.data) == length(off_std.data) > 0
    end

    @testset "geometric boundary refinement (refine=k)" begin
        R = 0.3box
        reg = sphere(R; center=[:bc], range_unit=:kpc)
        s0 = subregion(gas, reg; verbose=false)                 # fraction-weighted, whole cells
        s2 = subregion(gas, reg; refine=2, verbose=false)       # boundary cells subdivided twice

        # integrals agree at the boundary-sampling level (children RE-measure their
        # fractions on 8x smaller cells, i.e. refine is MORE accurate, not identical;
        # on this deliberately coarse 32^3 fixture that is a ~1% effect)
        v0 = sum(getvar(s0, :volume, :kpc3)); v2 = sum(getvar(s2, :volume, :kpc3))
        @test isapprox(v2, v0; rtol=2e-2)
        @test isapprox(msum(s2, :Msol), msum(s0, :Msol); rtol=2e-2)

        # children exist at level+refine, and straddling cells are 4x smaller than before
        @test maximum(Mera.select(s2.data, :level)) == maximum(Mera.select(s0.data, :level)) + 2
        @test s2.lmax == s0.lmax + 2                              # lmax raised for getvar
        f0 = Mera.select(s0.data, :fraction); f2 = Mera.select(s2.data, :fraction)
        cs0 = getvar(s0, :cellsize, :kpc);    cs2 = getvar(s2, :cellsize, :kpc)
        b0 = 0.0 .< f0 .< 1.0; b2 = 0.0 .< f2 .< 1.0
        @test any(b2) && maximum(cs2[b2]) <= maximum(cs0[b0]) / 4 + 1e-12
        # interior cells were not touched (same maximum interior cell size)
        @test maximum(cs2[.!b2]) == maximum(cs0[.!b0])

        # inverse composes with refine: complement volumes still partition the box
        s2i = subregion(gas, reg; refine=2, inverse=true, verbose=false)
        @test isapprox(sum(getvar(s2i, :volume, :kpc3)) + v2, Vbox; rtol=1e-6)

        # guards: refine needs split=true and AMR data
        @test_logs (:warn, r"require `split=true`") match_mode=:any subregion(gas, reg; split=false, refine=2, verbose=false)
    end

    @testset "mixed AMR levels: physical cell-centre convention (half-cell regression)" begin
        # Refine the x > 0.5 half of the uniform level-5 grid to level 6 (each cell
        # replaced by its 8 octree children carrying the parent's fields). A
        # single-level grid CANNOT detect a half-cell convention error: there it
        # acts as a pure translation of the region, which preserves volumes. On
        # mixed levels the per-level shifts differ, so Σ fraction·volume misses
        # the analytic truth. The cuboid case is decisive: its fractions are
        # analytic (no sub-sampling), so the volume must match to float accuracy.
        cols   = Mera.columns(gas.data)
        names  = propertynames(cols)
        refm   = cols.cx .> 16                       # the half to refine
        nref   = count(refm)
        ii = repeat([0, 1, 0, 1, 0, 1, 0, 1], outer=nref)
        jj = repeat([0, 0, 1, 1, 0, 0, 1, 1], outer=nref)
        kk = repeat([0, 0, 0, 0, 1, 1, 1, 1], outer=nref)
        newcols = Dict{Symbol,Any}()
        for nm in names
            v = cols[nm]
            newcols[nm] = vcat(v[.!refm], repeat(v[refm], inner=8))
        end
        CT = eltype(cols.cx)
        newcols[:cx] = vcat(cols.cx[.!refm], CT.(2 .* repeat(Int.(cols.cx[refm]), inner=8) .- 1 .+ ii))
        newcols[:cy] = vcat(cols.cy[.!refm], CT.(2 .* repeat(Int.(cols.cy[refm]), inner=8) .- 1 .+ jj))
        newcols[:cz] = vcat(cols.cz[.!refm], CT.(2 .* repeat(Int.(cols.cz[refm]), inner=8) .- 1 .+ kk))
        LT = eltype(cols.level)
        newcols[:level] = vcat(cols.level[.!refm], fill(LT(6), 8nref))
        tbl = Mera.IndexedTables.table((; (nm => newcols[nm] for nm in names)...);
                                       pkey=collect(Mera.IndexedTables.pkeynames(gas.data)))
        g2 = construct_datatype(tbl, gas)
        g2.lmax = 6
        @test sum(getvar(g2, :volume, :kpc3)) ≈ Vbox            # fixture still tiles the box

        cub = cuboid(xrange=[-0.2box, 0.2box], yrange=[-0.2box, 0.2box],
                     zrange=[-0.2box, 0.2box], range_unit=:kpc)
        @test isapprox(vol(subregion(g2, cub; verbose=false)), (0.4box)^3; rtol=1e-10)
        sph2 = sphere(0.3box; range_unit=:kpc)
        @test isapprox(vol(subregion(g2, sph2; nsub=16, verbose=false)),
                       (4/3)*pi*(0.3box)^3; rtol=5e-3)          # sampling-limited only
    end

    @testset "refine_to: subdivide the boundary to a target size" begin
        reg = sphere(R; center=[:bc], range_unit=:kpc)
        tgt = box / 2^7                                    # two levels below the level-5 grid
        st = subregion(gas, reg; refine_to=[tgt, :kpc], verbose=false)
        s2 = subregion(gas, reg; refine=2, verbose=false)
        @test length(st.data) == length(s2.data)           # uniform grid: identical to refine=2
        # the same length in another unit: with :pc nothing was subdivided
        @test length(subregion(gas, reg; refine_to=[1e3tgt, :pc], verbose=false).data) == length(st.data)
        f  = Mera.select(st.data, :fraction); cs = getvar(st, :cellsize, :kpc)
        b  = 0.0 .< f .< 1.0
        @test any(b) && maximum(cs[b]) <= tgt + 1e-12      # every straddler reached the target
        s0 = subregion(gas, reg; verbose=false)
        @test isapprox(msum(st, :Msol), msum(s0, :Msol); rtol=2e-2)  # integrals invariant (re-measured)
        # already-fine-enough boundaries are left alone (target ≥ local cell size → depth 0)
        st0 = subregion(gas, reg; refine_to=[box, :kpc], verbose=false)
        @test length(st0.data) == length(s0.data)
        @test_throws ErrorException subregion(gas, reg; refine=1, refine_to=[tgt, :kpc], verbose=false)
    end

    @testset "a refinement that does not fit into the memory" begin
        reg = sphere(R; center=[:bc], range_unit=:kpc)
        whole = subregion(gas, reg; verbose=false)
        frac = Mera.select(whole.data, :fraction); levels = Mera.select(whole.data, :level)
        uncut = count(>=(1.0 - 1e-12), frac)
        for refine in 1:4                                  # the estimate is good to a factor of 1.5
            made = length(subregion(gas, reg; refine, verbose=false).data) - uncut
            @test 1 / 1.5 < Mera._refined_cells(frac, trues(length(frac)), levels, refine, nothing) / made < 1.5
        end
        error_of(cells, room) = try Mera._check_refined_size(cells, 10, "refine_to=[1, :pc]"; room) catch e; e end
        @test error_of(1e6, 1e9) === nothing
        @test error_of(1e9, 1e9) isa ArgumentError
        @test occursin("refine_to=[1, :pc] makes about 1.0e9 cells", error_of(1e9, 1e9).msg)
    end

    @testset "AABB pruning is invisible (off-centre / tilted / inverse)" begin
        # analytic fractions + off-centre box: any bbox error surfaces as a volume error
        cub = cuboid(xrange=[-0.15box, 0.05box], yrange=[-0.05box, 0.2box],
                     zrange=[-0.1box, 0.1box], center=[0.3box, 0.6box, 0.5box], range_unit=:kpc)
        @test isapprox(vol(subregion(gas, cub; verbose=false)),
                       0.2box * 0.25box * 0.2box; rtol=1e-10)
        # tilted, off-centre shell: exercises the oriented-cylinder support-function box
        tsh = cylindricalshell(0.08box, 0.2box, 0.1box; axis=[1., 2., 0.5],
                               center=[0.55box, 0.45box, 0.5box], range_unit=:kpc)
        @test isapprox(vol(subregion(gas, tsh; verbose=false)),
                       pi*((0.2box)^2 - (0.08box)^2)*(2*0.1box); rtol=1e-3)
        # inverse of a small off-corner sphere: pruned-to-zero cells must flip to fraction 1
        s_off = sphere(0.08box; center=[0.25box, 0.25box, 0.7box], range_unit=:kpc)
        v_in  = vol(subregion(gas, s_off; verbose=false))
        v_out = vol(subregion(gas, s_off; inverse=true, verbose=false))
        @test isapprox(v_in + v_out, Vbox; rtol=1e-6)
        @test isapprox(v_in, (4/3)*pi*(0.08box)^3; rtol=0.05)
    end

    @testset "@region block macro" begin
        man = (cylinder(0.3box, 0.1box; center=[:bc], range_unit=:kpc) ∪
               sphere(0.1box; center=[0.7box, 0.5box, 0.5box], range_unit=:kpc)) \
              sphere(0.05box; center=[:bc], range_unit=:kpc)
        mac = @region unit=:kpc center=[:bc] begin
            disc = cylinder(0.3box, 0.1box)
            blob = sphere(0.1box; center=[0.7box, 0.5box, 0.5box])   # explicit center wins
            hole = sphere(0.05box)
            (disc ∪ blob) \ hole
        end
        a = subregion(gas, man; verbose=false)
        b = subregion(gas, mac; verbose=false)
        @test length(a.data) == length(b.data)
        @test msum(a, :Msol) == msum(b, :Msol)
        @test Mera.select(a.data, :fraction) == Mera.select(b.data, :fraction)
        # a block without options is plain let-sugar (constructor defaults apply)
        r0 = @region begin
            sphere(0.2box; range_unit=:kpc)
        end
        @test length(subregion(gas, r0; verbose=false).data) ==
              length(subregion(gas, sphere(0.2box; range_unit=:kpc); verbose=false).data)
        @test_throws LoadError @eval @region wrong=1 begin; sphere(1.) end
        # the block options reach the exported lowercase constructors, not only the type names
        rp = @region unit=:pc center=[1., 2., 3.] begin
            s = sphere(5.)
            c = cylinder(5., 1.; range_unit=:kpc)          # explicit keyword wins
            s ∪ c
        end
        @test rp.a.range_unit === :pc && rp.a.center == [1., 2., 3.]
        @test rp.b.range_unit === :kpc && rp.b.center == [1., 2., 3.]
        @test (@region unit=:Mpc begin cuboid(xrange=[0, 1], yrange=[0, 1], zrange=[0, 1]) end).range_unit === :Mpc
        @test (@region unit=:pc begin sphericalshell(1., 2.) end).range_unit === :pc
        @test (@region unit=:pc begin cylindricalshell(1., 2., 1.) end).range_unit === :pc
        @test (@region unit=:pc begin Mera.Sphere(1.) end).range_unit === :pc
    end

    @testset "exact volumes: cylinders along a grid axis, flat or thin" begin
        gas = synthetic_clumps(background=:galaxy, lmax=5).gas      # fills the box
        box = gas.boxlen
        k = (center=[:bc], range_unit=:standard)
        vol(r) = sum(getvar(subregion(gas, r; verbose=false), :volume)) / box^3
        # a cylinder along a grid axis is exact, however its caps lie in the cells
        for h in (0.013, 0.05, 0.11), ax in ([1,0,0], [0,1,0], [0,0,1], [0,0,-1])
            @test vol(cylinder(0.3, h; axis=ax, k...)) ≈ pi*0.3^2*2h rtol=1e-10
        end
        @test vol(cylindricalshell(0.1, 0.3, 0.05; k...)) ≈ pi*(0.3^2-0.1^2)*0.1 rtol=1e-10
    end

    @testset "tilted cylinders: columns of exact length" begin
        gas = synthetic_clumps(background=:galaxy, lmax=5).gas
        box = gas.boxlen
        k = (center=[:bc], range_unit=:standard)
        vol(r) = sum(getvar(subregion(gas, r; verbose=false), :volume)) / box^3
        @test vol(cylinder(0.2, 0.1; axis=[1,0,1], k...)) ≈ pi*0.2^2*0.2 rtol=1e-3
        @test vol(cylinder(0.3, 0.01; axis=[sind(20),0,cosd(20)], k...)) ≈ pi*0.3^2*0.02 rtol=1e-3   # thinner than a cell
        @test vol(cylinder(0.3, 0.05; axis=[1,2,3], k...)) ≈ pi*0.3^2*0.1 rtol=1e-3
        @test vol(cylindricalshell(0.1, 0.3, 0.05; axis=[1,1,0], k...)) ≈ pi*(0.3^2-0.1^2)*0.1 rtol=1e-3
        # the roots of the mantle, also for an axis almost along z
        @test Mera._cyl_mantle_interval(1.0, 0.0, -4.0) == (-2.0, 2.0)
        @test Mera._cyl_mantle_interval(0.0, 0.0, -1.0) == (-Inf, Inf)
        @test Mera._cyl_mantle_interval(0.0, 2.0, -4.0) == (-Inf, 2.0)
        @test vol(cylinder(0.3, 0.05; axis=[1e-9,0,1], k...)) ≈ pi*0.3^2*0.1 rtol=1e-3
    end

    @testset "a hint when a region holds nothing or everything" begin
        gas = synthetic_clumps(background=:galaxy, lmax=4).gas
        old_mode = Mera.verbose_mode; verbose(nothing)   # an earlier test may have set it globally
        function said(f)
            Mera.reset_hints()
            path, io = mktemp()
            redirect_stdout(io) do; f(); end
            close(io); txt = read(path, String); rm(path); txt
        end
        t = said(() -> subregion(gas, sphere(1e-6; center=[:bc], range_unit=:kpc)))
        @test occursin("holds none of the", t) && occursin("range_unit = :kpc", t)
        t = said(() -> subregion(gas, cuboid(xrange=[-1,1], yrange=[-1,1], zrange=[-1,1];
                                             center=[:bc], range_unit=:standard)))
        @test occursin("holds all", t) && occursin("range_unit = :standard", t)
        t = said(() -> subregion(gas, :sphere; radius=0.01, center=[20., 20., 20.]))   # symbol form, kpc read as box units
        @test occursin("holds none of the", t) && occursin("range_unit = :standard", t)
        @test !occursin("Hint", said(() -> subregion(gas, sphere(0.2; center=[:bc], range_unit=:standard))))
        @test said(() -> subregion(gas, sphere(1e-6; center=[:bc]); verbose=false)) == ""
        # once per session
        Mera.reset_hints()
        redirect_stdout(devnull) do; subregion(gas, sphere(1e-6; center=[:bc])); end
        path, io = mktemp()
        redirect_stdout(io) do; subregion(gas, sphere(1e-6; center=[:bc])); end
        close(io); @test !occursin("Hint", read(path, String)); rm(path)
        verbose(old_mode); Mera.reset_hints()
    end

    @testset "small regions do not vanish" begin
        gas = synthetic_clumps(background=:galaxy, lmax=5).gas      # cells of 1/32 of the box
        box = gas.boxlen
        vol(r) = sum(getvar(subregion(gas, r; verbose=false), :volume)) / box^3
        off(c) = (center=c, range_unit=:standard)
        # smaller than a cell, between the cell centres and corners
        @test vol(sphere(0.008; off([0.507, 0.511, 0.509])...)) ≈ 4pi/3*0.008^3 rtol=0.05
        @test vol(sphere(0.002; off([0.507, 0.511, 0.509])...)) ≈ 4pi/3*0.002^3 rtol=1e-10   # wholly in one cell
        @test vol(sphere(0.003; off([0.4999, 0.511, 0.509])...)) ≈ 4pi/3*0.003^3 rtol=0.05   # across a cell face
        @test vol(cylinder(0.3, 0.001; off([0.507, 0.511, 0.509])...)) ≈ pi*0.3^2*0.002 rtol=1e-10
        # and a large sphere stays close to exact
        @test vol(sphere(0.22; center=[:bc], range_unit=:standard)) ≈ 4pi/3*0.22^3 rtol=1e-4
    end

    @testset "what adds up: a region and its complement, the parts of a cut" begin
        gas = synthetic_clumps(background=:galaxy, lmax=5).gas      # fills the box
        box = gas.boxlen
        k = (center=[:bc], range_unit=:standard)
        vol(r) = sum(getvar(subregion(gas, r; verbose=false), :volume)) / box^3
        cu = cuboid(xrange=[-0.21, 0.13], yrange=[-0.1, 0.22], zrange=[-0.07, 0.3]; k...)
        d = cylinder(0.3, 0.05; k...); s = sphere(0.22; k...)
        for r in (cu, d, s, d ∩ s, d ∪ s, d \ s)
            @test vol(r) + vol(!r) ≈ 1 rtol=1e-12
        end
        @test vol(d ∩ s) + vol(d \ s) ≈ vol(d) rtol=1e-12
        @test vol(d ∪ s) + vol(d ∩ s) ≈ vol(d) + vol(s) rtol=1e-12
        # a cuboid and its complement give the whole mass
        @test msum(subregion(gas, cu; verbose=false), :Msol) +
              msum(subregion(gas, !cu; verbose=false), :Msol) ≈ msum(gas, :Msol) rtol=1e-12
    end

    # The part of a cell that lies in both regions is counted with points, and only where both edges cut the cell. All of
    # `∪`, `∩` and `\` use this same number, so the rules hold to rounding, however coarse the cells are.
    @testset "|a ∪ b| + |a ∩ b| = |a| + |b| and |a \\ b| + |a ∩ b| = |a| on coarse cells" begin
        rng = MersenneTwister(42)
        # a box of cells on level 2, with its middle on level 3 and 4; the density is the number of the row
        gas = synthetic_clumps(lmax=5).gas
        cells = NTuple{4,Int}[]
        function add(level, x...)
            level == 4 || !all(c -> 2^level < 4c <= 3 * 2^level, x) ? push!(cells, (level, x...)) :
                foreach(half -> add(level + 1, (2 .* x .- half)...), Iterators.product(0:1, 0:1, 0:1))
        end
        foreach(x -> add(2, x...), Iterators.product(1:4, 1:4, 1:4))
        sort!(cells)
        columns = (level=getindex.(cells, 1), cx=getindex.(cells, 2), cy=getindex.(cells, 3), cz=getindex.(cells, 4))
        gas.data = table((; columns..., rho=Float64.(1:length(cells)), p=ones(length(cells))); pkey=collect(keys(columns)))
        gas.lmin, gas.lmax = gas.info.levelmin, gas.info.levelmax = 2, 4
        @test sum(getvar(gas, :volume)) ≈ gas.boxlen^3
        # the gas of a moving mesh, whose cells are taken as balls
        mesh = synthetic_clumps(lmax=5).particles; n = 2000
        mesh.data = table((id=collect(1:n), level=fill(4, n), x=rand(rng, n), y=rand(rng, n), z=rand(rng, n), mass=ones(n),
                           rho=Float64.(1:n), volume=exp.(randn(rng, n)) ./ n); pkey=[:id])

        # shapes from a tenth of a cell to the whole box, the second one in the first, across its edge or beside it
        size() = 0.45 * exp(-3rand(rng))
        function shape(center, r)
            place = (; center, range_unit=:standard); kind = rand(rng, 1:3)
            kind == 1 && return sphere(r; place...)
            kind == 2 && return cylinder(r, size(); axis=randn(rng, 3), place...)
            return cuboid(; xrange=[-r, size()], yrange=[-size(), r], zrange=[-size(), size()], place...)
        end
        function pair()
            c = 0.2 .+ 0.6 .* rand(rng, 3); r = size(); d = randn(rng, 3)
            return shape(c, r), shape(clamp.(c .+ 1.2r * rand(rng) .* d ./ sqrt(sum(abs2, d)), 0.05, 0.95), size())
        end
        # the volume in each cell; the pieces of a refined cell are added up
        function parts(data, region; kw...)
            cut = subregion(data, region; verbose=false, kw...)
            v = zeros(length(data.data))
            foreach((row, piece) -> v[round(Int, row)] += piece, cut.data.columns.rho, getvar(cut, :volume))
            return v
        end
        # the largest deviation from the first and the second rule for a cell, in units of its volume, that for the whole
        # volume, and the number of cells that both edges cut
        function deviations(data, samples; without=(a, b) -> a \ b, kw...)
            whole = getvar(data, :volume)
            first_rule = second_rule = overall = 0.0; both = 0
            for (a, b) in samples
                A, B = parts(data, a; kw...), parts(data, b; kw...)
                sum(A) > 0 && sum(B) > 0 || continue
                U, I, D = (parts(data, r; kw...) for r in (a ∪ b, a ∩ b, without(a, b)))
                first_rule = max(first_rule, maximum(abs, (U .+ I .- A .- B) ./ whole))
                second_rule = max(second_rule, maximum(abs, (D .+ I .- A) ./ whole))
                overall = max(overall, abs(sum(U) + sum(I) - sum(A) - sum(B)) / (sum(A) + sum(B)),
                              abs(sum(D) + sum(I) - sum(A)) / sum(A))
                both += count((0 .< A .< whole) .& (0 .< B .< whole))
            end
            return (; first_rule, second_rule, overall, both)
        end
        samples = [pair() for _ in 1:40]
        for (data, kw) in ((gas, (;)), (gas, (nsub=2,)), (gas, (split=false,)), (mesh, (;)))
            off = deviations(data, samples; kw...)
            @test max(off.first_rule, off.second_rule) < 1e-15 && off.overall < 1e-14
            @test (off.both > 200) == (data === gas && get(kw, :split, true))              # there are cells that both cut
        end
        # A ball counts as full when the cube around it is read as full, so `∪` may miss a point or two outside of both.
        off = deviations(mesh, samples; split=true)
        @test off.second_rule < 1e-15 && off.first_rule < 0.02 && off.both > 200
        # The pieces of a refined cell are counted again, and `a ∩ !b` counts other points than `a \ b`.
        off = deviations(gas, samples[1:20]; refine=1)
        @test max(off.first_rule, off.second_rule) < 0.02
        @test deviations(gas, samples[1:20]; without=(a, b) -> a ∩ !b).second_rule < 0.05
    end

    # From 1.12.0 to 1.13.1 each further region doubled the work, and 17 of them ended in an error.
    @testset "long lists of regions" begin
        gas = synthetic_clumps(background=:galaxy, lmax=5).gas      # fills the box, cells of 1/32
        k = (center=[0., 0., 0.], range_unit=:standard)
        vol(r) = sum(getvar(subregion(gas, r; verbose=false), :volume)) / gas.boxlen^3
        box(x, y, z) = cuboid(xrange=x, yrange=y, zrange=z; k...)
        # 25 pillars, further apart than a cell: their volumes add up
        pillars = [box([i-0.8, i-0.2]/5, [j-0.8, j-0.2]/5, [0.13, 0.83]) for i in 1:5 for j in 1:5]
        V = 25 * 0.12^2 * 0.7
        @test vol(reduce(∪, pillars)) ≈ V rtol=1e-12
        @test vol(foldr(∪, pillars)) ≈ V rtol=1e-12                  # A ∪ (B ∪ (C ∪ ...))
        cube = box([0, 1], [0, 1], [0, 1])
        @test vol(foldl(\, pillars; init=cube)) ≈ 1 - V rtol=1e-12    # cut out one after the other
        @test vol(cube ∩ !reduce(∪, pillars)) ≈ 1 - V rtol=1e-12
        # a mask of many spheres holds the cells of each of them
        rng = MersenneTwister(7)
        balls = [sphere(0.03 + 0.1rand(rng); center=rand(rng, 3), range_unit=:standard) for _ in 1:30]
        @test getmask(gas, reduce(∪, balls)) == reduce(.|, [getmask(gas, b) for b in balls])
        @test getmask(gas, foldl(\, balls; init=cube)) == .!reduce(.|, [getmask(gas, b) for b in balls])
        # the loops are compiled once for these shapes, however they are combined
        s, c = balls[1], pillars[1]
        @test typeof(Mera._prepare(s ∪ c, gas)) === typeof(Mera._prepare(!(c \ s) ∩ (s ∪ (c ∪ s)), gas))
        # a mask costs a few bytes for each cell
        getmask(gas, s)
        @test @allocated(getmask(gas, s)) < 20 * length(gas.data)
    end

    @testset "combinations of regions against plain geometry" begin
        gas = synthetic_clumps(background=:galaxy, lmax=4).gas
        inside(r::Mera.Sphere, p) = sum(abs2, p .- r.center) <= r.radius^2
        inside(r::Mera.Cuboid, p) = all(i -> (r.xrange, r.yrange, r.zrange)[i][1] <= p[i] - r.center[i] <=
                                             (r.xrange, r.yrange, r.zrange)[i][2], 1:3)
        inside(r::Mera.RegionUnion, p) = inside(r.a, p) || inside(r.b, p)
        inside(r::Mera.RegionIntersection, p) = inside(r.a, p) && inside(r.b, p)
        inside(r::Mera.RegionDifference, p) = inside(r.a, p) && !inside(r.b, p)
        inside(r::Mera.RegionComplement, p) = !inside(r.a, p)
        rng = MersenneTwister(11)
        side() = sort(rand(rng, 2)) .- 0.5
        shape() = rand(rng, Bool) ? sphere(0.1 + 0.3rand(rng); center=rand(rng, 3), range_unit=:standard) :
                                    cuboid(xrange=side(), yrange=side(), zrange=side(); center=rand(rng, 3), range_unit=:standard)
        # n shapes joined at random, with brackets on both sides and complements
        function combined(n)
            n == 1 && return shape()
            m = rand(rng, 1:n-1)
            r = rand(rng, (∪, ∩, \))(combined(m), combined(n - m))
            return rand(rng) < 0.2 ? !r : r
        end
        wrong = 0; errors = Float64[]
        for i in 1:60
            r = combined(rand(rng, 2:7))
            p = Mera._prepare(r, gas)
            wrong += count(_ -> (x = rand(rng, 3); Base.invokelatest(p, x...) != inside(r, x)), 1:200)
            for _ in 1:3                                              # cells, against 5000 random points in them
                h = 0.05 + 0.15rand(rng); c = h .+ (1 - 2h) .* rand(rng, 3)
                truth = count(_ -> inside(r, c .+ h .* (2 .* rand(rng, 3) .- 1)), 1:5000) / 5000
                push!(errors, abs(Base.invokelatest(p, c..., h) - truth))
            end
        end
        @test wrong == 0
        @test maximum(errors) < 0.08 && sum(errors) / length(errors) < 0.006
        @test count(>(0), errors) > 10                                # there are cells to split among them
    end

    # Up to 1.13.1 nothing was cut out of a disc thinner than a cell: a ring kept its hole.
    @testset "thin regions joined with others" begin
        gas = synthetic_clumps(background=:galaxy, lmax=5).gas          # cells of 1/32 that fill the box
        d = 1/32
        vol(r) = sum(getvar(subregion(gas, r; verbose=false), :volume)) / gas.boxlen^3
        for H in d .* (0.02, 0.05, 0.13, 0.4, 1.3), z in d .* (0.27, 0.5)      # half the height, and the place in a cell
            k = (center=[0.5 + 0.37d, 0.5 + 0.41d, 0.5 + z], range_unit=:standard)
            disc(R) = cylinder(R, H; k...)
            V(R) = 2π * R^2 * H
            @test vol(disc(10d) \ disc(6d)) ≈ V(10d) - V(6d) rtol=5e-3
            @test vol(disc(10d) ∩ disc(6d)) ≈ V(6d) rtol=5e-3
            @test vol(disc(10d) ∪ disc(6d)) ≈ V(10d) rtol=5e-3
            wall = cuboid(xrange=[0, 0.4], yrange=[-0.4, 0.4], zrange=[-0.3, 0.3]; k...)
            @test vol(disc(10d) ∩ wall) ≈ V(10d) / 2 rtol=0.02
            @test vol(disc(10d) ∩ wall) + vol(disc(10d) \ wall) ≈ V(10d) rtol=1e-12
        end
    end
end
