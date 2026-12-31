# The Mera test suite

This page explains how the suite is organised, what each tier proves, and which simulation data
backs which test, so that a reader (or a reviewer) can tell what has actually been verified
without reading all of them.

## Quick start

```bash
# 1. What everyone can run: no simulation data needed, about ten minutes on a laptop
julia --project -e 'using Pkg; Pkg.test("Mera")'

# 2. Same thing, forced (what CI runs on every push)
MERA_SMOKE_ONLY=1 julia --project -e 'using Pkg; Pkg.test("Mera")'

# 3. Everything, including the data-backed integration tier
MERA_TEST_DATA=/path/to/Mera-Tests julia --project -e 'using Pkg; Pkg.test("Mera")'
```

Form 1 is the important one: **the suite runs and passes with no simulation data at all.** Missing
data is detected, announced at the start, and the data-backed tier is skipped, which is never an
error and never a hang. `DATA_AVAILABLE` is true only when the maintainer's research simulations
(`RAMSES/` under the data root) are present; the public simulations have their own flag,
`PUBLIC_AVAILABLE`.

Form 3 is run on one configuration: **Julia 1.13 on macOS (Apple Silicon)**, with the data on an
external drive. GitHub Actions runs form 2 on Linux, macOS and Windows (`CI.yml`), and the tests of the
public simulations on Linux (`fixtures.yml`). So a fault that shows only with the maintainer's research
simulations, or only with real data on Windows, is found on no other machine.

Measured on 31 December 2026, after Mera 1.16.0, with Julia 1.13 on an Apple M2 Pro:

| run | tests that pass | wall time |
|---|---|---|
| no simulation data (form 1 or 2) | about 8300 | 10 min, one thread |
| with the public simulations only (`download_testdata()`) | about 10500 | 14 min, one thread |
| full local run, all data | about 15600 | 12 min, in two halves side by side with two threads each |

No test fails. Julia counts a skipped test (`@test_skip`) under "Broken": 24 without data and 8 with the
public simulations, because their simulations are not there, and none in the full run.

`MERA_SMOKE_ONLY=1` skips the data-backed tier, but several always-run files read whatever data they
find, so the same tier takes longer on a machine where the simulations are mounted.

So half of the suite runs for anyone who clones the repository, and two thirds of it with the public
simulations, which everyone can download. The first half deliberately includes every *analytic*
correctness oracle, see Tier 1 below.

## The three tiers

### Tier 1, data-free: analytic oracles, kernels and contracts

Runs everywhere, including CI on Julia 1.10 / 1.11 / 1.12 / 1.13 across Linux, macOS and Windows. These
tests need **no simulation output** apart from a tiny one that comes with Mera
(`assets/mini_ramses`, 512 cells and 64 particles). They are not mocks: they build small synthetic
datasets in memory, or small files on disk, whose correct answer is known in closed form, then check
the real code path against it.

What "synthetic" means here, concretely:

* **Analytic oracles**: a configuration whose answer is derivable on paper, so the test asserts a
  *value*, not a shape. Mass conservation under a partition; the surface integral ∮ρv·dA against
  the volume integral; weighted statistics against their closed-form result; Plummer / Hernquist /
  NFW profiles for the structure finder; Hill radii; ideal-gas temperature from ρ and p.
* **Constructed data objects**: real `HydroDataType` / `PartDataType` / `GravDataType` objects
  assembled from arrays via `createscales`, with no simulation files involved. Used wherever the
  physics matters but the provenance of the numbers does not.
* **Files written by hand**: small files in the layout of the simulation code, such as particle, clump
  and sink files of RAMSES, so the reader parses genuine bytes rather than a stubbed interface. On the
  `multicode` branch also the HDF5 files of the other codes.
* **A file written by Mera 1.7** (`fixtures/mera_1.7/`, 512 cells and 64 particles): every reader of
  Mera files must take it and give the values that reading `assets/mini_ramses` gives today.
* **Metamorphic properties**: no known answer needed, only that two routes to the same quantity
  agree (e.g. `getvar(q; mask=m) == getvar(q)[m]`, see `75_mask_equivalence_tests.jl`).

Key files:

| file | what it proves |
|---|---|
| `01_aqua_quality.jl` | package hygiene, seven static Aqua checks ([what they are](#what-the-aqua-check-covers)) |
| `02_unit_system.jl` | unit scales against external anchors, deliberately with `scale.kpc ≠ 1` |
| `70_scales_complete_tests.jl` | every scale field is assigned; impossible unit/quantity pairs are rejected |
| `42_kernel_oracle_tests.jl` | deposit / profile / phase kernels vs closed-form weighted statistics |
| `40_clumpfind_validation_tests.jl` | structure finder vs analytic profiles, invariance, golden master |
| `41_covering_grid_tests.jl` | covering grid: paint + mass conservation |
| `55_region_algebra_tests.jl` | composable regions + cell splitting vs analytic volumes |
| `54_clumpfind_synthetic_tests.jl` | all finders scored against synthetic ground truth |
| `75_mask_equivalence_tests.jl` | masking commutes with per-cell evaluation, on every data type |
| `82_loadall_tests.jl` | `loadall` and `@loadall` must return exactly what `getinfo` plus the getters do |
| `45_sfr_tests.jl` | star-formation history: binning conserves mass at any bin width, SN mass-loss correction |
| `102_old_mera_files_tests.jl` | every reader takes a file written by Mera 1.7 |
| `104_documented_defaults_tests.jl` | the default values in the docstrings are those of the code |
| `105_reader_particles_tests.jl`, `107_clump_files_tests.jl` | particle and clump files of every kind of run, written by hand |
| `108_map_values_tests.jl` | map pixels against plain sums over particles and cells |
| `110_si_cgs_units_tests.jl` | `:SI` and `:cgs` give what the names of their units give, in every function |
| `30_doc_codeblocks.jl` | the `julia` blocks in `docs/src`: syntax, Mera's functions and keywords, the `using` lines they need |
| `111_shown_text_tests.jl` | names, formulas and tables in the pages and help texts are shown as they are written |
| `112_table_tests.jl` | the table behind `gas.data` gives what the package IndexedTables gave, on the screen and in files too |
| `113_loaddata_vars_tests.jl` | a Mera file read with `vars` gives what the RAMSES readers give with the same `vars` |
| `114_binning_tests.jl` | `profile`, `phase` and `profile3d` give the same bits as a plain search and sum, bin by bin |
| `90_thread_reproducibility_tests.jl`, `115_getvar_threads_tests.jl`, `117_max_threads_tests.jl` | a result does not depend on the number of threads (off-axis, particle and volume maps to rounding), and no call uses more than `max_threads` |
| `116_error_from_parts_tests.jl` | `mean_err` of `profile(...; parts=2)` against made-up data with a known error |
| `78_download_testdata_tests.jl` | the fixture fetcher: catalogue, on-disk layout, already-present short-circuit |
| `22_types_tests.jl`, `69_config_tests.jl`, `65_io_coverage_tests.jl` | type system, config resolution, IO layer |

`41_covering_grid_tests.jl` gates only its AMR-backed blocks, so it contributes its analytic
assertions even with no data present.

#### What the Aqua check covers

`01_aqua_quality.jl` runs [Aqua.jl](https://github.com/JuliaTesting/Aqua.jl), which inspects the
package *structurally*. It executes no Mera code paths, so it catches a different class of problem
from every other file here: things that are wrong about the package rather than about the physics.

| check | what a failure would mean |
|---|---|
| `test_undefined_exports` | a name in `export` that does not exist, so `using Mera` warns |
| `test_unbound_args` | a method with a type parameter that cannot be inferred from its arguments |
| `test_ambiguities` | two methods where Julia cannot decide which to call |
| `test_project_extras` | `[extras]` and `[targets]` in `Project.toml` disagree |
| `test_stale_deps` | a dependency declared but never loaded |
| `test_deps_compat` | a dependency with no `[compat]` bound, so a breaking release can hit users |
| `test_piracies` | a method defined on types Mera does not own, which can break unrelated packages |

Three exemptions are deliberate, and they narrow what the badge in the top-level README asserts:

```julia
Aqua.test_ambiguities(Mera, recursive=false)          # Mera's own methods only, not its deps
Aqua.test_stale_deps(Mera, ignore=[:Aqua, :ImageIO, :ImageMagick])   # FileIO loads the last two itself
Aqua.test_deps_compat(Mera, ignore=[:Dates, :LinearAlgebra, :Pkg, :Printf, :Random,
                                    :Statistics])   # stdlibs ship with Julia
```

`recursive=false` is the one to know about: ambiguities *introduced by a dependency* are not
reported, only ambiguities among Mera's own methods.

### Tier 2, data-backed: integration against real RAMSES output

Skipped unless the data root holds the maintainer's research simulations (`RAMSES/`). These are end-to-end tests:
read a real simulation from disk, compute, and check against reference values or invariants.
They cover the reader → `getvar` → projection → region → export chain that synthetic data cannot
fully exercise, notably the on-disk RAMSES formats and their historical variants.

Most of this tier is not opaque data: it runs on small fixtures generated from namelists committed
in [`../testdata/`](../testdata/README.md), each asserted against an analytic oracle, plus three of
RAMSES's own test configurations checked against the developers' published reference solutions. See
[The simulation datasets](#the-simulation-datasets) below for what each one is and why it is there.

| file | what it proves |
|---|---|
| `76_public_fixtures_tests.jl` | every public fixture against its oracle; the RAMSES reference solutions; baseline regression |
| `77_sinks_tests.jl` | the sink reader, data-free (a hand-written catalogue IS the oracle) |
| `93_checking_claims_tests.jl` | every code block of [Checking Mera's Claims](../docs/src/checking_claims.md) runs on the public simulations, and every check there is true |

### Tier 3, optional extras

Guarded independently of Tier 2 so a machine with one dataset but not the other still runs what it
can. On the `multicode` branch these are the validations on real data of other codes (AREPO, AGORA,
the Sedov comparison). Each guards itself and costs a fraction of a second to skip. They are included
unconditionally so that CI at least *parses* them (a missing `using Printf` once reached master
because the file was never loaded in CI).

## The simulation datasets

All live under `$MERA_TEST_DATA` (default `/Volumes/FASTStorage/Simulations/Mera-Tests`) and are
declared in [`test_config.jl`](test_config.jl), which records for each one what it contains, the
oracle it is asserted against, and any trap worth knowing. They fall into four classes by
**provenance**, which matters, because it determines what a failure means.

**Getting them.** Nothing needs configuring by hand: the fixtures are published as assets on the
`testdata-v2` release. From Julia, `download_testdata()` fetches them and returns a directory that
works as `MERA_TEST_DATA`. From a shell, one script finds or fetches them.

```bash
./testdata/fetch_fixtures.sh --small     # 142 MB: everything except the Bondi run
./testdata/fetch_fixtures.sh             # everything, 307 MB
julia --project -e 'using Pkg; Pkg.test("Mera")'
```

It resolves in this order and downloads only as a last resort: `$MERA_TEST_DATA`, then the
maintainer's external drive (override with `FIXTURE_EXTERNAL_ROOT`), then `testdata/fixtures/`
inside this checkout, which is also where downloads land. A damaged download already stops on its
own: `curl -f` fails on a bad response and gzip carries its own CRC, so there is no checksum file to
keep in step. `test_config.jl` resolves the same three locations, and then `~/.julia/mera_testdata`, where
`download_testdata()` puts them, so the suite finds whatever was downloaded.

The fixtures are release **assets**, not repository files: Mera is a registered package, so
anything committed to the tree would be downloaded by every `Pkg.add("Mera")` and would remain in
git history permanently.

**What is actually under test.** RAMSES is not being validated here; Mera is. Each fixture is an
input whose correct output is known for a reason independent of Mera: a closed-form law, a number
published by the RAMSES developers, or an input file written by hand. A discrepancy therefore
points at Mera. That is how the Strömgren oracle located a wrong mean molecular weight in
`getvar(:T, :K)`. The archive's own `README.md`, shipped with the data, sets this out in full
under "Why these exist".

### 1. Purpose-built public fixtures, generated from committed namelists

The main tier. Each is a small RAMSES run produced from a namelist in
[`../testdata/namelists/`](../testdata/README.md), so anyone with RAMSES can regenerate it from
first principles. Each asserts an **analytic oracle**, something theory fixes independently of
Mera, so a passing test means Mera measured the right physics, not merely a number it produced
earlier.

| fixture | outputs | what it exercises | oracle it is checked against |
|---|---|---|---|
| `sedov3d_amr` | 7 | AMR hydro, ncpu=8 | Sedov-Taylor `R(t) ~ t^(2/5)`, to 10 % |
| `sedov3d_grav_part` | 7 | hydro + gravity + tracer particles together | tracers are neither created nor destroyed: 124 990 particles, mass 0.12499 |
| `mhdtube3d` | 6 | MHD, `nvarh=11`, face-centred B | `div B = 0` for a tube along x forces `Bx == 1` exactly (1e-12) |
| `clumps3d` | 4 | the clump finder | four top-hat blobs placed by construction must yield four clumps |
| `stromgren3d` | 7 | RAMSES-RT, `getvar(:xHII)` | I-front follows `r_S (1 - e^(-t/t_rec))^(1/3)` |
| `sinks3d` | 2 | the sink catalogue (`sink_NNNNN.csv`) | one sink, mass grows 4 079 -> 110 973 between snapshots |
| `legacy_particles3d` | 3 | the **legacy** `pversion=0` particle header (stable_17_09) | the ascii input file IS the oracle: 4x4x4 lattice, `m_i = 1e-3 * i` |
| `sedov3d_amr_mera` | 7 | the mera-file (JLD2) path; no RAMSES needed | `loaddata` must reproduce `gethydro` exactly |
| `sedov3d_bisection` | 7 | a box divided by bisection, not along the Hilbert curve | the RAMSES writer gives back the same files |
| `dm_gas3d_bisection` | 1 | the same with gas, self-gravity and dark matter | 30 000 particles, none lost |
| `sedov3d_iogroups` | 3 | output files in `group_GGGGG` folders | every reader finds the files of every rank |
| `cosmo3d` | 1 | a cosmological run: gas, dark matter, self-gravity, AMR | 32 768 particles, expansion factor 0.1004 |

### 2. RAMSES's own test configurations, run unchanged

These are configurations from RAMSES's own test suite, run **without modification** so the
`*-ref.dat` files the RAMSES developers validate their solver against apply directly. This is the
strongest tier in the suite, because the numbers being matched were published independently.

| fixture | RAMSES test | reference quantities |
|---|---|---|
| `ramses_abc_flow` | `tests/mhd/abc-flow` | 22: 3-D MHD, all six face-centred B components |
| `ramses_rt_dirac` | `tests/rt/rt-dirac` | 25: 3-D RT + MHD, incl. passive ionisation scalars |
| `ramses_smbh_bondi` | `tests/sink/smbh-bondi` | 40: Bondi accretion; **24 are `sink_*`** |

Source: `github.com/ramses-organisation/ramses`, tag **2026.05**. The comparison uses RAMSES's own
reduction from `tests/visu/visu_ramses.py :: check_solution` (snap values within 1e-14 of the mean
to the mean, `log10(|x|)` for density/pressure/total_energy/temperature and `|x|` otherwise, exact
summation) at each test's own published tolerance. These three contribute 87 quantities; with
the 13 of `sedov3d_amr` (asserted in its own testset above) that is 100 checked 1:1.

All of them are reproduced exactly, including nine of `smbh-bondi`'s that are published as
bitwise `0.0`, the sink's velocity and spin, zero by symmetry. Those need care: `check_solution`
zeroes such components below a threshold before summing, and that threshold is a flat absolute
2e-14 rather than a fraction of the vector norm, because its normalisation branch tests
`key.endswith("_x")` and these keys end in `lx`/`vx`. Porting it as a relative threshold leaves
~1e-17 values unzeroed and makes those nine look unreproducible.

The acceptance tolerance is per test, not uniform: `check_solution` defaults to 3e-13, and
`plot-rt-dirac.py` passes `tolerance={"all": 8.0e-11}` for `rt-dirac`. Each fixture records its own
in `test_config.jl`.

### 3. Third-party public datasets

| dataset | what it is | source |
|---|---|---|
| `yt_cosmo` | cosmological zoom, z ~ 0.143, H0 = 70.3, Om = 0.276, OL = 0.724; exercises the cosmology accessors at a low redshift | yt project public sample (Turk et al. 2011) |
| `ramses_mhd_128` | 3-D MHD tube, constrained transport, no `hydro_file_descriptor` → exercises the nvar >= 11 MHD heuristic | <https://yt-project.org/data/ramses_mhd_128.tar.gz> |
| `ramses_mhd_amr` | MHD on an AMR grid (levels 5-8), same no-descriptor path but non-uniform | <https://yt-project.org/data/ramses_mhd_amr.tar.gz> |

### 4. Maintainer-local runs

The author's own RAMSES runs, which are not published. They are older than the fixtures above, and new
tests use the public ones, because a reviewer cannot obtain these.

| dataset | what it is | why it is still here |
|---|---|---|
| `spiral_clumps` | 4 CPUs, L3-L7; hydro + gravity + clumps + cooling | the historical primary fixture; many integration tests still use it |
| `spiral_ugrid` | uniform grid with particles | projection tests on a non-AMR grid |
| `mw_L10` | Milky-Way-like, multi-CPU | parallel / multi-file reading |
| `manu_sim_sf_L14` | star formation with clumps, legacy particle format | superseded by `legacy_particles3d` |
| `mlike` | gravity data | gravity reader / `getgravity` |
| `manu_stable_2019` | stable disk with particles | particle physics on a settled system |
| `rt_stromgren` | RAMSES-RT Strömgren sphere | superseded by `stromgren3d` |
| `sinks3d_multi` | six sinks, placed so that each region shape selects a different subset | the selection of sinks on a real run; its namelist is in `testdata/namelists/` |
| `timeseries_sedov3d` | 3-D Sedov, ~13 outputs, plus the same converted to mera `.jld2` | multi-snapshot `timeseries()` on both code paths |

## A note on unit scales

Ten of the fifteen fixtures have `unit_l = unit_d = unit_t = 1`: `clumps3d`, `legacy_particles3d`,
`mhdtube3d`, `ramses_abc_flow`, `sedov3d_amr`, `sedov3d_amr_mera`, `sedov3d_grav_part`,
`sedov3d_bisection`, `dm_gas3d_bisection` and `sedov3d_iogroups`. That degeneracy is worth
naming, because a scale of 1 makes a unit-conversion bug invisible: every conversion is the
identity, so a wrong factor and a right one agree.

It cannot be changed for some of them, and it does not need to be:

- `ramses_abc_flow`, `sedov3d_amr` and `sedov3d_grav_part` take their units from RAMSES's own test
  configurations. Changing them would invalidate the published reference solutions, which is the
  entire point of those fixtures.
- The other five fixtures carry real scales (`stromgren3d` and `ramses_smbh_bondi` in kpc, `sinks3d`
  and `ramses_rt_dirac` in pc, `cosmo3d` in the units of a cosmological run), and that is where the
  unit paths are actually exercised:
  - `unit_d`, `unit_l` and `unit_t` are themselves among the **published reference quantities**
    matched exactly for `rt-dirac` and `smbh-bondi`, so Mera reading a scale wrongly fails there;
  - the Strömgren oracle converts volumes to `:kpc3` and temperatures to Kelvin and then has to
    land on `r_S = 5.393 kpc` and `t_rec = 122.4 Myr`, values documented independently in the
    fixture's own namelist. A broken `scale.kpc3` or `scale.K` cannot reach them.

Beside these, `02_unit_system.jl` and `110_si_cgs_units_tests.jl` test the unit conversion itself,
with scales that are not 1. Adding non-trivial units to the three
fixtures that are ours to change (`clumps3d`, `mhdtube3d`, `legacy_particles3d`) would broaden
that, at the cost of re-running them and regenerating their baselines.

## Baselines: guarding against silent drift

An analytic oracle catches a *wrong* answer. It does not catch an answer that is still inside
tolerance but has quietly moved. A slope drifting 0.375 -> 0.361 across commits passes every
`isapprox` and is invisible in a pass/fail line.

So each oracle also writes what it **measured** next to what theory says, as a small CSV, and those
are committed in [`baselines/`](baselines/). A later run is compared value-by-value at `rtol=1e-6`;
drift beyond that fails the suite and prints which column moved.

```
time,R_measured,R_powerlaw_fit,mass
0.0,NaN,NaN,0.125
0.00123204069,0.05780722104,0.0580172264,0.125
```

Numbers rather than plot images on purpose: they are dependency-free, a few KB, and **diffable**,
which an image is not. Figures can be generated from them afterwards, see
[`../docs/make_timeseries_figures.jl`](../docs/make_timeseries_figures.jl).

| variable | effect |
|---|---|
| `MERA_UPDATE_BASELINES=1` | rewrite the baselines instead of comparing. Use only when a change is *intended*, and inspect the diff before committing |
| `MERA_TEST_RESULTS` | where the freshly measured CSVs are written (default `test/results/`, gitignored). In CI this is what would be uploaded as an artifact |

A missing baseline is reported, not failed: a new fixture does not break the suite before its
first baseline exists.

## Environment variables

| variable | effect |
|---|---|
| `MERA_TEST_DATA` | root of the simulation datasets. Tier 2 runs only when `RAMSES/` is under it; the public-fixture tests run when `RAMSES-PUBLIC/` is |
| `MERA_SMOKE_ONLY=1` | force Tier-1-only, regardless of what data is present (this is what CI sets) |
| `MERA_FOCUS=a.jl,b.jl` | run only the named test files, in isolation, for spot-checking one file |
| `MERA_BUFFER_SIZE`, `MERA_LARGE_BUFFERS`, `MERA_CACHE_ENABLED` | exercise the IO layer's tuning paths |
| `MERA_TEST_NOTIFICATIONS=true` | send the result of the run, one message at its end, to the Zulip organisation and the mail address of your `~/.mera.toml`. `all` also sends one message of each kind (picture, files, time, error), to check your setup. Without it nothing leaves the computer: the notification tests send to a small server inside the test process |
| `MERA_UPDATE_BASELINES=1` | rewrite the committed baselines instead of comparing, see [Baselines](#baselines-guarding-against-silent-drift) |
| `MERA_TEST_RESULTS` | where measured diagnostics are written (default `test/results/`, gitignored) |

## Coverage

The coverage of the whole suite is measured on the maintainer's machine, because the research
simulations are far too large for GitHub Actions, and `scripts/run_local_coverage.sh` uploads it to
Codecov (flag `local-full`). `CI.yml` uploads the coverage of the data-free tests alone (flag
`ci-smoke`), which understates the reader paths.

Note that line coverage overstates verification when fixtures are degenerate. The suite
deliberately avoids one such trap: a fixture whose `scale.kpc == 1` cannot detect a dropped or
doubled unit conversion, which is why `02_unit_system.jl` builds its fixture at 3.5 kpc. Prefer
adding a test that asserts a *value* over one that asserts a shape.

## File numbering

The numbers only name the files, `runtests.jl` sets the order, and the sequence has gaps. The files 57
to 61, 66, 72, 73 and 83 exist only on the `multicode` branch, next to the readers of the other codes.
Some numbers are used by two unrelated files (46, 47 and 81, on `multicode` also 52 and 93 to 97), a
historical accident with no meaning.

## Adding a test

1. **Prefer Tier 1.** If the physics can be checked against a closed form or a metamorphic
   property, it does not need simulation data, and then everyone can run it.
2. **Assert values, not shapes.** `length(result) == 25` passes for completely wrong numbers.
3. **Do not build degenerate fixtures.** No unit scale should be exactly 1, and `boxlen ≠ 1`.
4. Add the `include(...)` to [`runtests.jl`](runtests.jl) in the matching tier, with a one-line
   comment saying what the file proves.
5. Gate anything needing data on `DATA_AVAILABLE`, and make the skip message say what was skipped.
