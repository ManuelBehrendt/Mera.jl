```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 46_multi_AGORA_CosmoRun.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# AGORA CosmoRun: Four Codes, One Analysis

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `46_multi_AGORA_CosmoRun.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/46_multi_AGORA_CosmoRun.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


The [AGORA project](https://flathub.flatironinstitute.org/agora) ran the same cosmological zoom-in
of a Milky-Way-mass halo with several simulation codes, from the same initial conditions and with
calibrated physics. Four of those codes write formats Mera reads: **RAMSES** (adaptive mesh),
**AREPO** (moving Voronoi mesh), **GADGET-3** and **GIZMO** (particles with an SPH kernel).

This page runs one analysis, written once, on all four at redshift 4, and draws it the way AGORA
Paper III (Roca-Fàbrega et al. 2021, ApJ 917, 64) draws its figures: the same quantities, units,
ranges, colour maps and layout. Each figure names the Paper III figure it corresponds to, so the
two can be laid side by side.

Two things are checked along the way:

1. **Mera reads every code correctly.** The halo centre, the mass inside the AGORA radius and the
   stellar mass are compared with the values AGORA publishes with the data, and the masses of
   Paper III's Table 2 are measured again.
2. **Each code goes through its own path in Mera**, and the same function call covers all of them:

| code | gas data in Mera | gas maps | temperature | stellar ages |
|---|---|---|---|---|
| RAMSES | AMR cells (`gethydro`) | cells deposited on the grid | from `p/ρ`, with AGORA's μ(T) | from the conformal birth time |
| AREPO | Voronoi cells as particles with a volume | `weighting=:sph` (Σ), `:voronoi` (T, Z) | from the internal energy `u`, with the neutral μ | from the formation scale factor |
| GADGET-3 | SPH particles | `weighting=:sph` with the stored smoothing length | from `u`, with the neutral μ | from the formation scale factor |
| GIZMO | meshless particles | `weighting=:sph` with the stored smoothing length | from `u`, with the neutral μ | from the formation scale factor |

!!! note "The data, and what differs from Paper III"
    The snapshots are from the AGORA public release (Roca-Fàbrega et al. 2024,
    arXiv:2408.00432), at `https://users.flatironinstitute.org/~mgrudic/agora_public_release/`:
    from `PaperIV/` the CosmoRun outputs `RAMSES/output_00154` (61 GB), `AREPO/snap_142.hdf5`
    (2.6 GB), `GADGET3/snapshot_141/` (3.6 GB), `GIZMO/snapshot_152.hdf5` (1.9 GB) and the
    `Metadata/` folder, and from `PaperIII/Cal4/` the runs `GADGET-3/snapshot_152/` (3.6 GB) and
    `GIZMO/snapshot_042.hdf5` (1.9 GB). Work using these data should cite the AGORA papers. Mera loads only a cube around the
    main halo, so the whole page needs a few GB of memory.

    The release provides "the simulation snapshots used in the analysis of Paper III"
    (Roca-Fàbrega et al. 2024, Sect. II). For RAMSES that is `output_00154`. For GADGET-3 and
    GIZMO, Paper III's Table 2 matches the Cal-4 runs and not the CosmoRun snapshots (section
    *Against Paper III*), so the figures use the Cal-4 snapshots of these two codes, and their
    release snapshots serve to check the reading against AGORA's own values. AREPO is not in
    Paper III. Paper III measures its figures and its Table 2 inside one radius for all
    codes, 25.4 proper kpc at z = 4, which it calls the mean R200; the figures here do the same and
    draw that circle. The radius `R` the release lists for each code, about 39 kpc, is used to check
    the reading against the release's own values. The figure settings follow Paper III and the yt
    scripts published with it ([agora_analysis](https://github.com/claytonstrawn/agora_analysis)).

```julia
using Mera, CairoMakie, Printf

path = get(ENV, "MERA_AGORA", "/path/to/AGORA/PaperIV")   # the AGORA PaperIV folder
cal4 = get(ENV, "MERA_AGORA_CAL4", "/path/to/AGORA/PaperIII/Cal4")   # Paper III's GADGET-3 and GIZMO
ZSUN = 0.02041                                          # AGORA's solar metallicity
MSOL_PC2_TO_G_CM2 = 1.98847e33 / 3.0857e18^2            # 1 M⊙ pc⁻² in g cm⁻²
WIDTH = 80.0                                            # map width [kpc], as in Paper III
R3 = 25.4                                               # Paper III's radius at z = 4 [proper kpc]
outdir = mktempdir()                                    # the analysis folder for the figures

# the four runs at z ≈ 4: folder, release snapshot, Paper III's snapshot where it is another
# (`p3`), how the gas maps are made, and the colour Paper III gives the code (AREPO, not in
# Paper III, takes the free red)
runs = [(code="RAMSES",  name="RAMSES",   snap=154, p3=nothing, sd=nothing, intensive=nothing, color="#2ca02c", marker=:star5),
        (code="AREPO",   name="AREPO",    snap=142, p3=nothing, sd=:sph,    intensive=:voronoi, color="#d62728", marker=:diamond),
        (code="GADGET3", name="GADGET-3", snap=141, p3=(dir=joinpath(cal4, "GADGET3"), snap=152),
         sd=:sph, intensive=:sph, color="#8c564b", marker=:utriangle),
        (code="GIZMO",   name="GIZMO",    snap=152, p3=(dir=joinpath(cal4, "GIZMO"), snap=42),
         sd=:sph, intensive=:sph, color="#7f7f7f", marker=:rtriangle)];
```

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.11.3+multicode | Julia 1.13.5 | 8 threads
```

## The halo AGORA tracked

AGORA publishes, for every snapshot, the centre of the main halo and its radius `R` (physical
kpc), the total mass and the stellar mass inside `R`. Mera reads them from the metadata files:

```julia
function agora_halo(code, snap)
    row(file) = split(only(filter(l -> split(l)[2] == lpad(snap, 3, '0'),
                                  readlines(joinpath(path, "Metadata", file)))))
    r = row("Rvir_cent_$code.txt"); o = row("Rvir_cent_others_$code.txt")
    (z = parse(Float64, r[1]), center = parse.(Float64, r[3:5]), R = parse(Float64, o[3]),
     M = parse(Float64, o[4]), Mstar = parse(Float64, o[5]))
end

agora_halo("RAMSES", 154)
```

```
(z = 3.9978607146515746, center = [8440.803310572197, 8876.569124847558, 8603.368086702281], R = 39.43948785305756, M = 2.0223821887550967e11, Mstar = 1.9054992970873337e9)
```

Mera finds the centre on its own: a shrinking sphere on the stars and dark matter, started at
AGORA's centre, which shrinks by 10 % per step down to 1 kpc. It uses only `subregion` and
`center_of_mass`, the same calls for every code.

```julia
function shrink(collisionless, c, r)
    while r > 1.0
        s = subregion(collisionless, sphere(r; center=c, range_unit=:kpc); verbose=false)
        length(s.data) < 100 && break
        c = collect(center_of_mass(s, :kpc)); r *= 0.9
    end
    return c
end;
```

Paper III draws the temperature and metallicity maps as averages along the line of sight. The
AGORA analysis scripts weight them by the density, ∫Tρ dl / ∫ρ dl, and that is what Mera's
`projection` does by default: it averages with the mass. Paper III's captions call the maps
density-squared weighted, but a ρ²-weighted map is clearly colder and patchier than its figures.

The temperature of RAMSES also follows AGORA. RAMSES stores T/μ, and the mean molecular weight μ
turns it into a temperature. Mera's `:T` uses the constant μ = 1/X = 1.32 of the RAMSES cooling
module. The AGORA scripts take μ(T) of primordial gas in ionisation equilibrium instead
(μ ≈ 0.59 in hot gas), which puts the hot gas 2.2 times cooler, where Paper III's diagrams have
it. For GIZMO the AGORA scripts use the neutral μ = 4/(1 + 3X) = 1.22, and all particle codes
here use it. Where a snapshot stores the electron abundance, Mera's `:T` takes μ from it instead:
for GADGET-3 both give the same, for GIZMO the hot gas comes out 1.9 times cooler than in
Paper III. One field registered with `add_field` gives this temperature for cells and
particles alike:

```julia
# AGORA's μ(T) table for RAMSES (agora_analysis, field_setup/common_fields.py)
const LOG_TT = log.([1e1, 1e2, 1e3, 1e4, 1.3e4, 2.1e4, 3.4e4, 6.3e4, 1e5, 1e9])
const LOG_MU = log.([1.18701555, 1.15484424, 1.09603514, 0.9981496, 0.96346395, 0.65175895,
                     0.6142901, 0.6056833, 0.5897776, 0.58822635])
# linear interpolation, constant beyond the ends (as numpy.interp)
lerp(x, xs, ys) = x <= xs[1] ? ys[1] : x >= xs[end] ? ys[end] :
                  (k = searchsortedlast(xs, x); ys[k] + (ys[k+1] - ys[k]) * (x - xs[k]) / (xs[k+1] - xs[k]))
const LOG_T   = collect(log(10.0):1.0:log(1e9))          # AGORA tabulates T/μ one e-fold apart
const LOG_TMU = [l - lerp(l, LOG_TT, LOG_MU) for l in LOG_T]
agora_T(Tmu) = exp(lerp(log(Tmu), LOG_TMU, LOG_T))       # T/μ [K] → T [K]

# :T_agora in code units, like every getvar field: cells from T/μ = p/ρ with μ(T), particles
# from T/μ = (γ - 1) u with the neutral μ
add_field(:T_agora, (o, d) -> agora_T.(d[:p] ./ d[:rho] .* o.info.scale.T_mu) ./ o.info.scale.K;
          depends_on=[:p, :rho], datatypes=:hydro)
add_field(:T_agora, (o, d) -> (5 / 3 - 1) .* d[:u] .* o.info.scale.T_mu .* 4 / (1 + 3 * 0.76) ./ o.info.scale.K;
          depends_on=[:u], datatypes=:particle)
```

## One analysis for every code

`analyse` loads a cube of ±2 R around the halo and computes everything below. The masses for the
reading check are taken inside each code's `R`; everything the figures show is measured inside
Paper III's radius `R3`, as in Paper III. The only lines that know which code they read are the
loading: RAMSES has its gas in AMR cells and its stars among the particles, the other three keep
gas, stars and dark matter as particle types 0, 4 and 1. After that, every call is the same.

For GADGET-3 and GIZMO `analyse` reads two snapshots: the release snapshot for the reading
check against AGORA's values, and Paper III's Cal-4 snapshot at z = 4 for everything Paper III
measured. Cal-4 comes without metadata, so Mera finds its halo on its own, with a shrinking sphere
that starts 150 kpc wide around the release centre.

Two conventions follow the AGORA scripts. Stars are the particles with a formation time above
zero, which leaves out AREPO's wind particles. GADGET-3 writes no metallicity floor, so AGORA adds
10⁻⁴ Z⊙ to its gas metallicity, and Paper III's stellar metallicities carry the same floor (its
Fig. 22). Both are done here too, for the figures only.

```julia
# gas, stars, and dark matter with stars, in a cube of ±w kpc around c
function load(info, code, c, w)
    box = (xrange=[-w, w], yrange=[-w, w], zrange=[-w, w], center=c, range_unit=:kpc,
           verbose=false, show_progress=false)
    if code == "RAMSES"
        gas   = gethydro(info; box...)
        coll  = getparticles(info; box...)                   # dark matter and stars
        stars = filterdata(coll, Satisfies(:family, ==(2)); verbose=false)
    else
        gas   = getparticles(info; families=[0], box...)
        stars = filterdata(getparticles(info; families=[4], box...), Above(:aform, 0.0); verbose=false)
        coll  = getparticles(info; families=[1, 4], vars=Symbol[], box...)
    end
    return gas, stars, coll
end

function analyse(run)
    # the release snapshot, checked against AGORA's own values inside its radius R
    ag   = agora_halo(run.code, run.snap)
    info = getinfo(run.snap, joinpath(path, run.code); verbose=false)
    R = ag.R; w = max(2R, WIDTH / 2 + 2)
    gas, stars, coll = load(info, run.code, ag.center, w)
    c = shrink(coll, ag.center, 2R)
    inside(obj, r) = subregion(obj, sphere(r; center=c, range_unit=:kpc); verbose=false)
    check = (z=ag.z, offset=sqrt(sum(abs2, c .- ag.center)),
             Mtot=msum(inside(gas, R), :Msol) + msum(inside(coll, R), :Msol),
             Mstar=msum(inside(stars, R), :Msol))

    # Paper III's snapshot, where it is another one: Mera finds its halo, then loads the cube
    if run.p3 !== nothing
        info = getinfo(run.p3.snap, run.p3.dir; verbose=false)
        wide = getparticles(info; families=[1, 4], vars=Symbol[], xrange=[-150, 150],
                            yrange=[-150, 150], zrange=[-150, 150], center=ag.center,
                            range_unit=:kpc, verbose=false, show_progress=false)
        c = shrink(wide, ag.center, 150.0)
        gas, stars, coll = load(info, run.code, c, w)
    end
    zfloor = run.code == "GADGET3" ? 1e-4 : 0.0              # AGORA's floor for GADGET-3 [Z⊙]

    gR, sR, cR = inside(gas, R3), inside(stars, R3), inside(coll, R3)    # what the figures show
    Mgal = msum(inside(gas, 0.15R3), :Msol)                              # gas in the galaxy

    # maps, 80 kpc wide, 256 pixels, looking along x (Paper III's view)
    h = WIDTH / 2
    cube = subregion(gas, cuboid(xrange=[-h, h], yrange=[-h, h], zrange=[-h, h], center=c,
                                 range_unit=:kpc); verbose=false)
    view = (center=c, range_unit=:kpc, xrange=[-h, h], yrange=[-h, h], zrange=[-h, h],
            pxsize=[WIDTH / 256, :kpc], direction=:x, verbose=false, show_progress=false)
    proj(q, wt; unit=:standard) = wt === nothing ? projection(cube, q, unit; view...) :
                                                   projection(gas, q, unit; weighting=wt, view...)
    sd   = proj(:sd, run.sd; unit=:Msol_pc2)
    Tmap = proj(:T_agora, run.intensive).maps[:T_agora] .* info.scale.K          # ρ-weighted T
    Zmap = proj(:metallicity, run.intensive).maps[:metallicity] ./ ZSUN .+ zfloor # ρ-weighted Z
    ssd  = projection(stars, :sd, :Msol_pc2; view...)
    pixel_pc2 = (sd.pixsize * info.scale.pc)^2               # the map's own pixel size

    # inside R3
    mg = getvar(gR, :mass, :Msol); rhog = getvar(gR, :rho, :g_cm3); Tg = getvar(gR, :T_agora, :K)
    Tv = run.code == "RAMSES" ? getvar(gR, :T, :K) : Tg     # constant μ, for the velocity phases
    Zg = getvar(gR, :metallicity) ./ ZSUN .+ zfloor
    ms = getvar(sR, :mass, :Msol); Zs = getvar(sR, :metallicity) ./ ZSUN .+ zfloor
    tform = gettime(info; unit=:Gyr) .- getvar(sR, :age, :Gyr)
    v0  = collect(bulk_velocity(cR, :km_s))
    vr  = getvar(gR, :vr_sphere, :km_s; center=c, center_unit=:kpc, vcenter=v0, vunit=:km_s)
    vabs = getvar(gR, :v, :km_s; vcenter=v0, vunit=:km_s)
    # Paper III's bins, 0.0125 dex wide on both axes, over its axis ranges
    pbins = (xunit=:g_cm3, yunit=:K, xscale=:log, yscale=:log, nbins=(720, 480),
             xrange=(1e-29, 1e-20), yrange=(10.0, 1e7))
    ph   = phase(gR, :rho, :T_agora; pbins..., weight=:mass, weight_unit=:Msol)
    phZ  = phase(gR, :rho, :T_agora; pbins..., weight=mg .* Zg .* ZSUN)

    return (run=run, info=info, z=check.z, R=R, agora=ag, offset=check.offset,
            Mtot=check.Mtot, Mstar=check.Mstar,
            p3=(Mtot=msum(gR, :Msol) + msum(cR, :Msol), Ms=msum(sR, :Msol), Mg=msum(gR, :Msol),
                Mgal=Mgal, Mcgm=msum(gR, :Msol) - Mgal),
            map_ratio=sum(sd.maps[:sd]) * pixel_pc2 / msum(cube, :Msol),
            sd=sd.maps[:sd] .* MSOL_PC2_TO_G_CM2, T=Tmap, Z=Zmap, ssd=ssd.maps[:sd],
            gasmap=sd, starmap=ssd,
            ph=ph, phZ=phZ, mg=mg, rhog=rhog, Tg=Tg, Tv=Tv, Zg=Zg, ms=ms, Zs=Zs, tform=tform,
            vr=vr, vabs=vabs)
end;
```

```julia
results = []
for run in runs
    t = @elapsed push!(results, analyse(run))
    println(rpad(run.name, 9), round(Int, t), " s")
    GC.gc()
end
```

```
RAMSES   127 s
AREPO    32 s
GADGET-3 29 s
GIZMO    28 s
```

## Does Mera read every code correctly?

The centre Mera finds, the total mass (gas, stars and dark matter) and the stellar mass inside
AGORA's `R`, against AGORA's own values:

```julia
println("code       z      centre offset   M(<R) [M⊙]   vs AGORA    M*(<R) [M⊙]   vs AGORA")
for r in results
    @printf("%-9s %5.3f   %6.2f kpc      %.4g   %+6.2f %%     %.4g    %+6.2f %%\n",
            r.run.name, r.z, r.offset, r.Mtot, 100 * (r.Mtot / r.agora.M - 1),
            r.Mstar, 100 * (r.Mstar / r.agora.Mstar - 1))
end
```

```
code       z      centre offset   M(<R) [M⊙]   vs AGORA    M*(<R) [M⊙]   vs AGORA
RAMSES    3.998     0.20 kpc      2.022e+11    -0.04 %     1.905e+09     -0.03 %
AREPO     3.980     0.18 kpc      2.148e+11   -12.19 %     1.361e+09     -0.03 %
GADGET-3  4.016     0.31 kpc      2.1e+11    -0.51 %     5.561e+09     -6.18 %
GIZMO     4.000     0.02 kpc      2.012e+11    -0.64 %     4.765e+09     -3.01 %
```

- **Centres** agree to a fraction of a kpc, inside a halo of radius ~40 kpc.
- **RAMSES** agrees to 0.03 % in both masses, **AREPO** in the stellar mass.
- **AREPO's total** is 12 % below AGORA's tabulated value. AREPO's own SUBFIND halo catalogue,
  which comes with the snapshot (`AREPO/fof_subhalo_tab_142.hdf5`), gives the same R200c and
  M200c as Mera to 0.02 %, so the difference is in that row of the AGORA table. Its mean density
  inside `R` is 168 ρc, where the other codes' rows give 164–178 ρc around the Bryan & Norman
  value of 176 ρc. No other particle type lies inside `R`, so no component is missing from
  Mera's sum.
- **GADGET-3 and GIZMO** agree in the total mass to 0.6 %; their stellar masses are 6 % and 3 %
  below AGORA's. All their stars lie well inside `R`, and for GADGET-3 the stars' initial masses
  would give 9 % more, not the tabulated value, so what AGORA counted there is open. The next
  section shows that Paper III analysed other runs of these two codes.

The SUBFIND comparison, for anyone who wants to repeat it:

```julia
let info = results[2].info                                # AREPO
    gc = getgroups(info; verbose=false)
    h, a = info.H0 / 100, info.aexp
    println("SUBFIND group 0: Rvir = ", round(gc.Group_R_TopHat200[1] * 1000a / h, digits=3), " kpc,",
            "  Mvir = ", round(gc.Group_M_TopHat200[1] * 1e10 / h, sigdigits=4), " M⊙")
    println("SUBFIND group 0: R200c = ", round(gc.Group_R_Crit200[1] * 1000a / h, digits=3), " kpc,",
            "  M200c = ", round(gc.Group_M_Crit200[1] * 1e10 / h, sigdigits=4), " M⊙")
end
```

```
SUBFIND group 0: Rvir = 39.259 kpc,  Mvir = 2.093e11 M⊙
SUBFIND group 0: R200c = 37.36 kpc,  M200c = 2.051e11 M⊙
```

## Against Paper III

Paper III's Table 2 lists, at z = 4 and inside 25.4 kpc, the total mass, the stellar mass, the
gas mass, the gas in the galaxy (inside 0.15 of the radius) and the gas around it, for RAMSES,
GADGET-3 and GIZMO among others. Mera measures the same inside `R3` around its own centre, on Paper III's snapshots. The last
column puts AGORA's own release value of the stellar mass (inside `R`) against Paper III.

```julia
# Paper III, Table 2, z = 4 [M⊙]: total, stars, gas, gas in the galaxy (< 0.15 R3), gas around it
paper3 = Dict("RAMSES"   => (14.79e10, 18.98e8, 139.47e8, 44.32e8,  95.15e8),
              "GADGET-3" => (16.15e10, 53.17e8, 216.98e8, 76.24e8, 140.74e8),
              "GIZMO"    => (15.39e10, 36.23e8, 165.59e8, 41.21e8, 124.38e8))

println("Mera / Paper III   M(<R3)   M*     gas    galaxy gas   CGM gas  |  release M* / Paper III")
for r in results
    haskey(paper3, r.run.name) || continue
    p, m = paper3[r.run.name], r.p3
    @printf("%-9s %14.3f %7.3f %6.3f %10.3f %10.3f  | %10.3f\n", r.run.name, m.Mtot / p[1],
            m.Ms / p[2], m.Mg / p[3], m.Mgal / p[4], m.Mcgm / p[5], r.agora.Mstar / p[2])
end
```

```
Mera / Paper III   M(<R3)   M*     gas    galaxy gas   CGM gas  |  release M* / Paper III
RAMSES             1.006   1.000  1.004      1.001      1.006  |      1.004
GADGET-3           0.998   1.000  0.940      1.002      0.906  |      1.115
GIZMO              1.002   1.000  0.966      1.020      0.948  |      1.356
```

- **RAMSES** matches Table 2 to better than 1 % in all five masses. This fixes what Paper III
  measured: this snapshot, a sphere of 25.4 proper kpc, and the galaxy inside 0.15 of it.
- **GADGET-3 and GIZMO**, read from their Cal-4 snapshots, match the total mass, the stellar mass
  and the gas in the galaxy to 2 %. Their gas around the galaxy is 9 % and 5 % below Table 2.

The CosmoRun snapshots of these two codes in the release do not match Table 2: GADGET-3 has 5 %
more stars and 9 % less gas in all three gas columns, GIZMO 31 % more stars and half the gas in the galaxy,
and AGORA's own release values of their stellar masses (last column) are 12 % and 36 % above
Paper III. The Cal-4 runs, which Paper III also draws in its Fig. 12, do match, so they are the
runs behind Paper III's numbers for these two codes. For RAMSES the release keeps the same output,
`output_00154`, in both places.

## Every figure keeps its record

Each figure below is saved into one analysis folder, and `writesidecar` writes a
`<figure>.meta.json` next to it: the SHA-256 of the image, and for each of the four codes the
snapshot, the run's input files and what was computed, together with Julia, Mera and this
notebook. A figure made from four simulations names all four. At the end, `bundle` turns the
folder into an RO-Crate with the papers to cite.

```julia
# save a figure and its sidecar; `sources` are the Mera results it shows, one per code
function keep(fig, name, sources; note="")
    file = joinpath(outdir, name)
    save(file, fig)
    writesidecar(file, sources; note=note, verbose=false)
    return fig
end;
```

## Maps

All maps are 80 kpc wide, centred on Mera's centre and seen along the x axis, as in Paper III; the
dashed circle is Paper III's radius `R3` = 25.4 kpc. The gas surface density deposits the AMR
cells of RAMSES and smooths the AREPO, GADGET-3 and GIZMO gas with an SPH kernel. Temperature and metallicity are density-weighted;
for AREPO they go through its Voronoi cells.

```julia
# tick labels 10ᵏ for a logarithmic axis or colour bar
decades(vs) = [rich("10", superscript(string(round(Int, log10(v))))) for v in vs]
decade_ticks(lo, hi) = (t = 10.0 .^ (ceil(Int, log10(lo)):floor(Int, log10(hi))); (t, decades(t)))

function maprow(get, label, cmap, crange; circle=:red, title="", below=nothing)
    fig = Figure(size=(1150, 330), figure_padding=4)
    hm = nothing
    for (i, r) in enumerate(results)
        m  = get(r)
        xy = range(-WIDTH / 2, WIDTH / 2, length=size(m, 1))
        ax = Axis(fig[1, i]; aspect=DataAspect(), xlabel=i == 1 ? "y (kpc)" : "",
                  ylabel=i == 1 ? "z (kpc)" : "", xticks=[-25, 0, 25], yticks=[-25, 0, 25])
        i > 1 && hideydecorations!(ax; grid=false)
        i > 1 && hidexdecorations!(ax; grid=false)
        # values below the colour range take the colour `below`, or the lowest colour of the map
        v  = below === nothing ? max.(m, crange[1]) : map(x -> x < crange[1] ? NaN : x, m)
        hm = heatmap!(ax, xy, xy, v; colormap=cmap, colorscale=log10, colorrange=crange,
                      nan_color=something(below, :transparent))
        lines!(ax, R3 .* cos.(0:0.02:2π), R3 .* sin.(0:0.02:2π); color=circle, linestyle=:dash)
        tag = "$(r.run.name)  z=4"
        poly!(ax, Rect(-WIDTH / 2 + 1.5, WIDTH / 2 - 7.5, 1.9 * length(tag) + 2.0, 6.0);
              color=:white, strokecolor=:black, strokewidth=0.5)
        text!(ax, -WIDTH / 2 + 2.5, WIDTH / 2 - 4.5; text=tag, align=(:left, :center),
              fontsize=10, color=:black)
        limits!(ax, -WIDTH / 2, WIDTH / 2, -WIDTH / 2, WIDTH / 2)
    end
    Colorbar(fig[1, length(results) + 1], hm; label=label, scale=log10,
             ticks=decade_ticks(crange...))
    colgap!(fig.layout, 2)
    return fig
end;
```

### Gas surface density

*Compare with Paper III, Fig. 15 (bottom row, z = 4).*

```julia
fig = maprow(r -> r.sd, rich("Σ", subscript("gas"), " (g cm⁻²)"), :viridis, (1.5e-4, 8e-2); circle=:red)
keep(fig, "gas_surface_density.png", [r.gasmap for r in results]; note="after AGORA Paper III, Fig. 15")
```

```
[Mera] Hint: The sidecar records the shared Julia environment, which changes whenever a package is added.
             For an analysis you want to repeat, give it its own folder and environment:
             meraproject("my_analysis"), then start Julia there with julia --project=.
             (shown once per session; verbose(false) silences Mera's messages)
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_24_3.webp)

### Temperature, density-weighted

*Compare with Paper III, Fig. 16 (bottom row).*

```julia
fig = maprow(r -> r.T, "Temperature (K)", :magma, (5e3, 1.1e6); circle=:black)
keep(fig, "temperature.png", [r.gasmap for r in results]; note="after AGORA Paper III, Fig. 16")
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_26_1.webp)

### Metallicity, density-weighted

*Compare with Paper III, Fig. 18 (bottom row).*

```julia
fig = maprow(r -> r.Z, "Z/Z⊙", :turbo, (5.6e-5, 1.0); circle=:black)
keep(fig, "metallicity.png", [r.gasmap for r in results]; note="after AGORA Paper III, Fig. 18")
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_28_1.webp)

### Stellar surface density

*Compare with Paper III, Fig. 21 (bottom row).*

```julia
fig = maprow(r -> r.ssd, rich("Σ", subscript("*"), " (M⊙ pc⁻²)"), :autumn1, (1e-1, 8.6e3); circle=:white,
             below=:black)
keep(fig, "stellar_surface_density.png", [r.starmap for r in results]; note="after AGORA Paper III, Fig. 21")
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_30_1.webp)

The gas map is also a mass measurement. Its pixels, summed and multiplied by the pixel area,
must give the gas in the projected 80 kpc cube:

```julia
for r in results
    @printf("%-9s  map / cube = %.4f\n", r.run.name, r.map_ratio)
end
```

```
RAMSES     map / cube = 1.0000
AREPO      map / cube = 0.9964
GADGET-3   map / cube = 0.9958
GIZMO      map / cube = 0.9972
```

For RAMSES the cube is cut exactly (cells on its faces keep only the part inside), and the map
holds every bit of it. The pixel area is the map's own, `sd.pixsize`: Mera adjusts the requested
`pxsize` slightly so that a whole number of pixels fills the window. For the particle codes the
ratio is a little below one: a particle near the edge of the map spreads part of its kernel beyond
it, and that part is not drawn. Mera keeps each particle's mass, so nothing is lost elsewhere.

## The density–temperature diagram

*Compare with Paper III, Fig. 14 (gas mass) and Fig. 20 (metal mass).* All gas inside `R3`. The
temperature is AGORA's (see above). The dashed line is the star-formation threshold nH = 1 cm⁻³, ρ = m_H / X. The colour is the mass in
each bin, so it depends on the bin size. Paper III does not state its bins; read off its figure,
they are 0.0125 dex wide on both axes, and the diagrams here use the same, over the same axis
ranges.

```julia
function phasecolumn(get, label, cmap, crange)
    fig = Figure(size=(430, 230 * length(results) + 60), figure_padding=4)
    hm = nothing
    for (i, r) in enumerate(results)
        p  = get(r)
        ax = Axis(fig[i, 1]; xscale=log10, yscale=log10, xlabel=i == length(results) ? "Density (g cm⁻³)" : "",
                  ylabel="Temperature (K)", xticks=([1e-27, 1e-25, 1e-23, 1e-21], decades([1e-27, 1e-25, 1e-23, 1e-21])),
                  yticks=(10.0 .^ (1:(i == 1 ? 7 : 6)), decades(10.0 .^ (1:(i == 1 ? 7 : 6)))))
        i < length(results) && hidexdecorations!(ax; grid=false)
        hm = heatmap!(ax, p.xedges, p.yedges, replace(p.H, 0.0 => NaN); colormap=cmap,
                      colorscale=log10, colorrange=crange)
        vlines!(ax, [1.6726e-24 / 0.76]; color=:black, linestyle=:dash)
        text!(ax, 2e-29, 12.0; text=" $(r.run.name) z=4 ", align=(:left, :bottom), fontsize=10,
              color=:black)
        limits!(ax, 1e-29, 1e-20, 10.0, 1e7)
    end
    Colorbar(fig[1:length(results), 2], hm; label=label, scale=log10, ticks=decade_ticks(crange...))
    rowgap!(fig.layout, 4)
    return fig
end

fig = phasecolumn(r -> r.ph, "Mass in T-ρ bin (M⊙)", :inferno, (1e3, 5e7))
keep(fig, "phase_gas_mass.png", [r.info for r in results]; note="after AGORA Paper III, Fig. 14")
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_34_1.webp)

```julia
fig = phasecolumn(r -> r.phZ, "Mass in metals (M⊙)", :turbo, (1e-2, 5e3))
keep(fig, "phase_metal_mass.png", [r.info for r in results]; note="after AGORA Paper III, Fig. 20")
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_35_1.webp)

## Gas density and metallicity

*Compare with Paper III, Fig. 17 (z = 4 panel), Fig. 19 and Fig. 22.* Gas mass per logarithmic
density bin, and gas and stellar mass per logarithmic metallicity bin, all inside `R3`. Paper III
labels these axes dM/dlog, but its curves are the mass in each bin: only then do they add up to
the masses of its Table 2. The curves here are made the same way, with Paper III's bins: 50 in
density from 10⁻²⁹ to 10⁻²⁰ g cm⁻³ (0.18 dex), and 0.1 dex in metallicity.

```julia
# mass per logarithmic bin: a weighted histogram in log10
function per_bin(x, m, lo, hi, n)
    e = range(log10(lo), log10(hi), length=n + 1)
    h = zeros(n)
    for (xi, mi) in zip(x, m)
        (xi > 0 && isfinite(xi)) || continue
        k = searchsortedlast(e, log10(xi)); 1 <= k <= n && (h[k] += mi)
    end
    return 10 .^ ((e[1:end-1] .+ e[2:end]) ./ 2), h
end

function lineplot!(ax, x, y, r)
    k = y .> 0
    scatterlines!(ax, x[k], y[k]; color=r.run.color, marker=r.run.marker, markersize=6,
                  linewidth=1, label=r.run.name)
end

fig = Figure(size=(1150, 380))
a1 = Axis(fig[1, 1]; xscale=log10, yscale=log10, xlabel="Density (g cm⁻³)",
          ylabel="Gas mass per bin (M⊙)", title="gas density (Fig. 17)")
a2 = Axis(fig[1, 2]; yscale=log10, xlabel="log(Z/Z⊙)", ylabel="Gas mass per bin (M⊙)", title="gas metallicity (Fig. 19)")
a3 = Axis(fig[1, 3]; yscale=log10, xlabel="log(Z/Z⊙)", ylabel="Stellar mass per bin (M⊙)", title="stellar metallicity (Fig. 22)")
for r in results
    lineplot!(a1, per_bin(r.rhog, r.mg, 1e-29, 1e-20, 50)..., r)
    x, y = per_bin(r.Zg, r.mg, 1e-4, 10.0, 50); lineplot!(a2, log10.(x), y, r)
    x, y = per_bin(r.Zs, r.ms, 1e-4, 10.0, 50); lineplot!(a3, log10.(x), y, r)
end
vlines!(a1, [1.6726e-24 / 0.76]; color=:black, linestyle=:dash)
ylims!(a1, 1e5, 1e10); ylims!(a2, 1e2, 1e10); ylims!(a3, 1e2, 1e10)
xlims!(a2, -4, 1); xlims!(a3, -4, 1)
axislegend(a1; position=:lb, framevisible=false)
keep(fig, "distributions.png", [r.info for r in results]; note="after AGORA Paper III, Figs. 17, 19 and 22")
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_37_1.webp)

## Stellar mass growth

*Compare with Paper III, Fig. 12.* Paper III draws this figure for its calibration runs (Cal-4),
the runs this page uses for GADGET-3 and GIZMO. The stars inside `R3`, accumulated by the redshift at which they
formed; the top axis gives the age of the universe at that redshift. For RAMSES Mera converts the
conformal birth time of each star, for the other codes the formation scale factor, into an age in
the run's own cosmology: `getvar(stars, :age, :Gyr)` is the same call for both. `cosmic_time`
turns the formation times back into redshifts. Paper III's top axis gives 1516 Myr at z = 4: that
is the age for Ωm = 0.3 and h = 0.7. In the runs' own cosmology (Ωm = 0.272, h = 0.702) it is
1587 Myr, the value on the axis here.

At z = 4 the curves match Paper III's in all three codes, and up to z ≈ 8 they follow them;
only GADGET-3 lies about 30 % lower near z = 6 to 7. Above z ≈ 9 the curves here lie above Paper
III's, 1.6 times for RAMSES and 3 to 5 times for GADGET-3 and GIZMO. These are the first 10⁶ to
10⁷ M⊙ of stars. The star particles give these masses directly, from their formation times, and Paper III
does not describe how it built its curve.

```julia
fig = Figure(size=(560, 420))
ax  = Axis(fig[1, 1]; yscale=log10, xlabel="z", ylabel="Stellar Mass From Present Stars (M⊙)",
           xticks=4:11)
for r in results
    a = 10 .^ range(-2, log10(r.info.aexp), length=2000)          # scale factors up to the snapshot
    t = cosmic_time(r.info, a)                                     # their cosmic times [Gyr]
    zform = [1 / a[clamp(searchsortedfirst(t, tf), 1, length(a))] - 1 for tf in r.tform]
    zs = 4.0:0.25:11.5
    lineplot!(ax, collect(zs), [sum(r.ms[zform .>= zz]) for zz in zs], r)
end
info = results[1].info
ages = round.(Int, 1000 .* cosmic_time(info, 1 ./ (1 .+ (4:11))))
top  = Axis(fig[1, 1]; xaxisposition=:top, xlabel="Age (Myr)", xticks=(collect(4:11), string.(ages)),
            backgroundcolor=:transparent)
hidespines!(top); hideydecorations!(top); linkxaxes!(ax, top)
xlims!(ax, 3.7, 11.6); ylims!(ax, 1e6, 1e10)
axislegend(ax; position=:rt, framevisible=false)
keep(fig, "stellar_mass_growth.png", [r.info for r in results]; note="after AGORA Paper III, Fig. 12")
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_39_1.webp)

## Gas velocities by phase

*Compare with Paper III, Fig. 23.* The gas inside `R3` in the rest frame of the halo (`vcenter` set
to the bulk velocity of its stars and dark matter): the speed (top) and the radial velocity
(bottom), for all gas and split into cold, cool, warm and hot gas. Each curve is the fraction of
that phase's gas mass per bin, with Paper III's bins: 12 km/s for the speed and 24 km/s for the
radial velocity.

The phases are split with a constant μ: Mera's `:T` for RAMSES, the temperature above for the
particle codes. For RAMSES this is closer to Paper III than AGORA's μ(T): with μ(T), the warm gas
would reach 500 km/s up to ten times more often than in Paper III's figure, with the constant μ two
to three times. In the hot phase Mera finds more fast gas in RAMSES than Paper III does, with
either μ.

```julia
phases = [("All", 0.0, Inf), ("Cold", 0.0, 10^3.8), ("Cool", 10^3.8, 10^4.5),
          ("Warm", 10^4.5, 10^6.5), ("Hot", 10^6.5, Inf)]
fig = Figure(size=(1150, 520))
for (row, (vel, edges, xl)) in enumerate(((r -> r.vabs, 0:12:600, "|v| (km/s)"),
                                         (r -> r.vr, -600:24:600, rich("v", subscript("r"), " (km/s)"))))
    for (j, (name, lo, hi)) in enumerate(phases)
        ax = Axis(fig[row, j]; yscale=log10, title=row == 1 ? name : "", xlabel=j == 1 ? xl : "",
                  ylabel=j == 1 ? rich("M", subscript("g,i"), " / M", subscript("g")) : "",
                  xticks=row == 1 ? [0, 200, 400, 600] : [-500, 0, 500],
                  yticks=(10.0 .^ (-4:-1), decades(10.0 .^ (-4:-1))))
        j > 1 && hideydecorations!(ax; grid=false)
        j > 1 && hidexdecorations!(ax; grid=false)
        for r in results
            s = (r.Tv .>= lo) .& (r.Tv .< hi); v = vel(r)[s]; m = r.mg[s]
            h = [sum(m[(v .>= edges[k]) .& (v .< edges[k+1])]) for k in 1:length(edges)-1] ./ sum(m)
            lineplot!(ax, collect(edges[1:end-1]) .+ step(edges) / 2, h, r)
        end
        row == 2 && vlines!(ax, [0.0]; color=:black, linestyle=:dash)
        limits!(ax, row == 1 ? (0, 620) : (-620, 620), (3e-5, 1.5e-1))
    end
end
Legend(fig[3, 1:5], fig.content[1]; orientation=:horizontal, framevisible=false)
colgap!(fig.layout, 4)
keep(fig, "velocities_by_phase.png", [r.info for r in results]; note="after AGORA Paper III, Fig. 23")
```

![](46_multi_AGORA_CosmoRun_files/46_multi_AGORA_CosmoRun_41_1.webp)

## The analysis folder as an RO-Crate

The folder now holds the nine figures and their sidecars. `bundle` describes it as an
[RO-Crate](https://www.researchobject.org/ro-crate/): every file with its checksum, what made it,
and a `software.bib` with the papers of Mera and of each code the figures come from.

```julia
bundle(outdir; title="AGORA CosmoRun at z = 4 with Mera", license="CC-BY-4.0",
       keywords=["AGORA", "RAMSES", "AREPO", "GADGET", "GIZMO"], verbose=false)
sort(readdir(outdir))
```

```
20-element Vector{String}:
 "distributions.png"
 "distributions.png.meta.json"
 "gas_surface_density.png"
 "gas_surface_density.png.meta.json"
 "metallicity.png"
 "metallicity.png.meta.json"
 "phase_gas_mass.png"
 "phase_gas_mass.png.meta.json"
 "phase_metal_mass.png"
 "phase_metal_mass.png.meta.json"
 "ro-crate-metadata.json"
 "software.bib"
 "stellar_mass_growth.png"
 "stellar_mass_growth.png.meta.json"
 "stellar_surface_density.png"
 "stellar_surface_density.png.meta.json"
 "temperature.png"
 "temperature.png.meta.json"
 "velocities_by_phase.png"
 "velocities_by_phase.png.meta.json"
```

```julia
bib = read(joinpath(outdir, "software.bib"), String)
[m.captures[1] for m in eachmatch(r"@\w+\{([^,]+),", bib)]          # the entries to cite
```

```
5-element Vector{SubString{String}}:
 "Mera_1_11_3_multicode"
 "Teyssier2002"
 "Springel2010"
 "Springel2005"
 "Springel2021"
```

```julia
s = readsidecar(joinpath(outdir, "gas_surface_density.png"))
[x["simcode"] for x in s["source"]]                                 # one record per code
```

```
4-element Vector{String}:
 "RAMSES"
 "AREPO"
 "GADGET"
 "GADGET"
```

!!! note "GIZMO does not name itself"
    The GIZMO snapshot of this release writes the GADGET HDF5 layout without saying which code
    wrote it, so its record says `GADGET`, and `software.bib` lists the GADGET papers for it.
    Cite GIZMO yourself:
    [Hopkins 2015](https://doi.org/10.1093/mnras/stv195), MNRAS 450, 53. RAMSES and AREPO name
    themselves in their files, and GADGET-3 is GADGET.

## What this shows

- **Reading.** Mera reads all four codes into the same kind of object, finds the same halo to a
  fraction of a kpc, and reproduces AGORA's masses: for RAMSES to 0.04 % against the release and
  to 1 % against Paper III's Table 2, for AREPO against the code's own halo catalogue. For GADGET-3
  and GIZMO, Paper III's numbers belong to the Cal-4 runs of the release, and with those all three
  of its codes on this page match Table 2.
- **Analysis.** The maps, the phase diagrams, the distributions, the stellar ages and the
  velocities are the same calls for every code. Underneath they take different routes, AMR cells,
  Voronoi cells and SPH kernels, and the mass check on the gas map shows each route conserves.
- **Physics.** The differences between the panels are the codes'. AGORA calibrated them to agree
  where it matters for galaxies, and Paper III discusses where and why they still differ, for
  instance in the circumgalactic gas.

**References.**
[Kim et al. 2014](https://doi.org/10.1088/0067-0049/210/1/14), ApJS 210, 14 (AGORA I);
[Kim et al. 2016](https://doi.org/10.3847/1538-4357/833/2/202), ApJ 833, 202 (AGORA II);
[Roca-Fàbrega et al. 2021](https://arxiv.org/abs/2106.09738), ApJ 917, 64 (AGORA III);
[Roca-Fàbrega et al. 2024](https://arxiv.org/abs/2408.00432) (CosmoRun data release).
Figure settings after the yt scripts of Paper III,
[claytonstrawn/agora_analysis](https://github.com/claytonstrawn/agora_analysis).
