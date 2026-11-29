
# Provenance (reproducibility)

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `provenance.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/provenance.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

Six months after you make a figure, the question is always the same: *which snapshot, which
Mera version, what units produced this?* `provenance` answers it. It reads the metadata every
Mera result already carries (its `InfoType`) and returns a compact, **deterministic** record.
You can print it, compare it in a test, or put it on a figure or into a log.

Mera keeps one record of where a result came from, at three levels:

| level | the record | page |
|:--|:--|:--|
| one object | `provenance(gas)`, carried in memory by every Mera result | [Provenance](provenance.md) |
| one file | a sidecar, `<file>.meta.json`, next to every file Mera saves | [Sharing Results & Sidecars](export_sidecars.md) |
| one folder | `bundle(".")`, one record of a whole analysis, for publishing | [Sharing Results & Sidecars](export_sidecars.md#One-record-for-the-whole-folder) |

!!! note "One part of a larger picture"
    A provenance record says what produced a number. It does not, by itself, let someone rebuild
    the software that produced it. For that you also need the package versions pinned in a Julia
    project. [Reproducibility](reproducibility.md) collects the four pieces, the project, this
    record, the published formula behind each quantity, and the test simulations with known
    answers, and shows them working together.

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/Volumes/FASTStorage/Simulations/Mera-Tests");

using Mera
info = getinfo(300, joinpath(MERA_EXAMPLES, "RAMSES/mw_L10"))

# The loading messages add nothing on this page, so the data reads below are quiet.
gas = gethydro(info, verbose=false, show_progress=false);
```

## The record

`provenance(obj)` returns a `Provenance` struct. Printed, it is a short block with the Mera
version, the simulation and output (and the code that wrote it), the snapshot time, the box and
level range, and the scale type.

```julia
p = provenance(gas)
println(p)
```

## Which build ran

`pkgversion` reports the same version whether Mera came from the registry, from a branch installed
from GitHub, or from a checkout. A result made on a development version would then look like it was made on the release.
[`mera_build`](@ref) closes that gap, and its value is the version field of every record.

```julia
mera_build()
```

On a normal install it is just the version, as above. A branch installed from GitHub
(`pkg> add Mera#master`) adds the branch and the content hash of the code. A git checkout adds the
branch and the commit, and marks a working tree with uncommitted changes, because then the commit
alone does not say what ran:

This keeps a shared script honest about what produced it. The [Gallery](gallery.md) uses the
same line in its attribution block, so a reader can tell a released Mera from somebody's branch.

Set `MERA_PROVENANCE_PLAIN=1` to force the plain version. These pages are rendered that way, so
they show a release rather than the checkout the documentation was built from.

[`mera_install`](@ref) gives the full record: how Mera was installed, the branch or commit where
that applies, and whether the code is exactly the registered release.

| `source` | installed with |
|:--|:--|
| `:registry` | `pkg> add Mera` |
| `:repository` | `pkg> add Mera#master`, or a URL with a branch |
| `:checkout` | a git checkout, `pkg> dev Mera` |
| `:path` | a local folder without git |

`registered` compares the code's content hash with the one the Julia registry stores for this
version: `true` means the code is exactly the registered release, also when it came from a branch;
`false` means it differs or has uncommitted changes; `nothing` means unknown, for example when the
local copy of the registry is older than the version.

```julia
mi = mera_install()
println("source     : ", mi.source)
println("registered : ", mi.registered)
```

This page is built from a checkout of the repository, so it says `:checkout`; on a normal
installation it says `:registry`. Every [sidecar](export_sidecars.md) stores this record next to the
file it describes.

## What it records

Every field is read from the snapshot's own metadata, plus the Mera build:

| field | meaning |
|:--|:--|
| `mera_version` | the Mera version number |
| `mera_build` | the version, plus the branch and commit (git checkout) or branch and content hash (branch install) |
| `path`, `output` | the simulation folder and the output number |
| `simcode` | the code that wrote the output |
| `cosmological` | `true` for a cosmological run |
| `time_myr` | snapshot time in Myr; for a cosmological run, the age of the universe |
| `redshift`, `aexp` | redshift and expansion factor; `0` and `1` for a normal run |
| `boxlen`, `ndim` | box length in code units, number of dimensions |
| `levelmin`, `levelmax` | the AMR level range of the snapshot |
| `scale_type` | the version of the unit-scale struct, which matters for older saved files |
| `file_ctime` | when the output was written |

```julia
for f in fieldnames(Provenance)
    println(rpad(f, 13), "= ", repr(getfield(p, f)))
end
```

## Cosmological runs

For a normal run the time is physical, in Myr or Gyr. For a cosmological run the record shows the
**redshift**, with the expansion factor and the age of the universe. `iscosmological` tells which
case you have. The galaxy above is not cosmological, so here is one of the test simulations that
is. Only its metadata is read.

```julia
cinfo = getinfo(80, joinpath(MERA_EXAMPLES, "RAMSES/yt_cosmo"), verbose=false)
pc = provenance(cinfo)
println(pc)
println()
println("iscosmological : ", iscosmological(cinfo), "   (the galaxy: ", iscosmological(info), ")")
println("redshift       : ", pc.redshift)
println("aexp           : ", pc.aexp)
```

## Stamping a figure or a log

`provenance_string` gives the record as one line. Put it in a figure caption, a log file or the
header of a file you write. The time is in Myr or Gyr, or `z=…` for a cosmological run.

```julia
println(provenance_string(gas))
println(provenance_string(cinfo))
```

## Where it applies

`provenance` works on an `InfoType` and on every result that carries one in its `.info` field:

* every data object, and any subregion of one
* a [`projection`](@ref) map
* a [`profile`](@ref), [`phase`](@ref) or [`pdf`](@ref) of a data object or a map
* a galaxy frame from [`face_on`](@ref) or [`edge_on`](@ref)

The record describes the **snapshot**, not the selection. A subregion, or a read of one
variable up to a lower level, gives the same record as the full read.

```julia
println("InfoType   : ", provenance_string(gas.info))

sd = projection(gas, :sd, :Msol_pc2; center=[:bc], verbose=false, show_progress=false)
println("map        : ", provenance_string(sd))
println("pdf        : ", provenance_string(pdf(gas, :rho)))

parts = getparticles(info, verbose=false, show_progress=false)
println("particles  : ", provenance_string(parts))

# one variable up to level 8 is enough: the record still says levels 6 to 10
grav = getgravity(info, :epot, lmax=8, verbose=false, show_progress=false)
println("gravity    : ", provenance_string(grav))
```

A plain value cannot know its snapshot: a [`getvar`](@ref) array, a [`timeseries`](@ref) table,
or a `pdf` of a plain array. `provenance` then throws an `ArgumentError` that says so. Take the
provenance of the data object you computed it from, or, when you save such values, pass that object
to [`exportdata`](@ref) as `source`.

```julia
rho = getvar(gas, :rho)
try
    provenance(rho)
catch err
    println(sprint(showerror, err))
end
println()
println("use the source instead : ", provenance_string(gas))
```

## Deterministic

The record depends on the snapshot's own metadata and on the Mera build, never on the wall clock.
Two independent reads of the same output give identical records, which makes the record safe to
compare in a test.

```julia
# read the metadata of the same output again, from disk
p2 = provenance(getinfo(300, joinpath(MERA_EXAMPLES, "RAMSES/mw_L10"), verbose=false))
println("identical to the first read : ", p2 == p)
```

## See also

* [`getinfo`](@ref), the `InfoType` the record is read from
* [Sharing results](export_sidecars.md), where the record goes into the sidecar of every saved or exported file
* [Reproducibility](reproducibility.md), how the record fits with a pinned project and test simulations
* [MERA files](07_multi_Mera_Files.md), where the `scale_type` version matters when loading older files
* [Gallery](gallery.md), which puts the provenance line in the attribution block of its recipes


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/provenance
