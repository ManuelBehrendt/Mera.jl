---
title: "Mera.jl: Analysis of astrophysical simulations in Julia"
tags:
  - Julia
  - astronomy
  - astrophysics
  - simulations
  - adaptive mesh refinement
  - RAMSES
  - galaxy evolution
authors:
  - name: Manuel Behrendt
    orcid: 0000-0002-8759-941X
    affiliation: "1, 2, 3"
affiliations:
  - name: Center for Astrophysics and Planetary Science, Racah Institute of Physics, The Hebrew University of Jerusalem, Israel
    index: 1
    ror: 03qxff017
  - name: Max Planck Institute for Extraterrestrial Physics, Garching, Germany
    index: 2
    ror: 00e4bwe12
  - name: University Observatory Munich, Faculty of Physics, Ludwig-Maximilians-Universität München, Germany
    index: 3
    ror: 05591te55
date: 28 November 2026
bibliography: paper.bib
---

# Summary

`Mera.jl` [@Behrendt_Mera_Zenodo] is a Julia [@Bezanson2017] package for analysing astrophysical
simulations. The released version reads RAMSES [@Teyssier2002], a widely used code that writes gas
on an adaptive mesh, refined where more detail is needed, together with gravity, radiation,
particles, sinks and clumps. `Mera.jl` reads all of it into Julia tables. It selects regions,
derives quantities in any unit, and makes maps from any angle, volume renderings, profiles,
clump catalogues and movies (\autoref{fig:avalon}). When one of its regions
cuts through a cell, `Mera.jl` counts only the share of the cell inside it. Saved results record
the snapshot, the versions of Julia and the packages, and checksums of the run's input files. Readers for other codes can be added and then use
the same analysis.

![Gas surface density at 62° inclination and edge-on, velocity along the line of sight, temperature weighted by
mass and stellar surface density of a simulated galaxy like the Milky Way from the AVALON project
after 579 Myr
(RAMSES, 167 million cells, finest cells 5.9 pc, panels 32 kpc wide). Rendered with CairoMakie
[@Danisch2021].
\label{fig:avalon}](avalon_offaxis.png){ width=100% }

# Statement of need

RAMSES is used from regions of star formation to galaxies in their cosmological context, and its
snapshots can reach several hundred gigabytes. In raw form they are hard to work with. Gas lies in
cells of many sizes, stars and dark matter are particles, all in code units and split over many
files, with a layout that depends on the RAMSES version and the physics enabled. `Mera.jl` hides
these details behind functions that read an output into tables and give any quantity in physical
units.

Results from simulations are also hard to trace. A number in a paper depends on the snapshot, the
analysis code and its version, yet fewer than one per cent of recent galaxy and cosmology papers
have a GitHub repository linked in their ADS record [@JoshiCroft2026]. For simulations, the FAIR
principles of findable, accessible, interoperable and reusable data [@Wilkinson2016] need metadata
on the run and on the analysis [@Pfalzner2026]. `Mera.jl` writes these metadata with each saved
result.

`Mera.jl` is written for researchers and students who analyse RAMSES simulations and want to write
their own analysis in one language. It began in 2018 as the first Julia package to do so and, as
far as I know, is still the only one. Python users can call it through JuliaCall [@PythonCall].

# State of the field

The most widely used analysis package for astrophysical simulations is probably `yt` [@Turk2011],
written in Python: it reads the data of many astrophysical hydro codes, including RAMSES, and has a
large community. `pynbody` [@Pontzen2013] treats RAMSES cells as particles,
`osyris` [@osyris] is a light tool for plots, and `PyMSES` [@Guillet2013] keeps the refinement tree.

I built `Mera.jl` as a Julia package instead of contributing to `yt`, because the aim was to
analyse RAMSES data in Julia. Users write their own analysis in the same language as the package,
and Julia compiles it like the package's own functions [@Bezanson2017], so loops over cells
can be fast. The design also differs. `yt` reads data when it is needed
and can handle outputs larger than memory, while `Mera.jl` currently loads a selection into tables
that the user owns and can inspect, change and pass on. Three features are, as far as I know,
unique among RAMSES packages: a cell cut by a region's edge counts with the share inside it, saved
results get a record beside them by default, with the package versions and checksums of the run's
input files, and RAMSES outputs are rewritten for a restart on any number of MPI processes. The
range of functions was shaped by my own needs, by those of my students and by `yt`.

# Software design

**Data table.** The current central design choice is to load an output into tables in memory (\autoref{fig:design}). Each table, built with IndexedTables.jl
[@IndexedTables], has a row per leaf cell or particle and a column per quantity, and each cell is identified by its refinement level and
its integer position. Selections take a table and return one, cut in all columns alike, so the
result is again a complete dataset. The price is memory. The 167 million cells of
\autoref{fig:avalon} with five quantities take about 12 GB. The user limits this at loading time by
region, levels and quantities. Columns that stay on disk until they are needed are planned, for data larger than memory.

![Design of `Mera.jl`. Readers fill one data object per kind of data, a table with the metadata of
the simulation. Saved results get a JSON
record beside them. Labels in code font name the `Mera.jl` functions for each step. Dashed: readers in
development.
\label{fig:design}](software_design.png){ width=100% }

**Each kind of data has its own type.** Gas cells, particles, gravity, radiation, clumps and sinks
are separate Julia types. Each holds its table together with the units, time, cosmology and namelist,
and the region, levels and quantities it was loaded with, so a result loaded months later still knows its units and its
source. Multiple dispatch picks the method by the kind of data, while the user calls the same function name.
For example, `projection` integrates the footprint of each gas cell, while it treats particles as
points or smooths them with a kernel, and `getvar(gravity, gas, :Fg)` takes the acceleration from gravity and the mass from the
gas. The types form a hierarchy (\autoref{fig:types}), so a function written once for a parent
type, such as `msum` for all types that hold mass, serves every type below it. Each table follows Julia's common table interface, so DataFrames [@BouchetValat2023], Makie
and other packages can read it. A typical session, with maps like those of \autoref{fig:avalon}:

```julia
using Mera
snap  = loadall("path/to/run", 390; components=(:hydro, :particles))
gas, stars = snap.hydro, snap.particles
disc  = face_on(gas; aperture=12, range_unit=:kpc)   # centre and spin axis

# maps like those of Fig. 1, any quantity in any unit: gas and stars share
# one function and one camera, a view about 32 kpc wide with 35 pc pixels
cam   = (axis=disc.angmom, inclination=62, center=disc.center,
         fov=16, fov_unit=:kpc, pxsize=[35, :pc])
maps  = projection(gas,   [:sd, :vlos, :T], [:Msol_pc2, :km_s, :K]; cam...)
smap  = projection(stars, :sd, :Msol_pc2; cam...)

# a ring in the disc: regions combine, cut cells count by their share
cyl   = (axis=disc.angmom, center=disc.center, range_unit=:kpc)
ring  = cylinder(10, 0.5; cyl...) \ cylinder(5, 0.5; cyl...)
cold  = filterdata(subregion(gas, ring), Below(:T, 1e4; unit=:K))
msum(cold, :Msol)                  # cold gas mass in the ring
T     = getvar(cold, :T, :K)       # a plain array for any Julia package
exportdata(maps, "maps.h5")        # maps with units and a FAIR record
```

![Types of `Mera.jl`. White boxes are the objects a user works with, for example the results of
`gethydro`, `projection` or `sphere`. Shaded boxes group them, and a function named in a shaded box
works for every type below it.
\label{fig:types}](type_hierarchy.png){ width=100% }

**Edge cells are a measurement.** Counting the whole
cell gives too much, and counting a cell only if its centre is inside can give too much or too
little. Both errors grow with the size of the cells at the edge, and in AMR these cells can be
large. For a region given as a value, such as `sphere(10)`, `Mera.jl` keeps the share of each cell
that lies inside, also when regions are combined and filtered, so a region and the rest of the
volume add up exactly. For a single box the share is exact. For other shapes `Mera.jl` counts how
many of 8 × 8 × 8 points in the cell lie inside, only in the cells that the edge cuts.

**A record beside every result.** Mera files, exported maps and tables, clump catalogues and movies
get a small JSON file beside them. Figures and renderings saved with a plotting package get the
same record with one call to `writesidecar`. The record holds the snapshot, the units, the package
versions, the thread count and checksums of the file, of the run's input files and, when Julia
knows it, of the script. It is written by default, because a record that must be switched on is
rarely switched on. Because the record sits beside the file and not inside it, this works for any
file format and can be read without Julia. The price is that a file can be copied without its
record, or changed after the record was written. `bundle` therefore checks each file against the checksum in its record and describes
the folder as one RO-Crate [@SoilandReyes2022], a standard package for research data.
`datacite` prepares the metadata of a run for a DOI.

**Leaf cells are enough.** For the gas, each leaf cell implies its parent cells, so `Mera.jl` reads only the
leaf cells, while a RAMSES output also stores every parent cell. A Mera file stores these tables, compressed in one JLD2 file [@JLD2]. It can be much smaller than
the original and reloads much faster, but it is read whole. RAMSES restarts only on as many
processes as wrote an output. `repartition` rewrites an output for any other number and copies
every value bit for bit, and `writeramses` writes one from the Mera data of a complete output.

**The reader depends on the hydro code, the analysis on the kind of data.** A reader for another code
needs two functions, one for the basic information of a snapshot and one that fills a table with the simulation data. `register_reader!` connects it to `getinfo`, `gethydro` and `getparticles`,
and the analysis then works on the new data without further code. The price shows for a moving mesh
such as AREPO. Its cells are currently stored as particles, so at region edges their share is only
approximated. Readers for PLUTO [@Mignone2007], Athena++ [@Stone2020], FLASH [@Fryxell2000],
Chombo [@Adams2015], AMReX [@Zhang2019]/Quokka [@Wibking2022], GADGET [@Springel2005;
@Springel2021] and AREPO [@Springel2010] already use this function on a development branch and are
not released yet.

# Research impact statement

`Mera.jl` was first described in a PhD thesis [@Behrendt2019PhD]. Since then, three refereed
studies led by collaborators and co-authored by me have used it: on clump formation in galaxies at
high redshift [@Faure2021], cloud formation by supernova implosion [@Romano2024] and the shape of
supernova remnants in a stratified, shearing medium [@Romano2025]. It has also been used in one
Bachelor's, four Master's and two PhD theses at LMU Munich between 2021 and 2025, and it is the
analysis tool of the AVALON simulation project (in preparation), which includes the galaxy of
\autoref{fig:avalon}.

# AI usage disclosure

**Software.** All versions up to 1.7 (2018 to 2025) were written without generative AI. From the end
of July 2025, during the work on version 1.8, I used Claude Code (Anthropic) extensively, with
Claude Opus models from Opus 4 to Opus 5.5, to find bugs, extend the tests, optimise and parallelise
functions, add features and draft documentation. The scientific goals, data model, numerical
methods, public interface and design decisions are mine. I reviewed every change made with AI, and
each must pass the test suite.

**Paper.** Claude Code with Claude Opus 5.5 was used to check this paper against the journal's
guidelines and the released code, to draft and revise sections, to write the plotting scripts for
\autoref{fig:design} and \autoref{fig:types}, and to edit the language. I checked all statements against the code, chose
and edited the text, and take full responsibility for the content.

# Acknowledgements

I thank the users whose questions and requests shaped `Mera.jl`, in particular Andreas Burkert, Marc Schartmann, Kevin Baz, Andrei Antipov, Diego Calderón,
Rupsa Dasgupta, Mingyu Hu, Hans-Christian Poosch, Leonard Romano and Valentin Thoss, and ChongChong He for the
AMReX/Quokka reader. I thank Stefanie Walch and Guang-Xing Li, and members of the `yt` developer
community, in particular Tom Abel, Michael Norman and John Wise, for helpful discussions and for
encouraging this work, each in their own way. I also thank the RAMSES developers and the Julia and
JuliaAstro communities. Development was supported by the Max Planck
Institute for Extraterrestrial Physics, the Excellence Cluster Universe, the German-Israeli
Foundation (GIF I-1341-303.7/2016) and the Excellence Cluster ORIGINS, funded by the Deutsche
Forschungsgemeinschaft (DFG) under Germany's Excellence Strategy, EXC-2094-390783311. I am currently supported by an independent postdoctoral
fellowship of the Center for Astrophysics and Planetary Science, Racah Institute of Physics, The
Hebrew University of Jerusalem. The simulations used to develop and test the package were run on HPC
systems of the Max Planck Computing and Data Facility (MPCDF). The funders had no role in the
design of the software or in this paper.


# References
