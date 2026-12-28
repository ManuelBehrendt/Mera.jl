
# AREPO: First Inspection

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `45_arepo_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/45_arepo_First_Inspection.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

AREPO uses a **moving mesh**: the gas lives in Voronoi cells that move with the flow, so there is
no fixed grid and no refinement level. Each cell is a point that knows how much space it occupies.

The run is a cluster merger, about 13 million gas cells in a 40 Mpc box.

!!! note "You can download this snapshot"
    It is the `ArepoBullet` sample from the yt project:

    ```bash
    curl -O https://yt-project.org/data/ArepoBullet.tar.gz
    tar xzf ArepoBullet.tar.gz
    ```

## 1. What is in the file?

```julia
using Mera, CairoMakie

path = joinpath(get(ENV, "MERA_EXAMPLES", "/path/to/simulations"), "AREPO/ArepoBullet/ArepoBullet")
info = getinfo(150, path);
```

A census of the whole snapshot in one call, before loading anything yourself:

```julia
ql = quicklook(150; path=path);
```

```julia
quicklookplot(ql)
```

The reader says it plainly: gas is `PartType0`, so it loads with `getparticles`, not `gethydro`.
This snapshot does record its units, so no fallback is needed. It does not record a gas
composition, so `:nH` uses the RAMSES convention, which the load message states.

```julia
capabilities(info)
```

```julia
info.boxlen * info.scale.Mpc        # box size
```

## 2. Load the gas

```julia
gas = getparticles(info; families=[0]);
```

```julia
gas.data
```

Like GADGET, there is no `level`, `cx`, `cy`, `cz`: positions are ordinary numbers. Unlike
GADGET, these are not particles in the usual sense. Each row is a **cell**, and `:volume` is the
space it fills, derived as mass over density.

## 3. How much the cells vary

This is the thing to understand about a moving mesh. On an AMR grid, cell sizes change by factors
of two between levels. Here they vary continuously, and by a lot:

```julia
vol = getvar(gas, :volume);
extrema(vol)
```

```julia
(maximum(vol) / minimum(vol))^(1/3)    # ratio of the largest to smallest cell, by length
```

A factor of several hundred in linear size, with no levels anywhere. That is why Mera stores
these as points carrying a volume rather than trying to fit them onto a grid: there is no grid
to fit them to.

## 4. Physical quantities

Everything downstream works as on any other code.

```julia
msum(gas, :Msol)                    # gas mass
```

```julia
extrema(getvar(gas, :rho, :nH))     # cm^-3
```

Low densities across the board, which is right for the hot gas filling a cluster.

## 5. Temperature needs a composition

Temperature comes from the internal energy, and that needs the mean molecular weight. This
snapshot records no electron abundance, so Mera falls back to the RAMSES convention. For hot
cluster gas that is wrong by about a factor of two: the gas is fully ionised, so μ ≈ 0.6.

Say so, and it applies to the object you already loaded:

```julia
extrema(getvar(gas, :T, :K))        # default composition
```

```julia
setcomposition!(gas; mu=0.6)        # fully ionised
extrema(getvar(gas, :T, :K))
```

Around 2.5×10⁸ K at the peak, which is the shock-heated gas in a cluster merger.

When a snapshot *does* carry an electron abundance, as IllustrisTNG data does, Mera uses it
per cell instead and there is nothing to set.

`:nH` is a separate question and needs no change here: it uses the hydrogen **mass fraction**,
and 0.76 is the primordial value AREPO assumes.

## 6. Projection: why the weighting matters here

A grid code projects a cell over the area it covers. A moving-mesh cell has no fixed footprint, so
Mera has to **deposit** it, and you choose how. The choice is visible, not cosmetic:

```julia
for w in (:mass, :sph, :voronoi)
    pr = projection(gas, :sd, :Msol_pc2; direction=:z, pxsize=[0.2, :Mpc], weighting=w,
                    verbose=false, show_progress=false)
    m  = pr.maps[:sd]
    println(rpad(string(w), 9), "  filled pixels: ",
            round(100*count(>(0), m)/length(m), digits=1), "%")
end
```

- **`:mass`** drops each cell on one pixel. Fast and mass-conserving, but it leaves two thirds of
  the frame empty, because there are fewer cells than pixels in the sparse outskirts.
- **`:sph`** smears each cell over a kernel sized from its own volume. Smooth, mass-conserving,
  and the usual way moving-mesh data is rendered.
- **`:voronoi`** samples each line of sight through the nearest cell. Sharp and genuinely
  cell-respecting, and the slowest. Intensive maps such as temperature are exact this way, but
  surface density is approximate, so use `:sph` when column mass has to be conserved.

This is the one place where a grid code and a moving-mesh code genuinely differ, rather than
differing only in how the data is stored.

The map below uses `:sph`. Surface density has to conserve mass, and that is what `:sph` is for.
`:voronoi` is the sharper option, but its own documentation says surface density is only
approximate with it, so it belongs on intensive quantities such as temperature instead.

```julia
using Statistics

proj = projection(gas, :sd, :Msol_pc2; direction=:z, pxsize=[0.08, :Mpc], weighting=:sph);
L = log10.(proj.maps[:sd]);
lo, hi = quantile(vec(L), 0.90), quantile(vec(L), 0.999)

fig = Figure(size=(660, 610))
ax  = Axis(fig[1,1]; title="AREPO cluster merger, column density", aspect=DataAspect())
hidedecorations!(ax)
hm = heatmap!(ax, L; colormap=:magma, colorrange=(lo, hi))
Colorbar(fig[1,2], hm, label="log₁₀ Σ [M⊙/pc²]")
fig
```

## Where to go next

A moving mesh reaches Mera as positions plus a volume, and from there the analysis is the same as
everywhere else. The one decision that is genuinely yours is the deposition when projecting.

The AREPO reader page covers the rest: SUBFIND catalogues, cosmological runs, IllustrisTNG data,
and `covering_grid` for resampling moving-mesh gas onto a regular grid.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/45_arepo_First_Inspection
