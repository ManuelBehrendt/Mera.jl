# Troubleshooting

The errors people actually hit in their first hour, with the message Mera prints and what to
do about it. If something here is wrong or missing, please
[open an issue](https://github.com/ManuelBehrendt/Mera.jl/issues), that is the fastest way
to get it fixed for the next person.

## "File or folder does not exist"

```
[Mera]: File or folder does not exist: /sims/disk/output_00300/info_00300.txt ! The folder holds output(s) 1, 2, 5.
```

Mera builds the filename from the output number and the path, so this message shows you
exactly what it looked for. Two things to check:

**Is the output number right?** `getinfo(300, path)` looks for `output_00300` inside `path`. The end
of the message names the outputs that are there, and [`checkoutputs`](@ref) lists them:

```julia
checkoutputs("/path/to/simulation")
```

Without a number, `getinfo(path)` reads output 1, or the only one of a folder with a single output.

**Is the path the parent folder?** It should contain the `output_XXXXX` directories, not be
one of them. The message says so when it is.

**Is it the data of another code?** Mera recognises the code from the files in the folder, and takes
RAMSES when it recognises nothing. A folder of PLUTO, Athena++, FLASH, AMReX or GADGET that it does not
recognise therefore gives the same message about a missing `info_XXXXX.txt`. Name the code to find out:

```julia
info = getinfo(path, code=:pluto)     # :pluto, :chombo, :athena, :flash, :quokka, :amrex, :gadget, :ramses
```

`code=` names the reader, so an AREPO snapshot takes `code=:gadget`, there is no `:arepo`. Mera still
reports the real producer: `info.simcode` reads `"AREPO"`.

If the call works with `code=`, please [report it](https://github.com/ManuelBehrendt/Mera.jl/issues) with
the list of the files in your folder, because Mera should have recognised them. See
[Multi-code support](multicode.md) for what each reader looks for.


## "3 of the 12 files needed here are missing"

```
[Mera]: 3 of the 12 files needed here are missing in /data/output_00300: hydro_00300.out, number 2-4. Without them the data could be incomplete.
```

RAMSES writes one file of each kind per CPU. Mera reads the files that can hold data of your region,
and stops when one of them is not there. Either the run was still writing this output, or you have a
copy of only a part of it.

A part is enough for a region. Copy the files that the message names, here `hydro_00300.out00002` to
`hydro_00300.out00004`, and call again. A larger region needs more files. For cells the `amr_` files
must be there as well.

## "cannot read output_00300.jld2, it may be cut off or damaged"

```
[Mera]: cannot read /data/output_00300.jld2, it may be cut off or damaged (EOFError: read end of file)
```

The Mera file is not complete: a copy stopped, the disk was full, or Julia ended while it wrote the
file. Copy it again, or write it again with [`savedata`](@ref) or [`convertdata`](@ref). If a sidecar
lies next to the file, `readsidecar("output_00300.jld2").status` tells you whether the file is still
the one that was written.

## "output_00300.jld2 could not be written"

```
[Mera]: output_00300.jld2 could not be written: the disk is full or your quota is used up (1.200 GiB are free in /data). The incomplete file was removed.
```

Mera stops when a file does not fit on the disk, and it leaves no incomplete file behind. An older file of
the same name stays until the new one is complete, so for a moment both need room. Make room, or write to
another disk.

Up to version 1.12.1 a full disk could go unnoticed: [`savedata`](@ref), [`convertdata`](@ref),
[`savemap`](@ref), [`exportdata`](@ref) and [`export_vtk`](@ref) could leave a file with missing parts and
no error. A compressed Mera file cannot be read then, but a file written with `compress=false` and a saved
map give zeros for the missing parts. On macOS and Linux such a file takes less room on the disk than its
length says, so this lists the ones in a folder:

```julia
filter(f -> stat(f).blocks * 512 < filesize(f), readdir("mera_files"; join=true))
```

On a disk that compresses its files, complete files show up in the list as well.

## The tutorials point at a folder I don't have

Every tutorial builds its paths from one variable, so you do not have to edit the cells:

```julia
ENV["MERA_EXAMPLES"] = "/path/to/your/simulations"   # before `using Mera`
```

If you have no simulation output at all, `download_testdata()` fetches fifteen small RAMSES runs.
[The Test Simulations](test_simulations.md) shows each of them. The larger samples linked from
[Cosmological Runs](09_multi_Cosmology.md) and [Magnetic Fields](magnetic_fields.md) can be
downloaded as well.

Several pages need no file at all, they run on synthetic data: see
[Clump Finding](clumpfind_synthetic.md), [Statistics](statistics.md) and
[Uniform Grid](covering_grid.md). `synthetic_clumps()` builds real Mera objects in memory, so
everything downstream works exactly as on a real snapshot.

## `UndefVarError: Figure not defined` (or `heatmap`, `Axis`, `plot`)

Mera draws nothing itself. The tutorials plot with **CairoMakie**, and a few older pages (projection,
cosmology, radiative transfer) use **PyPlot**. Neither is a Mera dependency:

```julia
using Pkg
Pkg.add("CairoMakie")   # what most tutorial figures use
```

Mera's Makie support is a package extension, it activates by itself once a backend is
loaded, with nothing else to install.

## `UndefVarError: Sphere not defined`

The region constructors are **lowercase**:

```julia
using Mera, CairoMakie
subregion(gas, sphere(10.; center=[:bc], range_unit=:kpc))
```

| shape | constructor |
|---|---|
| ball | `sphere(radius)` |
| cylinder | `cylinder(radius, height)` |
| box | `cuboid(; xrange, yrange, zrange)` |
| spherical shell | `sphericalshell(r_in, r_out)` |
| cylindrical shell | `cylindricalshell(r_in, r_out, height)` |

They are lowercase because Makie exports a `Sphere` and a `Cylinder` of its own, and a name
exported by two loaded packages binds to **neither**, so the capitalized spellings produced this
very error in any plotting session. The types still exist for dispatch, as `Mera.Sphere`,
`Mera.Cylinder` and so on; they are simply not exported.

Older scripts that used the capitalized names, or an `import Mera: Sphere, ...` line, need the
lowercase call instead. There is no deprecated alias, because keeping the old name exported
would bring the clash back.

## `UndefVarError: timeseries not defined` (or `Dendrogram`, `phase`)

Another loaded package exports the same name, and Julia then binds it to neither. Makie exports a
`timeseries` and a `Dendrogram`, Images exports a `phase`. Write `Mera.timeseries(...)`, or say once
which one you mean:

```julia
using Mera, CairoMakie
using Mera: timeseries
```

In Julia 1.13 this also happens to a name that worked before the other package was loaded, for
example when you run an earlier cell of a notebook again.

## "Package IndexedTables not found in current path"

Since version 1.14 the tables are a part of Mera. Write `using Mera.IndexedTables` instead of `using IndexedTables`:

```julia
using Mera, Mera.IndexedTables
```

Do not install the package IndexedTables, although Julia suggests it. Mera does not use it any more, and it keeps other
packages at old versions. If it is installed already, remove it with `] rm IndexedTables`. With the package loaded, a
call such as `select(gas.data, :rho)` stops with a `MethodError`, because it does not know Mera's tables.
[Tables](api/tables.md#Where-these-tables-come-from) says what else has changed.

## ":kpcc is not a known unit"

```
ArgumentError: getunit: :kpcc is not a known unit.
  Did you mean: :kpc, :kpc3, :Mpc, :pc, :mpc, :Mpc3?
```

A unit name that does not exist. The message suggests similar ones. `viewfields(info.scale)` lists
all units of a simulation, and [Units & Constants](units_and_constants.md) explains the names.

## ":something is not a column of this object and no rule computes it"

```
getvar: :something is not a column of this object and no rule computes it.
  Stored columns: :cx, :cy, :cz, :level, :p, :rho, :vx, :vy, :vz
```

A quantity that Mera does not know, or one that your data type does not have. These two calls list
what there is:

```julia
getvar()            # every quantity, grouped by data type
list_fields(gas)    # those of the object `gas`
```

## `TypeError: in keyword argument weighting, expected Vector, got a value of type Symbol`

Hydro, gravity and RT projections take the weighting as an **array**; only particle
projections take a bare symbol:

```julia
projection(gas,  :T, weighting=[:volume])   # hydro / gravity / RT
projection(part, :sd, weighting=:mass)      # particles
```

## My zoomed projection came back far smaller than `res`

`res` counts pixels across the **whole box** (`pixsize = boxlen/res`), not across the window you
asked for. Zoom into a small region of a big box and most of those pixels fall outside it, so
`res=512` on a ±1100 ckpc/h window of a large box returns a **16×16** map.

Set the pixel size directly instead, `pxsize` dominates over both `res` and `lmax`, and means
the same thing whatever the window:

```julia
projection(gas, :sd, :Msol_pc2, pxsize=[0.5, :kpc],
           center=[:bc], range_unit=:kpc,
           xrange=[-20,20], yrange=[-20,20], zrange=[-5,5])
```

Going finer than the data helps nothing: below the smallest cell you are upsampling, not
resolving.

## More threads didn't speed up my projection

The two backends split the work differently, so check which one you are on:

- **Cell projection (hydro/gravity) along a box axis parallelises over variables**, not pixels. One
  thread adds up the map of a variable, so a light map such as `:sd` hardly gets faster; ask for
  several variables in one call to get the benefit. A tilted view divides the cells instead, so there
  one variable gets faster too.
- **Particle projection parallelises inside a single map**, so one variable does speed up. But
  only `:voronoi` is compute-bound and scales well, `:mass`, `:volume` and `:sph` are limited
  by memory bandwidth and typically gain 2 to 4×, not 8×.

```julia
projection(gas, [:sd, :T, :vx], [:Msol_pc2, :K, :km_s])   # cells: threads over the three variables
projection(part, :sd, max_threads=8)             # particles: threads inside the one map
```

Also check you actually started Julia with threads (`Threads.nthreads()`), and that
`max_threads` is not capping you below that.

## Julia runs on one thread

At an interactive prompt Mera tells you on load:

```
Mera vX.Y.Z | Julia 1.13.5 | 1 thread
start with `julia -t 8` (or JULIA_NUM_THREADS=8) to use more, help: show_threading_info()
```

or check it yourself:

```julia
Threads.nthreads()    # 1 unless you asked for more
```

Threads are set when Julia starts, not from inside a session:

```bash
julia -t 8
# or
export JULIA_NUM_THREADS=8
```

A notebook needs a kernel with more threads, and VS Code has a setting of its own: see
[In a notebook and in VS Code](multi-threading/multi-threading_intro.md#In-a-notebook-and-in-VS-Code).
Note that more threads is
not automatically faster, a single light projection is serial-fraction dominated and stays
flat; the measured numbers are in
[Performance](benchmarks/performance.md).

## Out of memory on a large output

`gethydro(info)` loads the whole box. Read only what you need instead, the selection happens
during the read, so the memory is never allocated:

```julia
gas = gethydro(info, lmax=10)                               # cap the refinement level
gas = gethydro(info, xrange=[-10,10], yrange=[-10,10],
               zrange=[-2,2], center=[:bc], range_unit=:kpc) # or a spatial window
```

[`usedmemory`](@ref) reports what an object costs, and
[Load by Selection](02_hydro_Load_Selections.md) covers the options in full.

## "a map of 480000 x 480000 pixels needs at least 5.53 TB"

The map does not fit into the memory of your computer. The usual cause is the unit of the pixel size:
`pxsize=[0.1, :pc]` instead of `pxsize=[0.1, :kpc]`. If you do want such small pixels, choose a small
region with them:

```julia
projection(gas, :sd, :Msol_pc2; pxsize=[0.1, :pc], center=[:bc], range_unit=:pc,
           xrange=[-50, 50], yrange=[-50, 50])      # 1000 x 1000 pixels
```

## My `.jld2` file won't open in Python

It isn't meant to. [`savedata`](@ref) stores the Julia object and compresses with LZ4, so
`h5py` can open the container but cannot reconstruct the table. To hand data to Python, write it
with [`exportdata`](@ref) as HDF5, NumPy, CSV or FITS, see [Exporting data](exporting_data.md), or
call Mera from Python via JuliaCall.

## The first call is slow

Julia compiles a function when it runs for the first time. For the usual first steps (reading,
[`getvar`](@ref), [`projection`](@ref), [`subregion`](@ref)) this already happened when Mera was
installed, so they take a fraction of a second in a new session. Another function, or a rarely used
keyword, can take several seconds the first time and is fast afterwards. This is normal, see
[Julia for Simulation Analysis](julia_for_simulation_analysis.md).

## Mera's load message is in my way

At an interactive prompt Mera prints a banner with its version, Julia's version and the thread
count; in a script it logs a single `[ Info: Mera vX.Y.Z`. Silence both with:

```bash
export MERA_QUIET=1
```

## Something else

- [`viewfields`](@ref) on any Mera object shows what it actually contains.
- [`provenance`](@ref) reports the Mera version, output and simulation code behind a result,
  which is the first thing to include in a bug report.
- Reader support differs by simulation code: see
  [Where we stand](multicode.md#Where-we-stand) before assuming a gap
  is a bug.
