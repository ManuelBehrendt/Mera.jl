```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: timeseries.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# Time Series (multi-snapshot analysis)

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `timeseries.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/timeseries.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


Most post-processing is not about one snapshot, it is about *evolution*: how a mass, a
peak density, a star-formation rate, or a profile changes across the outputs of a run.
Writing that loop by hand (find the outputs, load each one, handle a missing snapshot,
collect the numbers, keep memory under control) is boilerplate everyone re-implements.

[`timeseries`](@ref) turns it into a single call: you give it a **reducer**, a function
that maps one loaded snapshot to a scalar or a `NamedTuple`, and it returns one tidy
table with a row per output.

![How timeseries processes a run: outputs → load one → reduce → append a row → analyse, repeating for every output with only one snapshot resident at a time.](assets/timeseries/pipeline.svg)

It works identically on **raw RAMSES outputs** and on **mera (`.jld2`) files**, and it loads
**one snapshot at a time**, each is reduced and released before the next is read, so peak
memory stays bounded on a laptop.

!!! note "3-D data"
    Mera reads 3-D RAMSES data; the examples below use a small 3-D Sedov blast.

## The idea, step by step

1. **Discover** the outputs in `path` (via [`checkoutputs`](@ref) for RAMSES, or a scan of
   `output_*.jld2` for mera files). Select all of them, a range, or an explicit list.
2. **Load** output *k*, [`gethydro`](@ref) for RAMSES, [`loaddata`](@ref) for mera files.
   Only this one snapshot is in memory.
3. **Reduce** it: your `reducer(d)` returns the quantities you care about.
4. **Append** a row `(output, time, …your fields…)` to the result table; free the snapshot.
5. **Analyse** the resulting table, plot, fit, compare.

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

using Mera
using Mera: timeseries      # Makie, loaded below, exports this name as well
run  = joinpath(MERA_EXAMPLES, "RAMSES/timeseries_sedov3d")

# discover the outputs available in the run
co = checkoutputs(run)
println("outputs found : ", co.outputs)
```

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.13.0 | Julia 1.13.5 | 4 threads
Outputs - existing: 43 betw. 1:43 - missing: 0
outputs found : [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43]
```

## A real example: a 3-D Sedov blast

The fixture is a small Sedov point explosion (`levelmin=5`, `levelmax=6`, 43 outputs). One
call gives the total mass, the peak density, and the AMR cell count at every output:

```julia
ts = timeseries(run, d -> (
        mass    = msum(d, :Msol),
        rho_max = maximum(getvar(d, :rho)),
        ncells  = length(d.data),
     ); time_unit = :standard)

println(ts)
```

```
timeseries: 43 snapshot(s) from "/path/to/simulations/RAMSES/timeseries_sedov3d" (ramses outputs, :hydro)
  [1/43] output 00001  t=0.0
  [2/43] output 00002  t=0.00190149160138667
  [3/43] output 00003  t=0.00382617662811849
  [4/43] output 00004  t=0.00582258615038758
  [5/43] output 00005  t=0.00762189886604514
  [6/43] output 00006  t=0.00956172839168323
  [7/43] output 00007  t=0.011465617808185
  [8/43] output 00008  t=0.0134691470519559
  [9/43] output 00009  t=0.0152094429580139
  [10/43] output 00010  t=0.0171933573713672
  [11/43] output 00011  t=0.0190567362086104
  [12/43] output 00012  t=0.0209742080027688
  [13/43] output 00013  t=0.0229433010045521
  [14/43] output 00014  t=0.0247577804990538
  [15/43] output 00015  t=0.0266108013141166
  [16/43] output 00016  t=0.0285010150318683
  [17/43] output 00017  t=0.0304271849196818
  [18/43] output 00018  t=0.0323881761853519
  [19/43] output 00019  t=0.0343829292608117
  [20/43] output 00020  t=0.0361835791446422
  [21/43] output 00021  t=0.0380094638913991
  [22/43] output 00022  t=0.0400929885783868
  [23/43] output 00023  t=0.0419705117863675
  [24/43] output 00024  t=0.0438714711464341
  [25/43] output 00025  t=0.0457953538293654
  [26/43] output 00026  t=0.0477416704517913
  [27/43] output 00027  t=0.0494627315521356
  [28/43] output 00028  t=0.0514498685796051
  [29/43] output 00029  t=0.0532059811866307
  [30/43] output 00030  t=0.0552324558372454
  [31/43] output 00031  t=0.0570223817188336
  [32/43] output 00032  t=0.0590868269537074
  [33/43] output 00033  t=0.060909407634173
  [34/43] output 00034  t=0.0627468580899311
  [35/43] output 00035  t=0.0648647275639115
  [36/43] output 00036  t=0.0667333108889966
  [37/43] output 00037  t=0.0802013577248387
  [38/43] output 00038  t=0.100237444220885
  [39/43] output 00039  t=0.120138877078517
  [40/43] output 00040  t=0.140291777136367
  [41/43] output 00041  t=0.160219284091875
  [42/43] output 00042  t=0.180206826061666
  [43/43] output 00043  t=0.20044896107714
Table with 43 rows, 5 columns:
output  time        mass         rho_max  ncells
────────────────────────────────────────────────
1       0.0         6.28425e-35  1.0      32768
2       0.00190149  6.28425e-35  1.73921  41595
3       0.00382618  6.28425e-35  1.96143  46985
4       0.00582259  6.28425e-35  2.10093  53495
5       0.0076219   6.28425e-35  2.16664  57961
6       0.00956173  6.28425e-35  2.24091  62917
7       0.0114656   6.28425e-35  2.33974  67831
8       0.0134691   6.28425e-35  2.40374  72507
9       0.0152094   6.28425e-35  2.44276  78093
10      0.0171934   6.28425e-35  2.46211  82293
11      0.0190567   6.28425e-35  2.53534  86829
12      0.0209742   6.28425e-35  2.57678  93059
⋮
33      0.0609094   6.28425e-35  2.9957   190170
34      0.0627469   6.28425e-35  2.99837  194510
35      0.0648647   6.28425e-35  3.00655  196526
36      0.0667333   6.28425e-35  3.03567  200138
37      0.0802014   6.28425e-35  4.05416  218527
38      0.100237    6.28425e-35  5.16768  238827
39      0.120139    6.28425e-35  5.7723   250307
40      0.140292    6.28425e-35  6.33153  256264
41      0.160219    6.28425e-35  6.79087  259498
42      0.180207    6.28425e-35  7.21187  261234
43      0.200449    6.28425e-35  18.3208  261969
```

The result is a table, one row per output, with `output` and `time`
columns added automatically (see [Physical time](#Physical-time-and-cosmological-runs), the
default `time` is in **Myr**; the dimensionless Sedov sim is shown here in code units).

Plotting those columns against `time` tells the whole story of the run at a glance:

![Evolution curves from the table: peak density rises as the blast forms, total mass is conserved, and the AMR cell count grows as refinement tracks the shock.](assets/timeseries/evolution.webp)

- **`rho_max(t)`** climbs as the shock steepens, the blast forms.
- **`mass(t)`** is flat: mass is conserved to round-off (the panel shows mass relative to
  its initial value, pinned at 1.0).
- **`ncells(t)`** grows from 32 768 to ~262 000 as the AMR mesh refines onto the expanding
  shock, a free diagnostic of how the grid is working.

Each column is a plain vector you can pull out with `columns`, one of Mera's [functions for tables](api/tables.md):

```julia
using Mera.IndexedTables: columns

t   = columns(ts).time
rho = columns(ts).rho_max
m   = columns(ts).mass
nc  = columns(ts).ncells

@show t
@show rho
@show extrema(m)            # mass is conserved → flat
@show first(nc), last(nc)        # AMR cell count grows as the shock refines
```

```
t = [0.0, 0.00190149160138667, 0.00382617662811849, 0.00582258615038758, 0.00762189886604514, 0.00956172839168323, 0.011465617808185, 0.0134691470519559, 0.0152094429580139, 0.0171933573713672, 0.0190567362086104, 0.0209742080027688, 0.0229433010045521, 0.0247577804990538, 0.0266108013141166, 0.0285010150318683, 0.0304271849196818, 0.0323881761853519, 0.0343829292608117, 0.0361835791446422, 0.0380094638913991, 0.0400929885783868, 0.0419705117863675, 0.0438714711464341, 0.0457953538293654, 0.0477416704517913, 0.0494627315521356, 0.0514498685796051, 0.0532059811866307, 0.0552324558372454, 0.0570223817188336, 0.0590868269537074, 0.060909407634173, 0.0627468580899311, 0.0648647275639115, 0.0667333108889966, 0.0802013577248387, 0.100237444220885, 0.120138877078517, 0.140291777136367, 0.160219284091875, 0.180206826061666, 0.20044896107714]
rho = [1.0, 1.7392099758970567, 1.9614308285613995, 2.10093066499854, 2.1666400290127674, 2.240908144695857, 2.339741935099138, 2.403744161372467, 2.4427585910726783, 2.4621051977616224, 2.535339683885143, 2.5767764213554516, 2.597544453637841, 2.6246829733508954, 2.6531455137094366, 2.6820969978653206, 2.711565247635039, 2.7410454587903814, 2.7685309630222372, 2.7872397225239784, 2.7915261204317976, 2.7971494151024063, 2.831774137742537, 2.865231287328958, 2.8805960707470435, 2.8694078852097613, 2.9070530947116233, 2.929428879591837, 2.915381439249947, 2.9487831512699274, 2.9678740079692467, 2.958852118241882, 2.995699537530186, 2.998367287893805, 3.006551375701398, 3.0356703236381564, 4.054156208658431, 5.1676847422567995, 5.772300805241675, 6.331533717283993, 6.790870453468023, 7.211865696641526, 18.320822161297333]
extrema(m) = (6.284249157910609e-35, 6.284249157910612e-35)
(first(nc), last(nc)) = (32768, 261969)
```

```
(32768, 261969)
```

## Masking and other Mera functions

The reducer receives the **full data object** for the snapshot, so anything that operates
on a Mera data object composes inside it, there is nothing extra to wire up. That includes
[`getvar`](@ref), reductions like [`msum`](@ref) / [`center_of_mass`](@ref) /
[`bulk_velocity`](@ref), spatial selections like [`subregion`](@ref) / [`shellregion`](@ref),
[`projection`](@ref) (see below), and **masking** via the `mask=` keyword that most
reductions accept.

For example, the mass of the *dense* gas (and its fraction) at every output, a boolean
mask built from the snapshot and fed straight to `msum`:

```julia
tsm = timeseries(run, d -> begin
        mask = getvar(d, :rho) .> 3.0
        (m_total = msum(d, :Msol),
         m_dense = msum(d, :Msol, mask = mask),
         f_dense = msum(d, :Msol, mask = mask) / msum(d, :Msol))
     end; time_unit = :standard)

@show columns(tsm).f_dense        # climbs as the shock sweeps up gas
```

```
timeseries: 43 snapshot(s) from "/path/to/simulations/RAMSES/timeseries_sedov3d" (ramses outputs, :hydro)
  [1/43] output 00001  t=0.0
  [2/43] output 00002  t=0.00190149160138667
  [3/43] output 00003  t=0.00382617662811849
  [4/43] output 00004  t=0.00582258615038758
  [5/43] output 00005  t=0.00762189886604514
  [6/43] output 00006  t=0.00956172839168323
  [7/43] output 00007  t=0.011465617808185
  [8/43] output 00008  t=0.0134691470519559
  [9/43] output 00009  t=0.0152094429580139
  [10/43] output 00010  t=0.0171933573713672
  [11/43] output 00011  t=0.0190567362086104
  [12/43] output 00012  t=0.0209742080027688
  [13/43] output 00013  t=0.0229433010045521
  [14/43] output 00014  t=0.0247577804990538
  [15/43] output 00015  t=0.0266108013141166
  [16/43] output 00016  t=0.0285010150318683
  [17/43] output 00017  t=0.0304271849196818
  [18/43] output 00018  t=0.0323881761853519
  [19/43] output 00019  t=0.0343829292608117
  [20/43] output 00020  t=0.0361835791446422
  [21/43] output 00021  t=0.0380094638913991
  [22/43] output 00022  t=0.0400929885783868
  [23/43] output 00023  t=0.0419705117863675
  [24/43] output 00024  t=0.0438714711464341
  [25/43] output 00025  t=0.0457953538293654
  [26/43] output 00026  t=0.0477416704517913
  [27/43] output 00027  t=0.0494627315521356
  [28/43] output 00028  t=0.0514498685796051
  [29/43] output 00029  t=0.0532059811866307
  [30/43] output 00030  t=0.0552324558372454
  [31/43] output 00031  t=0.0570223817188336
  [32/43] output 00032  t=0.0590868269537074
  [33/43] output 00033  t=0.060909407634173
  [34/43] output 00034  t=0.0627468580899311
  [35/43] output 00035  t=0.0648647275639115
  [36/43] output 00036  t=0.0667333108889966
  [37/43] output 00037  t=0.0802013577248387
  [38/43] output 00038  t=0.100237444220885
  [39/43] output 00039  t=0.120138877078517
  [40/43] output 00040  t=0.140291777136367
  [41/43] output 00041  t=0.160219284091875
  [42/43] output 00042  t=0.180206826061666
  [43/43] output 00043  t=0.20044896107714
(columns(tsm)).f_dense = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0027497165662009587, 0.001660435210383618, 0.03024386313504944, 0.140885107600832, 0.28706487334766145, 0.33519677427400413, 0.34251067214951536, 0.33610199556507525, 0.36393986186171234]
```

```
43-element Vector{Float64}:
 0.0
 0.0
 0.0
 0.0
 0.0
 0.0
 0.0
 0.0
 0.0
 0.0
 0.0
 0.0
 0.0
 ⋮
 0.0
 0.0
 0.0
 0.0027497165662009587
 0.001660435210383618
 0.03024386313504944
 0.140885107600832
 0.28706487334766145
 0.33519677427400413
 0.34251067214951536
 0.33610199556507525
 0.36393986186171234
```

The same pattern covers "mass inside a sphere over time" (`subregion(d, :sphere, …)` then
`msum`), "centre-of-mass drift" ([`center_of_mass`](@ref)), kinematics
([`bulk_velocity`](@ref)), and so on, each is just a one-line reducer.

## Watching the blast evolve: projections over time

The reducer can return *anything*, so it can return a [`projection`](@ref). This makes a
projection a natural per-snapshot reduction: the small 2-D map is kept while the heavy AMR
data of that snapshot is freed before the next is read. Reducing each output to its
column-density map gives a **time-series of maps**, the frames of a movie:

```julia
movie = timeseries(run,
                   d -> projection(d, :sd, verbose=false).maps[:sd];
                   outputs = [1, 7, 13], time_unit = :standard)

frames = columns(movie).value      # a vector of 2-D maps, one per output
println("number of frames : ", length(frames))
println("frame size       : ", size(frames[1]))
println("peak Sigma/frame : ", round.(maximum.(frames), sigdigits=4))
```

```
timeseries: 3 snapshot(s) from "/path/to/simulations/RAMSES/timeseries_sedov3d" (ramses outputs, :hydro)
  [1/3] output 00001  t=0.0
  [2/3] output 00007  t=0.011465617808185
  [3/3] output 00013  t=0.0229433010045521
number of frames : 3
frame size       : (64, 64)
peak Sigma/frame : [0.5, 0.6127, 0.6638]
```

That stack of maps is what a movie is made of. Two ways to go from here:

* hand it to a `MeraMovie` and then [`savemovie`](@ref), which writes the GIF
* or skip the loop entirely: [`getmovie`](@ref) does exactly this reduction for you, with the
  frame bookkeeping already wired up, and adds camera motion across the series (`angles` for a
  turn at each snapshot, `sweep` for turning as time passes)

`timeseries` remains the escape hatch for a frame `getmovie` cannot produce, because the reducer
can return anything: a [`slice`](@ref), a profile, a scalar. `getmovie` only makes projections.

Laid side by side, the maps show the shell sweeping outward through the box:

![Column-density projection of the Sedov blast at outputs 1, 7 and 13: a uniform box, then an expanding shell, then a strong shock structure.](assets/timeseries/blast_montage.webp)

Return a scalar instead when you only need a number per snapshot, for example the peak
column density over time, `d -> maximum(projection(d, :sd, verbose=false).maps[:sd])`.

## Physical time and cosmological runs

The `time` column is **physical** by default, Myr (from [`gettime`](@ref)), not code units,
so a time-series plots against a meaningful axis straight away. Choose another unit with
`time_unit` (`:Gyr`, `:yr`, …), or `time_unit = :standard` for code units (as the
dimensionless Sedov fixture above).

A **cosmological** run is detected automatically ([`iscosmological`](@ref)) and gets two extra
columns, `redshift` (`z = 1/aexp − 1`) and `aexp`, so you can plot any quantity against
redshift directly. The `time` column then holds the **age of the universe** in Myr.

## Selecting which outputs

`outputs` takes `:all` (the default), a range (`1:5`), or an explicit list (`[1, 7, 13]`).
Numbers that are not present on disk are silently skipped, so a half-finished run or a
gap in the output sequence is handled without special-casing.

## Keeping memory bounded

`timeseries` already loads one snapshot at a time and frees it before the next. Two more
levers cut the memory of *each* load, the main thing to reach for on a RAM-limited
machine or with large outputs:

```julia
tssel = timeseries(run, d -> length(d.data);
                   outputs = 1:5,
                   lmax = 5,
                   xrange = [0.4, 0.6], yrange = [0.4, 0.6], zrange = [0.4, 0.6],
                   time_unit = :standard, verbose = false)

println(tssel)
```

```
Table with 5 rows, 3 columns:
output  time        value
─────────────────────────
1       0.0         512
2       0.00190149  512
3       0.00382618  512
4       0.00582259  512
5       0.0076219   512
```

Snapshots are processed **sequentially**, so the loop never multiplies memory across
outputs; the loaders themselves respect `JULIA_NUM_THREADS` (cap it at 4 on a laptop).

## Visualise the evolution

Peak density rises as the blast forms; total mass is conserved (shown relative to its
initial value); the AMR cell count grows as refinement tracks the shock.

```julia
using CairoMakie

fig = Figure(size = (900, 320))
ax1 = Axis(fig[1,1]; title = "peak density",  xlabel = "time [code]", ylabel = "rho_max")
ax2 = Axis(fig[1,2]; title = "mass / mass[1]", xlabel = "time [code]", ylabel = "M/M0")
ax3 = Axis(fig[1,3]; title = "AMR cells",      xlabel = "time [code]", ylabel = "ncells")
lines!(ax1, t, rho); scatter!(ax1, t, rho)
lines!(ax2, t, m ./ m[1])
ylims!(ax2, 0.99, 1.01)          # the mass changes by round-off only
lines!(ax3, t, Float64.(nc)); scatter!(ax3, t, Float64.(nc))
fig
```

![](timeseries_files/timeseries_15_1.webp)

## From mera files

If you have converted a run to mera files with [`savedata`](@ref), point `timeseries` at
the folder of `output_*.jld2` files and set `mera_files=true`. The reducer and the
resulting table are identical, mera files are typically several times smaller and faster
to read. A region (`xrange`, `yrange`, `zrange`) is cut out of them as well; Mera 1.12.1 and older
ignore it here and return the whole box. `lmax` has no effect, a mera file holds the cells it was
saved with.

## Other data types, gravity, particles, clumps, RT

Set `datatype` to pick the loader. Radiative-transfer data (`:rt`) is a first-class type;
mera files round-trip RT too (`savedata`/`loaddata` support it), so the mera path works
the same way. On the Strömgren-sphere test run, the total photon density grows as the
source ionizes its surroundings.

For particles or clumps, use `datatype=:particles` / `:clumps` and reduce the relevant
fields (e.g. `d -> length(d.data)` for a clump count, or a particle-mass sum).

## A custom loader

For full control over how each snapshot is read, specific variables, a different data
type, special keywords, pass a `loader` (`info -> data`). It overrides the built-in
loading, e.g. `loader = info -> gethydro(info, [:rho]; lmax = 6)`.

## Options

Makie exports a function `timeseries` too. In a script that loads both, write
`Mera.timeseries(...)`, or add `using Mera: timeseries` as in the first cell of this page.

| keyword | default | meaning |
|---------|---------|---------|
| `datatype` | `:hydro` | `:hydro`, `:gravity`, `:particles`, `:clumps`, or `:rt` |
| `outputs` | `:all` | `:all`, a range, or a vector of output numbers |
| `mera_files` | `false` | read `output_*.jld2` mera files instead of RAMSES outputs |
| `loader` | `nothing` | custom `info -> data` (overrides `datatype`/ranges/`lmax`) |
| `lmax` | `info.levelmax` | max AMR level to read (hydro/gravity) |
| `xrange`,`yrange`,`zrange`,`center`,`range_unit` | full box | spatial selection → less RAM |
| `time_unit` | `:Myr` | unit of the `time` column, physical by default; `:standard` for code units (see [`gettime`](@ref)). Cosmological runs also get `redshift`/`aexp` columns |
| `verbose` | `true` | per-snapshot progress |
| `notify` | `false` | call [`notifyme`](@ref) when finished |

## See also

- [`checkoutputs`](@ref), list the outputs available in a run.
- [`gethydro`](@ref), [`loaddata`](@ref), the per-snapshot loaders.
- [`savedata`](@ref), convert RAMSES outputs to mera files.
- [`gettime`](@ref), the value in the `time` column.
