# Reading Athena++ data (experimental)

Mera's analysis layer is **code-blind**: it works on a generic uniform/AMR cell list, not on
RAMSES file formats. This page adds a **frontend for the [Athena++ code](https://www.athena-astro.app)**
that reads an Athena++ HDF5 snapshot (`.athdf`) into the same Mera structs, so [`getvar`](@ref),
[`projection`](@ref), [`subregion`](@ref), [`filterdata`](@ref), [`pdf`](@ref), [`clumpfind`](@ref)
and the rest run on Athena++ data unchanged.

!!! note "Scope"
    3-D Cartesian, hydro and cell-centred MHD fields. **AMR is supported**, each Athena++
    MeshBlock carries a level and a logical location, which map onto Mera's `level`/`cx,cy,cz`
    convention. The domain may have any shape, its cells must be cubes of one size per level.
    Athena++ data are in **code units**; supply the run's CGS units for physical conversions (see
    below).

## Usage

The normal [`getinfo`](@ref) / [`gethydro`](@ref) entry points **auto-detect** Athena++ from the
`.athdf` file, nothing special to call:

```julia
using Mera
info = getinfo(5, "/path/to/athena/run")     # finds run/*.00005.athdf, simcode = "Athena++"
gas  = gethydro(info)                         # a HydroDataType in Mera's cell convention

# now the whole analysis layer works unchanged, here in code units:
projection(gas, :sd)
filterdata(gas, Above(:rho, 2.0))
clumpfind(gas, ThresholdFoF(:rho; threshold=2.0, linking_length=0.05); pos_unit=:standard, mass_unit=:standard)
```

Lengths and masses in [`clumpfind`](@ref) are in kpc and M⊙ by default, so a run without units needs
`:standard`, the code units, for both. With the units of the run (see [Units](#Units)) all calls work
as for RAMSES, for example `projection(gas, :sd, :Msol_pc2)`.

You can also call the frontend explicitly with [`getinfo_athena`](@ref) / [`gethydro_athena`](@ref)
(e.g. to pass a direct `.athdf` path).

### Loading a spatial sub-region

`gethydro` honours the RAMSES **spatial-window** arguments `xrange`/`yrange`/`zrange` (with
`center` and `range_unit`), so you load only the part of the box you need:

```julia
# central 10 % box, fractions of the box relative to its centre
gas = gethydro(info; xrange=[-0.05, 0.05], yrange=[-0.05, 0.05], zrange=[-0.05, 0.05],
               center=[:bc], range_unit=:standard)
# or a physical window once units are set (see "Units" below)
gas = gethydro(info; xrange=[-200, 200], center=[:bc], range_unit=:pc)
```

This is the leaf-cell analogue of the window in Athena++'s **own** reader and in yt, the upstream
tools whose behaviour Mera's selection mirrors. See [Reference readers](#Reference-readers) below.
Because Mera keeps the **leaf cells** (each point covered by exactly one cell at its finest level),
a spatial window is an *exact, hole-free* filter; the returned object records it in `gas.ranges`.
Resolution/level is chosen later at analysis time (`projection(…, pxsize=…)`), not at load, a level
cap would leave gaps, since no coarse data sits under a leaf.

The window also **prunes I/O**: only the MeshBlocks whose bounding box intersects the box are read
from the `.athdf` file (the cells are then exactly clipped), so a sub-region touches only the
blocks it overlaps. Loading the central 10 % of the AM06 sample reads 1554 of its 3424 MeshBlocks; a
smaller window reads proportionally fewer, so a sub-region costs a fraction of the full snapshot in
both time and memory. A full-box load keeps the fast single-read-per-dataset path.

!!! note "What is available per data type"
    Data is loaded per type, exactly as for RAMSES, but only what the code wrote exists: an
    Athena++ snapshot is **hydro + cell-centred MHD only** (no gravity/particles), so you call
    [`gethydro`](@ref) and there is nothing for `getgravity`/`getparticles` to read.

## Worked example: the yt AM06 sample

A good way to see the frontend on real data is the **AM06** snapshot from the
[yt sample-data collection](https://yt-project.org/data/), the sloshing gas of a galaxy cluster in a
Cartesian **AMR MHD** run (`128³` root grid + 4 refinement levels, 3424 MeshBlocks of `16³` = 14,024,704 cells, with both a
`prim` and a `B` dataset). `getinfo` auto-detects it from the `.athdf` file and prints the overview:

```julia
julia> info = getinfo(400, "/data/athena_AM06/AM06");

Code: Athena++
output: 400  time: 4000.0 [code units]
root grid: 128×128×128 (level 7), MaxLevel 4 ⇒ levels 7:11, boxlen = 4000.0
MeshBlocks: 3424   variables: (rho, p, vx, vy, vz, bx, by, bz)
-------------------------------------------------------
```

The AMR hierarchy lands in `levelmin:levelmax = 7:11`, and the MHD fields appear as
`:bx,:by,:bz` alongside `:rho,:p,:vx,:vy,:vz`. Loading and projecting is then the ordinary
Mera workflow, here the log column density along each axis:

```julia
gas = gethydro(info)                              # 14,024,704 cells, in Mera's cell convention
projection(gas, :sd, pxsize=[10., :standard], center=[:bc], direction=:z)     # 400 pixels across the box of 4000
```

![Log column density of the Athena++ AM06 snapshot, projected along x, y and z with Mera's projection engine, the AMR MHD data load into the standard structs, so the off-axis projection runs unchanged.](assets/athena/am06_projection.webp)

### MHD analysis

Because the `B`-dataset is read into `:bx,:by,:bz`, the full magnetic [`getvar`](@ref) set
(`:bmag`, `:pmag`, `:beta`, `:v_alfven`, `:mach_alfven`/`:mach_fast`/`:mach_slow`) and vector
projections work on Athena++ data too.

**Magnetic-field streamlines** over the column density come from a vector projection of the
in-plane field. Note this is the **mass-weighted** field, so the streamlines trace field
*morphology*, not a flux-rigorous line integral (a small box-car smoother tidies the tangled
field into clean lines):

![Athena++ AM06 column density with magnetic-field streamlines overlaid, the mass-weighted in-plane B-field traced over the cluster gas.](assets/athena/am06_bstream.webp)

A **density–|B| phase diagram** is just `getvar` on the loaded cells plus a mass-weighted 2-D
histogram, and it recovers the expected flux-freezing scaling (|B| ∝ ρ^~2/3) across ~6 decades in
density, a real physics result extracted entirely through Mera's code-blind analysis layer:

![Athena++ AM06 density–|B| phase diagram (mass-weighted), the magnetic field follows the flux-freezing scaling B ∝ ρ^~2/3 over six decades in density.](assets/athena/am06_phase.webp)

### AMR refinement map

The cell `:level` is a projectable quantity, so a **volume-weighted mean level along the line of
sight** maps where the grid refines, for AM06 it draws the nested MeshBlock hierarchy as
concentric squares tightening onto the dense core (levels 7 → 11):

![Athena++ AM06 AMR refinement level, the nested MeshBlock hierarchy shows as concentric squares of increasing level toward the dense core.](assets/athena/am06_levels.webp)

All figures on this page are regenerated from the fixture by `docs/make_reader_figures.jl`.

## Units

Athena++ writes data in code units and does not store CGS scale factors, so by default the run is
treated as dimensionless (`unit_* = 1`). Pass the run's CGS `unit_length` / `unit_density` /
`unit_velocity` for a dimensional run and every `getvar`/`projection` unit conversion becomes
physical:

```julia
# the AM06 sample counts in kpc, solar masses and Myr
kpc, Msun, Myr = 3.0857e21, 1.9884e33, 3.1558e13                # cm, g, s
info = getinfo(400, "/data/athena_AM06/AM06"; unit_length=kpc, unit_density=Msun/kpc^3, unit_velocity=kpc/Myr)
getvar(gethydro(info), :bmag, :muG)           # the field strength in microgauss
```

Without these keywords `getinfo` says that the data stay in code units. The adiabatic index comes
from `gamma` in the `<hydro>` block of the run's `athinput` file, when it sits beside the output, or
from the keyword `gamma=`; otherwise Mera assumes 5/3 and says so. See [Differences between Codes](differences_between_codes.md).

## Variable names

Athena++ `VariableNames` are mapped to Mera's canonical symbols: `rho→:rho`, `press→:p`,
`vel1/2/3→:vx/:vy/:vz`, `Bcc1/2/3→:bx/:by/:bz`. A file of conserved variables (`variable = cons` in
the input file) holds `dens`, `mom1/2/3` and `Etot`: Mera divides the momentum densities by the
density and computes the pressure, p = (γ-1)(E - ½ρv² - ½B²), so `:vx`, `:vy`, `:vz` and `:p` are
there as in a file of primitive variables. Unmapped names pass through as-is.

## Which file, which domain

A run writes one file per `<output>` block of its input file, `blast.out1.00005.athdf`,
`blast.out2.00005.athdf`, …, with different variables. In a folder, `getinfo(5, path)` takes the first
file with the number 5 and names the others; give the path of the file itself to read another one.

A root grid that is not a cube of 64, 128, … cells per side sits in the smallest such cube that holds
it, from its lower corner on, as for [FLASH](flash_reader.md) and [AMReX](amrex_reader.md). The rest of
the box holds no cells; `getinfo` prints which part is filled. Positions are measured from the lower
corner of the domain.

Files that Mera cannot place on this grid are refused with the reason: a stretched grid, cells that are
not cubes, polar and spherical coordinates, 2-D runs, and files with ghost zones (`ghost_zones = true`),
with a slice or with a sum along an axis.

## How it maps onto Mera's grid

The one thing that must be exactly right is the cell-coordinate encoding. A MeshBlock at Athena
level `L` with logical location `(l1,l2,l3)` and block size `(nx1,nx2,nx3)` contributes cells with

```
level = level of the root grid + L      # log2(RootGridSize) for a cube of 64, 128, … cells per side
cx    = l1·nx1 + a                      # a = 1…nx1, 1-based index on the level-L cell lattice
```

(and likewise `cy`, `cz`), the same 1-based level-lattice indexing the RAMSES/PLUTO readers use,
so off-axis projections, profiles, subregions and movies are all correct. This contract is
verified data-free in `test/57_athena_reader_tests.jl`, which synthesises tiny `.athdf` files and
checks that a value written at a known cell reads back at the right `(:level,:cx,:cy,:cz)`. The file
also holds the edges of every MeshBlock, and Mera checks at every load that they are where the rule
above puts them.

## Reference readers

This frontend is built to agree with Athena++'s **own** tooling and the wider community readers,
which are the *origin* of the `.athdf` format and its selection semantics. The test suite pins
Mera's side of that agreement by writing `.athdf` files in the documented schema and reading them
back, so a misread dataset or a shifted block index fails the suite:

- **`athena_read.py`**, the official reader shipped with Athena++ (`athena/vis/python/athena_read.py`),
  whose `athdf()` function reads a snapshot and supports a spatial window (`x1_min`/`x1_max`/…) and a
  level argument. Mera's load-time `xrange`/`yrange`/`zrange` is the leaf-cell analogue of that
  window. See the [Athena++ wiki](https://github.com/PrincetonUniversity/athena/wiki).
- **[yt](https://yt-project.org)**: its `athena_pp` frontend reads `.athdf` lazily through *data
  objects* (`ds.box`, `ds.sphere`, `ds.r[...]`), touching only the MeshBlocks a region intersects.
  Mera's spatial selection mirrors that region-selector behaviour on the leaf-cell list. The AM06
  sample used above comes from the [yt sample-data collection](https://yt-project.org/data/).

Athena++ data are dimensionless (code units) and carry no CGS factors, exactly as both readers
above assume, supply the run's units explicitly (see [Units](#Units)).

## See also

- [Multi-code support](multicode.md), the code-blind architecture and the sibling readers.
- [`getvar`](@ref), [`projection`](@ref), [`subregion`](@ref), [`filterdata`](@ref), [`clumpfind`](@ref), the analysis that runs on Athena++ data.

## Function Reference

The Athena++ entry points, reached automatically through the generic
`getinfo` and `gethydro` once the output has been recognised.

```@docs
getinfo_athena
gethydro_athena
```
