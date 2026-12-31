```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: julia_for_simulation_analysis.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# Julia for Simulation Analysis

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `julia_for_simulation_analysis.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/julia_for_simulation_analysis.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


Practical Julia habits for post-processing work: reproducible environments, what compile-time
latency is (and is not), working with other packages, memory discipline on laptop-scale
machines, and measured multithreading. Nothing here is Mera-specific dogma, these are the
standard patterns of the language, applied to snapshot analysis.

## 1. Environments: make every project reproducible

Julia's package manager pins exact versions per project. In a fresh directory:

```julia
julia> ]                       # enter package mode
(@v1.13) pkg> activate .       # this directory becomes the project
(myproject) pkg> add Mera CairoMakie
```

That writes `Project.toml`/`Manifest.toml`; anyone (including future you) reproduces the exact
stack with `] instantiate`. Start Julia with `julia --project=.` to use it.

## 2. Compile-time latency: pay once per session

Julia compiles functions the first time they run with a given argument type. Mera
precompiles its analysis paths at install time, so most of what you reach first is already
compiled. What is left usually takes a few tenths of a second, once per session, in a script as
in Jupyter. How long exactly depends on your data. Every later call takes only the time of the
work itself, which grows with the number of cells. Load Mera before CairoMakie, as below: the
other way round, the first map takes several times as long. The pattern below is worth knowing
anyway, because it applies to any function you write yourself:

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

using Mera, CairoMakie
CairoMakie.activate!()
BASE = MERA_EXAMPLES   # <-- change me
info = getinfo(100, joinpath(BASE, "RAMSES/spiral_clumps"), verbose=false)
gas  = gethydro(info, verbose=false, show_progress=false)
proj() = projection(gas, :sd; pxsize=[0.4, :kpc], verbose=false, show_progress=false)
t1 = @elapsed proj()      # includes compilation
t2 = @elapsed proj()      # pure runtime
println("first call: ", round(t1, digits=2), " s   second call: ", round(t2, digits=3), " s")
```

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.16.0 | Julia 1.13.5 | 4 threads
first call: 0.25 s   second call: 0.011 s
```

Keep one session alive while you work (REPL, Jupyter, VS Code) instead of re-launching
`julia script.jl` per plot, relaunching pays the compile tax every time.

## 3. Your own loops are fast, write them

Custom per-cell analysis needs no vectorisation gymnastics. A plain loop over columns compiles
to native code; the one rule is to keep it in a **function** (globals are slow):

```julia
rho = getvar(gas, :rho, :g_cm3); T = getvar(gas, :T, :K); vol = getvar(gas, :volume, :cm3)
# mass-weighted mean temperature of dense gas, as an explicit loop
function mwT(rho, T, vol; thresh=1e-24)
    num = 0.0; den = 0.0
    @inbounds for i in eachindex(rho)
        rho[i] > thresh || continue
        m = rho[i] * vol[i]
        num += m * T[i]; den += m
    end
    return num / den
end
mwT(rho, T, vol)                                   # compile
t = @elapsed mwT(rho, T, vol)
println("mass-weighted T (ρ>1e-24 g/cm³): ", round(mwT(rho, T, vol), sigdigits=4),
        " K,   ", length(rho), " cells in ", round(1e3 * t, digits=2), " ms")
```

```
mass-weighted T (ρ>1e-24 g/cm³): 67870.0 K,   590311 cells in 0.21 ms
```

## 4. Other packages work on Mera's tables

`gas.data` is a table in Julia's common table interface (Tables.jl). Every package that reads
tables reads it directly. Neither package needs code for the other: DataFrames.jl knows nothing
about Mera, and Mera knows nothing about DataFrames.jl. Here DataFrames.jl groups the cells by
refinement level:

```julia
using DataFrames, Statistics
df = DataFrame(gas.data)                    # the columns of the Mera table
df.rho = getvar(gas, :rho, :g_cm3)          # replace code units by g/cm³
df.mass = getvar(gas, :mass, :Msol)         # add a derived quantity
per_level = combine(groupby(df, :level), nrow => :cells,
                    :rho => mean => :mean_rho_g_cm3, :mass => sum => :mass_Msol)
```

```
3×4 DataFrame
 Row │ level  cells   mean_rho_g_cm3  mass_Msol
     │ Int64  Int64   Float64         Float64
─────┼───────────────────────────────────────────
   1 │     5    3655     1.04463e-30  1.72106e6
   2 │     6  182368     4.34703e-30  4.4668e7
   3 │     7  404288     7.40422e-27  2.10832e10
```

The result is an ordinary `DataFrame`, so the rest of the DataFrames.jl tools apply to it. The
same holds for the plotting, statistics and file packages that read tables.

## 5. Memory discipline on laptop-scale machines

The levers, in the order to reach for them:

1. **Load less**: `gethydro(info; lmax=…)` caps the refinement level;
   `xrange/yrange/zrange` load a spatial window (applied while reading, the full box never
   materialises).
2. **Select variables**: `gethydro(info, [:rho, :p])` reads only what you need.
3. **One snapshot at a time**: in loops over outputs, let each object go out of scope before
   loading the next (the `timeseries` helper does this for you, with `GC.gc()` between
   snapshots).
4. **Watch it**: `usedmemory(gas)` for objects, `storageoverview(info)` before loading.

### Garbage collection

Reading a RAMSES snapshot creates many large arrays. In September 2026 a full-resolution
read of a production run allocated 665 GB to deliver a 53 GB snapshot and spent 62 s in
garbage collection; read time then tracked the bytes allocated almost exactly. The current
reader allocates 93 GB for the same read and spends less than 5 s in garbage collection
(see [Performance](benchmarks/performance.md)). Allocation is no longer the main cost, but
it is still part of every read.

**Know what the GC threads are.** Julia collects in parallel. By default the mark phase gets as
many threads as you have compute threads in Julia 1.12 and newer, and half as many in 1.10 and
1.11, so you already have them:

```
julia -t 16                    # 16 compute, and 16 GC by default (1.10 and 1.11: 8)
julia -t 16 --gcthreads=8      # 16 compute, 8 for the GC mark phase
```

`-t N,M` does **not** set GC threads; the second number is the interactive pool. Use
`--gcthreads` or `JULIA_NUM_GC_THREADS`, and check with `Threads.ngcthreads()`. The
reference benchmarks ran 24 compute and 24 GC, which is simply the default of Julia 1.12.

### Which Julia version

Use Julia 1.13, the current stable release. Speed is not the reason. In December 2026 we ran the
same work on three versions, with Mera 1.12.1 and 4 threads on a laptop (Apple M2 Pro).

The data is output 300 of `mw_L10`, the RAMSES galaxy simulation that many tutorials here use: a
box of 48 kpc, refinement levels 6 to 10, 640 files. We read the hydro data of the central region,
20 kpc by 20 kpc wide and 4 kpc thick, which holds 6.9 million cells. The three maps show the
surface density, the temperature and the vertical velocity of this region. The tilted map shows
the surface density within 8 kpc of the centre at an inclination of 60 degrees. Each time is the
best of several runs.

| work | Julia 1.10 | Julia 1.12 | Julia 1.13 |
|---|---|---|---|
| load Mera | 2.2 s | 2.9 s | 2.5 s |
| read the cells | 20.4 s | 20.3 s | 19.9 s |
| of that, garbage collection | 0.2 s | 0.3 s | 0.2 s |
| three maps, 50 pc pixels | 0.22 s | 0.21 s | 0.21 s |
| one tilted map, 50 pc pixels | 0.35 s | 0.41 s | 0.35 s |

The maps are identical. Mera keeps 1.10, the long-term support release, as its minimum, and is
tested on 1.10, 1.11, 1.12 and 1.13. Much larger data or many more threads may behave
differently: `benchmark_report` gives the answer for your workload in one call per version.

```julia
small = gethydro(info; lmax=6, xrange=[-8., 8.], yrange=[-8., 8.], zrange=[-2., 2.],
                 center=[:bc], range_unit=:kpc, vars=[:rho], verbose=false, show_progress=false)
println(length(small.data), " cells (windowed, lmax=6, :rho only)  vs  ",
        length(gas.data), " full (lmax=", gas.lmax, ")")
usedmemory(small)
```

```
576 cells (windowed, lmax=6, :rho only)  vs  590311 full (lmax=7)
Memory used: 484.425 KB
```

```
(484.4248046875, "KB")
```

## 6. Multithreading, measured

Start Julia with threads (`julia -t 8` or `JULIA_NUM_THREADS=8`) and Mera's heavy paths
(reading, quantities, maps, profiles, selections) use them automatically. `max_threads=` throttles a
single call: in the readers and `projection`, and from Mera 1.17 on also in `getvar`, `profile`,
`phase` and the selections. Three rules of thumb:

- results **do not depend on the thread count**. Most are the same to the last digit; off-axis maps,
  maps of particles and volume renderings differ only by rounding
  ([the list](reproducibility.md#Threads));
- **threading pays where there is something to divide**, and different paths divide different
  things. An axis-aligned `projection` first computes the quantities on all threads, each thread
  for a part of the cells. Then it adds up the maps **by variable**, with
  `min(max_threads, nthreads(), number_of_variables)` threads: one thread adds up a single map
  however many you offer it, while the maps of several quantities are made side by side. The
  rotated and off-axis deposit kernels split **by cell** instead, so all threads work on a single
  map. That is why the off-axis `:exact` example below scales on one variable, where an
  axis-aligned projection of the same quantity gains little;
- BLAS keeps its own thread pool, keep `Julia threads × BLAS threads` within your core budget.

Measured on whatever this session was started with, and the sweep stops there: asking for
more than `Threads.nthreads()` is clamped internally, so the extra points would just repeat
the last one. **Illustrative, not a benchmark**, your times will differ:

```julia
# Sweep only up to the threads this session actually has: max_threads is clamped to
# Threads.nthreads() internally, so asking for more silently repeats the last point.
nts = [n for n in (1, 2, 4, 8, 16, 24) if n <= Threads.nthreads()]
println("Julia threads: ", Threads.nthreads(), "  ->  testing ", nts)
# compute-heavy workload: off-axis projection with the analytic :exact deposit kernel
heavy(nt) = projection(gas, :sd; inclination=60, azimuth=30, pxsize=[0.05, :kpc],
                       binning=:exact, max_threads=nt, verbose=false, show_progress=false)
heavy(1)                                             # compile once
times = [minimum(@elapsed(heavy(nt)) for _ in 1:2) for nt in nts]
for (nt, t) in zip(nts, times)
    println(rpad("max_threads=$nt", 15), round(t, digits=2), " s   speedup ×",
            round(times[1] / t, digits=2))
end
fig = Figure(size=(430, 300))
ax = Axis(fig[1, 1], xlabel="threads", ylabel="speedup", xticks=nts)
lines!(ax, nts, times[1] ./ times, linewidth=2); scatter!(ax, nts, times[1] ./ times)
lines!(ax, nts, Float64.(nts), linestyle=:dash, color=:gray)   # ideal
fig
```

```
Julia threads: 4  ->  testing [1, 2, 4]
max_threads=1  103.95 s   speedup ×1.0
max_threads=2  55.17 s   speedup ×1.88
max_threads=4  31.41 s   speedup ×3.31
```

![](julia_for_simulation_analysis_files/julia_for_simulation_analysis_11_5.png)

The dashed line is ideal scaling. The gap to it comes from the parts that run on one thread, from
threads that finish before the others and, on a laptop, from cores of different speed.

**Which path you are on decides what to do.** For an axis-aligned projection, ask for the
quantities you need in one call rather than looping: the maps of four variables are then made side
by side, and Mera sorts the cells into pixels once, not four times.

```julia
proj = projection(gas, [:sd, :T, :vx, :vy])    # threads over the four variables
```

For off-axis or `:exact` work all threads already share the map of a single quantity, as the sweep
above shows. Nothing extra is needed there.
Throttle individual calls (`max_threads=4`) when you run several analyses at once or share the
machine.
The examples throughout these docs use at most 8 threads, treat that as a sensible laptop
ceiling, not a recommendation to buy more cores.

## 7. Where to go next

- [First Steps](00_multi_FirstSteps.md), the full introductory tutorial.
- [Coming from Other Analysis Tools](switching_to_mera.md), concept mapping + one complete workflow.
- [Julia Cheat Sheet](quickreference/Julia_Quick_Reference.md), syntax in one place.
- [Multi-Threading guide](multi-threading/multi-threading_intro.md), the full threading reference.
