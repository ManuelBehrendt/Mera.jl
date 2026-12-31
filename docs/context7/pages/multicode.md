# Multi-code support

!!! note "There is no public demo dataset for these codes yet"
    The readers are exercised end to end in Mera's own test suite, but the fixtures that suite uses
    are not published: every simulation in the public test set is RAMSES. So the way to try a reader
    is to point it at **your own** output, which is also the contribution this branch most needs.
    See [Testing it on your own simulation](#Testing-it-on-your-own-simulation) below.

**This branch reads RAMSES, PLUTO, Chombo, Athena++, FLASH, GADGET, AREPO and AMReX/Quokka through
one API.**
It is development work, not part of any 1.x release. Install it with:

```julia
] add https://github.com/ManuelBehrendt/Mera.jl#multicode
```

This downloads much more than the branch: about 400 MB with Julia 1.13, about 1 GB with older versions.
The following way it is about 40 MB:

```bash
git clone --depth 1 --branch multicode https://github.com/ManuelBehrendt/Mera.jl Mera-multicode
```

Then install the folder with `] dev ./Mera-multicode`. Later, `git pull` in this folder brings the latest
changes.

## Where we stand

`getinfo` detects the code from the files it finds, and stores it in `info.simcode`. Override with
`code=` if you need to.

| Code | Format | Grid | What you get | Tested against | Reader page |
|---|---|---|---|---|---|
| **RAMSES** | native binary | AMR | gas, gravity, particles, RT, clumps, sinks | real simulations, in depth | native |
| **PLUTO** | `grid.out` + `.dbl` | uniform | gas, particles | real run (gPLUTO, Sedov), format fixtures | [PLUTO](pluto_reader.md) |
| **Chombo** (PLUTO-AMR) | Chombo HDF5 | AMR | gas | real runs (yt ORION2 IsothermalSphere, TurbBoxLowRes), format fixtures | [Chombo](chombo_reader.md) |
| **Athena++** | `.athdf` HDF5 | AMR | gas, MHD | real run (Sedov), format fixtures | [Athena++](athena_reader.md) |
| **FLASH** | HDF5 PARAMESH | AMR | gas, MHD | real runs (yt samples, Sedov), format fixtures | [FLASH](flash_reader.md) |
| **GADGET**, GIZMO | HDF5 `PartType*`, GADGET-2 binary (SnapFormat 1/2) | particles | particles, SUBFIND groups | real runs (AGORA GADGET-3 and GIZMO, a GADGET-4 run, yt samples), format fixtures | [GADGET](gadget_reader.md) |
| **AREPO** | HDF5 `PartType*` | moving mesh | gas cells (with `:volume`), particles, SUBFIND groups | real run (AGORA), format fixtures | [AREPO](arepo_reader.md) |
| **Quokka** (AMReX/BoxLib) | AMReX plotfile | AMR | gas, particles | real runs (Sedov; yt samples of Nyx and Orion), format fixtures | [AMReX / Quokka](amrex_reader.md) |

GADGET and AREPO are different codes, one smoothed-particle, one moving-mesh, but they write the
same HDF5 snapshot layout, so one reader serves both and each has its own page for what differs.
GIZMO writes that layout too, and `info.simcode` names it. Data sets produced with these codes,
IllustrisTNG and EAGLE among them, are read through the same path. SWIFT's snapshots only look alike,
and Mera refuses them with a message.

**Only RAMSES has separate `getgravity`, `getrt`, `getclumps` and `getsinks`**, because RAMSES writes
those to their own files. Where another code keeps the same physics inside its snapshot, the reader maps it
to the standard field, but there is no separate entry point.

**"Format fixtures"** means files built to match each format specification exactly. They pin down
geometry, units and cell conventions. **"Real run"** means output written by the code itself, read
in the test suite and checked against known answers; [How the Readers Are Tested](validation.md)
lists them. Every code meets more variety in production runs than any test holds. A snapshot from you closes that gap.

### Which entry point works on which code

Every reader registers itself with the entry points it implements, so the table below is
**generated from the reader registry at build time**: it cannot drift from the code. Query the
same information programmatically with `supports(info, :gravity)` / `capabilities(info)`; an
unsupported call fails fast with a message naming what IS available for that code.

That table is generated from the reader registry when this page is built, so it always states what
the branch actually does, never what it intends to do.

A column that starts with a colon is not a function of its own. `:physics`, `:input_files`, `:outputs`
and `:output_files` say what [`simulationrecord`](@ref), [`timeseries`](@ref) and the sidecars can ask the
reader for: the physics of the run, the files that define it, the list of its outputs, and the files of
one output.

AMReX/BoxLib is the container used by Quokka, and by Castro, MAESTROeX, Nyx, Orion and WarpX, so one
reader opens several codes at once.

Data is loaded **per type**, exactly as for RAMSES: [`gethydro`](@ref) always, and
[`getparticles`](@ref) where the code wrote particles (PLUTO). Only what a code actually stored is
available, e.g. an Athena++/FLASH plot file is hydro + cell-centred MHD only.

!!! note "“Chombo” is a format, not a code"
    The **Chombo** row above is a *file format*, not a physics code: Chombo is a block-structured AMR
    **framework** (Lawrence Berkeley National Laboratory) whose HDF5 output is shared by PLUTO (AMR
    mode), Orion, Charm, BISICLES and others. Mera reads any Chombo-format `.hdf5` the same way, see
    [PLUTO-AMR (Chombo)](pluto_reader.md#PLUTO-AMR-(Chombo)).

**Self-gravity** rides along the same way: where a code writes a gravitational potential into its
snapshot (Athena++ `phi`, FLASH `gpot`, Chombo `gravitational-potential`) the reader exposes it as
a single canonical field, so `getvar(gas, :gpot)`, and `projection`, `timeseries`, … on it, runs
identically on every code.

**Chemistry & radiative transfer** follow suit. A code's species abundances (Athena++ writes its
chemistry networks as `rH`/`rH2`/`rCO`/`rH+`/…) are mapped to **canonical fractions**, `:xHI`,
`:xH2`, `:xCO`, `:xHII`, …, and radiation-transport fields to canonical names too: `nr_radiation`
energy/flux → `:Erad`/`:Frad_*`, and a six-ray chemistry run's per-frequency mean intensities
(`ir_avg0…7`) → **photon groups** `:Np1…:Np8` (the RAMSES-RT convention). Because these land as
direct columns, `getvar(gas, :xH2)` or `getvar(gas, :Np1)`, a `projection` of either, or a
`timeseries` of an abundance runs the same on every code that writes them. RAMSES RT runs keep their
own descriptor-based `getvar` species; the canonical names are the shared vocabulary.

A full **PDR** run (gow17 C/O chemistry + six-ray transfer) needs an implicit ODE solver, the
stiff network overruns the forward-Euler solver, so the run is built against **CVODE** (SUNDIALS).
Mera's reading of all 12 species and the 8 photon-group fields is independent of the solver.

**Particles** load through [`getparticles`](@ref) into a `PartDataType`, code-blind too: PLUTO
Lagrangian particles, and the **GADGET HDF5** snapshot layout, written by GADGET, AREPO and GIZMO, with its
gas/DM/star particle types, so `msum`, `center_of_mass`, `getvar` and projections run the same on a
RAMSES halo or a GADGET galaxy. (Athena++/FLASH particle reading is not yet wired.)

**Multi-output workflows** are code-blind too: [`timeseries`](@ref) and
[`getmovie`](@ref)/[`savemovie`](@ref) discover the output numbers in a directory per format
(`*.NNNNN.athdf`, `*_hdf5_plt_cnt_NNNN`, PLUTO's `dbl.out`, …) and iterate them through the generic
loader, so a time-series or movie reduction runs the same call on every supported code.

**Mera files** are code-blind too: [`savedata`](@ref) stores what a reader returned, and
[`loaddata`](@ref) brings it back, whole or in part. This also helps where a reader cannot choose:
those of PLUTO, Chombo, Athena++ and FLASH load every column of the output. Save the object once,
then read only what the next step needs:

```julia
savedata(gas, :write; path="mera_files/")
gas = loaddata(info.output, "mera_files/", :hydro; vars=[:rho, :p])   # two columns and the positions
```

Whether it pays to convert a whole output depends on the code. A RAMSES output stores every parent cell
and spreads its data over many files. A Mera file does neither, so it is smaller and loads faster. A
GADGET or AREPO snapshot is already a few files with plain arrays, and there is little to gain:

| data | size of the Mera file | loading it |
|---|---|---|
| RAMSES | 2 to 4 times smaller | 2 to 8 times faster |
| Chombo | 2.6 times smaller | 4 times faster |
| PLUTO, FLASH | 1.4 times smaller | 2 times faster |
| Athena++ | up to 1.5 times larger | 1.5 times faster |
| GADGET and AREPO, plain arrays | between 1.2 times smaller and 1.4 times larger | 1.5 to 3 times slower |
| AREPO, compressed arrays (CAMELS) | 1.8 times larger | 2 times faster |

*Mera 1.16 on a laptop, one to four outputs per code with 0.3 to 36 million cells or particles, all files in
memory, one thread. The RAMSES row also holds the runs of [Measured Performance](benchmarks/performance.md)
with up to 16 threads. The size is that of the whole original, which can hold quantities that Mera does not read.*

So keep the original of a GADGET or AREPO snapshot. A Mera file still helps there for a selection that you load
again and again, such as one halo.

For a map of GADGET, GIZMO or AREPO gas, name `:hsml` or `:volume` as well. With one of them
[`projection`](@ref) smooths the gas over the size of its cells, without it every cell counts as a
point.

## Testing it on your own simulation

This is the most useful thing anyone outside the project can do, and it needs no knowledge of Mera.

```julia
using Mera
info = getinfo("/path/to/your/output")   # the reader is chosen from the files it finds

gas = gethydro(info)                     # grid codes: RAMSES, PLUTO, Chombo, Athena++, FLASH, Quokka
gas = getparticles(info; families=[0])   # GADGET, GIZMO, AREPO: the gas lives in the particle file
```

From either line onwards, every tutorial on this site applies. `capabilities(info)` lists what your
file supports, and asking for something it does not carry fails with a message naming what it does.

**Why every tutorial applies.** The readers differ, but what they produce does not. Each one returns
the same Julia objects, a `HydroDataType` for gas cells and a `PartDataType` for particles, with the
same columns, units and cell convention. `projection`, `profile`, `phase`, `subregion` and `getvar`
are written against those objects and never ask which code wrote the file. Take any page on this
site, change the path, and the rest of the code is unchanged.

**What is worth checking first**, in the order that finds problems fastest:

1. **Does it read at all?** `getinfo` then `gethydro`. A format variant nobody has met is a normal
   outcome here.
2. **Is the geometry right?** `sum(getvar(gas, :volume))` should equal the box volume, and
   `extrema(getvar(gas, :x))` should span the box. This one check catches most reader bugs.
3. **Are the numbers right?** Compare a density range, a total mass, or one projection against the
   tool you already use for this code. Disagreement is the single most valuable thing you can report.
4. **Does the analysis work?** A projection, a radial profile, a phase diagram. If the object loaded
   correctly, these follow.

**Where to be careful.** A derived quantity needs the data behind it: `getvar(:T)` needs pressure
and density, `:mach_alfven` needs a magnetic field. If the snapshot does not carry them, the call
says so rather than guessing. And these readers have met far fewer real runs than the RAMSES one,
so your simulation may be the first of its kind one has seen.

## The shared contract

Whatever the source code, a loaded object obeys the same rules. This is what makes the analysis
code-blind, and what the cross-reader test (`test/59_multicode_contract_tests.jl`) checks:

- **Cell convention.** A cell at `level` with 1-based integer index `cx` spans
  `[(cx−1), cx]·boxlen/2^level`, so its **centre** is `getvar(:x) = (cx−0.5)·boxlen/2^level`
  (likewise `cy`, `cz`); its size is `boxlen/2^level`. AMR readers carry a `:level` column; uniform
  readers have a single level.
- **Exact tiling.** The leaf cells cover the box with no gaps or overlaps, `Σ getvar(:volume) = boxlen³`.
  This is the decisive correctness check every reader is validated against on real data.
- **Spatial selection.** `gethydro(info; xrange, yrange, zrange, center, range_unit)` selects a window
  at load time (HDF5 AMR readers read only the intersecting blocks); the result equals a full load
  filtered by `getvar(:x)`, and the window is recorded in `obj.ranges`. Level/resolution is **not** a
  load argument, on a leaf-cell list a level cap would leave holes. It is chosen at analysis time
  (`projection(…, res=)`).

None of this is a reason to avoid the non-RAMSES readers. It is a reason to check your first
result against something you already trust, and to tell us when it disagrees.

**What to cite.** [`citation`](@ref)`(info)` gives the BibTeX of Mera and of the code that wrote
the data: PLUTO, Athena++, FLASH, Quokka, AMReX, AREPO and GIZMO each have their paper. A
GADGET run lists both the GADGET-2 and the GADGET-4 paper, because the files do not say which
version wrote them; keep the one that applies. Chombo itself has no paper with a DOI, so a Chombo
file cites the code that wrote it: PLUTO-AMR when `pluto.ini` lies next to it, ORION2 when
`orion2.ini` does or the file carries ORION2's `CeilVA_mass` attribute (the rule yt uses), and
ORION2's sink-particle paper when a `.sink` file is there. An AMReX plotfile lists AMReX and the
code that names itself in its `job_info`: Castro, MAESTROeX or Nyx. [`datacite`](@ref) names the
code paper as related work.

**What the run used.** [`simulationrecord`](@ref)`(info)["physics"]` describes the physics of the
run with the keys every code shares: `hydro`, `mhd`, `gravity`, `particles`, `radiative_transfer`,
`cooling`, `star_formation`, `feedback` and `sinks`. Each is on, off, the settings of that process,
or `nothing` when the output does not say. The parameters it was read from sit next to the summary:
PLUTO's `definitions.h` and `pluto.ini`, the components of a Chombo file, the Athena++ input file,
the runtime parameters and setup call stored in a FLASH file, the inputs in an AMReX plotfile's
`job_info`, and the `Config` and `Parameters` groups of an AREPO or GADGET-4 snapshot.

## Where to go next

- The reader pages in the sidebar, for what each format gives you and what it does not.
- **[Differences between Codes](differences_between_codes.md)**, for what the codes store
  differently and what Mera decides for you.
- **[How the Readers Are Tested](validation.md)**, with the AGORA and Sedov comparisons.
- **[Contributing a reader](multicode_contributing.md)**, if your code is not here yet, or if
  you can test one against a real simulation.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/multicode
