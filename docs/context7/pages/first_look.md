
# First Look: `quicklook` and `report`

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `first_look.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/first_look.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

You have a simulation output and no idea what is in it. This page is about the first two minutes.

Mera has two entry points for that, and the difference between them is the first thing to get
straight:

| | `quicklook` | `report` |
|---|---|---|
| what it is | one fixed dashboard | a set of cards you choose |
| how you call it | one function, a few switches | build a plan, then run it |
| what you get | Σ maps, a ρ-T phase diagram, a census | whatever cards you put in the plan |
| cost control | `budget`, `lmax`, `datatypes` | a cost model: `estimate`, `preview`, `downsample` |
| use it when | you do not yet know what you are looking at | you know what you want to see |

Start with `quicklook`. Move to `report` when you find yourself wanting a panel it does not have.

Everything below runs on a real Milky-Way-like RAMSES run: **640 CPU domains, 2569 files, 5.7 GB
on disk**. That matters, because the honest answer to "how long does a first look take" depends
almost entirely on how many files there are.

## Setup

Point `MERA_EXAMPLES` at your own simulation folder, or edit the path below.

```julia
using Mera

MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations")
path = "$MERA_EXAMPLES/RAMSES/mw_L10"
output = 300;
```

## Step 1: what you get for free

`read=false` reads only the header. No cell is touched, no particle is read, and it returns
immediately whatever the size of the run. This is the cheapest thing Mera can tell you, and it is
often enough to decide what to do next.

```julia
q0 = quicklook(output; path=path, read=false);
```

Note what is already known: the box size, the AMR level range and therefore the finest cell, the
number of cells in all levels, the time or redshift, the number of CPU domains, and the particle
census by family. RAMSES does not write the number of cells anywhere. Mera works it out from the
number of grids per level, which stands at the start of the AMR file.

The `ncpu` line is the number to look at before a big read. It is the count of per-CPU files Mera
will have to open, and on large runs it dominates everything else.

## Step 2: the actual first look

Now the real call. On a run this size it is not instant, so Mera says what it is doing:

- a timestamped line before each read, naming the file count and the level range
- the reader's own progress bar, with a file rate and an ETA
- a line before the projections
- the dashboard, with the elapsed time in its footer
- a closing timestamp

If your terminal is silent, the call is not running.

```julia
q = quicklook(output; path=path);
```

### What came back

The printed dashboard is a side effect. The return value is a normal Julia object you can compute
with.

```julia
propertynames(q)
```

```julia
# the header facts and the read-derived estimates
q.summary
```

```julia
# each map is a full projection result, not just a matrix
keys(q.maps)
```

```julia
# the global snapshot budget: masses and the current star-formation rate
q.budget
```

### Plotting it

`quicklookplot` renders the whole dashboard. It lives in a package extension, so it becomes
available once a Makie backend is loaded.

```julia
using CairoMakie
quicklookplot(q)
```

## Step 3: choosing what to read

Three switches control what the call costs. They do **not** all work the same way, and the
difference matters on a run with thousands of files.

### `datatypes`: which components

`[:hydro]` skips the particle read entirely; `[:stars]` or `[:dm]` skip the gas read. On a run
where one of the two dominates, this is the cheapest saving available.

```julia
q_gas = quicklook(output; path=path, datatypes=[:hydro], verbose=false)
keys(q_gas.maps)
```

### `directions`: which projection axes

`:z` is face-on for a disk in the xy-plane; `:x` and `:y` are the two edge-on views. It applies to
the gas maps and to the stellar and dark-matter maps alike.

The face-on map keeps the plain key, and edge-on views arrive as `stars_x` / `stars_y` (and
`dm_x` / `dm_y`), so a call asking for two axes of stars returns two stellar maps:

```julia
q_stars = quicklook(output; path=path, datatypes=[:stars], directions=[:z, :x], verbose=false)
keys(q_stars.maps)
```

### `budget` and `lmax`: how much of the AMR hierarchy

`budget` is a target leaf-cell count. If reading every level would exceed it, Mera reads only the
coarse levels, and says so in the dashboard. `lmax` sets that level directly.

Coarsening is **volume-conserving**, so extensive totals stay exact: the gas mass from a budgeted
read is the same number you would get from the full one. Peak quantities are not: the densest and
hottest gas lives in the finest cells, so `nH` and `T` extrema from a coarse read are lower bounds.
The dashboard marks them when that is the case.

```julia
q_coarse = quicklook(output; path=path, lmax=8, datatypes=[:hydro], verbose=false)
(cells = q_coarse.ncells, level = q_coarse.lmax_used, gas_mass = q_coarse.budget.gas_mass_Msol)
```

### Gas and particles are read differently

`budget` caps the **gas** read only. Particles are read in full by default, because a particle file
is small next to the AMR hydro, and that is deliberate: it keeps the stellar and dark-matter masses
and the SFR **exact** even when the gas read is coarse.

For runs where reading every particle is itself the cost, `particle_subsample` reads only that
fraction of the particle CPU files, skipping whole files, which cuts I/O and peak memory together.
The numbers of particles, their masses and the SFR are then scaled by `1/fraction` and marked as
estimates. How good they are depends on the run. Each file holds one part of the box, and RAMSES
shares out the work, which is mostly the number of cells, not of particles. With many files the
estimate is useful. With few files it can be wrong by a large factor, for example when most stars sit
in one of them. The same `subsample` keyword exists on `getparticles`.

```julia
q_sub = quicklook(output; path=path, datatypes=[:stars], particle_subsample=0.25, verbose=false)
q_sub.budget
```

### How far to trust a coarse read

The distinction that matters is **extensive totals versus peaks**, and it is easy to check rather
than take on trust. Reading the same output at three levels:

```julia
using Printf
info = getinfo(output, path, verbose=false)      # header only; the reads happen in the loop
ref = nothing
for l in (8, 7, 6)
    g  = gethydro(info, lmax=l, verbose=false, show_progress=false)
    m  = sum(getvar(g, :mass, :Msol))
    nh = maximum(getvar(g, :rho, :nH))
    T  = maximum(getvar(g, :T, :K))
    global ref = ref === nothing ? (m, nh, T) : ref
    @printf("level %d: %9d cells   gas mass %.6e Msol (%+.4f%%)   nH max %7.3f (%+.1f%%)   T max %.3e (%+.1f%%)\n",
            l, length(g.data), m, 100*(m-ref[1])/ref[1], nh, 100*(nh-ref[2])/ref[2], T, 100*(T-ref[3])/ref[3])
    g = nothing; GC.gc()
end
```

Read that table as two different stories.

**Gas mass does not move.** Not approximately: the error is zero to every digit printed, at every
level. De-refinement is mass- and volume-conserving, so an extensive total is the same number
whether you read two hundred thousand cells or ten million. The same holds for any sum over cells.

**The peaks collapse.** The densest and hottest gas lives in the finest cells, and coarsening
averages it away. One level down already loses most of the density peak, and further down it is
gone by an order of magnitude. So `nH` and `T` extrema from a budgeted read are **lower bounds**,
not estimates. Read at full resolution when you need the true extremes.

Particle quantities behave like the mass rather than like the peaks, because particles are read in
full. They only become approximate under `particle_subsample`: the quarter-sample above estimated the star
count about 9% high.

The dashboard marks all of this: the read is flagged coarse, the gas mass is labelled
mass-conserving, and the ranges say *peaks smoothed*. Each printed number carries how far to trust
it, which is the point.

## Step 4: the thing that actually costs time on a big run

Here is the part worth understanding before you wait ten minutes for something.

A budgeted read cuts how many **cells** come out of each file. It does not cut how many **files**
get opened. Mera still walks every CPU domain, and on a run with thousands of them this fixed
cost per file can be most of the waiting time, above all on a slow or shared disk.

What does cut the file count is a **spatial range**. RAMSES orders its domains along a Hilbert
curve, so a sub-box maps to a contiguous set of CPU files and Mera opens only those. It reports
how many it skipped:

So on a large run:

- want a cheaper *overview*: lower `budget` or `lmax`, same number of files, fewer cells each
- want a cheaper *region*: give `xrange`/`yrange`/`zrange`, fewer files opened

`quicklook` itself always looks at the whole box. When you want a region, that is a `gethydro`
call with ranges, or a `report` plan.

A related question: can gas cells be subsampled the way particles can? Particles have a
`subsample` keyword that skips whole CPU files, for a quick estimate. Gas has no such switch,
deliberately. Skipping files makes a map spatially incomplete, with holes where the skipped domains
were. Coarsening the level
instead keeps every part of the box and conserves mass. For gas, level is the right lever.

## Step 5: when `quicklook` is not enough

`quicklook` is deliberately fixed. When you want a different set of panels, `report` lets you
choose them, and it comes with a cost model.

```julia
plan = ReportPlan(output; path=path,
                  cards = [ProjectionCard(:hydro, :sd; unit=:Msol_pc2, direction=:z),
                           PhaseCard(:hydro, :rho, :T; weight=:mass, xunit=:nH, yunit=:K)])
preview(plan);
```

`preview` prints what the plan will do and what it is expected to cost. The estimate comes from a
model of the form

The first term is the per-file cost, scaled by the number of CPU domains, which is why the
estimate reacts to a run with thousands of files rather than only to its cell count.

The coefficients start from values measured on a laptop, so on your machine the first estimate is
only a rough guess. `calibrate!` runs a small report on two levels and fits both terms to your
machine. No estimate can know whether the files are already in memory, so the first read of new data
can take several times as long:

```julia
calibrate!(output; path=path);
```

```julia
# the same plan, now with coefficients measured on this machine
e = estimate(plan)
```

Now run the plan. It prints a text dashboard and returns the cards, with the time that each part took:

```julia
rep = report(plan)
```

If the estimate is larger than you want to wait, `downsample` reduces the plan to fit a target
time. It lowers the level that is read first, and then the number of pixels and bins. `preview`
shows what is left:

```julia
preview(downsample(plan, 1.0));      # at most about one second
```

## Which one do I want?

- **Just tell me what this is** → `quicklook(output; path=path)`
- **Only the header, right now** → `quicklook(output; path=path, read=false)`
- **Only the gas, or only the stars** → `datatypes=[:hydro]` / `[:stars]`
- **Edge-on as well as face-on** → `directions=[:z, :x]`
- **It is too slow** → lower `budget` or `lmax` for the whole box; use a spatial range for a region
- **I want specific panels** → `report` with a plan
- **How long will that take?** → `calibrate!` once, then `preview` or `estimate`

## Next steps

- [Hydro: First Inspection](01_hydro_First_Inspection.md), the manual version of what `quicklook`
  automates
- [Bundling Arguments](bundled_arguments.md), for reusing the same window across calls
- [Pipelines](pipelines.md), for loading every component in one call and keeping one
  selection across loading and projection
- [Multi-Threading](multi-threading/multi-threading_intro.md), since the reader threads over CPU
  files and this is where that pays off


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/first_look
