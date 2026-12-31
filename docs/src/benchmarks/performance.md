# Performance

Two things dominate the time in simulation analysis: **reading the data** and
**projecting it**. This page is the evidence for how Mera handles both, so you can
judge it on numbers rather than adjectives.

To measure your own machine instead, go to [Run Your Own Benchmarks](run_your_own.md).

!!! note "Where these numbers come from"
    Intel Xeon Gold 6534, 32 threads, 1511 GB RAM, btrfs, Julia 1.12.7, 24 compute and
    24 GC threads.

    The data is a production Milky-Way run from the AVALON simulation suite
    (Behrendt et al., in preparation), output 390: `ncpu = 5120`, 20489 files, 53.18 GB on
    disk, `levelmax = 13`, 5.9 pc finest cell. All three components converted. These are
    real research data at full resolution, not a synthetic case chosen to look good.

    The same series was run four times on this machine, each time with a newer RAMSES
    reader. The raw reports are in the repository, one directory per run and one
    subdirectory per refinement level, so every figure quoted here can be checked against
    the run that produced it:

    | stage | Mera | raw reports |
    |---|---|---|
    | September 2026 | 1.8.0 | [`server_L13_output390`](https://github.com/ManuelBehrendt/Mera.jl/tree/master/benchmark_results/server_L13_output390) |
    | sorted columns | `c35774d2a` | [`server_L13_output390_sorted`](https://github.com/ManuelBehrendt/Mera.jl/tree/master/benchmark_results/server_L13_output390_sorted) |
    | + jump to own block | `92e1d1ef1` | [`server_L13_output390_seek`](https://github.com/ManuelBehrendt/Mera.jl/tree/master/benchmark_results/server_L13_output390_seek) |
    | + less memory | `d9e02aaf9` | [`server_L13_output390_memory`](https://github.com/ManuelBehrendt/Mera.jl/tree/master/benchmark_results/server_L13_output390_memory) |

    Unless a section says otherwise, the numbers are from the last stage, the current reader.

    **The page cache was warm.** The machine has 1.5 TB of RAM, so after the first pass the
    whole snapshot sat in memory and the reads below hardly touched the disk. They measure
    parsing and building tables, not disk speed. A GB here is 1024³ bytes, as Mera's
    reports print it.

    The **reading, memory and disk** sections below come from this setup. The sections on
    **projections**, on **quantities**, on **profiles and phase diagrams** and on **regions and
    selections** are separate measurements on a laptop, an Apple M2 Pro with `mw_L10` output 300,
    and say so where they appear; the two are never mixed in one table.

    **This is one simulation on one machine.** A deeply refined run with 5120 CPU files
    on local storage. Its AMR structure, its file count and its filesystem all shape the
    numbers below, and a run built differently will not reproduce them. Ratios travel
    between machines better than absolute times do, but neither travels unconditionally,
    so see [Where this may not hold](#Where-this-may-not-hold) before carrying anything
    here to your own setup.

    Every number below is produced by a function you can run on your own data.

## In short

- **Reading RAMSES got much faster.** At full resolution, reading the hydro data takes
  19.5 s with the best thread count, against 442 s in September 2026. All three
  components take 37 s instead of 515 s, with half the peak memory.
- **Reading RAMSES needs threads.** With one thread the same hydro read takes 44 s.
  Threads now make it 2 to 4.9 times faster, depending on how much you read.
- **A MERA file needs no threads.** [`loaddata`](@ref) reads on one thread, and it loads
  all three components in 21 s. That is faster than the RAMSES read with 16 threads
  (37 s), and twice as fast as the RAMSES hydro read alone on one thread.
- **A MERA file is 76% smaller and one file instead of 20489**, and loading it allocates
  half as much memory.
- **The gap is smaller than it was.** In September a MERA file was read 23 times faster
  than the RAMSES output. Now it is 1.8 times faster at full resolution. The MERA side did
  not get slower (22.7 s then, 21.1 s now); the RAMSES reader caught up.
- **Quantities, profiles, phase diagrams, regions and selections use all threads.** On a laptop,
  the velocity around an axis for 28 million cells takes 0.11 s with 8 threads, a phase diagram
  0.2 s, and a sphere is cut out in 0.12 s with 4. The results are the same with any number of
  threads.

## The simulation: what a reader has to work through

The numbers below make more sense once you know how this snapshot is built. It holds
167 million leaf cells on eight levels, from 750 pc cells at level 6 to 5.9 pc cells at
level 13, spread over 5120 domains. Each domain writes one file per component.

![Finest refinement level along the line of sight](../assets/benchmarks/levelmap.webp)

*The finest level along each line of sight, from the cells loaded with `lmax = 13`. The disk
is refined to 5.9 pc; the gas around it stays coarse. Scripts and data:
[`server_L13_output390_amr`](https://github.com/ManuelBehrendt/Mera.jl/tree/master/benchmark_results/server_L13_output390_amr) (`levelmap_run.jl`, `levelmap_figure.jl`).*

[`amroverview`](@ref) of the `InfoType` gives the structure without reading a single cell.
It reads only the headers of the amr files, which list for every level how many grids of
each domain a file holds. On this machine, with the files in the page cache, that takes
0.5 s for all 5120 files:

```julia
info = getinfo(390, "/path/to/L13_SN5_CD_only")
ov = amroverview(info)          # prints cells per level, no cell read
amrplot(ov, unit=:pc)           # the figure below, needs a Makie backend
```

![AMR structure of the snapshot](../assets/benchmarks/amr_structure.webp)

*Left: the cells you get with each `lmax`, split by the level they sit on, in the colours of
the map above. Middle: the cells each of the 5120 domains owns on every level. Right: the
grids the files hold for their own domain and as copies of other domains, with the share of
empty blocks. The header counts and the script that draws this figure from them
(`amroverview_run.jl`, `amrplot_figure.jl`) are in the same folder.*

Three things in this structure shape the reading times on this page:

- **Half of all cells sit on the finest level.** Going from `lmax = 12` to `lmax = 13`
  takes the cells from 90 to 167 million, 1.86 times as many. The fastest hydro read grows
  by about the same factor, from 10.9 s to 19.5 s. Reading cost follows the cells you load.
- **Almost every block in a file is empty.** For every level, each file holds one block for
  each of the 5120 domains and the 6 boundary regions: its own grids, and copies of grids of
  the domains next to it.
  Between 99.5 % and 99.7 % of these blocks are empty. Of the grids the files do hold,
  39 % are copies. A reader needs neither, which is why jumping straight to the own block
  saved so much.
- **Every domain has work on the fine levels.** At level 9 and finer, more than 5090 of the
  5120 domains own cells, so the files carry similar amounts of data and threads share the
  work evenly. On the coarsest levels fewer domains own cells (463 at level 6), but those
  levels hold little data.

## Disk: a MERA file is 76% smaller on this simulation

The most checkable claim first, because it needs no timing and no special hardware. One
`du` reproduces it.

| output 390, all components | RAMSES | MERA `.jld2` | |
|---|---:|---:|---|
| size on disk | 53.18 GB | 12.73 GB | **76% smaller, 4.2x** |

Hydro, gravity and particles on both sides, plus the AMR files the RAMSES side needs to
describe its grid. The snapshot splits as hydro 24.94 GB (47%), gravity 17.52 GB (33%),
AMR 10.66 GB (20%) and particles 65 MB (0.1%).

### Where the saving comes from, and why it is simulation specific

It is not mainly compression. Two separate things are happening, and only one of them is:

1. **A MERA file stores only leaf cells.** RAMSES output holds the whole AMR hierarchy,
   every internal grid of the tree as well as the cells you analyse. Mera keeps a cell
   only where it is not refined further, so the internal levels are never written.
2. **What remains is LZ4 compressed.**

Measured separately on a small public fixture, by saving once with `compress=false` and
once normally:

| | size | |
|---|---:|---|
| RAMSES, hydro + AMR | 1.6 MB | |
| MERA, uncompressed | 625.6 KB | leaf cells only, **61% of the reduction** |
| MERA, LZ4 | 295.7 KB | compression adds the rest |

So the larger share comes from **not storing the tree**, and that share depends entirely
on the AMR structure. A deeply refined run carries many internal grids and loses a lot by
dropping them; a shallow or nearly uniform run carries few and would save much less. The
76% above is a property of this simulation as much as of the format.

Check yours the same way:

```julia
gas = gethydro(getinfo(output, path))
savedata(gas, "/tmp/raw",  :write, compress=false)   # leaf cells, no compression
savedata(gas, "/tmp/lz4",  :write)                   # and compressed
```

The two effects also explain why the read is fast: a MERA file has less to read *and*
less to reconstruct, because there is no hierarchy to walk.

## Projection: threads help tilted views, and several quantities at once

One light map along a box axis gains little from more threads. This is published here because it is
the result most people get wrong.

| workload | 1 thread | 2 | 4 | 8 | speedup |
|---|---:|---:|---:|---:|---:|
| one variable, `:sd`, along a box axis | 0.29 s | 0.26 s | 0.26 s | 0.22 s | **1.3x** |
| ten variables in one call, along a box axis | 5.12 s | 2.81 s | 1.75 s | 1.22 s | **4.2x** |
| one variable, tilted view, `binning=:overlap` (the default) | 9.73 s | 5.05 s | 2.92 s | 2.47 s | **3.9x** |
| one variable, tilted view, `binning=:exact` | 185 s | 109 s | 62 s | 36 s | **5.1x** |

*Apple M2 Pro, 12 cores, `mw_L10` output 300, 28.3M cells, 8 Julia threads, Mera 1.16. The first two
rows are `benchmark_projection_hydro(gas, [1,2,4,8], 3)`; the ten variables are velocities and
dispersions such as `:v`, `:σ` and `:vr_cylinder`. The tilted views are
`projection(gas, :sd; inclination=60, azimuth=30, center=[:bc], binning=..., max_threads=...)`. The last
row is from Mera 1.13, and the step that takes most of its time has not changed since. A laptop
measurement, not the server run the rest of this page uses: the point here is how the work is
divided, which does not depend on the machine.*

Along a box axis, a projection has two steps, and the threads share each of them in another way:

1. **The quantities**, such as the mass, a temperature or a velocity around the centre. Each thread
   computes them for a part of the cells, see [the next section](#Quantities:-every-thread-helps).
2. **The maps.** This step divides the work **by variable**: `min(max_threads, nthreads(),
   number_of_variables)` threads work at the same time, and each adds up one map.

A single map of `:sd` needs little of the first step, and in the second step one thread does all the
work, whatever you offer it. Ten velocities and dispersions have enough to do in both. Up to Mera 1.15 only
the second step used threads, and the same call took 3.4 s with 8 of them.

The rotated and off-axis deposit kernels divide **by cell** instead, so there a single
quantity does use every thread. Each thread gets a part of the cells with similar work. Up to
Mera 1.12.1 each got the same number of cells, and because a coarse cell covers many more pixels
than a fine one, most threads waited for the one with the coarse cells: the same two maps gained
only 1.5x and 3.4x with 8 threads.

Along a box axis, the deposit adds up the cells of each column before it spreads them over the map,
since December 2026. With one thread, a single `:sd` map takes a fifth of the 1.56 s measured in
September 2026, and the ten variables a quarter of the 21.0 s, to which faster positions and radii
(since 1.15) add their part. How much the deposit gains depends on the AMR structure of the simulation,
not on the map's pixel size: a level gains when many of its cells lie behind each other along the
line of sight, as in a uniform grid or a disc seen edge-on. A level whose cells form a thin sheet
across the view, or small patches one cell deep, gains little, and with fewer than two cells per
column on average Mera deposits cell by cell as before. A call allocates 1.3 GiB for one variable and
12.9 GiB for the ten, everything added up, and 0.7 and 9.4 GiB with one thread.

The practical consequence is one line, and it buys twice: the data is walked once instead
of four times, **and** four maps can be added up at the same time.

```julia
proj = projection(gas, [:sd, :T, :vx, :vy])    # one pass, and four threads' worth of work
```

## Quantities: every thread helps

| call | 1 thread | 2 threads | 4 | 8 |
|---|---:|---:|---:|---:|
| `getvar(gas, :entropy_specific)` | 0.80 s | 0.42 s | 0.22 s | **0.14 s** |
| `getvar(gas, :vϕ_cylinder, :km_s; center=[:bc])` | 0.56 s | 0.29 s | 0.15 s | **0.11 s** |
| six quantities in one call | 0.74 s | 0.44 s | 0.25 s | **0.17 s** |
| a quantity of your own with a logarithm, `rowwise=true` | 0.23 s | 0.13 s | 0.07 s | **0.06 s** |
| `getvar(gas, :r_sphere, :kpc; center=[:bc])` | 0.07 s | 0.04 s | 0.03 s | **0.02 s** |
| `getvar(gas, :T, :K)` | 0.008 s | 0.012 s | 0.009 s | 0.008 s |

*The same laptop and the same data as above, Mera 1.16. The six quantities are `:rho`, `:T`,
`:vϕ_cylinder`, `:mach`, `:mass` and `:jeanslength`. With one thread the times are those of Mera 1.15,
which used one thread for all of this.*

Each thread takes 131 072 cells at a time and computes all quantities of the call for them. How much
this helps depends on the quantity. An angle, a logarithm or a power needs many steps for each cell, and
these the threads share. The temperature is only a division and a factor here: it waits for the memory
of the computer, not for the processor, and is ready in a hundredth of a second anyway.

`projection`, `profile`, `phase` and the selections get their quantities in the same way. A quantity of
your own takes part if you add it with `rowwise=true`, see
[Your own quantities](../multi-threading/multi-threading_intro.md#Your-own-quantities).

**The values do not change** with the number of threads, not even in the last digit.

## Profiles and phase diagrams: every thread helps

| call | Mera 1.14 | 1.15, 1 thread | 2 threads | 4 | 8 |
|---|---:|---:|---:|---:|---:|
| `phase(gas, :rho, :T)`, both axes `:log` | 3.62 s | 0.63 s | 0.38 s | 0.24 s | **0.17 s** |
| the same with `:vx` and `cstat=:full` | 8.50 s | 2.00 s | 1.19 s | 0.75 s | **0.54 s** |
| `profile(gas, :r_cylinder)`, the mass in rings | 1.11 s | 0.44 s | 0.39 s | 0.36 s | **0.34 s** |
| `profile(gas, :r_cylinder, :rho)` | 2.45 s | 1.69 s | 1.11 s | 0.75 s | **0.60 s** |
| `profile(gas, :rho, :T; scale=:log)` | 2.34 s | 1.82 s | 1.09 s | 0.71 s | **0.54 s** |

*Apple M2 Pro, 12 cores, `mw_L10` output 300, 28.3M cells, Julia 1.13.5, December 2026. The time
includes the quantities themselves, such as the radius and the temperature. Mera 1.14 used one
thread for all of this.*

Two changes make the difference. Mera used to search the bin of every cell among the edges of the
bins; now it computes the bin, and looks at the edges only to be sure. And the threads share the
work: first the cells, to find their bins, then the bins, to compute the mean, the median and the
other statistics of each. A call also allocates less memory, between a sixth and a half of what it
allocated before.

**The numbers do not change**, not even in the last digit, whatever the number of threads. The cells
of a bin are always added up one after the other, in the order of the data. This is why a profile of
the mass alone, which is nothing but a sum, gains little from more threads. The median needs sorted
values, and there every thread can sort another bin.

## Regions and selections: every thread helps

| call | Mera 1.14 | 1.15, 1 thread | 2 threads | 4 |
|---|---:|---:|---:|---:|
| `subregion(gas, sphere(10))` | 0.44 s | 0.39 s | 0.22 s | **0.12 s** |
| the same with `split=false`, whole cells | 0.27 s | 0.15 s | 0.09 s | **0.06 s** |
| the same with `refine=1`, a finer edge | 7.29 s | 1.52 s | 1.03 s | **0.78 s** |
| `subregion(gas, cylinder(10, 2; axis=[1, 0.4, 0.7]))` | 0.60 s | 0.56 s | 0.31 s | **0.15 s** |
| `shellregion(gas, :cylinder; radius=[3, 10], height=2, …)` | 0.50 s | 0.38 s | 0.19 s | **0.10 s** |
| `getmask(gas, sphere(10))` | 0.14 s | 0.07 s | 0.04 s | **0.02 s** |
| `filterdata(gas, Above(:rho, x))`, half of the cells | 0.19 s | 0.10 s | 0.07 s | **0.06 s** |

*The same laptop and the same data as above. All lengths are in kpc, and the sphere holds 10.1 million
of the 28.3 million cells. Mera 1.14 used one thread for all of this.*

Each thread tests a part of the cells, 131 072 rows at a time, refines the cells at the edge, and
copies the chosen rows. `filterdata` gains the least, because it mostly copies, and copying soon keeps
the memory of the computer busy. A call also allocates less: 1.3 instead of 2.2 GB for the sphere, and
1.6 instead of 2.7 GB for `filterdata`.

**The result does not change** with the number of threads: the same rows in the same order, with the
same numbers.

## Reading RAMSES: four stages of the reader

Same snapshot, same machine, same settings, at full resolution (`lmax = 13`):

| | September 2026 | sorted columns | + jump to own block | + less memory |
|---|---:|---:|---:|---:|
| hydro, 1 thread | 709.6 s | 379.2 s | 73.2 s | **44.4 s** |
| hydro, fastest thread count | 442.1 s | 59.6 s | 31.8 s | **19.5 s** |
| all three components, at the sweet spot | 514.9 s | 126.0 s | 57.5 s | **37.1 s** |
| allocated, all three components | 665.4 GB | 356.9 GB | 244.5 GB | **93.0 GB** |
| peak resident memory | 115.2 GB | 120.7 GB | 180.4 GB | **58.1 GB** |
| garbage collection | 61.8 s | 26.3 s | 8.0 s | **4.7 s** |

*`benchmark_levels(path, 390; runs=3)`. "All three components" is the read of hydro,
gravity and particles that the conversion starts from, at the sweet spot the run's own
thread sweep found: 16 threads, except 8 threads in the jump-to-own-block run.*

![Four stages of the RAMSES reader](../assets/benchmarks/reader_stages.webp)

Each stage removed one cost:

1. **Sorted columns.** A reader returns a table sorted by level and cell position. The old
   code sorted it row by row, and a table with more than 10 columns falls off the
   compiler's fast path for tuples, so every row was built with run-time dispatch. Now the
   order is found once and applied to one column after the other, on several threads.
2. **Jump to own block.** For every level, each RAMSES file holds one block per domain, and most
   of these blocks are empty. The reader used to skip them record by record, about 10⁴
   seeks per level and file for 5120 domains. Now it computes where its own block starts
   and jumps there. If the file does not look as expected, it reads it record by record as
   before. This stage also makes a read with a small `lmax` cheap, because the skipping
   cost was paid for every level read, in every file, however little data it held.
3. **Less memory.** The faster threads of stage 2 held more data at the same time, and
   the peak memory rose to 180 GB. Now each thread stores its cells in columns made of
   large chunks, and the table is written from these chunks straight into sorted order.
   The cells are no longer held twice or three times on the way, so the peak fell to
   58 GB and the read got faster again.

The result is the same table in every stage. The tests compare it bit for bit.

### Threads now pay, up to about 16

| threads | 1 | 2 | 4 | 8 | 16 | 24 |
|---|---:|---:|---:|---:|---:|---:|
| hydro at `lmax = 13` | 44.4 s | 30.2 s | 23.8 s | 20.8 s | **19.5 s** | 19.6 s |
| share of the best time | 44% | 64% | 82% | 94% | 100% | 99% |

Reading gains **2.3 times from 1 to 16 threads**, and 24 threads is as fast as 16. In
September the same sweep gained 1.6 times and 24 threads was slower than 16.

How much threading helps depends on how much you read:

| `lmax` | 1 thread | fastest | speedup |
|---:|---:|---:|---:|
| 6 | 1.80 s | 0.53 s | 3.4x |
| 7 | 3.22 s | 0.66 s | **4.9x** |
| 8 | 6.73 s | 2.05 s | 3.3x |
| 9 | 8.85 s | 4.26 s | 2.1x |
| 10 | 9.97 s | 4.87 s | **2.0x** |
| 11 | 15.08 s | 7.00 s | 2.2x |
| 12 | 24.81 s | 10.94 s | 2.3x |
| 13 | 44.41 s | 19.47 s | 2.3x |

#### The fastest count is not always the one to use

The curve is flat at the top, so the fastest point is poor value. **Going from 8 to 16
threads costs twice the cores for 6% less time.** Four threads already reach 82% of the
best time.

Mera reports two points for this reason. `sweet_spot` is the smallest count within 5% of
the fastest, `economical` the smallest within 10%. Here 8 threads missed the 5% band by
0.3 s, which is what pushed the sweet spot to 16; the economical point is 8.

Prefer the economical point whenever the machine is shared or other snapshots are waiting.

#### Several snapshots at once

In September, reading two snapshots at once with 8 threads each was 1.71 times faster
than reading them one after the other with 16 threads each. Each stage of the reader
changed that result. Reading hydro of outputs 250 and 390 at `lmax = 11` with a budget of
16 threads:

| stage | one at a time, 16 threads each | two at once, 8 threads each |
|---|---:|---:|
| September 2026 | 303.1 s | **177.4 s** |
| sorted columns | 101.4 s | **72.8 s** |
| + jump to own block | 29.9 s | 28.2 s |
| + less memory | **15.4 s** | 22.8 s |

With the current reader one such read takes about 7 s. That is too short for this test:
"two at once" starts two new Julia processes, and each pays 2.4 s to start and load Mera,
plus compiling the reader on its first call. So the last row does not show that separate
processes are slower. It shows that at this size there is nothing left to win with them.

For full-resolution reads of many snapshots, both ways can work: one process with many
threads, or several processes with fewer threads each. Two things decide it on your
machine. **Memory**: N reads at the same time need N times the peak, 58 GB each at full
resolution here. And **your filesystem**, see below. Measure it, it takes a few minutes
with
[`benchmark_results/parallel_outputs.jl`](https://github.com/ManuelBehrendt/Mera.jl/blob/master/benchmark_results/parallel_outputs.jl).

#### Where this may not hold

Everything above is one simulation on one machine, and three of its properties are doing
real work in the result. Check yours before assuming the conclusion transfers.

**File count.** This snapshot has `ncpu = 5120` and 20489 files. Opening and walking them
is a large share of the read, and it is the part the jump to the own block made cheap. A run with
`ncpu` in the tens has far less of it, so the thread sweep will look different.

**The AMR structure.** How much data sits at each level decides how the cost divides
between walking the hierarchy and building the table. A shallower or more uniformly
refined run will not give the same curve across `lmax`.

**The filesystem, and the page cache.** These measurements are on local btrfs with the
whole snapshot in the page cache, so the disk was hardly used. On Lustre, GPFS or NFS,
thousands of file opens become round trips to a shared metadata server, and reading from
disk can dominate instead. Then more threads or more processes may *hurt* rather than
help, because they contend for the same storage.

Where the RAMSES time goes at full resolution:

| component | time |
|---|---:|
| hydro | 21.0 s ± 1.1 s |
| gravity | 18.4 s ± 0.6 s |
| particles | 1.0 s ± 1.2 s |
| **total** | **40.4 s** |

*`benchmark_report(path, 390; runs=3)` at `lmax=13`, 16 threads, the sweet spot its own
sweep found.*

## Reading a MERA file: one thread, no parsing

`savedata` writes a MERA file holding the already-parsed table. Reading a RAMSES output
parses every per-CPU Fortran file and rebuilds the table, every single time.
[`loaddata`](@ref) reads the MERA file with **one thread**: it loads the stored table and
decompresses it, with nothing to parse.

Same snapshot, same three components, same data in memory at the end:

| hydro + gravity + particles, `lmax = 13` | RAMSES output | MERA file | |
|---|---:|---:|---|
| time | 37.1 s, 16 threads | **21.1 s, 1 thread** | **1.8x faster** |
| allocated getting there | 93.0 GB | **47.4 GB** | **2.0x less** |
| garbage collection | 4.7 s | 2.0 s | |
| size on disk | 53.18 GB | **12.73 GB** | **76% smaller** |
| files | 20489 | **1** | |

Converting cost 20.2 s for the write, on top of one read it had to do anyway, so it pays
for itself after **3.6 re-reads**.

The comparison above gives RAMSES 16 threads and the MERA file one. Without threads the
RAMSES side falls further behind: **the hydro data alone takes 44.4 s on one thread**,
twice as long as the MERA file needs for all three components.

So a MERA file is worth having for four reasons, and speed on a big server is no longer
the main one:

- **No threads needed.** One thread reads it as fast as 16 threads read the RAMSES output.
  That helps on a laptop, in a notebook, and when many processes share a machine.
- **Smaller on disk.** 4.2 times smaller here, see the Disk section above.
- **One file instead of 20489.** Easy to copy, archive and share, and gentle on
  filesystems that limit the number of files.
- **Less memory churn.** Loading it allocates half as much.

**From a cold disk, the size matters more.** All reads on this page came from the page
cache. When the data has to come from disk, the RAMSES read moves 53 GB and the MERA read
12.7 GB. This was not measured on the server, so no factor is given here. On a laptop it was: with the
files of `mw_L10` (28 million cells) on an external disk that reads 350 MB per second, and none of
them in memory, the gas took 18 s from the RAMSES output with one thread, 22 s with four, and 4.5 s
from the MERA file. *Mera 1.16, `gethydro` and `loaddata`, each measured twice.*

### The speedup depends on how much you ask for

Measured across every refinement level of the same snapshot, current reader:

| `lmax` | RAMSES read | MERA re-read | speedup | MERA file |
|---:|---:|---:|---:|---:|
| 6 | 1.49 s | 0.10 s | **15x** | 74.8 MB |
| 7 | 2.04 s | 0.19 s | 11x | 180.0 MB |
| 8 | 4.63 s | 2.36 s | 2.0x | 819.4 MB |
| 9 | 8.26 s | 3.17 s | 2.6x | 1.70 GB |
| 10 | 9.74 s | 3.78 s | 2.6x | 2.19 GB |
| 11 | 14.22 s | 6.27 s | 2.3x | 3.48 GB |
| 12 | 24.63 s | 11.83 s | 2.1x | 6.83 GB |
| 13 | 37.09 s | 21.07 s | **1.8x** | 12.73 GB |

*RAMSES read of all three components at the sweet spot, 16 threads (24 at `lmax = 8`);
MERA re-read on one thread, warm.*

![Cost against refinement level](../assets/benchmarks/levels_overview.webp)

In September the RAMSES read cost 51 s even at `lmax = 6`. Most of it was skipping empty
blocks record by record, in each of the 20489 files and for every level read, whatever
data the level held. The jump to the own block removed that cost, so the RAMSES curve now falls with
the request, as the MERA curve does. The large ratios at low `lmax` come from the cost of
opening 20489 files at all, which the MERA file does not have.

Which number applies to you depends on what you read. **Full resolution is the case a
published result rests on**, and there the honest figure is 1.8x with 16 threads against
one.

### When converting pays, and when it does not

The measurement above reads **the whole box at every level**, which is the most expensive
thing you can ask RAMSES for. It is a ceiling on cost, not a typical workload, and whether it
describes yours depends on how you read.

**Full resolution is the normal case for a result you intend to publish.** The refinement
is where the physics is, so an analysis of a galaxy needs the levels that resolve it.
Reading at a reduced `lmax` is for a quick look, or for regions that are genuinely coarse
anyway, the low-density gas outside the galaxy in the run measured here.

**RAMSES can read part of a box; a MERA file gives all its cells.** RAMSES output is
decomposed along a Hilbert curve, so asking `gethydro` for a subregion opens only the CPU
files whose domains intersect it and never touches the rest. A MERA file holds one table:
[`loaddata`](@ref) accepts `xrange` and friends, but it reads all the cells and then
cuts in memory, and it has no `lmax` option.

What `loaddata` can leave out are quantities. `loaddata(250, path, :hydro; vars=[:rho])` reads
only the density and the positions of the cells. For 28 million cells with seven quantities,
on a laptop, this takes 0.18 s instead of 0.45 s, and the table needs 1.1 GB instead of 2.5 GB.

That sounds like a limitation, and it stops being one as soon as you stop thinking of a
MERA file as a copy of the snapshot. **Make the file be the selection.** Use the RAMSES
partial read once, for exactly the data you keep coming back to, and save that:

```julia
# read once, cheaply: only the CPU files intersecting this region are opened
gas = gethydro(getinfo(250, "/path/to/sim"),
               xrange=[-10, 10], yrange=[-10, 10], zrange=[-2, 2],
               center=[:bc], range_unit=:kpc, lmax=11)

savedata(gas, "/scratch/merafiles", :write)      # a MERA file of just that selection

# from now on, every pass over that data is the fast path
gas = loaddata(250, "/scratch/merafiles", :hydro)
```

The two properties now work together rather than against each other: the partial read
keeps the one-off cost down, and the MERA file is small because it contains nothing you
did not ask for. Reading all the cells is exactly what you want when the whole file is your
region of interest.

Nothing stops you keeping several of them, one per region, resolution or component, and
they are cheap to hold: the selection above is a fraction of the full-box file.

So the decision is about your access pattern, not about which format is faster:

| how you read | what to do |
|---|---|
| the whole box, or most of it, several times | **convert.** It paid off after 3.6 re-reads here, and it also saves disk space |
| the same subregion many times | **save that subregion as its own MERA file**, as above |
| scattered small subregions of a large box, each once | RAMSES partial reads are competitive: they skip most files entirely |
| one pass over a snapshot you will not revisit | do not convert; you would pay the write for nothing |

The middle two rows are where most iterative analysis actually lives, and they are the
ones worth setting up deliberately.

If you read the same data several times, or want it small and in one file, convert it.

## Honest limits

- One machine, one simulation, one Julia version.
- The page cache was warm, so the reads measure parsing and building tables, not disk
  speed. From a cold disk both sides get slower, and the MERA file reads 4.2 times fewer
  bytes; that case was measured on a laptop only, see
  [Reading a MERA file](#Reading-a-MERA-file:-one-thread,-no-parsing).
- The factor of the read comparison is not a constant. It depends on the simulation, on the
  machine and on the threads that read the RAMSES output: 1.8 for the snapshot above with 16
  threads, 4.3 for 28 million cells on a laptop with 4 threads, and 8 with one.
- Most public test simulations are too small for the read comparison: 7000 cells load in a
  few thousandths of a second either way. The largest one, `ramses_smbh_bondi` with two
  million cells, can show it: its gas loads about 8 times faster from a MERA file if both
  use one thread, and 3.5 times faster if the RAMSES reader gets four.
  [Checking Mera's Claims](../checking_claims.md#2.14-Mera-files:-smaller,-and-faster-to-load)
  has the few lines to run it yourself.
- Peak memory of the MERA read is measured in the same process, right after the RAMSES
  read. It includes memory the process kept from that read, so it is an upper bound. The
  same `loaddata` code gave 34 to 81 GB in the four runs, so this page does not quote it
  as a ratio. The allocation, 47.4 GB in every run, is the stable number.
- The projection speedup since September 2026 was measured on one simulation. It depends on
  how many cells of a level share a column along the line of sight, so it differs between
  simulations and between viewing directions of the same one.
- Projection scaling was measured at one resolution. Locating the crossover precisely
  would need a resolution by thread-count sweep.
- Peak RSS and Julia live-heap deltas measure different things. RSS covers the whole
  process including the loaded dataset; the live-heap delta covers only what the
  operation itself adds. They are reported separately and never mixed.
- `loaddata` always reads all the cells of a MERA file, of the quantities you ask for. It
  takes a spatial range, but it cuts afterwards, so a small subregion of a large MERA file
  costs what the whole box costs. The practical answer is to save the selection as its own
  file rather than to carve one out of a full-box file; reading one region of a large MERA
  file directly is a real gap.

## Next

- [Run Your Own Benchmarks](run_your_own.md), including what to do differently on a server
- [Multi-threading](../multi-threading/multi-threading_intro.md), for the thread budget
