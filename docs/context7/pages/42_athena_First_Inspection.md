
# Athena++: First Inspection

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `42_athena_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/42_athena_First_Inspection.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

Athena++ writes `.athdf` HDF5 files, with the domain split into MeshBlocks that can be refined
independently. This page opens one, looks at the refinement, and makes a map.

The run is **AM06**: the hot, magnetised gas of a galaxy cluster, sloshing back and forth in the
cluster's gravity. With five refinement levels and about 22 million cells it is also a fair test of
whether the machinery holds up on something real.

!!! note "You can download this snapshot"
    It is the `AM06` sample from the yt project:

    ```bash
    curl -O https://yt-project.org/data/AM06.tar.gz
    tar xzf AM06.tar.gz
    ```

## 1. One call to see everything

```julia
using Mera, CairoMakie

path = joinpath(get(ENV, "MERA_EXAMPLES", "/path/to/simulations"), "ATHENA/athena_AM06/AM06")

# Athena++ stores neither its units nor the gas composition in the output.
# This run counts in kpc, solar masses and Myr; the hot gas is fully ionised.
kpc, Msun, Myr = 3.0857e21, 1.9884e33, 3.1558e13                # cm, g, s
units = (unit_length = kpc, unit_density = Msun / kpc^3, unit_velocity = kpc / Myr)

ql = quicklook(500; path, units..., X_frac=0.76, mu=0.59);
```

```julia
quicklookplot(ql)
```

Unlike the two previous pages, the density-temperature diagram here has real structure. This run
has a genuine spread of temperatures, so the plane fills instead of collapsing to a line.

!!! note "Where the units come from"
    Athena++ keeps its unit constants in the problem setup, not in the output, so Mera cannot read
    them. Without the three keywords it treats one code unit as one CGS unit, and says so. The units
    of this sample are the ones [yt](https://yt-project.org) uses in its own tests of it. The result
    confirms them: a box of 4 Mpc filled with gas of some 10⁷ to 10⁸ K is a galaxy cluster.

## 2. The details: `getinfo`

```julia
info = getinfo(500, path; units...);
setcomposition!(info; X_frac=0.76, mu=0.59);
```

```julia
info.simcode, info.levelmin, info.levelmax, info.variable_list
```

Eight variables, including a magnetic field, and **five** refinement levels.

## 3. What else could be loaded?

```julia
capabilities(info)
```

## 4. Load the gas

About 22 million cells. On a laptop this takes some tens of seconds and a few GB; Mera reads the
MeshBlocks and keeps only leaf cells.

```julia
gas = gethydro(info);
```

## 5. The refinement

`amroverview` is the quickest way to see how the grid is built.

```julia
amroverview(gas)
```

Each level halves the cell size, and the cell count grows with it: most of the data sits at the
finest level. Coarse cells that were refined away are not in the table at all, because Mera keeps
**leaf cells only**, every point covered exactly once.

```julia
gas.data
```

## 6. Magnetic quantities

The file stores the field components. Everything built on them is derived when you ask.

```julia
extrema(getvar(gas, :bmag, :muG))   # field strength in microgauss
```

```julia
extrema(getvar(gas, :beta))         # plasma beta, thermal over magnetic pressure
```

β runs from about 3 to more than 10⁸. The gas pressure is larger than the magnetic pressure
everywhere, as is usual in a galaxy cluster. In some places the field comes close to it, in others it
does not matter at all. That range is the reason to look at β rather than at |B| alone.

## 7. A projection

Column density along z, with pixels of 16 kpc.

```julia
proj = projection(gas, :sd, :Msol_pc2, direction=:z, pxsize=[16, :kpc]);
size(proj.maps[:sd])
```

```julia
fig = Figure(size=(430, 400))
ax  = Axis(fig[1,1]; title="Athena++ AM06, column density", aspect=DataAspect())
hidedecorations!(ax)
hm = heatmap!(ax, log10.(proj.maps[:sd]); colormap=:turbo)
Colorbar(fig[1,2], hm, label="log₁₀ Σ [M⊙/pc²]")
fig
```

## Where to go next

The same calls as on every other code, on five refinement levels and 22 million cells, with
magnetic quantities derived rather than stored.

From here every tutorial on this site applies unchanged.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/42_athena_First_Inspection
