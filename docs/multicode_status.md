# Multi-code support: what works today

**Audience: collaborators working on the `multicode` branch.** This is a status page, not a
tutorial. It says which readers exist, which functions they support, what is verified by tests and
what is not, so you can tell what you can rely on before you build on it.

It is deliberately not part of the documentation site. The user-facing page is
`docs/src/other_codes.md`, which says only that the frontends exist and where to get them. The
branch has its own documentation at https://manuelbehrendt.github.io/Mera.jl/multicode/.

```
pkg> add https://github.com/ManuelBehrendt/Mera.jl#multicode
```

Nothing here ships in a 1.x release. `master` is RAMSES-only; these readers live on `multicode`
(version <master release>+multicode, e.g. 1.10.2+multicode) and are installed by URL.

## Which codes have a reader

Registered in `src/read_data/register_readers.jl`. `getinfo` detects the code from the file
signature, so the code-specific entry points below are rarely called directly.

| code | `info` | `hydro` | `particles` | `gravity` | `rt` | `clumps` | groups | logs |
|---|---|---|---|---|---|---|---|---|
| **RAMSES** | yes | yes | yes | yes | yes | yes | - | - |
| **PLUTO** (static uniform grid) | yes | yes | yes | - | - | - | - | - |
| **Chombo / PLUTO-AMR** (HDF5) | yes | yes | - | - | - | - | - | - |
| **Athena++** (`.athdf`) | yes | yes | - | - | - | - | - | - |
| **FLASH** (PARAMESH HDF5) | yes | yes | - | - | - | - | - | - |
| **AMReX / Quokka** (plotfiles) | yes | yes | yes | - | - | - | - | - |
| **GADGET family** (GADGET, AREPO, SWIFT, GIZMO) | yes | see below | yes | - | - | - | yes | yes |

**Note on the GADGET family.** Gas is particle data there, not a grid, so it loads with
`getparticles(info)` and comes back as a `PartDataType`. There is no `gethydro` for it, and code
that assumes gas means `HydroDataType` will not work unchanged.

## AREPO and IllustrisTNG

AREPO is read through the GADGET-HDF5 reader, but it is the code with the most handling of its own,
in 19 files. It is worth its own section because the differences change answers rather than just
field names.

**Gas is a moving mesh, carried as particles with a volume.** An AREPO `PartType0` cell arrives as
`PartDataType` with a `:volume` column, so it is neither a grid cell nor a point. That column is
what makes the difference: `covering_grid` accepts AREPO gas *because* it has `:volume`, and
refuses star or DM particles, which do not. `:cellsize` is derived as `volume^(1/3)`, not from a
refinement level, and `:volume` itself comes from `mass/rho` rather than from a cell geometry.

**`getvar(gas, :T)` depends on what you loaded, not only on the snapshot.** Temperature needs the
internal energy `:u`, and takes the mean molecular weight from the electron abundance `:ne` when
that column was loaded, falling back to a neutral-primordial μ ≈ 1.22 when it was not. **The two
differ by up to about 2x in ionised gas.** The field system models this as an optional dependency
so `getvar_requirements` can say so; if you compare temperatures between two loads, check that both
included `:ne`.

**Stellar ages come from a formation scale factor, not a birth time.** AREPO and TNG write
`GFM_StellarFormationTime`, exposed as `:aform`, where RAMSES writes a birth time. `sfr` and
`sfr_snapshot` select stars by `:aform > 0` on this path, which also excludes **wind particles**:
TNG marks those with a negative formation time, and on one R200c cube they were 630,504 of
8,044,495 `PartType4` entries, 7.8% that a `!= 0` test would have counted as stars.

**Fields that exist only here:** `:coolrate` (from `GFM_CoolingRate`) feeding `:t_cool` and
`:l_cool`; the magnetic field `:bx`/`:by`/`:bz` as stored leaves, feeding `:v_alfven` and
`:e_magnetic`; and `:highresgasmass` (from `HighResGasMass`) used by `contamination`.

**`contamination` is a zoom-simulation safety check** and has no RAMSES equivalent. It answers
whether low-resolution boundary particles have entered your region, which invalidates every mass,
profile and dynamical quantity taken from it, and nothing else in the analysis will warn you. On one
AREPO zoom the boundary families were 43x heavier than the high-resolution ones. Check its `clean`
and `conclusive` fields before quoting numbers from a zoom.

**Verified by** `73_arepo_realdata_validation.jl` (18 testsets against real data) and
`74_zoom_kinematics_tests.jl` (19 testsets, data-free, pinning `:cellsize = volume^(1/3)` and the
unit handling).

A dash means the reader does not implement it, usually because the code does not write that data
separately. RAMSES is the only code with dedicated `getgravity`, `getrt` and `getclumps` readers,
because it writes those to their own files; where another code stores the same physics inside its
snapshot it arrives as an ordinary field.

## API that exists only here

**Per-code entry points**, normally reached through `getinfo`, `gethydro` and `getparticles`:

| code | functions |
|---|---|
| PLUTO | `getinfo_pluto`, `gethydro_pluto`, `getparticles_pluto` |
| Chombo | `getinfo_chombo`, `gethydro_chombo` |
| Athena++ | `getinfo_athena`, `gethydro_athena` |
| FLASH | `getinfo_flash`, `gethydro_flash` |
| AMReX | `getinfo_amrex`, `gethydro_amrex`, `getparticles_amrex` |
| Quokka | `getinfo_quokka`, `gethydro_quokka`, `getparticles_quokka` |
| GADGET family | `getinfo_gadget`, `getparticles_gadget`, `getgroups_gadget`, `getlogs_gadget` |

**AMReX plotfiles.** `amrex_project` and `amrex_foreach_box` work on a file box by box without loading
it as a whole. The other `amrex_*` functions, `read_amrex_header`, `read_quokka_metadata`,
`quokka_varmap` and `quokka_particle_units` show what a plotfile holds and where its units come from.

**Halo catalogues** (GADGET family): `getgroups`, `groupinfo`, `groupfields`, and `contamination`
for low-resolution particle contamination in a zoom region.

**Run-time logs** (GADGET family): `getlogs`, `loglist`, `sf_threshold`, `configflags`.

Everything else in Mera, the whole analysis surface, is shared with `master` and is documented in
the ordinary API reference.

## What the tests actually prove

These test files exist only on the branch, and `test/runtests.jl` runs all of them. **Synthetic**
means that the test writes a tiny file in the format of the code and knows every value in it. Such
tests need no data. **Real data** needs files on disk and is skipped without them, so a green run on
GitHub does not mean that these parts passed.

| file | synthetic | real data |
|---|---|---|
| `59_multicode_contract_tests.jl` | every reader keeps the same conventions: cell centres, sizes, levels, units | |
| `52_pluto_reader_tests.jl` | the format parsers | a PLUTO Sedov run, two Chombo samples of yt (ORION2) |
| `66_chombo_reader_tests.jl` | leaf cells of an AMR file, the variables of ORION2 | |
| `57_athena_reader_tests.jl` | which cell of a MeshBlock goes where | yt samples |
| `58_flash_reader_tests.jl` | leaf blocks only, which cell of a block goes where | yt samples |
| `60_gadget_reader_tests.jl` | particle types, masses, group catalogues | yt samples, a GADGET-4 run, IllustrisTNG |
| `83_amrex_reader_tests.jl` | the container, a box that is no cube, leaf cells, units, particles | |
| `72_gadget_logs_tests.jl` | the log files (`sfr.txt` and others) | |
| `74_zoom_kinematics_tests.jl` | `:cellsize = volume^(1/3)`, zoom helpers, units | |
| `93_citation_codes_tests.jl` | the papers of every code | |
| `73_arepo_realdata_validation.jl` | | an AREPO zoom run and its logs |
| `94_agora_realdata_validation.jl` | | one halo run with RAMSES, AREPO, GADGET-3 and GIZMO (AGORA) |
| `95_sedov_codecompare_realdata.jl`, `96_sedov_function_matrix_realdata.jl` | | one explosion run with FLASH, RAMSES, Athena++, gPLUTO and Quokka |
| `97_quokka_radiation_realdata.jl` | | radiation of a Quokka run |

The contract test is the one to read first if you are adding a code. It pins the conventions a
reader must honour independently of any file format, so a new reader can be checked against it
before there is any data to load.

## Known gaps

- **Gravity, RT and clump readers exist for RAMSES only.** For the other codes the equivalent
  physics, where the snapshot carries it, arrives as an ordinary hydro field rather than through
  `getgravity`/`getrt`.
- **Projection of GADGET-family gas** goes through the particle path, since the gas is particles.
  Weighting by `:volume` needs a volume field, which not every snapshot carries.
- **Only the synthetic tests run on GitHub.** The parts with real data run on the maintainer's
  machine.
- **Limits of a format are on its own page.** For example, PLUTO and Athena++ need a cubic Cartesian
  box with a power of two of cells per side, AMReX checkpoints are not read, and most formats store no
  physical units.

## Is the branch up to date?

`version` in the branch's `Project.toml` names the release of `master` that it contains, for example
`1.12.1+multicode`. Commits of `master` that are not merged yet:

```
git fetch && git log --oneline origin/multicode..origin/master
```

## Working on this branch

`multicode` is always `master` plus these readers. Merges go one way:

```
git checkout multicode && git merge origin/master
```

Never the reverse, and never cherry-pick between them. Code that is not code-specific (analysis
functions, `getvar` fields, projection internals, IO, performance) belongs on `master`, where it
reaches `multicode` at the next merge. Only the readers above, their tests and their doc pages are
`multicode`-only.

After a merge, run the full suite **and** build the docs before pushing: Julia resolves globals at
call time, so a package referencing a function that a merge removed still precompiles and fails on
first use.
