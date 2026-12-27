# Reading FLASH data (experimental)

Mera's analysis layer is **code-blind**: it works on a generic uniform/AMR cell list, not on
RAMSES file formats. This page adds a **frontend for the [FLASH code](https://flash.rochester.edu)**
that reads a FLASH HDF5 plot/checkpoint file into the same Mera structs, so [`getvar`](@ref),
[`projection`](@ref), [`subregion`](@ref), [`filterdata`](@ref), [`pdf`](@ref), [`clumpfind`](@ref)
and the rest run on FLASH data unchanged.

!!! note "Scope"
    3-D Cartesian, hydro and cell-centred MHD fields. FLASH uses **PARAMESH block-structured AMR**:
    a fixed `nxb×nyb×nzb` cell block per tree node, with a per-block refinement level, a physical
    bounding box, and a *node type*, only **leaf** blocks (`node type == 1`) carry real data and
    are loaded. Runs on a **uniform grid**, with one block per process, are read as well. The domain
    may have any shape, its cells must be cubes. FLASH data are usually **CGS**; the defaults treat
    code units as CGS (see [Units](#Units)).

## Usage

The normal [`getinfo`](@ref) / [`gethydro`](@ref) entry points **auto-detect** FLASH from the HDF5
file, which is typically extensionless, named `…_hdf5_plt_cnt_NNNN` (plot) or `…_hdf5_chk_NNNN`
(checkpoint):

```julia
using Mera
info = getinfo(150, "/path/to/flash/run")    # finds run/*_hdf5_plt_cnt_0150, simcode = "FLASH"
gas  = gethydro(info)                          # a HydroDataType in Mera's cell convention (leaf cells)

# the whole analysis layer works unchanged:
projection(gas, :sd, :Msol_pc2)
filterdata(gas, Above(:rho, 1e-26))
```

You can also call the frontend explicitly with [`getinfo_flash`](@ref) / [`gethydro_flash`](@ref).

**Which file.** FLASH counts its plot files, its checkpoints and its forced outputs
(`…_forced_hdf5_…`) each on their own, so number 3 of one kind is another time than number 3 of the
next. In a folder, the number means a plot file. Checkpoints are used where there are no plot files,
forced outputs where there is nothing else. Give the path of a file to read any other, for example a
checkpoint, which holds all variables in double precision:

```julia
info = getinfo(3, "/path/to/flash/run/sedov_hdf5_chk_0003")
```

### Loading a spatial sub-region

`gethydro` honours the RAMSES **spatial-window** arguments `xrange`/`yrange`/`zrange` (with
`center`/`range_unit`), reading **only the leaf blocks that intersect the box** (per-block HDF5
hyperslabs), the same yt-style I/O pruning the Athena++/Chombo readers use:

```julia
gas = gethydro(info; xrange=[-0.1, 0.1], yrange=[-0.1, 0.1], zrange=[-0.1, 0.1],
               center=[:bc], range_unit=:standard)     # central 20 % box
```

Because Mera keeps the leaf cells, the window is an exact, hole-free filter; the returned object
records it in `gas.ranges`. Resolution/level is an analysis-time choice (`projection(…, pxsize=…)`).

!!! note "What is available per data type"
    Data is loaded per type, exactly as for RAMSES, a FLASH plot file is **hydro + cell-centred
    MHD only** here, so you call [`gethydro`](@ref); gravity/particles are not read in v1.

## Worked example: the yt GasSloshing sample

A good test on real data is the **GasSloshing** snapshot from the
[yt sample-data collection](https://yt-project.org/data/), a 3-D galaxy-cluster gas-sloshing run
(`16³` root grid, PARAMESH levels 4–7, 16³-cell blocks, CGS units). `getinfo` auto-detects it and
prints the overview:

```julia
julia> info = getinfo(150, "/data/flash_gassloshing/GasSloshing");

Code: FLASH
output: 150  time: 1.1835e17 [code units]
root grid: 16×16×16 (level 4), FLASH lrefine 4:7 ⇒ levels 7:10, boxlen = 7.40544e24
positions are measured from the lower corner of the domain, which is at (-3.70272e24, -3.70272e24, -3.70272e24) in the run's own coordinates
blocks: 2169 (16×16×16 cells each)   variables: (rho, temp, p, gpot, divb, vx, vy, vz, bx, by, bz, magp)
-------------------------------------------------------
```

The PARAMESH hierarchy maps to `levelmin:levelmax = 7:10`; analysis is then the ordinary Mera
workflow. GasSloshing's defining feature is its **sloshing cold front**, a spiral of cool, dense
gas in the cluster core. A full line-of-sight projection washes it out, but restricting the
integration to a **thin slab** (a slice) exposes it:

```julia
gas = gethydro(info)                              # ~7.8M leaf cells, in Mera's cell convention
# thin slab along the line of sight ⇒ a temperature slice through the cluster
projection(gas, :temp, pxsize=[5., :kpc], center=[:bc], direction=:z, zrange=[-0.03, 0.03], range_unit=:standard)
```

![Temperature slices of the FLASH GasSloshing cluster along x, y and z, the spiral sloshing cold front (cool gas, blue) winding through the hot atmosphere; Mera's projection/slicing runs unchanged on FLASH data.](assets/flash/gassloshing_coldfront.webp)

## Units

FLASH writes data in **CGS** by default and does not store separate scale factors, so the defaults
(`unit_* = 1`) treat code units as CGS, `getvar`/`projection` conversions to `:kpc`/`:Msol`/… are
then already physical. For a run in scaled units, pass the CGS `unit_length`/`unit_density`/
`unit_velocity` (same convention as [`getinfo_athena`](@ref)):

```julia
info = getinfo_flash(150, "/path/to/run"; unit_length=3.086e21, unit_density=1.67e-24, unit_velocity=1e5)
```

**The magnetic field** depends on the runtime parameter `UnitSystem`. With `"none"`, FLASH's default, the
energy density is B²/2 of the stored field, as Mera has it for every code. With `"CGS"` the file holds the
field in Gauss, with `"SI"` in Tesla. Mera reads the parameter and converts, so `getvar(gas, :bmag, :muG)`
is right in all three cases. FLASH's own magnetic pressure `:magp` keeps the value in the file.

**Cosmological runs** (`useCosmology`) store comoving quantities: x = r/a, dx/dt, a³ρ, a·p and T/a². Mera
puts the scale factor of the snapshot into the units, so `getvar` gives proper values, and fills
[`redshift`](@ref) and [`cosmology`](@ref). This part follows FLASH's user guide and yt; it was tested on
files written for the test suite, not on a real run.

## Variable names

FLASH `unknown names` are mapped to Mera's canonical symbols: `dens→:rho`, `pres→:p`,
`velx/y/z→:vx/:vy/:vz`, `magx/y/z→:bx/:by/:bz` (and `temp`, `gpot`, `ener→:Etot`, `eint`). Unmapped
names (e.g. `divb`, `magp`, or species such as `h2` and `co`) pass through as-is. In FLASH `:Etot` and
`:eint` are energies per mass, not densities.

## How it maps onto Mera's grid

FLASH refinement level `L` is 1-based (level 1 = the `nblockx·nxb`-per-axis root grid). A leaf block
at level `L` contributes cells with

```
base  = smallest b with 2^b ≥ the root cells on every axis
level = base + (L − 1)
cx    = round((block_xlo − xmin) / dx) + a     # a = 1…nxb, 1-based on the level-L cell lattice
```

(and likewise `cy`, `cz`, with `dx = boxlen / 2^level`). The size of the root cells follows from the edges
of the blocks in the file, so it is right for a uniform grid too, where FLASH ignores `nblockx`. This is
the same 1-based level-lattice indexing the RAMSES/PLUTO/Athena++ readers use. `boxlen = 2^base · Δx₀`
with `Δx₀` the root cell size.

**A brick-shaped domain** (SILCC runs 0.5 × 0.5 × 10 kpc) works the same way. The root cells must be
cubes; the brick then sits in the smallest cube of Mera's lattice that holds it, from its lower
corner, and the rest of that cube holds no cells. `getinfo` says so and prints the part of the box
the data fill. A full-box projection frames the whole cube, so give `xrange`/`yrange`/`zrange` to
frame the brick. Coordinates are measured from the domain's lower corner (`xmin`, `ymin`, `zmin`). The mapping is verified two ways: a data-free contract test
(`test/58_flash_reader_tests.jl`) checks a value written at a known cell reads back at the right
`(:level,:cx,:cy,:cz)`, and on the real sample the leaf cells **tile the box exactly**
(`Σ cell volume = boxlen³`), proving there are no gaps or overlaps.

Files that Mera cannot place are refused with the reason: cells that are not cubes, polar and spherical
geometries, 2-D runs, blocks written with guard cells or with corner values, and outputs that are split
into several files (`outputSplitNum`).

## Reference readers

This frontend is built to agree with FLASH's own tooling and the community readers, the *origin* of
the format and its selection semantics:

- **[yt](https://yt-project.org)**: its `flash` frontend reads FLASH HDF5 lazily through *data
  objects* (`ds.box`, `ds.sphere`, `ds.r[...]`), touching only the blocks a region intersects.
  Mera's spatial selection mirrors that on the leaf-cell list. The GasSloshing sample above comes
  from the [yt sample-data collection](https://yt-project.org/data/).
- **The FLASH user guide** ([output formats](https://flash.rochester.edu)), defines the HDF5
  layout (`bounding box`, `refine level`, `node type`, `unknown names`, the runtime-parameter
  compounds) this reader parses.

FLASH data are CGS, as both assume, supply the run's units explicitly only if it used scaled units.

## See also

- [`getvar`](@ref), [`projection`](@ref), [`subregion`](@ref), [`pdf`](@ref), the analysis that now runs on FLASH data.
- [Reading Athena++ data](athena_reader.md) / [Reading PLUTO data](pluto_reader.md), the sibling multi-code readers.

## Function Reference

The FLASH entry points, reached automatically through the generic `getinfo`
and `gethydro` once the output has been recognised.

```@docs
getinfo_flash
gethydro_flash
```
