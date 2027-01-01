# Reading GADGET data (experimental)

!!! tip "Run it yourself"
    [GADGET: First Inspection](44_gadget_First_Inspection.md) opens a snapshot you can download and goes
    step by step from `getinfo` to a map. It is also a notebook:
    [`44_gadget_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/44_gadget_First_Inspection.ipynb).
    [AGORA CosmoRun](46_multi_AGORA_CosmoRun.md) analyses GADGET-3 and GIZMO runs next to two other codes.

Mera's analysis layer is **code-blind**, so a reader only has to fill the standard structs. This
page adds a **frontend for the [GADGET](https://wwwmpa.mpa-garching.mpg.de/gadget4/) HDF5 snapshot
format**, also written by **GIZMO, AREPO** (IllustrisTNG) and the **EAGLE** and **OWLS** runs of
GADGET-3, and for the older **GADGET-2 binary formats** (see [below](#GADGET-2-binary-snapshots)), so
[`getvar`](@ref), [`projection`](@ref), [`msum`](@ref), [`center_of_mass`](@ref) and the rest run on
its **particles** unchanged. The snapshots of SWIFT look similar, but keep units, cosmology and most
fields under names of their own: Mera refuses them with a message.

!!! tip "AREPO / IllustrisTNG"
    AREPO/TNG snapshots use this same format but are **auto-detected as AREPO** and get richer
    handling (gas-cell physics in physical units, comoving→physical `a`/`h`, Voronoi maps), see the
    dedicated [AREPO page](arepo_reader.md).

!!! note "Scope"
    GADGET is particle-based (no Eulerian grid), so this is a **particle** reader: it loads the
    `PartType*` groups into a Mera [`PartDataType`](@ref) via [`getparticles`](@ref). For **gas**
    (`PartType0`, e.g. AREPO/TNG) the cell fields present in the file are read as columns, 
    `Density→:rho`, `InternalEnergy→:u`, `ElectronAbundance→:ne`, `GFM_Metallicity→:metallicity`,
    `StarFormationRate→:sfr`, `NeutralHydrogenAbundance→:nh`, `Machnumber→:mach`,
    `HighResGasMass→:highresgasmass` (zoom runs), `GFM_CoolingRate→:coolrate`,
    the SPH smoothing length `SmoothingLength→:hsml` (`KernelMaxRadius` in newer GIZMO files),
    `Temperature→:temp`, the temperature in K as the run itself computed it (EAGLE, OWLS),
    the SUBFIND per-particle set `SubfindVelDisp/Density/DMDensity/Hsml→:subfind_*` (note
    `:subfind_veldisp` is the local **dark-matter** dispersion, not the gas dispersion, see
    the [AREPO page](arepo_reader.md)), the `MagneticField`
    vector→`:bx,:by,:bz` (MHD, physical field: `getvar(gas, :bx, :muG)`), and `:volume = mass/ρ` is
    derived; [`getvar`](@ref) adds `:T`, `:p`, `:cs` (temperature from `:u` and `:ne`). Without `:ne`
    the gas counts as neutral, which gives ionised gas twice its temperature; use `:temp` where the
    file has it.
    `Potential→:gpot` is read for **every** family that carries it, not just gas, AREPO and
    IllustrisTNG write it in each `PartTypeN`, so `getparticles(info; families=[4])` returns a
    populated `:gpot` for the stars.

    Base CGS units are read from the snapshot `Header`, and for cosmological runs the
    comoving→physical `a`/`h` factors are applied automatically. 3-D.

## Usage

`getinfo` / `getparticles` **auto-detect** GADGET, from the HDF5 `Header` group or from the
first record of a binary snapshot:

```julia
using Mera
info = getinfo(200, "/path/to/gadget/run")   # finds snap…_200.hdf5, simcode = "GADGET"
part = getparticles(info)                      # a PartDataType (:x,:y,:z,:vx,:vy,:vz,:mass,:id,:family)

msum(part); center_of_mass(part); getvar(part, :vx)
```

The output number is the last number between underscores in the file name: 200 in
`snapshot_200.hdf5`, 63 in `snap_C01_400_063.0.hdf5`, 28 in `snap_028_z000p000.3.hdf5`. An output that
is not there is an error that lists those that are. Group catalogues, initial conditions and other
HDF5 files in the folder are passed over. If a folder holds two snapshots of one output, for example in
HDF5 and in the binary format, `getinfo` says which one it reads; give the path of a file to
choose it yourself.

`:family` is the GADGET particle type: **0** gas, **1** halo/DM, **2** disk, **3** bulge, **4**
stars, **5** boundary/BH. On a large snapshot, load one type at a time to keep memory bounded:

```julia
stars = getparticles(info; families=[4])      # just the star particles
dm    = getparticles(info; families=[1])      # just the dark matter
```

`families=` is specific to this reader, and the generic `getparticles` passes it straight through,
so the code-blind call works. [`getparticles_gadget`](@ref) is the same function under its own name,
useful when you want to be explicit about which reader runs.

Masses come from each type's `Masses` dataset, or from `Header/MassTable` for types that store a
single per-type value (e.g. dark matter). What a file leaves out is filled with `NaN` (ids with 0), and
Mera says so; the cutouts of the Illustris web service, for example, hold only the fields you asked
for. Monte Carlo tracers (PartType3 in IllustrisTNG) have no positions and cannot be loaded; `getinfo`
counts them apart, in `info.part_info.gas_tracer`.

### Loading a spatial sub-region

`getparticles` honours the RAMSES **spatial-window** arguments `xrange`/`yrange`/`zrange` (with
`center`/`range_unit`). Particles outside the box are dropped **per type as they are read**, so a
sub-region of a huge snapshot never accumulates in memory:

```julia
# the central 20 % box (fractions of the box, relative to its centre)
part = getparticles(info; xrange=[-0.1, 0.1], yrange=[-0.1, 0.1], zrange=[-0.1, 0.1],
                    center=[:bc], range_unit=:standard)
```

The result equals a full load filtered by `getvar(:x)`, and the window is recorded in `part.ranges`.
Combine with `families=` (on the frontend) to load, say, only the stars in a region.

### Selecting which columns are read

Gas cells carry many fields, and reading all of them is usually the dominant memory cost. `vars=`
limits the load to the ones you need:

```julia
gas = getparticles_gadget(info; families=[0], vars=[:rho, :u, :ne])   # + the base columns
```

The nine **base columns** (`:x, :y, :z, :vx, :vy, :vz, :mass, :id, :family`) always load, they
define the object. `vars` selects among the *stored* gas fields (`:rho, :u, :ne, :metallicity,
:sfr, :hsml, :nh, :temp, :mach, :highresgasmass, :coolrate, :gpot, :bx, :by, :bz`, plus
`:subfind_veldisp, :subfind_density, :subfind_dmdensity, :subfind_hsml` where SUBFIND wrote them) plus
`:volume`, which is derived from `:rho` and pulls it in automatically. Leave out `vars` for everything
present.

Measured on the 17.8 million gas cells of a CAMELS snapshot in 16 files:

| load | columns | memory | time |
|---|---|---|---|
| `vars=[:all]` (default) | 27 | 3.8 GB | 4.9 s |
| `vars=[:rho]` | 11 | 1.5 GB | 2.2 s |
| `vars=Symbol[]` | 9 | 1.2 GB | 1.9 s |

Derived quantities need their inputs: `getvar(:T)`, `:p` and `:cs` are computed from `:u` (and
`:T` uses `:ne` for the μ correction), so a load without `:u` raises a clear error naming what is
missing rather than failing later. An unknown symbol in `vars` is rejected immediately, listing
the valid ones.

!!! warning "`:T` is code units unless you ask for Kelvin"
    Like `:p`, `:cs` and RAMSES hydro `:T`, `getvar(gas, :T)` returns **code units** and the unit
    argument scales it: `getvar(gas, :T, :K)` for Kelvin. This matters most in filters, where the
    default is also code units:

    ```julia
    filterdata(gas, Above(:T, 1e5))              # 1e5 in CODE units, probably not what you meant
    filterdata(gas, Above(:T, 1e5; unit=:K))     # 1e5 K
    ```

    Earlier versions returned Kelvin from a bare `getvar(gas, :T)` on GADGET/AREPO gas and ignored
    the unit argument, which also made projected temperature maps a factor `scale.K` too hot. The
    convention is now consistent across data types, but a filter written against the old behaviour
    will silently select a different set of cells rather than fail.

### Halo membership: the group catalogue

#### What a group catalogue is

A snapshot stores particles, not objects. Which particles form *one galaxy* or *one halo* is a
separate question, answered by a **halo finder** run after the simulation and written beside the
snapshot as a **group catalogue** (`groups_NNN/` next to `snapdir_NNN/`).

Two levels of object appear in it, and the distinction matters:

- **FoF groups**: "friends-of-friends": particles are linked when they lie within a linking
  length of each other (conventionally 0.2× the mean interparticle separation), and each connected
  set is one group. This is a *halo*: a central galaxy plus everything falling into it. Groups are
  written in order of decreasing mass, so group 0 is the most massive.
- **Subhaloes**: SUBFIND then splits each FoF group into gravitationally bound substructures: the
  central object plus its satellites. One FoF group therefore contains several subhaloes.

Mera's [`getgroups`](@ref) reads the **FoF** level. Fields are plain arrays, one row per group, 
`GroupPos` (position), `GroupMassType` (mass per particle type), `Group_M_Crit200` /
`Group_R_Crit200` (the mass and radius of a sphere enclosing 200× the critical density, the usual
definition of "the halo").

!!! warning "The most massive two groups are often not two different objects"
    Ranking by mass and taking groups 0 and 1 is the obvious way to find a halo pair, and it
    fails when one halo dominates: rank 1 is then frequently a *satellite* of rank 0 rather than
    an independent halo. Check the separation, e.g. accept the next group only beyond some
    distance from the first. For a merger or a filament pair, following the same object across
    snapshots by proximity to its previous position is more reliable than re-ranking by mass at
    every output, FoF ranks swap between objects as the system evolves.

!!! note "Catalogue arrays are `(n_groups, k)`"
    Row = group, column = component: `gc.GroupPos[i, :]` is group `i`'s position, **not**
    `gc.GroupPos[:, i]`. Catalogue values come back **exactly as stored**, no conversion is
    applied, unlike snapshot quantities read through `getvar`. That keeps them checkable against
    `h5dump` or `illustris_python`, but converting is yours to do.

    **Use `info.scale`, don't hardcode the factors.** The catalogue's units *are* the run's code
    units, so the scale factors you already have convert them:

    ```julia
    vec(sum(gc.GroupMassType, dims=2)) .* info.scale.Msol   # M⊙
    gc.Group_R_Crit200                  .* info.scale.kpc   # physical kpc
    ```

    Writing `.* 1e10` is the common mistake and is only **half** the conversion, the catalogue's
    mass unit is `1e10 M⊙/`**h**, so it leaves a factor `h` behind (1.48× at h = 0.6774).
    `info.scale.Msol` is exactly `1e10/h` here, derived from the header's own `UnitMass_in_g` and
    `HubbleParam` rather than assumed.

#### Loading one group's particles

In the IllustrisTNG workflow membership comes from the halo finder, not from geometry, the
reference reader `illustris_python` has no spatial selection at all, only `loadHalo(id)`. Mera
offers the same idiom:

```julia
info = getinfo(33, "/path/to/TNG50-4")   # simcode = "AREPO"
gc   = getgroups(info)                    # the FoF catalogue, all chunks
gc.n                                      # number of groups
gc.GroupMassType[1, 1]                    # group 1, gas mass  [1e10 M⊙/h]

gas   = getparticles(info; families=[0], halo=0)   # exactly that group's cells
stars = getparticles(info; families=[4], halo=0)
```

Only the rows of that group are read, so this is quick on a large snapshot, too. It works for codes
that store their particles group by group, AREPO and GADGET-4, and it needs every chunk of the snapshot,
because the rows are counted through all of them. GIZMO does not sort its particles by group, so Mera
refuses `halo=` there: load a window around the group's `GroupPos` instead.

The catalogue is found beside the snapshot (`basePath/groups_NNN/` next to `basePath/snapdir_NNN/`),
so pointing `getinfo` at the snapshot is enough. A **partial** catalogue is an error, not a short
answer: `getgroups` compares the groups it read against the header's `Ngroups_Total` and refuses if
they disagree, an incomplete download otherwise yields a perfectly plausible-looking mass function.

### When there is no snapshot

Catalogues are small and snapshots are not, so a run routinely keeps far more of the former, 
37 catalogues against 10 snapshots is a normal ratio. Halo tracking and merger trees need
exactly the outputs where the particle data is gone. Since the catalogue files carry their own
`Header` (`Time`, `Redshift`, `BoxSize`, `HubbleParam`, `Omega0`, `OmegaLambda`), nothing is
actually missing:

```julia
gc   = getgroups("/path/to/output", 33)      # no snapdir_033 required
info = groupinfo("/path/to/output", 33)      # …and the matching InfoType, if you want the scales
gc.Group_R_Crit200 .* info.scale.kpc
```

[`groupinfo`](@ref) runs the same unit machinery as [`getinfo`](@ref), so `info.scale.*`
converts catalogue values identically. The units come from the catalogue itself, from a parameter file
beside it or from the snapshot of that output; Mera says so when none of them tells and it takes
GADGET's defaults. Fields that describe particle data are left at their
defaults. There is no snapshot to describe.

!!! note "Two conventions worth knowing"
    **No offsets file is needed.** `illustris_python` reads a separate
    `postprocessing/offsets/offsets_NNN.hdf5`, which the public API does not serve. It is
    unnecessary for FoF groups: the snapshot stores particles *ordered by group*, so a group's
    offset is the running sum of `GroupLenType`.

    **Wind particles are gas.** TNG stores them in `PartType4`, but the catalogue counts their mass
    as gas; they carry `GFM_StellarFormationTime < 0` (Mera's `:aform`). Counting them as stars
    leaves gas short and stars over *by the same amount*.

Both conventions are checked against the catalogue's own published masses. Recomputing
`GroupMassType` from the particles of TNG50-4 snapshot 33:

| halo | dark matter | gas | stars |
|---|---|---|---|
| 0 | 1.00000000 | 1.00000004 | 0.99999999 |
| 1 | 0.99999997 | 1.00000002 | 1.00000004 |
| 2 | 1.00000000 | 0.99999997 | 0.99999998 |

i.e. exact to float32 round-off. (The masses in the catalogue are in `1e10 M⊙/h`; `info.scale.Msol`
converts them.)

### Mass-conserving maps: the edge of the frame

A smoothed map (`weighting=:sph`, the default for gas) spreads each cell over a kernel. A cell near the
edge of the frame puts part of its mass outside the map, and that part is missing. This is the mass in
the map over the mass in the window, for a window of ±300 kpc around the centre of a TNG halo:

| pixel | map | `:mass` | `:sph` |
|---|---|---|---|
| 20 kpc | 31 × 31 | 1.0000 | 0.9922 |
| 10 kpc | 61 × 61 | 1.0000 | 0.9839 |
| 5 kpc | 121 × 121 | 1.0000 | 0.9805 |
| 2 kpc | 301 × 301 | 1.0000 | 0.9739 |

Smaller pixels do not bring the mass back. They lose a little more, because the frame is rounded
outwards to whole pixels and large pixels reach further beyond the window. If the map must account for
all the mass, project a frame **larger** than the region you care about and measure inside it, or use
`weighting=:mass`, which puts each cell into one pixel. Compute the mass from the map with its own pixel
size: `sum(m.maps[:sd]) * (m.pixsize * m.scale.pc)^2` for a map in `:Msol_pc2`. The pixels of the box
are a whole number, so `m.pixsize` can be slightly smaller than the `pxsize` you asked for.

### Multi-file (chunked) snapshots

Large runs split one snapshot across `snap_NNN.0.hdf5 … snap_NNN.K.hdf5`, usually inside a
`snapdir_NNN/` directory. Mera resolves the whole set and streams it **chunk by chunk**, so a
windowed load never holds more than one chunk at a time. Nothing extra is required, point
`getinfo` at the run directory, the `snapdir_NNN/`, or any single chunk (its siblings are gathered
automatically):

```julia
info = getinfo(24, "/path/to/run")                    # finds snapdir_024/, all 16 chunks
gas  = getparticles_gadget(info; families=[0])        # every chunk, one table
```

Two properties of real snapshots that this has to get right, and which single-file fixtures cannot
exercise:

- **A particle type may be absent from chunk 0.** Field discovery therefore scans forward until it
  finds a chunk that carries the type, rather than assuming chunk 0 is representative. (The
  reference reader `illustris_python` does the same.) Verified on a CAMELS snapshot whose
  `PartType1/4/5` appear only in later chunks, all load with their full counts.
- **Counts above 2³² are split across two header fields.** `NumPart_Total` is combined with
  `NumPart_Total_HighWord`, so a snapshot with 9.5 × 10⁹ gas cells reports that rather than the
  truncated low word.

For a full-box load the columns are sized once, from the files that are there, instead of grown per
chunk.

### GADGET-2 binary snapshots

GADGET-2, and the many codes built on it, write **binary** snapshots unless the parameter file
sets `SnapFormat 3` (HDF5). Both binary layouts are read, with the same calls and the same
columns as an HDF5 file:

```julia
info = getinfo(5, "/path/to/run")    # finds snapshot_005, or snapshot_005.0 … .K
gas  = getparticles(info; families=[0])
getvar(gas, :T, :K); getvar(gas, :hsml, :pc)
```

- **`SnapFormat 2`** labels every block (`POS `, `RHO `, …), so blocks are found by name, in any
  order, and blocks Mera does not use (accelerations, time steps) are skipped.
- **`SnapFormat 1`** has no labels. Blocks are identified by the order GADGET writes them and by
  their size: `POS`, `VEL`, `ID`, `MASS` (only for types whose mass is not in the header's
  `MassTable`), then for gas `U`, `RHO`, `NE` and `NH` when `Flag_Cooling` is set, `HSML`, and
  `SFR` when `Flag_Sfr` is set. A block is accepted only if its size matches the particles it
  should hold. Codes that add their own blocks in other places are safer in `SnapFormat 2`.
- Byte order (little or big endian), single or double precision and 32- or 64-bit IDs are
  detected per block. Multi-file snapshots (`snapshot_005.0 … .K`) are read chunk by chunk, like
  their HDF5 counterpart.
- A binary file records **no units**. They come from the parameter file of the run if it lies beside
  the snapshot (see [Units](#Units)), else GADGET's defaults are used (1 kpc/h, 10¹⁰ M☉/h, 1 km/s),
  and `getinfo` says which. Pass `unit_length=`, `unit_density=` or `unit_velocity=` if the run used
  others.
- Only the first block for each name is used. Initial-conditions files with entropy instead of
  internal energy (`Flag_Entropy_ICs`) leave out `:u`, rather than read entropy as energy.

**SPH smoothing length.** When the gas carries `:hsml`, `projection(...; weighting=:sph)` uses it
instead of estimating one from `:volume`. GADGET's kernel reaches zero at `r = h`
([Springel 2005](https://ui.adsabs.harvard.edu/abs/2005MNRAS.364.1105S)), while Mera's kernel
reaches zero at twice its own `h`, so half of the stored value is used.

## Worked example: the yt GadgetDiskGalaxy sample

The [yt GadgetDiskGalaxy sample](https://yt-project.org/data/) is a `z ≈ 1.9` galaxy with ~11.9M
particles (4.3M gas, 4.8M DM, 2.3M disk, 451k stars). `getinfo` prints the overview:

```julia
julia> info = getinfo(200, "/data/gadget_diskgalaxy/GadgetDiskGalaxy");

Code: GADGET
output: 200  time: 0.34483  redshift: 1.9
boxlen = 64000.0
particles: 4334546 gas, 4786616 halo/DM, 2333848 disk, 450921 stars, 1149 bndry/BH  (total 11907080)
-------------------------------------------------------
```

and the particles plot directly, the dark-matter cosmic web and the star particles tracing the
forming galaxy:

```julia
dm = getparticles_gadget(info; families=[1]); st = getparticles_gadget(info; families=[4])
# scatter getvar(dm,:x) vs getvar(dm,:y), and the stars, or project with a finer lmax/res
```

![GADGET disk galaxy: the dark-matter halo and filaments (left, 4.8M particles) and the star particles tracing the forming galaxy (right, 451k), read into a PartDataType and plotted with the usual getvar calls.](assets/gadget/diskgalaxy.webp)

## Gas analysis (AREPO / IllustrisTNG)

For **gas** (`PartType0`) the cell fields are read alongside the kinematics, so the full thermodynamic
analysis runs through the usual `getvar`/`projection` calls, in physical units:

```julia
info = getinfo(59, "/data/TNG/halo_59")          # IllustrisTNG cutout (AREPO)
gas  = getparticles(info; families=[0])           # PartType0 → :rho,:u,:ne,:metallicity,:sfr,:volume

getvar(gas, :rho, :g_cm3)                          # physical density (a/h applied for cosmological runs)
getvar(gas, :T, :K)                                # temperature [K] from :u (+ :ne when present)
                                                   # (omit the unit and you get code units)
getvar(gas, :metallicity)                          # mass-fraction metallicity

pdf(gas, :rho); profile(gas, :r_sphere, :T)        # PDFs / radial profiles on the gas
phase(gas, :rho, :T; xscale=:log, yscale=:log)     # mass-weighted ρ–T phase diagram
```

[`phase`](@ref) bins any two `getvar` quantities and sums the weight (mass by default), so the
usual density–temperature diagram is one call rather than a hand-rolled 2-D histogram, it
returns `xedges`, `yedges` and the `H` weight grid ready to hand to `heatmap`. Pass a third
field to get its per-bin weighted mean as well.

Maps come from the particle projection. Gas that carries its own size (`:volume` for AREPO cells,
`:hsml` for SPH particles) is smoothed over it by default (`weighting=:auto` picks `:sph`; Mera
says so once per session), all other particles are deposited at their position. What the map shows
decides: `parttypes=[:stars]` gives the stars at their positions, also if the gas stands in the same
table, and a map of both together is smoothed as a whole. **Extensive**
maps (surface density) are mass-conserving to machine precision (`Σ pixel·area == msum`); **intensive**
maps (temperature, metallicity) take a `weighting`:

```julia
projection(gas, :sd, :Msol_pc2)                          # surface density, smoothed (:sph by default)
projection(gas, :T, weighting=:mass)                     # mass-weighted  ⟨T⟩, point deposit
projection(gas, :T, weighting=:volume)                   # volume-weighted ⟨T⟩ (diffuse gas)
projection(gas, :T, weighting=:voronoi)                  # sharp, cell-respecting ⟨T⟩ (slower)
```

`:sph` uses each particle's own smoothing length, so it adapts to the local density by itself.
Four keywords tune it: `sph_kernel` sets the kernel shape (`:cubic`, `:quintic`, `:wendland2`,
`:wendland4`, `:wendland6`; by default the kernel a GADGET-4 snapshot records in its Config, else
the cubic spline of GADGET-2/3), `sph_scale` multiplies every smoothing length, `sph_alpha` (2.5) is
the length of cells that carry only a `:volume`, in units of the radius of a sphere with that volume,
and `sph_neighbours` sets how many neighbours define the length of particles that carry neither.

!!! note "Moving-mesh projection"
    AREPO is a **Voronoi moving-mesh** code, gas lives in irregular polyhedral cells, not on a grid
    and not as SPH particles. `weighting=:mass` deposits each cell at its mesh-generating point
    (fast, mass-conserving, but it ignores the cell's extent and can speckle in sparse regions).
    `weighting=:sph`, which the default picks for gas, is the **moving-mesh conversion**: it smears every cell over an **M4
    cubic-spline kernel** sized from the cell volume (`h = 2.5·(3V/4π)^⅓`, at least one pixel),
    treating each Voronoi cell as an SPH-like blob ([Monaghan & Lattanzio
    1985](https://ui.adsabs.harvard.edu/abs/1985A%26A...149..135M)). It
    resolves each cell's footprint while staying mass-conserving to machine precision
    (`Σ pixel·area == msum` for cells inside the field; cells straddling the edge contribute only
    their in-field share). For a **genuinely cell-respecting** map, `weighting=:voronoi` (nearest
    generator: each line-of-sight sample is assigned to its nearest cell via a KD-tree, capped at the
    cell's effective radius) gives sharp, piecewise-constant cells, **intensive** quantities (`T`,
    metallicity) are *exact* (the column ratio cancels cell-volume errors); **surface density** is
    approximate (use `:sph`/`:mass` for conserving column mass). A fully Voronoi-exact renderer
    (analytic polyhedron–pixel clipping, as in AREPO's `ArepoVTK`) would be more faithful still but
    is rarely needed. Comoving→physical `a`/`h` is applied automatically for cosmological snapshots.

### What each scheme costs

Temperature maps of the 257,000 gas cells within ±500 kpc of the centre of a public TNG halo (`halo_59`),
made on a laptop (Apple M2 Pro) with 4 threads:

| `weighting` | 257 × 257 pixels | 513 × 513 pixels | how it works |
|---|---:|---:|---|
| `:mass` | 0.02 s | 0.02 s | each cell goes into one pixel |
| `:sph` | 0.2 s | 0.6 s | each cell is spread over a kernel |
| `:voronoi` | 1.4 s | 9 s | the nearest cell is looked up at many points along each line of sight |

`:sph` is quick enough for trying out a frame. `:voronoi` takes much longer, and its time grows faster than
the number of pixels. Use it for a sharp map of an *intensive* quantity (temperature, metallicity) once the
frame is chosen; a smaller window or larger pixels save the most time.

More threads speed up a single map: `:sph` divides the cells among them, `:voronoi` the pixels. With one
thread instead of four, both take three to four times as long. `max_threads=` limits the number, see
[Multi-Threading](multi-threading/multi-threading_intro.md).

!!! note "`:voronoi` on a cutout is not losing mass"
    Compare `sum(map) * pixsize^2` against [`msum`](@ref) on a sub-volume and `:voronoi` comes up
    a few percent short. That is a boundary effect, not a bug: `msum` counts the **whole** mass of
    every cell whose generator lies inside the region, including the part poking out through the
    boundary, while the map integrates only what is inside. So it scales with surface-over-volume
    and shrinks as the region grows, 4.2 %, 3.4 %, 1.8 %, 1.0 % for half-widths of 200, 400, 800
    and 1600 ckpc/h on an AREPO zoom. Sampling more finely (`nlos=`) converges to the same value
    rather than to 1, which is how you can tell it apart from a sampling error. `:mass` hides it
    because point deposition drops each cell's full mass at its generator. If you need an exact
    integral over a sub-volume, select a larger region than the one you measure.

!!! tip "Zooming on a halo: use `pxsize`, not `res`"
    `res` counts pixels **across the whole box** (`pixsize = boxlen/res`), so a windowed
    projection keeps only the pixels the window happens to cover. On a large box this bites
    hard: `res=512` over a ±1100 ckpc/h window works out to `pixsize = 146.5` and returns a
    **16×16** map, not the 512² the number suggests.

    Set the pixel size directly instead. `pxsize` dominates over `res`/`lmax`, and it is the
    only one of the three that means the same thing whatever the window:

    ```julia
    win = (center=[cx, cy, cz], range_unit=:kpc,
           xrange=[-R, R], yrange=[-R, R], zrange=[-R, R])
    projection(gas, :sd, :Msol_pc2; weighting=:sph, pxsize=[0.5, :kpc], win...)
    ```

## Units

GADGET data is in **code units** (commonly length kpc/h, mass 10¹⁰ M⊙/h, velocity km/s, with `h`
the dimensionless Hubble parameter). Mera looks for these units in CGS in the `Header` of the snapshot,
in its `Units` and `Parameters` groups, and in a parameter file beside it (`parameters-usedvalues`, or
the only `param.txt` or `*.param` there). Without any of them it takes GADGET's defaults (1 kpc/h,
10¹⁰ M⊙/h, 1 km/s) and says so. So `getvar(gas, :rho, :g_cm3)`, `getvar(part, :vx, :km_s)`, etc.
return physical quantities out of the box; the `unit_length`/`unit_density`/`unit_velocity` keywords
override what was found.

**Cosmological runs.** The **comoving→physical** factors are applied automatically: positions ∝ `a/h`,
density ∝ `h²/a³`, mass ∝ `1/h`, and velocities carry the `√a` factor, so you need no manual `h`/`a`
bookkeeping. A run counts as cosmological when the file says so (`ComovingIntegrationOn` in GIZMO,
GADGET-4 and AREPO), else when it has density parameters and its `Time` fits its `Redshift`,
`Time = 1/(1+z)`. Some isolated runs keep the Ω values of their parameter file in the header; their
`Time` is a time, so they are read without cosmology, `a = 1`, and `getinfo` says so.

**The adiabatic index.** AREPO, GADGET-4, EAGLE and newer GIZMO files list the options the code was
compiled with, and `info.gamma` follows from them: `GAMMA` or `EOS_GAMMA`, 5/3 where it is not set, and
1 for an isothermal run (`ISOTHERM_EQS`). GADGET-2 and GADGET-3 files do not tell. Mera takes 5/3 for
them, and `getinfo(...; gamma=1.4)` sets another value (`gamma=1` for an isothermal run).

## The box, and runs without one

Mera's box is the cube `[0, boxlen]³`. A periodic run has such a box. If an axis is stretched
(`LONG_X` in AREPO and GADGET, `BOX_LONG_X` in GIZMO), the cube takes the longest side.

An isolated galaxy or a collapsing cloud often has no box: `BoxSize` is 0 and the particles lie around
the origin. Mera then puts a cube around that origin, large enough for every particle, and says so:

```
the run has no box of its own: Mera's box is a cube around the origin of the run, so [:bc] is
that origin and positions count from -512.0 in the run's own coordinates
```

So `center=[:bc]` is the origin of the run, and `getvar(part, :x)` is the run's own `x` plus half of
`boxlen`.

A run without periodic gravity may lose a few particles from its box. They are loaded and counted in a
line on the screen, but windows, regions and maps leave them out.

## How it maps onto Mera's structs

Each `PartTypeN` group has `Coordinates`/`Velocities` (`3×N`), `ParticleIDs`, and optionally
`Masses` (`Velocity` and `Mass` in EAGLE and OWLS). The reader concatenates the requested types into one
[`PartDataType`](@ref) with columns `(:x,:y,:z, :vx,:vy,:vz, :mass, :id, :family)`, positions in code
units `[0, boxlen]`, exactly the convention the RAMSES/PLUTO particle readers use, so the particle
analysis works unchanged.

The mapping is tested without data in `test/60_gadget_reader_tests.jl` and
`test/61_gadget_files_tests.jl`, on files written by the tests, and on real snapshots of GADGET-3,
GADGET-4, GIZMO and AREPO (see [How the Readers Are Tested](validation.md)). Three samples of yt were
checked by hand: the EAGLE and OWLS files state the factor from every dataset to CGS, and Mera's
densities, masses, positions, velocities and energies agree with them to machine precision; the
isothermal collapse, a run without a box, holds one output in HDF5 and in GADGET-2's binary format, and
both give the same values.

## Reference readers

The GADGET HDF5 layout is shared and well-documented; this frontend agrees with the *origin* tools:

- **The GADGET snapshot specification**: the `Header` + `PartType*` group format (`Coordinates`/
  `Velocities`/`Masses`/`ParticleIDs`, `Header/MassTable`/`BoxSize`/…), documented in the
  [GADGET-4 guide](https://wwwmpa.mpa-garching.mpg.de/gadget4/) and reused by GIZMO, AREPO, EAGLE and
  IllustrisTNG.
- **[yt](https://yt-project.org)**: its particle frontends read the same format and select
  sub-volumes lazily via *data objects*; Mera's load-time window mirrors that on the particle list.
  The GadgetDiskGalaxy sample used above comes from the [yt sample-data collection](https://yt-project.org/data/).

## See also

- [Multi-code support](multicode.md), the code-blind architecture and the other readers.
- [`getparticles`](@ref), [`getvar`](@ref), [`projection`](@ref), the particle analysis that runs on GADGET data.

## Function Reference

The per-code entry points. The generic `getinfo` and `getparticles` dispatch
to these once the simulation code has been detected, so calling them directly
is only needed when you want to bypass detection.

```@docs
getinfo_gadget
getparticles_gadget
groupinfo
```
