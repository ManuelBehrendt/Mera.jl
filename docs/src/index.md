# Mera.jl

*High-performance analysis of astrophysical simulations in pure Julia: RAMSES natively and in full, plus AREPO, GADGET, PLUTO, Athena++, FLASH, Chombo and AMReX/Quokka through one unified API*

[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.3675254.svg)](https://doi.org/10.5281/zenodo.3675254)

**Mera** reads and analyzes astrophysical simulation output natively in Julia. Built for **RAMSES**, multi-resolution AMR grids, particles, gravity, clumps and radiative-transfer fields loaded into memory-efficient tables, and now reading **AREPO, GADGET, PLUTO, Athena++, FLASH**, **Chombo** and **AMReX/Quokka** through the same API. It computes 170+ physics-derived quantities on demand (across hydro, particles, gravity, RT and clumps) and provides conservation-correct projections, profiles, flux budgets and structure finding, all through one unified, multiple-dispatch API.

Formats are read through a registry rather than hard-wired, so the analysis works on the data and
never learns which code produced it. `quicklook` is the quickest way in: point it at a snapshot you
have never seen and it reports what is there and draws it.

Coverage is deepest for RAMSES: it is the only code with dedicated `getgravity`, `getrt` and `getclumps` readers, because it writes those to separate files. Where another code stores the same physics inside its snapshot, Athena++ `phi`, FLASH `gpot`, Chombo `gravitational-potential`, Athena++ six-ray radiation, the reader maps it to the canonical field, so `getvar(gas, :gpot)` works there too. AREPO, GADGET, PLUTO and AMReX/Quokka also provide particles, and AREPO and GADGET group catalogues (`getgroups`; subhalos are not read).

!!! warning "You are reading the multi-code development docs"
    This is the `multicode` branch, version 1.17.0+multicode. It is `master` plus the frontends for
    **AREPO, GADGET, PLUTO, Athena++, FLASH**, **Chombo** and **AMReX/Quokka**, and it is never
    registered, so it is installed by URL:

    ```julia
    ] add https://github.com/ManuelBehrendt/Mera.jl#multicode
    ```

    [Multi-code support](multicode.md) shows a way with a much smaller download. The released 1.x line
    reads RAMSES only.

The other readers are newer and narrower than the RAMSES one. They are tested with small files made to
match each format and with a few real runs, not with a broad range of them.
[Where we stand](multicode.md#Where-we-stand) lists what each one reads and what it was tested against.
Widening that is mostly reader work rather than core work, because the analysis layer is code-blind, so
[tests on your own simulation and bug reports](multicode.md#Testing-it-on-your-own-simulation) move it
forward quickly.

!!! tip "Need a feature for your research?"
    If your project needs an analysis method, a RAMSES variant or a reader for another code that
    Mera does not have yet, write to [mera@manuelbehrendt.com](mailto:mera@manuelbehrendt.com).
    I am happy to collaborate on extensions.

![Mera.jl Computational Astrophysics Workflow](assets/representative_mera_60.webp)

*Computational astrophysicist analyzing AMR simulation data with Mera.jl's powerful visualization and analysis capabilities*

## Start here

Install the package:

```julia
using Pkg
Pkg.add("Mera")
using Mera
```

In the REPL, `using Mera` greets you with:

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.17.0+multicode | Julia 1.13.5 | 8 threads
```

It shows the Mera version, the Julia version and how many threads Mera can use. With one thread,
Mera adds a hint: start Julia with `julia -t 8` (or set `JULIA_NUM_THREADS=8`) to use eight of them.
`show_threading_info()` says more, also about notebooks. In scripts the greeting is a single
`[ Info: Mera v1.17.0+multicode` line, and `MERA_QUIET=1` turns it off.

Then run something on a real RAMSES simulation. `download_testdata` fetches one of Mera's public
test simulations and hands you the path:

```julia
using Mera, CairoMakie
path = download_testdata("stromgren3d")   # a source ionising neutral gas
info = getinfo(path, output=7)            # the last of its seven snapshots
gas  = gethydro(info)
p    = projection(gas, :xHII)             # the ionised-hydrogen fraction

heatmap(p.extent[1:2], p.extent[3:4], p.maps[:xHII]; colormap=:inferno)
```

![Ionised hydrogen around a source, from the Strömgren test simulation](assets/home/first_projection.png)

`projection` returns an object rather than a picture: the map is `p.maps[:xHII]` and its edges are
`p.extent`, in kpc here, so you can draw it with any plotting package. Mera draws nothing itself.

The source sits at a corner of the box and ionises outward, so the run follows one octant of the
sphere at eight times the effective resolution. Its answer is known: the ionisation front should
follow the Strömgren law, which is what Mera's own test suite checks it against.

With a simulation of your own, point `getinfo` at the output folder and continue the same way:

```julia
info = getinfo(300, "/path/to/simulation")   # reads output_00300
gas  = gethydro(info)
```

Loading several components means writing the same selection on each call. One call does all of
it, and the same line works on a converted Mera file:

```julia
(; hydro, particles, info) = loadall("/path/to/simulation", 300;
                                     lmax=10, xrange=[-10., 10.],
                                     center=[:bc], range_unit=:kpc)
```

See [Pipelines](pipelines.md) for that, for the matching projection shorthand, and for keeping
one selection in step across a whole script.

Once you are past the tutorials, the [Gallery](gallery.md) holds complete workflows you can point
at your own simulation, and is where to share the analysis behind a paper.

If you are working with an AI assistant, [Using an AI Assistant](assistant.md) has a short file to
give it so that it writes Mera that runs, and the three checks worth keeping in any script it
produces. The chat button at the bottom right of every page answers questions from this
documentation, and coding assistants can look Mera up themselves on
[Context7](https://context7.com/manuelbehrendt/mera.jl); the same page shows how to
[connect one](assistant.md#Connect-a-coding-assistant). It is an experiment rather than a policy.

[Where to start](where_to_start.md) is the other way in: one table from "I want to …" to the
function that does it, for the twenty things people reach for first.

**Next: [First Look](first_look.md).** It shows what one command tells you about an unfamiliar
output, and what it costs on a large one. From there the sidebar follows the order you will
actually work in: inspect, load, select, compute, project.

## Installing the plotting packages

Mera itself draws nothing. The tutorials plot with **CairoMakie**, and a few older pages (projection,
cosmology, radiative transfer) use **PyPlot**. Neither is a Mera dependency, so add whichever you need
before running a page that plots:

```julia
Pkg.add("CairoMakie")   # what most tutorial figures use
Pkg.add("PyPlot")       # only the pages that import it
```

Mera's Makie support ships as a package extension: it activates by itself once a Makie backend
such as CairoMakie is loaded, with nothing further to install.

For the wider ecosystem around a Mera workflow, tables, units, statistics and IO, see
[Recommended Packages](recommended_packages.md).

**Requirements**: Julia 1.10 or newer, **1.13 recommended**, and 8GB+ RAM
**Platforms**: macOS (including Apple Silicon), Linux, Windows
**Tested on every push**: Julia 1.10, 1.11, 1.12 and 1.13 on Linux and Windows, 1.10 and 1.13 on macOS (all four once a week and before each release)

Julia 1.10 is the minimum the package supports (`julia = "1.10"` in `Project.toml`). It is the
long-term support release and stays in CI so it keeps working. We recommend 1.13: it is the current
stable release, and the full test suite with real snapshots runs on it. There is no need to switch
for speed, because Mera is equally fast on 1.10, 1.12 and 1.13 (see [Julia for Simulation
Analysis](julia_for_simulation_analysis.md)). These runs need no simulation data: the analytic
conservation oracles, the readers of the other codes on small synthetic files, the IO layer and the
mera-file round-trips. The tests of
the public test simulations run on every push too, on Linux with Julia 1.13. The full suite, which
also reads larger simulations that are not public, runs before each release on one configuration:
**Julia 1.13 on macOS (Apple Silicon)**.

## What Mera gives you

**One API across data types.** Mera reads six: hydro, particles, gravity, clumps, sinks and
radiative transfer. MHD is not a seventh, the magnetic field arrives as extra columns on hydro.
The same function name works on each, and Julia's multiple dispatch selects the right method, so
you write the analysis once:

```julia
getvar(gas,       :mass)     # cell mass, density times volume
getvar(particles, :mass)     # particle mass, discrete values
getvar(clumps,    :mass)     # clump mass, one row per clump
getvar(sinks,     :mass)     # sink mass, the column RAMSES calls msink

getvar(gravity,   :epot)     # gravity carries a potential, not a mass
getvar(rt,        :Np1)      # photon density of group 1
getvar(gas,       :bx)       # MHD, as a field on the hydro cells

projection(gas,       :rho)  # gas density
projection(particles, :age)  # stellar age distribution
projection(rt,        :Np1)  # photon density, through the same engine
```

Dispatch picks the method, it does not invent physics: a quantity exists where it means
something. `:mass` is defined for gas, particles, clumps and sinks, while gravity and RT carry
fields instead. Projection covers the types laid out on the AMR grid and the particles, so clumps
and sinks, which are catalogues of points, are analysed through regions and `getvar` rather than
projected.

**AMR handled correctly.** Multi-resolution grids are read natively from the RAMSES binary
format, with Hilbert space-filling curve support, correct level weighting, and projections that
conserve mass across refinement boundaries.

**One table, one row per cell.** Mera holds a snapshot as a table: one contiguous column per
quantity, sorted on the cell's grid address `(level, cx, cy, cz)`. Three things follow, and they
are why the rest of this page is possible.

The **refinement level travels with every cell**, so nothing has to be resampled onto a uniform
grid first. A projection deposits each cell at its own size in a single pass over all levels, and
`:level` can be selected on like any physical quantity.

**You can select on any quantity.** Give a condition on anything `getvar` computes, in any unit, and
combine conditions: `filterdata(gas, Above(:T, 1e4, :K) & Below(:rho, 1e3, :nH))`. The result holds
only the cells that pass, so every later step works on less data.

**Results stay the same kind of thing.** A region or a filter hands back an object of the original
type, so `subregion` into `filterdata` into `projection` into `getvar` chains without adapters or
conversions.

**Built for large outputs on ordinary machines.** Selective loading keeps memory in hand, and the
numbers are measured rather than assumed. Convert a snapshot once with `savedata` and reading it
back is the same data, cheaper, and on one thread:

| reading one snapshot, all components | from the RAMSES output | from the Mera file |
|---|---:|---:|
| time | 37.1 s, 16 threads | **21.1 s, 1 thread** |
| memory allocated | 93.0 GB | **47.4 GB** |
| size on disk | 53.18 GB in 20489 files | **12.73 GB in 1 file** |

A production run with 5120 CPU files and 20489 files on disk, read at full resolution. The
gain comes from not re-parsing every Fortran file and not storing the AMR hierarchy, so it
grows with the file count and depends on your simulation. [Performance](benchmarks/performance.md)
has the method, the limits, and the raw reports.

**Physics on demand.** Nothing is precomputed and nothing is stored twice: ask for a quantity by
name and Mera derives it from what the snapshot actually holds, in the unit you ask for.

| | |
|---|---|
| thermodynamics | temperature, sound speed, mean molecular weight, five entropy measures, cooling time and length |
| kinematics | velocities and Mach numbers in Cartesian, cylindrical and spherical frames, and the squared components the dispersions build on |
| magnetic fields | components in three coordinate systems, magnitude, magnetic pressure, plasma beta, Alfvén speed, and Alfvén, fast and slow magnetosonic Mach numbers |
| gravity | potential, accelerations and forces in three coordinate systems, specific and total binding energy |
| stability and star formation | Jeans length, mass and number, local virial parameter, free-fall time |
| angular momentum | specific and total, Cartesian, cylindrical and spherical components |
| radiative transfer | ionisation fractions, number densities, photoionisation and photoheating rates, recombination |
| geometry | cell size and volume, cylindrical and spherical radii, and their minimum-image forms for a periodic box |
| cosmology | overdensity, formation redshift and time, physical age from conformal birth time |

A quantity exists where the data supports it: the magnetosonic Mach numbers need a magnetic field,
the ionisation states need radiative transfer. `getvar()` prints the current list, and
[`add_field`](derived_fields.md) adds your own on the same footing.

**Cells are split, not counted.** Say you want the mass inside a sphere of 10 kpc. The sphere is
round. The cells are boxes. Some cells lie half in and half out, and you have to decide what to do
with them.

The usual rule looks at the centre of each cell and takes the whole cell or nothing. Mera can keep
the part that is really inside:

```julia
sph = subregion(gas, sphere(10.))   # 10 kpc around the box centre
msum(sph, :Msol)                    # the mass inside 10 kpc
```

Every cell on the edge gets a `:fraction`, a number between 0 and 1, saying how much of it lies
inside. `getvar(:mass)` and `getvar(:volume)` both use it. This gives you one thing you can rely
on: **the parts add up to the whole.** A sphere of 10 kpc is exactly the 5 kpc sphere plus the
shell from 5 to 10 kpc.

How much this changes a number depends on what the edge passes through. Around a large region in
ordinary gas the two mistakes, gas wrongly added and gas wrongly dropped, cancel to well under a
percent. They stop cancelling when the edge cuts something heavy: in the `mw_L10` test galaxy a
thin shell with its edge on the densest cell comes out **14 % too heavy**. Splitting removes the
question, so you do not need to know which case you are in.

That is the arithmetic. The **picture** is a separate question: a projection spreads each edge
cell's fraction-weighted mass over its whole footprint, so a boundary drawn on a coarse patch looks
soft. `subregion(..., refine_to=[0.05, :kpc])` subdivides the straddling cells until their children
are no larger than that, and the rendered edge sharpens to the scale you set. It is a rendering tool,
not an accuracy one: `:fraction` already counts the part of each cell inside, so a total moves only
by the accuracy of this fraction, about one part in 100 000 for a sphere with a radius of ten cells.

Only the region values do this, `sphere(10.)` and the other shapes, and `projection` with
`split=true` on its `depth` or `fov` cut. The `xrange`/`yrange`/`zrange`
options when loading, the older style with symbols, and `covering_grid` all count whole cells.
Stars, dark matter and clumps are points, so there is nothing to split. See
[Subregions](api/subregions.md).

**Results you can defend.** Pin versions with a `Project.toml` and `Manifest.toml` in your own
analysis project, and record what produced each number with [`provenance`](provenance.md). See
[Reproducibility](reproducibility.md) for how the pieces fit together. Every file Mera saves or
exports gets a small readable sidecar, `<file>.meta.json`, with the snapshot, the units, the
SHA-256 of the file, your script and your package versions, and `bundle` turns a finished analysis
folder into one record for a data repository: see
[Sharing Results & Sidecars](export_sidecars.md). VTK export preserves AMR structure for ParaView
and VisIt.

Mera supports RAMSES stable-17.09 through stable-19.10, and the 2025.05 and 2026.05 releases. The
public test simulations are produced with RAMSES 2026.05 and checked against its own reference
solutions on every release, so that support is exercised rather than assumed. Mera is in active use
and active development.

## About the data in these tutorials

The tutorial pages analyse research-scale RAMSES simulations, several gigabytes each. They are
worked examples: read them to see what an analysis of real data looks like, and adapt the code to
your own outputs. Those particular simulations are not distributed, so point the examples at a
snapshot of your own, or at one of the test simulations below.

To run code as you read, Mera publishes a small set of test simulations, fifteen of them, most a
few megabytes (about 300 MB together). Every one carries either an analytic oracle, a law that
follows from its own setup, or is checked against reference values published by the RAMSES
developers. Mera's own test suite verifies the package against them, so you can confirm an
installation behaves correctly. Fetch them all with `download_testdata()`, or one at a time by name
(`download_testdata("sedov3d_amr")` is 2.3 MB).

Some tutorial pages already use data that you can get. The first inspection of
[radiative transfer](01_rt_First_Inspection.md) and of [sinks](01_sinks_First_Inspection.md), the page
on [Radiative Transfer](10_multi_RadiativeTransfer.md) and [Test Simulations](test_simulations.md) run
on the published test simulations. The [cosmology page](09_multi_Cosmology.md) tells you how to
download the public sample dataset of the yt project that it reads.

[Clump Finding: Synthetic Example](clumpfind_synthetic.md) needs no download at all: it builds its
data in memory, and compares the clumps it finds with the ones it put in.

Every tutorial builds its paths from one variable, so you do not have to edit the cells. Point it
at your own simulations and the examples run against them:

```julia
ENV["MERA_EXAMPLES"] = "/path/to/your/simulations"   # before `using Mera`
```

## Where to go next

If you already know what you want to compute:

| you want to | go to |
|---|---|
| see what is in an unfamiliar output | [First Look](first_look.md) |
| learn the objects and the units | [First Steps](00_multi_FirstSteps.md) |
| make a density map | [Projections](06_hydro_Projection.md) |
| load only part of a large output | [Load by Selection](02_hydro_Load_Selections.md) |
| cut out a spatial region | [Get Subregions](03_hydro_Get_Subregions.md) |
| compute masses and other quantities | [Basic Calculations](04_multi_Basic_Calculations.md) |
| store or share a snapshot | [Mera Files](07_multi_Mera_Files.md) |
| hand a map or profile to Python or another tool | [Exporting Data](exporting_data.md) |
| publish results with the record of where they came from | [Sharing Results & Sidecars](export_sidecars.md) |
| make it faster | [Multi-Threading](multi-threading/multi-threading_intro.md) |
| know what it costs before you run it | [Performance](benchmarks/performance.md) |
| look up a function | [Complete API](api.md) |

Coming from another analysis tool, or new to Julia:

- [Coming from Other Tools](switching_to_mera.md), a concept-to-verb mapping, one complete
  worked workflow, and the differences to expect, stated honestly
- [Julia for Simulation Analysis](julia_for_simulation_analysis.md), environments, compile
  latency, memory and threads, scoped to this kind of work
- [Troubleshooting](troubleshooting.md), the first-hour errors, listed under the message Mera
  actually prints

## Citation

If you use Mera in your research, please cite it. This supports continued development and helps
other researchers discover the tool. `citation()` prints the BibTeX for the exact Mera version you
use, and `citation(gas)` adds the RAMSES papers your run needs, such as the RT or MHD paper. The
DOI badge above leads to the same record on Zenodo. Please also star the
[GitHub repository](https://github.com/ManuelBehrendt/Mera.jl).

## Community and support

- [GitHub Discussions](https://github.com/ManuelBehrendt/Mera.jl/discussions): ask questions,
  share tips, get help
- [Show and Tell](https://github.com/ManuelBehrendt/Mera.jl/discussions/categories/show-and-tell):
  share your scientific results and visualizations
- [Report Issues](https://github.com/ManuelBehrendt/Mera.jl/issues): bug reports and feature
  requests
- In the REPL: `?getinfo` for function docs, `methods(getinfo)` for available methods
- [Jupyter notebooks](https://github.com/ManuelBehrendt/Notebooks/tree/master/Mera-Docs/version_1.1)

## Ambient Study Music

**Ambient Study Music**: by MERA, inspired by astrophysics. Eighteen tracks, each named after an
astronomical object. Written alongside the package, and meant for long sessions with data.

```@raw html
<p align="center">
  <img src="assets/ambient_study_music.jpg" alt="Ambient Study Music" width="330" style="border-radius: 6px;">
</p>
<p align="center">
  <a href="https://open.spotify.com/album/4WiGfc2nQAj02jeJRY0dTn" target="_blank" rel="noopener noreferrer">Spotify</a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://music.apple.com/de/album/ambient-study-music/6805943329?l=en-GB" target="_blank" rel="noopener noreferrer">Apple Music</a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://youtube.com/playlist?list=OLAK5uy_mlavbfbMJji-L-Z49pyTUVQtP7aWr_MqM" target="_blank" rel="noopener noreferrer">YouTube</a>
</p>
```

## License

MIT License, Copyright (c) 2019 Manuel Behrendt.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

[NOTICE.md](https://github.com/ManuelBehrendt/Mera.jl/blob/master/NOTICE.md) names the projects that parts of the code
follow.
