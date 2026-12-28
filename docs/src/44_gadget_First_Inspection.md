```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 44_gadget_First_Inspection.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# GADGET: First Inspection

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `44_gadget_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/44_gadget_First_Inspection.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


Every page so far has read gas on a grid. GADGET does not have one: the gas is **particles**, and
so are the dark matter, the stars and the black holes. This page shows what changes, and what
does not.

The run is a cosmological box at redshift 1.9 with about 12 million particles.

!!! note "You can download this snapshot"
    It is the `GadgetDiskGalaxy` sample from the yt project:

    ```bash
    curl -O https://yt-project.org/data/GadgetDiskGalaxy.tar.gz
    tar xzf GadgetDiskGalaxy.tar.gz
    ```

## 1. What is in the file?

```julia
using Mera, CairoMakie

path = joinpath(get(ENV, "MERA_EXAMPLES", "/path/to/simulations"), "GADGET/gadget_diskgalaxy/GadgetDiskGalaxy")
info = getinfo(200, path);
```

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.13.0+multicode | Julia 1.13.5 | 4 threads
[Mera]: neither this snapshot nor a parameter file beside it records units; using GADGET's defaults (1 kpc/h, 1e10 Msol/h, 1 km/s). Override with unit_length=, unit_density= or unit_velocity= if your run used others.
[Mera]: 2026-12-27T21:12:52.809
Code: GADGET
output: 200  time: 0.34483  redshift: 1.9
boxlen = 64000.0
particles: 4334546 gas, 4786616 halo/DM, 2333848 low-res DM (2), 450921 stars, 1149 bndry/BH  (total 11907080)
group catalogue: none found  (halo membership via halo= unavailable)
-------------------------------------------------------
[Mera]: composition in use: X = 0.76, mu = 1.2195 (X is the default; the format does not record one)
```

A census of the whole snapshot in one call, before loading anything yourself:

```julia
ql = quicklook(200; path=path);
```

```
[Mera]: quicklook output 200, reading particles: 2026-12-27T21:12:56.156
   projecting 3 gas map(s) [z, x, y] and the phase diagram from 4334546 gas particles/cells
┌─ Mera quicklook ── output 200 (GADGET) ───────────────
│ box        : 31.53 Mpc (91.43 Mpc comoving)
│ time       : 3.51 Gyr   z = 1.9
│ particles  : 11907080 total  —  gas 4334546 · stars 450921 · DM 7120464 · sinks 1149
│ gas mass   : 1.954e13 M⊙
│ n_H range  : 1.882e-7 … 1902 cm⁻³
│ T range    : 20 … 1.302e8 K
│ part. mass : stars 1.767e12 M⊙  ·  DM 2.897e16 M⊙
│ current SFR: 1312 (10 Myr) · 1388 (100 Myr) M⊙/yr
└─ 18.8 s ──────────────────────────────────
[Mera]: quicklook output 200 finished: 2026-12-27T21:13:14.873
```

```julia
quicklookplot(ql)
```

![](44_gadget_First_Inspection_files/44_gadget_First_Inspection_6_1.webp)

Two notices on load, and both are worth reading.

This snapshot records **no unit attributes**, so Mera falls back to GADGET's own documented
defaults: 1 kpc/h, 10¹⁰ M⊙/h, 1 km/s. It also records no gas composition, so `:nH` and `:T` use
the RAMSES convention. Neither is a guess Mera makes quietly; both are stated, and both can be
overridden with keywords or `setcomposition!`.

The run is cosmological, so positions and densities are comoving. Mera folds the expansion factor
and *h* into the unit system, so what you read back is physical.

```julia
info.aexp, 1/info.aexp - 1, iscosmological(info)     # scale factor, redshift
```

```
(0.3448279989668472, 1.8999965286929705, true)
```

```julia
info.boxlen * info.scale.Mpc                          # physical box size
```

```
31.527135612277586
```

## 2. There is no `gethydro` here

Ask what this code offers, rather than assuming:

```julia
capabilities(info)
```

```
8-element Vector{Symbol}:
 :info
 :particles
 :groups
 :logs
 :physics
 :input_files
 :outputs
 :output_files
```

`:hydro` is absent, and that is correct: **GADGET has no grid**. Gas lives in the particle file
as `PartType0`, so it loads with `getparticles`. Calling `gethydro` would fail with a message
saying exactly that, instead of returning something wrong.

`:groups` and `:logs` are there because SUBFIND catalogues and run-time logs can be read too.

## 3. Load the particles

A snapshot holds several particle families at once. `families=` reads only the ones you want,
which matters when the file has 12 million rows.

```julia
gas = getparticles(info; families=[0]);      # PartType0, the gas
```

```
[Mera]: GADGET particles = 4334546, families 0  (x,y,z,vx,vy,vz,mass,id,family,rho,u,ne,sfr,hsml,nh,metallicity,volume)
```

```julia
gas.data
```

```
Table with 4334546 rows, 17 columns:
Columns:
#   colname      type
────────────────────────
1   x            Float64
2   y            Float64
3   z            Float64
4   vx           Float64
5   vy           Float64
6   vz           Float64
7   mass         Float64
8   id           Int64
9   family       Int32
10  rho          Float64
11  u            Float64
12  ne           Float64
13  sfr          Float64
14  hsml         Float64
15  nh           Float64
16  metallicity  Float64
17  volume       Float64
```

The table looks different from a grid one. There is **no `level`, `cx`, `cy`, `cz`**: a particle
has no grid address. Instead `:x, :y, :z` are ordinary positions, and `:mass` is per particle.

After that the gas columns are familiar: density, internal energy, electron abundance, star
formation rate. `:volume` is derived as mass over density, which is what lets Mera treat these
as cells with an extent rather than as points.

```julia
using StatsBase
countmap(getvar(getparticles(info; verbose=false), :family))   # every family in the file
```

```
Dict{Int32, Int64} with 5 entries:
  2 => 2333848
  1 => 4786616
  4 => 450921
  5 => 1149
  0 => 4334546
```

Family 0 is gas, 1 dark matter, 4 stars and 5 black holes. Family 2 here is the low-resolution
dark matter of this cosmological zoom: each of its particles weighs 550 times one of family 1. In
an isolated GADGET-2 galaxy the same number means disk stars, so Mera decides by whether the run
is cosmological, and counts families 1 to 3 as dark matter here.

## 4. Physical quantities

```julia
msum(gas, :Msol)                    # gas mass
```

```
1.9538209622766027e13
```

```julia
extrema(getvar(gas, :rho, :nH))     # hydrogen number density, cm^-3
```

```
(1.8817874399131718e-7, 1901.5789627423692)
```

From 10⁻⁷ to about 10³ per cubic centimetre: void gas at one end, star-forming gas at the other,
which is the range a cosmological box should span.

```julia
stars = getparticles(info; families=[4]);
msum(stars, :Msol)
```

```
[Mera]: GADGET particles = 450921, families 4  (x,y,z,vx,vy,vz,mass,id,family,aform,metallicity)
```

```
1.7674862254989448e12
```

## 5. A projection

The same call as on every grid code. For particles Mera deposits each one, and because the gas
carries `:volume` it can be smeared over its own size rather than dropped on a single pixel.

```julia
proj = projection(gas, :sd, :Msol_pc2, direction=:z, pxsize=[0.125, :Mpc]);
size(proj.maps[:sd])
```

```
[Mera]: 2026-12-27T21:13:36.456
[Mera] Hint: projection: the gas carries its own size, so it is smoothed (weighting=:sph).
             Each cell or SPH particle is spread over its :hsml or :volume; the map keeps the mass.
             weighting=:mass deposits each at its position, weighting=:voronoi samples the
             moving-mesh cells exactly (about ten times slower).
             (shown once per session; verbose(false) silences Mera's messages)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [Mpc] :: 31.527 [Mpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [Mpc] :: 31.527 [Mpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [Mpc] :: 31.527 [Mpc]
Effective resolution: 253^2
Pixel size: 124.613 [kpc]
Simulation min.: 275.862 [pc]  (smallest :hsml)
SPH kernel: cubic  (the run records none, so Mera uses cubic)
Smoothing length h (adaptive, one per particle, at least one pixel):
    the run's own :hsml, halved (GADGET's h is the full kernel support)  [100 % below one pixel]
```

```
(253, 253)
```

```julia
fig = Figure(size=(430, 400))
ax  = Axis(fig[1,1]; title="GADGET gas, column density", aspect=DataAspect())
hidedecorations!(ax)
hm = heatmap!(ax, log10.(proj.maps[:sd] .+ 1e-12); colormap=:magma)
Colorbar(fig[1,2], hm, label="log₁₀ Σ [M⊙/pc²]")
fig
```

![](44_gadget_First_Inspection_files/44_gadget_First_Inspection_26_1.png)

## Where to go next

The data model changed, the calls did not. `getparticles` instead of `gethydro`, positions
instead of grid addresses, and everything after that is the same: `getvar`, `projection`,
`msum`, sub-regions, profiles and movies.

For weighting choices when projecting particle data, and the difference between `:mass`, `:sph`
and `:voronoi`, see the GADGET and AREPO reader pages.
