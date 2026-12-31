# Multi-Threading & Garbage Collection in Mera  
*Threading in Mera: what is automatic, what you control, and how to measure it. Julia 1.10+.*

![MERA.jl Multi-Threading Performance](../assets/representtative_multithreading_60.webp)

*High-performance parallel computing with MERA.jl: leveraging multi-core processors for accelerated astrophysical data analysis*

!!! tip "Just getting started?"
    [Julia for Simulation Analysis](../julia_for_simulation_analysis.md) introduces
    thread-count scaling on a small fixture and the `max_threads` throttle, with laptop-scale
    guidance. Come here for the working detail.

Mera's readers, quantities, maps, profiles and selections are threaded internally, so most of the benefit
needs nothing from you beyond starting Julia with more than one thread. The rest of this page is
about the two things that are your decision: how many threads to allow where, and how to
thread your own analysis without racing.

## 1 Turning threading on

Julia starts with one thread. Give it more at startup, then check Mera sees them:

```bash
julia -t 8            # explicit count, the safe default
julia -t auto         # every core on the machine
```
```julia
using Mera, Base.Threads
nthreads()            # > 1 means threading is available
```

That is the whole setup. `show_threading_info()` prints how many threads you have, how to get more,
and which functions use them. The rest of this page is about when more threads help and how not to
oversubscribe the machine.

### In a notebook and in VS Code

In a Jupyter notebook the kernel decides. Make a kernel with more threads once, then choose it in the
menu of the notebook:

```julia
using IJulia
installkernel("Julia (8 threads)", env=Dict("JULIA_NUM_THREADS" => "8"))
```

In VS Code, set `julia.NumThreads` in the settings and start Julia again.

!!! warning "Never use `-t auto` on a shared node"
    On an HPC system `auto` claims every core it can see, which may be 64 or more and is
    almost certainly not what you were allocated. Use an explicit count that matches your
    allocation:

    ```bash
    #SBATCH --cpus-per-task=16
    julia --threads=16,2 --gcthreads=8
    ```

    Check what you actually have before starting:

    ```bash
    echo "Allocated CPUs: $SLURM_CPUS_PER_TASK"
    julia -e 'println("Detected CPUs: ", Sys.CPU_THREADS)'
    ```

### Thread pools and the GC

Julia 1.10+ runs two thread pools and a parallel garbage collector. `--threads=8,2` means
eight compute threads plus two interactive ones, which keeps the REPL responsive while a
long read is running; `--gcthreads` sets the collector's own threads.

```bash
julia --threads=8,2 --gcthreads=4
```

To see what you ended up with:

```julia
using Base.Threads, LinearAlgebra
nthreads(:default)          # compute pool
nthreads(:interactive)      # interactive pool
Threads.ngcthreads()        # garbage collector
BLAS.get_num_threads()      # BLAS has its own pool, see below
```

BLAS threads multiply with Julia's rather than sharing them, so on a machine where you
want at most N busy cores, keep `Julia threads × BLAS threads ≤ N`:

```julia
BLAS.set_num_threads(min(4, nthreads()))
```

### Starting points

| machine | start with |
|---|---|
| laptop or workstation, 4–8 cores | `julia -t auto --gcthreads=auto` |
| server, 16+ cores | `julia --threads=12,2 --gcthreads=6` |
| server, 32+ cores | `julia --threads=32,4 --gcthreads=16` |
| shared HPC node | an explicit count matching your allocation, never `auto` |

These are starting points, not recommendations: measure on your own data, see
[Measuring](#4-Measuring).

### The three patterns

Everything later on this page is one of these:

| pattern | when | shape |
|---|---|---|
| **outer loop** | many snapshots or parameters | `@threads for i in eachindex(items)` with `max_threads=1` inside |
| **inner kernel** | one large dataset | `projection(gas, [:rho, :T])`, Mera threads it for you |
| **mixed** | you want to bound both | `@spawn f(data; max_threads=N)` |

## 2 What Mera threads for you

### The threaded functions

**Mera Function Threading Architecture:**
```
┌─ MERA FUNCTION CALL ──────────────────────────────────────────┐
│                                                               │
│  gethydro(info; lmax=10, max_threads=4)                      │
│                     ↓                                         │
│  ┌─ PARALLEL FILE LOADING ─┐   ┌─ PARALLEL TABLE CREATION ─┐  │
│  │ Thread 1: amr_001.out01 │   │ Thread 1: :rho column    │  │
│  │ Thread 2: amr_002.out01 │   │ Thread 2: :vx column     │  │
│  │ Thread 3: amr_003.out01 │   │ Thread 3: :vy column     │  │
│  │ Thread 4: amr_004.out01 │   │ Thread 4: :vz column     │  │
│  └─────────────────────────┘   └───────────────────────────┘  │
│                                                               │
│  projection(gas, [:rho, :T, :vx]; max_threads=3)             │
│                     ↓                                         │
│  ┌─ PARALLEL VARIABLE PROCESSING ──────────────────────────┐  │
│  │ Thread 1: Process :rho → density map                   │  │
│  │ Thread 2: Process :T   → temperature map               │  │
│  │ Thread 3: Process :vx  → velocity map                  │  │
│  └─────────────────────────────────────────────────────────┘  │
└───────────────────────────────────────────────────────────────┘
```

| Function      | Threading Strategy                                        | Default Threads        | `max_threads` |
|---------------|-----------------------------------------------------------|------------------------|---------------|
| `gethydro`    | Parallel across files/levels with dynamic load balancing; final table creation parallel by column | `Threads.nthreads()`   | ✓             |
| `getgravity`, `getrt` | Same strategy as `gethydro`                      | `Threads.nthreads()`   | ✓             |
| `getparticles`| Same strategy as `gethydro`                               | `Threads.nthreads()`   | ✓             |
| `getvar`      | The rows are split; a thread computes all quantities of the call for its part of the rows | `Threads.nthreads()` | ✓ |
| `projection` (cells) | The quantities as in `getvar`, then one task per variable (bounded by available/max_threads); dynamic queueing if variables > threads | `Threads.nthreads()`   | ✓             |
| `projection` (particles) | Threaded *inside* one map: `:voronoi` splits the pixels, the deposition schemes split the particles | `Threads.nthreads()`   | ✓             |
| `profile`, `phase`, and `profiletimeseries`, which calls `profile` | The rows are split to find their bins, then the bins to compute their statistics | `Threads.nthreads()`   | ✓             |
| `profile3d`, and `velocitydispersion`, which calls `profile` | As `profile` | `Threads.nthreads()`   | ✗             |
| `subregion`, `shellregion`, `getmask` with a region | The rows are split to test them, to refine the cells at the edge, and to copy the chosen ones | `Threads.nthreads()` | ✓             |
| `filterdata`, `getmask` with a condition | The quantity as in `getvar`, one thread tests the condition, then the chosen rows are copied on all threads | `Threads.nthreads()` | ✓             |
| `export_vtk` (cells) | Only the corners of the cells; the file is written on one thread | `Threads.nthreads()`   | ✗             |

`volumerender`, `clumpfind`, `batch_convert_mera` and the RAMSES writer (`writeramses`, `repartition`)
use threads as well.

`max_threads` limits one call and all that it does: with `projection(gas, :T; max_threads=2)` or
`profile(gas, :r_sphere, :T; max_threads=2)` the quantities are computed on two threads as well. `getvar`,
`profile`, `phase` and the selections take it from Mera 1.17 on.

### What to expect from more threads

Threads help when there is enough independent work of the right kind. The parallel dimension
differs per operation, so the same thread count pays off differently:

| Operation | Parallel over | More threads help when |
|---|---|---|
| `gethydro` / `getparticles` / `getgravity` / `getrt` | RAMSES CPU-file chunks | the output has many CPU files |
| `getvar` | the rows, 131 072 at a time | there are millions of cells or particles, and the quantity needs some computing, such as an angle or a logarithm |
| `projection` on cells | the rows for the quantities, then the **variables you request** for the maps | you ask for several variables in one call |
| `projection` on particles | pixels (`:voronoi`) or particle chunks | the map is large, or there are many particles |
| `profile`, `phase`, `profile3d` | the rows, then the bins | there are millions of cells or particles, and several bins hold many of them |
| `subregion`, `shellregion`, `filterdata`, `getmask` | the rows, 131 072 at a time | there are millions of cells or particles |
| `clumpfind` | candidate chunks | there are many candidates |

The cell-projection case has a practical consequence worth internalising:

```julia
vars  = [:sd, :T, :vx, :vy, :vz, :σ, :σx, :σy, :σz]
units = [:Msol_pc2, :K, fill(:km_s, 7)...]   # one unit per variable

# one call, nine variables: the threads add up nine maps side by side
projection(gas, vars, units)

# nine calls: one map after the other, and one thread adds up each of them
[projection(gas, v, u) for (v, u) in zip(vars, units)]
```

Measured on an M2 Pro (12 cores) with `mw_L10` output 300, 28.3M cells, as on the page
[Performance](../benchmarks/performance.md):

| Threads | single-var `:sd` | 10 vars |
|---:|---:|---:|
| 1 | 0.29 s | 5.12 s |
| 2 | 0.26 s | 2.81 s |
| 4 | 0.26 s | 1.75 s |
| 8 | 0.22 s | 1.22 s |

A single light map gains little **by construction**, not through misconfiguration. All threads
compute the quantity, here only a mass. Then the maps are divided by variable:
`min(max_threads, nthreads(), number_of_variables)` threads work at the same time, so one thread
adds up a single map whatever you offer it. The ten variables are velocities and dispersions.
They need more computing, and there are ten maps to add up: with 8 threads they are 4 times faster.

Off-axis and `:exact` projections divide by cell instead, so there a single variable does
use every thread. See [Performance](../benchmarks/performance.md) for both measured.

!!! note "Particle projection splits differently"
    The particle backend parallelises *inside* one map rather than across variables, so a
    single-variable particle projection does speed up, unlike the cell case above. `:voronoi`
    splits the pixels (bitwise identical to serial at any thread count); `:mass`, `:volume` and
    `:sph` split the particles into chunks with per-thread accumulators reduced in a fixed order.

    This matters most on the particle-based codes (GADGET, AREPO), where the gas
    is particles too, so *every* projection takes this path. `:voronoi` is compute-bound and
    scales well; the deposition schemes are memory-bandwidth bound and gain roughly 2 to 4×. Costs
    per scheme are in [GADGET / AREPO](../gadget_reader.md).

### Your own quantities

[`add_field`](@ref) adds a quantity of yours, and `getvar`, `projection`, `profile` and `phase` then take it
like one of Mera's. By default Mera calls your function once, with all rows, on one thread, because it
cannot know what the function does with them. If each value needs only the numbers of its own row, say
so with `rowwise=true` (from Mera 1.16 on):

```julia
add_field(:mach_disc, (obj, deps) -> sqrt.(deps[:vx].^2 .+ deps[:vy].^2) ./ deps[:cs];
          depends_on=[:vx, :vy, :cs], rowwise=true)
getvar(gas, :mach_disc)                     # computed on all threads
```

Mera then calls your function once for each part of 131 072 rows, and several threads do this at the
same time. The two conditions are:

- **Each value needs one row only**, the row of one cell or one particle. A division by the largest
  value, a sorted list or a running sum looks at other rows and does not fit.
- **The function may run on several threads.** One that calls Python, or that writes into a variable
  outside of itself, may not.

Mera checks the first condition: it computes up to a thousand values once more among other rows, and
stops with an error if they differ. The second one it cannot check.

### The results and the number of threads

Most functions give the same result with any number of threads, down to the last digit: the
readers, `getvar`, `projection` along an axis and with `:voronoi`, `profile`, `phase`, `profile3d`,
`subregion`, `shellregion`, `filterdata`, `getmask`, `clumpfind`, `export_vtk` and the RAMSES
writer. Two rules make it so:

- each thread writes only into places of its own: a row, a column, a bin, a pixel, a map or a file
- a sum over many rows is made by one thread, in the order of the data

Three kinds of maps are the same only up to rounding: off-axis maps, maps of particles with
`:mass`, `:volume` or `:sph`, and `volumerender`. There each thread adds a part of the data to a
map of its own, and these maps are added at the end. The order of the additions then depends on the
number of threads, and so do the last digits: about 1e-14 of the value for a density or a temperature.
A velocity dispersion is the difference of two close numbers, so it changes more where it is small:
up to 3e-9 of its value in a galaxy with 7 million cells. With the same number of threads the result is
the same every time, and with `max_threads=1` it does not matter how many threads Julia was started with.
[`amrex_project`](@ref) is a fourth kind: there the last digits can also differ between two runs with
the same number of threads, unless you give `max_threads=1`.

Both kinds are tested. [Test 90](https://github.com/ManuelBehrendt/Mera.jl/blob/master/test/90_thread_reproducibility_tests.jl)
runs the functions of the first kind in Julia with one thread and with five, and compares the
results bit by bit. It does the same for maps of the second kind with `max_threads=1`. It also lists
every file of Mera that uses threads, with the reason why the results stay the same, or by how much
they can differ.

## 3 How many threads, and `max_threads`

Threading pays when there is enough independent work of the right kind. It does not pay
for a single small calculation, on a memory-starved machine, or when the storage is
already the limit.

| you have | do this |
|---|---|
| many snapshots or parameter sets | thread the **outer** loop, and pass `max_threads=1` inside |
| one large dataset, several variables | let Mera thread it: `projection(gas, [:rho, :T, :vx])` |
| one small array | do not thread it; the overhead exceeds the work |
| unsure | measure both, see [Measuring](#4-Measuring) |

### Do not thread a threaded function without a budget

This is the mistake worth avoiding. Everything in the table above is **already threaded**,
so the moment you put `@threads` around a Mera call you are nesting two levels of
parallelism, and the inner level still defaults to every thread you have.

```julia
# 8 outer tasks, each reading with all 8 threads: 64 concurrent readers on one disk
@threads for i in eachindex(snapshots)
    info = getinfo(snapshots[i], path, verbose=false)
    gas  = gethydro(info; lmax=10)
    projection(gas, [:rho, :T, :vx, :vy])
end
```

Julia will not fall over: its threading is composable and it will not spawn 64 OS threads.
What it cannot prevent is **resource contention**, and the resource is almost never the
cores:

- **memory bandwidth** saturates before the cores do on large AMR reads
- **network storage** is usually *faster* with fewer concurrent readers, not more
- **CPU caches** thrash when many memory-heavy tasks interleave

#### The budget

You have `Threads.nthreads()` threads. Spend them once:

> **outer tasks × inner `max_threads` ≈ `nthreads()`**

`@threads` runs `min(number of items, nthreads())` iterations at a time, so the outer half
of that product is something you can work out rather than guess. On eight threads:

| items in the loop | outer tasks | give each call | why |
|---|---|---|---|
| 100 snapshots | 8 | `max_threads=1` | the loop already uses every thread |
| 8 snapshots | 8 | `max_threads=1` | same |
| 4 snapshots | 4 | `max_threads=2` | half the budget is idle otherwise |
| 2 snapshots | 2 | `max_threads=4` | |
| 1 snapshot | none, do not use `@threads` | leave the default | let Mera thread it |

```julia
# many items: the outer loop owns the threads
@threads for i in eachindex(snapshots)
    info = getinfo(snapshots[i], path, verbose=false)
    gas  = gethydro(info; lmax=10, max_threads=1)
    projection(gas, [:rho, :T]; max_threads=1)
end

# one item: no outer loop at all, ask for the variables together
proj = projection(gas, [:sd, :T, :vx, :vy])
```

`getvar`, `profile`, `phase`, `subregion`, `filterdata` and the other selections need no budget: they do not
read files, and inside your loop they share the threads that Julia has. If you want a call to stay on the
thread of your loop, give it `max_threads=1` as well. The result is the same.

### For reading many snapshots: threads or processes

The budget above splits threads inside one Julia process. A second way to read many
snapshots is one process per snapshot, each with fewer threads. In September 2026 that
was clearly faster: reading two snapshots at once with 8 threads each took 177 s, one
after the other with 16 threads each took 303 s. The RAMSES reader has changed since then.

Measured again on the same 32-thread server, hydro of two snapshots at `lmax = 11`, with a
16-thread budget:

| | wall time |
|---|---:|
| one at a time, 16 threads each | **15.4 s** |
| two at once, 8 threads each | 22.8 s |

One read now takes about 7 s, and each new process pays 2.4 s to start and load Mera, plus
compiling the reader on its first call. So for reads of this size, one process with all the
threads is the simpler and faster choice. For full-resolution reads of many snapshots, both
ways can work. See [Performance](../benchmarks/performance.md).

Two things decide it on your setup. **Memory**: N concurrent reads need N times the peak,
so RAM becomes the binding constraint before threads do. And **your filesystem**: this was
measured on local storage with the data in the page cache. On a networked filesystem such
as Lustre or GPFS, thousands of file opens may make I/O the limit, and then several
processes contend for one metadata server and can be slower than one.
Measure it rather than assume, it takes a few minutes.

Treat it as a starting point, not a law. Reading is I/O bound, so on slow or networked
storage fewer concurrent readers often beat the arithmetic: try `max_threads=1` with **four**
outer tasks rather than eight. Measure it, see the next section.

| value | meaning |
|---|---|
| `Threads.nthreads()` | the default: use everything available |
| `N` | at most N concurrent operations inside the call |
| `1` | run this call serially, which is what an outer loop usually wants |

## 4 Measuring

Guessing a thread count is guessing. Two numbers tell you almost everything.

```julia
@time gethydro(info; lmax=12)
# 2.345 seconds (1.23 M allocations: 456.7 MiB, 15.2% gc time)
```

**Wall time** is what you care about. **`% gc time`** is the warning light: above roughly
15% you are allocating too much, and adding threads will make it worse rather than better,
because every thread allocates.

To find the right `max_threads` for one function on your hardware, sweep it:

```julia
using BenchmarkTools

for t in (1, 2, 4, 8, Threads.nthreads())
    dt = @belapsed gethydro($info; lmax=12, max_threads=$t)
    println("max_threads=$t → $(round(dt, digits=3)) s")
end
```

Two things to expect, both normal rather than misconfiguration:

- **reading saturates** once the storage does, so more threads stop helping and may hurt on
  network filesystems
- **a single axis-aligned projection gains little**, because one thread adds up the map of a
  variable; ask for several in a single call
- **off-axis and `:exact` projections parallelise by cell**, so one variable already uses
  every thread

Published numbers are in [Performance](../benchmarks/performance.md).

## 5 Allocations and the garbage collector

Julia collects garbage while your code runs, and collection pauses every thread. That makes
allocation a threading problem: the more you allocate, the less threading buys you. You do
not need to know how the collector works, only how to allocate less.

For Mera this is not a general nicety. In September 2026 a full-resolution read of a
production run allocated 665 GB and spent 62 s collecting, and its thread sweep flattened
early. The current reader allocates 93 GB for the same read and spends 4.7 s collecting,
and it scales to about 16 threads. Allocation is still the reason to give the collector
its own threads:

```bash
julia -t 16                      # 16 compute threads, and as many for the GC
julia -t 16 --gcthreads=8        # 16 compute, 8 for the GC mark phase
```

The GC gets as many threads as the computation (half as many in Julia 1.10 and 1.11), so you already
have them. Note that
`-t N,M` does **not** set them: the second number there is the interactive thread pool.
The flag is `--gcthreads`, or `JULIA_NUM_GC_THREADS`, and `Threads.ngcthreads()` reports
what you actually got. The reference benchmarks ran 24 compute and 24 GC, the default. It
also follows that a recent Julia is worth running: allocator and collector work lands
straight on Mera's dominant cost. The package keeps 1.10 as its supported floor so it
keeps working, not because it is the version to choose. See
[Performance](../benchmarks/performance.md) for the measurements.

```julia
# allocates a temporary array per operation
total = sum(rho .* volume .* factor)

# no temporaries: the arithmetic is fused into the reduction
total = sum(i -> rho[i] * volume[i] * factor, eachindex(rho))
```

The three habits that matter:

```julia
# 1. write into something you allocated once
out = Vector{Float64}(undef, n)
out .= rho .* volume            # the dot fuses and writes in place

# 2. do not grow arrays in a loop
res = Vector{Float64}(undef, n) # not: res = Float64[]; push!(res, x)

# 3. update in place
gas_data .*= 2                  # not: gas_data = gas_data .* 2
```

If `% gc time` is still high after that, give the collector its own threads:

```bash
julia -t 8 --gcthreads=4
```

## 6 Writing your own threaded code

Three patterns cover nearly everything, and they were introduced in section 1.

**Outer loop**, for many independent items. Thread the loop, and make each call serial so
the tasks do not fight over the same disk:

```julia
using Base.Threads

outputs = checkoutputs(path, verbose=false).outputs
masses  = Vector{Float64}(undef, length(outputs))

@threads for i in eachindex(outputs)
    info = getinfo(outputs[i], path, verbose=false)
    gas  = gethydro(info; lmax=10, max_threads=1, verbose=false)
    masses[i] = msum(gas, :Msol)
end
```

Two things to note. `@threads for i in eachindex(...)`, then index inside: `@threads` needs
an indexable range, so `for (i, x) in enumerate(xs)` throws at run time. And `max_threads=1`
is there because `gethydro` is already threaded, see
[the budget](#Do-not-thread-a-threaded-function-without-a-budget).

**Inner kernel**, for one dataset and several quantities. Ask for them in one call and Mera
threads across them:

```julia
proj = projection(gas, [:sd, :T, :vx, :vy])   # not four separate calls
```

**Mixed**, when you want to bound both levels:

```julia
tasks = [@spawn projection(gas, v; max_threads=2) for v in (:sd, :T)]
maps  = fetch.(tasks)
```

### Keeping it safe

The only rule: **never let two threads write the same thing.**

```julia
# safe: each thread owns one slot
results = Vector{Float64}(undef, n)
@threads for i in 1:n
    results[i] = compute(i)
end

# safe: an atomic counter
total = Atomic{Float64}(0.0)
@threads for i in 1:n
    atomic_add!(total, compute(i))
end

# WRONG: every thread updates the same variable
total = 0.0
@threads for i in 1:n
    total += compute(i)        # races, and the answer changes run to run
end
```

For anything more structured than a number, use a lock:

```julia
using Base.Threads: ReentrantLock, lock
catalogue = Dict{Int,Any}()
lk = ReentrantLock()
@threads for i in eachindex(items)
    r = analyse(items[i])
    lock(lk) do
        catalogue[i] = r
    end
end
```

## 7 When threading does not help

| symptom | cause | what to do |
|---|---|---|
| no speed-up from more threads | reading is I/O bound and the storage is saturated | fewer concurrent readers, `max_threads=2` or `4` |
| a map of one variable hardly gets faster | along a box axis, one thread adds up the map of a variable | ask for several variables in one call |
| slower with more threads | memory bandwidth or a network filesystem | lower `max_threads`; batch the outputs |
| `% gc time` above 15% | too many allocations | pre-allocate, fuse with `.=`, add `--gcthreads` |
| results change between runs | a race: two threads writing one place | give each thread its own slot, or lock |
| the machine crawls, and it is shared | `-t auto` claimed every core | an explicit count matching your allocation |

## Summary

- Start Julia with an explicit thread count. Never `-t auto` on a shared node.
- Mera's readers and `projection` are already threaded. You get that for free.
- Thread the **outer** loop over snapshots, with `max_threads=1` inside, or let Mera
  thread **one** call over several variables. Not both, uncontrolled.
- Cores are rarely the limit. Storage and memory bandwidth are, which is what
  `max_threads` throttles.
- Watch `% gc time`. Above 15%, allocate less before adding threads.
- Never let two threads write the same thing.
