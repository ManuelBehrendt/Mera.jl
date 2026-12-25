
# PLUTO: First Inspection

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `40_pluto_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/40_pluto_First_Inspection.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

This page opens a PLUTO snapshot and looks at what is inside it. It is the shortest path
from a file on disk to a picture, and it is the same path you would take with any other
code Mera reads.

The run is a 3-D Sedov blast: a point explosion in a uniform box, 64³ cells.

!!! note "About this run"
    This snapshot was produced locally, so you cannot download this exact one. Everything
    below works the same on your own PLUTO output: change the path and the output number.
    A public PLUTO-AMR snapshot is used on the Chombo page.

## 1. One call to see everything

`quicklook` is the fastest way to find out what an unfamiliar snapshot holds. It reads the
gas, makes projections along all three axes and a phase diagram, and prints a summary.

```julia
using Mera, CairoMakie

path = joinpath(get(ENV, "MERA_EXAMPLES", "/path/to/simulations"), "PLUTO/pluto_sedov3d")

# PLUTO stores neither its unit constants nor its gas composition in the output.
# The units come from this run's log; the composition is PLUTO's default, fully ionised.
UL, UD, UV = 1.496e13, 1.673e-24, 1e5   # cm, g/cm^3, cm/s  (1 AU, 1 proton/cm^3, 1 km/s)

ql = quicklook(5; path=path, unit_length=UL, unit_density=UD, unit_velocity=UV,
                  X_frac=0.711, mu=0.614);
```

`quicklook` prints the summary and keeps the maps it made. It does not draw them,
so that Mera needs no plotting package to run. Pass the result to `quicklookplot`
when you want the picture:

```julia
quicklookplot(ql)
```

Three column-density maps, one along each axis, and a density-temperature diagram.

The phase diagram is a thin curve rather than a cloud, and that is the run telling you what
physics it contains. This blast is adiabatic: no cooling, no heating, no chemistry. Every cell
started from the same uniform gas, so its temperature is fixed by the shock strength it met, and
density and temperature end up almost one-to-one. A simulation with cooling and heating pulling
against each other fills the plane instead.

The header names the code it found: `output 5 (PLUTO)`. You never told it the format.

**Why the three constants.** PLUTO writes its unit constants into the run's compiled
`definitions.h`, not into the output, so Mera cannot read them. Without them it treats one
code unit as one CGS unit and every physical number is meaningless. This run's `run.log`
records them, so we pass them in and the box, the masses and the densities are real.

## 2. The details: `getinfo`

`getinfo` reads the small metadata files, not the data. It is fast, and it is how you decide
what to load.

```julia
info = getinfo(5, path; unit_length=UL, unit_density=UD, unit_velocity=UV);
setcomposition!(info; X_frac=0.711, mu=0.614);
```

Everything you need first: which code wrote it, the snapshot time, the grid, and the
variables the file contains. The answer is kept in `info.simcode`.

```julia
info.simcode, info.levelmin, info.levelmax, info.boxlen, info.variable_list
```

This run is a **uniform grid**: `levelmin == levelmax`, so there is one resolution
everywhere. An AMR snapshot shows a range here instead.

## 3. What else could be loaded?

A snapshot does not always hold every kind of data. Ask, rather than guess.

```julia
capabilities(info)                  # what this code can provide
```

```julia
supports(info, :gravity)            # ... and what it cannot
```

PLUTO can carry particles as well as gas, so both are listed. This particular run is gas
only, so the rest of the page uses `gethydro`. Asking for something a code does not support
fails with a message naming what it does have, instead of returning something wrong.

## 4. Load the gas

The same call you would use on a RAMSES snapshot.

```julia
gas = gethydro(info);
```

## 5. What the data looks like

Mera keeps the cells as one table, one row per cell.

```julia
gas.data
```

The first columns are the cell's address on the grid, `cx`, `cy`, `cz`, counted from 1.
The rest are the variables the file stored. A cell's position is worked out from its address
rather than stored, which is what keeps an AMR table small.

There is no `level` column here because the grid is uniform, so the level is the same for
every cell and there is nothing to store.

Ask for any of it by name:

```julia
getvar(gas, :rho) |> extrema        # code units
```

```julia
getvar(gas, :cellsize)[1]           # how big one cell is
```

## 6. Quantities the file does not contain

Temperature is not stored in this snapshot. Mera derives it from pressure and density, and the
same holds for sound speed, angular momentum and many more. `list_fields(:hydro)` lists them.

Temperature needs one number no simulation format records: the gas composition. Mera starts from
the RAMSES convention, a hydrogen mass fraction of 0.76 with μ = 1/X = 1.32. PLUTO without a
chemistry module treats the gas as **fully ionised** instead, so say so:

```julia
extrema(getvar(gas, :T, :K))        # Kelvin, using the composition set above
```

That is about half what the default assumption would have given, which is the size of the error
you inherit by not saying anything.

If you would rather not commit to a composition, ask for `:K_mu`, which is Kelvin **per unit μ**,
and multiply by whatever your run implies:

```julia
extrema(getvar(gas, :T, :K_mu))
```

```julia
msum(gas)                           # total gas mass
```

## 7. A projection

Column density along z. Nothing here is PLUTO-specific: this is the same `projection` call
used throughout the RAMSES tutorials.

```julia
proj = projection(gas, :sd, direction=:z);
size(proj.maps[:sd])
```

```julia
fig = Figure(size=(430, 400))
ax  = Axis(fig[1,1]; title="PLUTO Sedov blast, column density", aspect=DataAspect())
hidedecorations!(ax)
hm = heatmap!(ax, log10.(proj.maps[:sd]'); colormap=:inferno)
Colorbar(fig[1,2], hm, label="log₁₀ Σ [code units]")
fig
```

## Where to go next

That is the whole first look: `quicklook` for a census, `getinfo` to see what is there,
`gethydro` to load it, `getvar` for anything derived, `projection` for a map.

From here **every tutorial on this site applies unchanged**, because the analysis works on
the table, not on the simulation code that wrote it. Sub-regions, profiles, phase diagrams,
movies and off-axis projections all behave the same way.

- PLUTO reader: what this format stores and what it does not
- Other Simulation Codes: the same for every other code Mera reads


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/40_pluto_First_Inspection
