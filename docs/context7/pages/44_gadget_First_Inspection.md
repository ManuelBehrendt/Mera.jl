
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

A census of the whole snapshot in one call, before loading anything yourself:

```julia
ql = quicklook(200; path=path);
```

```julia
quicklookplot(ql)
```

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

```julia
info.boxlen * info.scale.Mpc                          # physical box size
```

## 2. There is no `gethydro` here

Ask what this code offers, rather than assuming:

```julia
capabilities(info)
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

```julia
gas.data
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

Family 0 is gas, 1 dark matter, 4 stars and 5 black holes. Family 2 here is the low-resolution
dark matter of this cosmological zoom: each of its particles weighs 550 times one of family 1. In
an isolated GADGET-2 galaxy the same number means disk stars, so Mera decides by whether the run
is cosmological, and counts families 1 to 3 as dark matter here.

## 4. Physical quantities

```julia
msum(gas, :Msol)                    # gas mass
```

```julia
extrema(getvar(gas, :rho, :nH))     # hydrogen number density, cm^-3
```

From 10⁻⁷ to about 10³ per cubic centimetre: void gas at one end, star-forming gas at the other,
which is the range a cosmological box should span.

```julia
stars = getparticles(info; families=[4]);
msum(stars, :Msol)
```

## 5. A projection

The same call as on every grid code. For particles Mera deposits each one, and because the gas
carries `:volume` it can be smeared over its own size rather than dropped on a single pixel.

```julia
proj = projection(gas, :sd, :Msol_pc2, direction=:z, pxsize=[0.125, :Mpc]);
size(proj.maps[:sd])
```

```julia
fig = Figure(size=(430, 400))
ax  = Axis(fig[1,1]; title="GADGET gas, column density", aspect=DataAspect())
hidedecorations!(ax)
hm = heatmap!(ax, log10.(proj.maps[:sd] .+ 1e-12); colormap=:magma)
Colorbar(fig[1,2], hm, label="log₁₀ Σ [M⊙/pc²]")
fig
```

## Where to go next

The data model changed, the calls did not. `getparticles` instead of `gethydro`, positions
instead of grid addresses, and everything after that is the same: `getvar`, `projection`,
`msum`, sub-regions, profiles and movies.

For weighting choices when projecting particle data, and the difference between `:mass`, `:sph`
and `:voronoi`, see the GADGET and AREPO reader pages.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/44_gadget_First_Inspection
