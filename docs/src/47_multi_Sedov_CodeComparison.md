```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 47_multi_Sedov_CodeComparison.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# One Explosion, Five Codes

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `47_multi_Sedov_CodeComparison.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/47_multi_Sedov_CodeComparison.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


A point explosion in a uniform gas has an exact answer: the Sedov–Taylor blast wave (Taylor 1950,
Sedov 1959). That makes it the cleanest test of a reader. Five public codes ran the same 3-D
explosion; Mera reads all five with the same calls, and each result is checked against the others
and against the exact solution.

| code | output | data structure in Mera |
|---|---|---|
| [FLASH](https://flash.rochester.edu) | HDF5 checkpoint, AMR blocks of 8³ cells | AMR cells, 2 levels |
| [RAMSES](https://github.com/ramses-organisation/ramses) | Fortran files, octree | AMR cells, uniform here |
| [Athena++](https://github.com/PrincetonUniversity/athena) | `.athdf`, mesh blocks of 32³ | uniform cells |
| [gPLUTO](https://gitlab.com/PLUTO-code/gPLUTO) | `.dbl`, static grid | uniform cells |
| [Quokka](https://github.com/quokka-astro/quokka) | AMReX plotfile | uniform cells |

**The problem** is the one in the FLASH `Sedov3D` sample of the
[yt sample data](https://yt-project.org/data/), run by J. ZuHone in 2012 with FLASH 4-alpha: γ = 1.4, density 1, pressure 10⁻⁵, the energy of
the explosion put as heat into a sphere of radius 0.0137 at the centre of the unit box, outputs at
t = 0, 0.01, 0.02 and 0.03. FLASH's checkpoints hold 0.875737 of energy, not the nominal 1, so the
other four codes got exactly that: the same 32 cells around the centre at the same pressure, on a
uniform 128³ grid (FLASH reaches the same cell size with its finest AMR level).

!!! note "How the four runs were made"
    All codes are public. RAMSES used its `point` initial condition; Athena++ its `blast` problem
    with the pressure ratio that gives the energy; gPLUTO a three-line `init.cpp`; Quokka its
    `HydroBlast3D` problem (release 25.03), changed to the full box and the same 32 cells. The
    inputs, the code versions and the change to Quokka (`versions.txt`, `quokka_sedov.diff`)
    are stored with the outputs, about 2 GB in all. Point `path` below at them.

Building this page found two bugs in Mera: the Athena++ and PLUTO readers assumed γ = 5/3, because
neither format stores γ in its output. For this γ = 1.4 run the thermal energy came out 40 % too
small. Mera now reads γ from the run's `athinput`, `pluto.ini` or `init.cpp`. A Quokka plotfile
keeps no γ and no input file, so there it is passed to `getinfo`; without it, Mera now says that it
assumes 5/3 instead of doing so silently.

```julia
using Mera, CairoMakie, Printf

path  = get(ENV, "MERA_SEDOV_COMPARE", "/path/to/CodeCompare/Sedov3D")   # flash/, ramses/, athena/, gpluto/, quokka/
γ     = 1.4
ALPHA = 0.851072                     # E = α ρ R⁵ / t² for γ = 1.4 (Kamm & Timmes 2007)
outdir = mktempdir()                 # the analysis folder for the figures

# folder, outputs (from t = 0 or the first one written), colour, and what getinfo needs besides:
# a Quokka plotfile does not record γ, so it is given; the other four codes store it with the run
runs = [(name="FLASH",    dir="flash",  outs=0:3, color="#1f77b4", kw=NamedTuple()),
        (name="RAMSES",   dir="ramses", outs=1:4, color="#2ca02c", kw=NamedTuple()),
        (name="Athena++", dir="athena", outs=0:3, color="#ff7f0e", kw=NamedTuple()),
        (name="gPLUTO",   dir="gpluto", outs=0:3, color="#9467bd", kw=NamedTuple()),
        (name="Quokka",   dir="quokka", outs=[334, 584, 812], color="#e377c2", kw=(gamma=γ,))];
```

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.11.3+multicode | Julia 1.13.4 | 8 threads
```

## The exact solution

The Sedov–Taylor solution in the form of Landau & Lifshitz (*Fluid Mechanics*, §106): density,
velocity and pressure behind the shock, as a function of r/R and in units of their values just
behind it. The shock radius is R = (E t² / α ρ)^(1/5); integrating the energy of this profile gives
the α above to 0.1 %.

```julia
function sedov_profile(γ; n=4000)
    ν1 = -(13γ^2 - 7γ + 12) / ((3γ - 1) * (2γ + 1)); ν2 = 5(γ - 1) / (2γ + 1)
    ν3 = 3 / (2γ + 1); ν4 = -ν1 / (2 - γ); ν5 = -2 / (2 - γ)
    V = range(2 / (γ + 1), 1 / γ + 1e-9, length=n)              # from the shock to the centre
    a = @. (γ + 1) / 2 * V
    b = @. (γ + 1) / (7 - γ) * (5 - (3γ - 1) * V)
    c = @. (γ + 1) / (γ - 1) * (γ * V - 1)
    d = @. (γ + 1) / (γ - 1) * (1 - V)
    x   = @. (a^(-2) * b^ν1 * c^ν2)^(1 / 5)                       # r / R
    rho = @. c^ν3 * b^ν4 * d^ν5                                    # ρ / ρ₂
    vel = @. a * x                                                 # v / v₂
    Z   = @. γ * (γ - 1) * (1 - V) * V^2 / (2 * (γ * V - 1))       # c² = (2r/5t)² Z
    prs = @. rho * (γ + 1) / (γ - 1) * x^2 * Z / γ / (2 / (γ + 1)) # p / p₂
    return (x=x, rho=rho, vel=vel, prs=prs)
end
exact = sedov_profile(γ);
```

## One analysis for every code

For each output, `analyse` reads the gas with `getinfo` and `gethydro` (the same two calls for all
five codes) and measures the mass and the total energy, kinetic plus p V / (γ − 1). For the last
output it also takes shell-averaged profiles around the box centre and a density slice through it.

The shock front is where the shell-averaged density, outside its peak, has fallen halfway from the
peak to the ambient value: the middle of the shock as the code resolves it.

```julia
function front(pr)
    k = findall(isfinite, pr.mean); x = pr.x[k]; y = pr.mean[k]
    ipk = argmax(y); half = (y[ipk] + 1) / 2
    j = findfirst(i -> i > ipk && y[i] < half, eachindex(y))
    return x[j-1] + (x[j] - x[j-1]) * (y[j-1] - half) / (y[j-1] - y[j])
end

function analyse(run)
    dir = joinpath(path, run.dir)
    t = Float64[]; M = Float64[]; E = Float64[]; R = Float64[]
    local info, rho, vr, prs, sl
    for out in run.outs
        info = getinfo(out, dir; verbose=false, run.kw...)
        gas  = gethydro(info; verbose=false, show_progress=false)
        push!(t, gettime(info)); push!(M, msum(gas))
        push!(E, sum(getvar(gas, :ekin)) + sum(getvar(gas, :p) .* getvar(gas, :volume)) / (info.gamma - 1))
        # thin shells to place the front, shells about one cell wide for the profiles
        shells(q, n) = profile(gas, :r_sphere, q; center=[:bc], nbins=n, xrange=(0.0, 0.45), weight=:volume)
        push!(R, t[end] > 0 ? front(shells(:rho, 200)) : NaN)
        if out == last(run.outs)
            rho = shells(:rho, 60)
            vr  = shells(:vr_sphere, 60)
            prs = shells(:p, 60)
            sl  = slice(gas, :rho; slice_axis=:z, slice_pos=0.5, lmax=7, verbose=false)
        end
    end
    return (run=run, info=info, t=t, M=M, E=E, R=R, rho=rho, vr=vr, prs=prs,
            slice=sl[:rho])
end

results = []
for run in runs
    s = @elapsed push!(results, analyse(run))
    println(rpad(run.name, 9), "γ = ", results[end].info.gamma, "   ", round(Int, s), " s")
    GC.gc()
end
```

```
[Mera] Hint: getvar(:ekin) has no `vcenter` — velocities are in the BOX frame.
             Pass vcenter=:auto for an object with bulk motion (`center=` sets the origin,
             `vcenter=` the frame).
             (shown once per session; verbose(false) silences Mera's messages)
FLASH    γ = 1.4   30 s
RAMSES   γ = 1.4   17 s
Athena++ γ = 1.4   7 s
gPLUTO   γ = 1.4   7 s
Quokka   γ = 1.4   26 s
```

## Mass, energy and the shock front

Every code must keep its mass (1, the density times the unit box) and its energy, and put the shock
near the Sedov–Taylor radius R = (E t²/α ρ)^(1/5) for the energy it started with:

```julia
println("code       M at t=0.03     E (first)    max |ΔE/E|   front at t=0.03   R_ST      front/R_ST")
for r in results
    E0 = r.E[1]; Rst = (E0 * r.t[end]^2 / ALPHA)^(1 / 5)
    @printf("%-9s  %.12f  %.7f   %.1e       %.4f          %.4f    %+.2f %%\n", r.run.name, r.M[end], E0,
            maximum(abs, r.E ./ E0 .- 1), r.R[end], Rst, 100 * (r.R[end] / Rst - 1))
end
```

```
code       M at t=0.03     E (first)    max |ΔE/E|   front at t=0.03   R_ST      front/R_ST
FLASH      1.000000000000  0.8757372   1.6e-15       0.2552          0.2475    +3.15 %
RAMSES     1.000000000000  0.8757622   3.2e-15       0.2541          0.2475    +2.67 %
Athena++   1.000000000000  0.8757622   2.1e-15       0.2534          0.2474    +2.46 %
gPLUTO     1.000000000000  0.8757622   1.7e-15       0.2535          0.2474    +2.48 %
Quokka     1.000000000000  0.8757622   1.8e-15       0.2560          0.2474    +3.50 %
```

- The mass is 1 to twelve digits in every code, and the energy holds to the round-off of the sums.
  FLASH starts with 0.875737; the other four put the same energy into the sphere and also count the
  ambient gas, 2.5·10⁻⁵ more.
- The five fronts agree within about 1 %. All run 2.5–3.5 % ahead of Sedov–Taylor, and less so as
  time goes on: the explosion starts from a sphere of 1.75 cells, not a point, and the codes spread
  the shock over a few cells. That is the numerics of the codes; Mera only reads them.

## Density through the centre

*z = 0.5 slices at t = 0.03, all on the same colour scale.* The dashed circle is the Sedov–Taylor
radius. `slice` resamples each code's cells onto the same 128² grid: FLASH's two AMR levels and the
uniform grids of the other four.

```julia
function keep(fig, name, sources; note="")
    file = joinpath(outdir, name)
    save(file, fig)
    writesidecar(file, sources; note=note, verbose=false)
    return fig
end

fig = Figure(size=(1300, 300), figure_padding=4)
hm = nothing
for (i, r) in enumerate(results)
    ax = Axis(fig[1, i]; aspect=DataAspect(), title=r.run.name)
    hidedecorations!(ax)
    xy = range(0, 1, length=size(r.slice, 1))
    hm = heatmap!(ax, xy, xy, r.slice; colormap=:inferno, colorrange=(0, 4))
    Rst = (r.E[1] * r.t[end]^2 / ALPHA)^(1 / 5)
    lines!(ax, 0.5 .+ Rst .* cos.(0:0.02:2π), 0.5 .+ Rst .* sin.(0:0.02:2π); color=:white, linestyle=:dash)
    limits!(ax, 0.15, 0.85, 0.15, 0.85)
end
Colorbar(fig[1, length(results) + 1], hm; label="density")
keep(fig, "sedov_density_slices.png", [r.info for r in results]; note="3-D Sedov, five codes, t = 0.03")
```

```
[Mera] Hint: The sidecar records the shared Julia environment, which changes whenever a package is added.
             For an analysis you want to repeat, give it its own folder and environment:
             meraproject("my_analysis"), then start Julia there with julia --project=.
             (shown once per session; verbose(false) silences Mera's messages)
```

![](47_multi_Sedov_CodeComparison_files/47_multi_Sedov_CodeComparison_10_3.webp)

## Profiles against the exact solution

Shell-averaged density, radial velocity and pressure at t = 0.03, in units of the post-shock values
of the exact solution (ρ₂ = 6, v₂ = 2Ṙ/(γ+1), p₂ = 2Ṙ²/(γ+1) with Ṙ = 2R/5t) and against r/R. The
black line is the exact solution; Athena++ and gPLUTO lie almost on top of each other. The codes
resolve the shock over a few cells, so their peaks are lower and wider; behind the shock, where the
flow is smooth, density and velocity follow the exact curve. The pressure inside sits about 8 %
below it in all five codes alike: their fronts run 3 % ahead of R, and the inner pressure goes as
E/R³.

```julia
fig = Figure(size=(1300, 400))
axs = [Axis(fig[1, j]; xlabel="r / R", ylabel=lbl, title=ttl) for (j, (ttl, lbl)) in
       enumerate((("density", "ρ / ρ₂"), ("radial velocity", "v / v₂"), ("pressure", "p / p₂")))]
for (ax, y) in zip(axs, (exact.rho, exact.vel, exact.prs))
    lines!(ax, exact.x, y; color=:black, linewidth=2.5, label="Sedov–Taylor")
end
for r in results
    t = r.t[end]; Rst = (r.E[1] * t^2 / ALPHA)^(1 / 5); Rdot = 2Rst / (5t)
    ρ2, v2, p2 = (γ + 1) / (γ - 1), 2Rdot / (γ + 1), 2Rdot^2 / (γ + 1)
    for (ax, pr, s) in zip(axs, (r.rho, r.vr, r.prs), (ρ2, v2, p2))
        lines!(ax, pr.x ./ Rst, pr.mean ./ s; color=r.run.color, label=r.run.name)
    end
end
for ax in axs; xlims!(ax, 0, 1.3); end
axislegend(axs[1]; position=:lt, framevisible=false)
keep(fig, "sedov_profiles.png", [r.info for r in results]; note="3-D Sedov profiles against the exact solution")
```

![](47_multi_Sedov_CodeComparison_files/47_multi_Sedov_CodeComparison_12_1.webp)

## The front in time

```julia
fig = Figure(size=(1000, 380))
ax1 = Axis(fig[1, 1]; xlabel="t", ylabel="shock front", title="front radius")
ax2 = Axis(fig[1, 2]; xlabel="t", ylabel="front / R_ST − 1 (%)", title="against Sedov–Taylor")
ts = range(0.002, 0.031, length=200)
lines!(ax1, ts, (results[1].E[1] .* ts .^ 2 ./ ALPHA) .^ (1 / 5); color=:black, label="Sedov–Taylor")
for r in results
    k = r.t .> 0
    scatterlines!(ax1, r.t[k], r.R[k]; color=r.run.color, label=r.run.name)
    scatterlines!(ax2, r.t[k], 100 .* (r.R[k] ./ (r.E[1] .* r.t[k] .^ 2 ./ ALPHA) .^ (1 / 5) .- 1); color=r.run.color)
end
hlines!(ax2, [0.0]; color=:black)
axislegend(ax1; position=:lt, framevisible=false)
keep(fig, "sedov_front.png", [r.info for r in results]; note="3-D Sedov front radius in time")
```

![](47_multi_Sedov_CodeComparison_files/47_multi_Sedov_CodeComparison_14_1.webp)

## The analysis folder as an RO-Crate

Each figure was saved with its sidecar; `bundle` turns the folder into an RO-Crate whose
`software.bib` holds the papers of Mera and of the five codes.

```julia
bundle(outdir; title="One explosion, five codes", license="CC-BY-4.0",
       keywords=["Sedov", "FLASH", "RAMSES", "Athena++", "PLUTO", "Quokka"], verbose=false)
bib = read(joinpath(outdir, "software.bib"), String)
[m.captures[1] for m in eachmatch(r"@\w+\{([^,]+),", bib)]
```

```
6-element Vector{SubString{String}}:
 "Mera_1_11_3_multicode"
 "Fryxell2000"
 "Teyssier2002"
 "Stone2020"
 "Mignone2007"
 "Wibking2022"
```

gPLUTO is cited with the PLUTO paper (Mignone et al. 2007), as its output is PLUTO's.

**References.** G. I. Taylor 1950, Proc. R. Soc. A 201, 159; L. I. Sedov 1959, *Similarity and
Dimensional Methods in Mechanics*; L. D. Landau & E. M. Lifshitz, *Fluid Mechanics*, §106;
J. R. Kamm & F. X. Timmes 2007, LA-UR-07-2849. The FLASH run is the `Sedov3D` sample of the
[yt sample data](https://yt-project.org/data/).
