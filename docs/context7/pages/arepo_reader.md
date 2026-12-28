# Reading AREPO data (experimental)

!!! tip "Run it yourself"
    [AREPO: First Inspection](45_arepo_First_Inspection.md) opens a snapshot you can download and goes
    step by step from `getinfo` to the temperature and a map. It is also a notebook:
    [`45_arepo_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/45_arepo_First_Inspection.ipynb).
    [AGORA CosmoRun](46_multi_AGORA_CosmoRun.md) analyses an AREPO run next to three other codes.

[AREPO](https://arepo-code.org) is a **moving-mesh** code: gas lives in the cells of a Voronoi
tessellation that moves with the flow. It writes the **GADGET HDF5** snapshot layout (shared with
IllustrisTNG, which is AREPO), so Mera reads it through the same frontend as [GADGET](gadget_reader.md).
It is **auto-detected as AREPO** (from the `Config` group AREPO writes) and reported as
`Code: AREPO`, and its **gas-cell physics** is read in physical units. Everything downstream
([`getvar`](@ref), [`projection`](@ref), [`pdf`](@ref), [`profile`](@ref), …) then runs unchanged.

!!! note "Scope"
    Gas (`PartType0`) loads into a Mera [`PartDataType`](@ref), a *point-with-volume* per Voronoi
    cell (the snapshot stores the mesh-generating points and per-cell scalars, not the cell faces).
    DM/stars/BH load as particles. Cosmological `a`/`h` is applied automatically. 3-D Cartesian.

## Usage

`getinfo` / `getparticles` auto-detect the code from the HDF5 `Header`:

```julia
using Mera
info = getinfo(59, "/data/TNG/halo_59")     # prints "Code: AREPO" + redshift/H0/Ω for a cosmological run
gas  = getparticles(info; families=[0])      # PartType0 gas → :x,:y,:z,:vx,:vy,:vz,:mass,:id,:family + cell fields

msum(gas, :Msol); getvar(gas, :T, :K)        # the usual particle analysis, unchanged
```

`:family` is the particle type (0 gas, 1 DM, 4 stars, 5 BH). On a large snapshot, load one type
instead of all of them to keep memory down:

```julia
gas = getparticles(info; families=[0])       # the gas cells only
```

`families=` is a GADGET/AREPO option, and the generic `getparticles` passes it through to the
reader, so you do not need a code-specific call. [`getparticles_gadget`](@ref) is the same
function under its own name.

## Gas-cell physics

For `PartType0`, the cell fields present in the file are read as columns and a per-cell volume is
derived; [`getvar`](@ref) adds the thermodynamic quantities. All returned in **physical** units.

| AREPO/TNG dataset | Mera symbol | notes |
|---|---|---|
| `Coordinates`, `Velocities` | `:x,:y,:z`, `:vx,:vy,:vz` | comoving→physical `a/h` (and `√a` on velocity) applied |
| `Masses` | `:mass` | cell mass |
| `Density` | `:rho` | × `h²/a³` to physical |
| *(derived)* | `:volume` | `= mass/ρ`, the Voronoi cell volume |
| `InternalEnergy` | `:u` | specific internal energy |
| `ElectronAbundance` | `:ne` | sets the mean molecular weight μ |
| `GFM_Metallicity` | `:metallicity` | metal mass fraction |
| `StarFormationRate` | `:sfr` | M⊙/yr |
| `MagneticField` | `:bx`, `:by`, `:bz` | MHD field; comoving→physical `a⁻²` and cgs→Gauss baked in, `getvar(:bx, :muG)` / `:Gauss` / `:nG` |
| `Potential` | `:gpot` | gravitational potential (peculiar, `a⁻¹`); present on all particle types |
| `NeutralHydrogenAbundance` | `:nh` | neutral-hydrogen fraction (dimensionless) |
| `Machnumber` | `:mach` | shock Mach number from AREPO's shock finder, **not** `v/c_s`, see below |
| `SubfindVelDisp` | `:subfind_veldisp` | local **dark-matter** dispersion (SUBFIND), km/s, not the gas dispersion, see below |
| `SubfindDensity` | `:subfind_density` | local total density estimate (SUBFIND); scales as `:rho` |
| `SubfindDMDensity` | `:subfind_dmdensity` | local dark-matter density estimate (SUBFIND); scales as `:rho` |
| `SubfindHsml` | `:subfind_hsml` | smoothing length for those estimates; comoving length as `:x` |
| `GFM_CoolingRate` | `:coolrate` | net cooling rate `Λ/n_H²` as stored, in erg cm³/s, below 0 where the gas cools; the input of `:t_cool` and `:l_cool` |
| `HighResGasMass` | `:highresgasmass` | zoom runs: how much of the cell's mass comes from the high-resolution region, see [Zoom Simulations](zoom_simulations.md#Gas-has-its-own-answer) |
| *(derived)* | `:T`, `:p`, `:cs` | `T = (γ-1)·u·μ·m_H/k_B`; μ from `:ne` (neutral-primordial fallback if absent) |

!!! warning "`:mach` is not the same quantity on AREPO as on RAMSES"
    The symbol is shared, the physics is not:

    | data | `:mach` is | how it is obtained |
    |---|---|---|
    | RAMSES hydro | \|v\|/c_s, the **bulk-flow** Mach number in the box frame | derived from `:v` and `:cs` |
    | AREPO gas | the **shock** Mach number of AREPO's on-the-fly shock finder | read from the stored `Machnumber` dataset |

    These can differ by an order of magnitude on the same physical gas: quiescent flow moving
    fast through the box has a large \|v\|/c_s and no shock at all. Mera reports each code's
    own quantity rather than silently redefining one, so **do not compare `:mach` across
    codes** without deciding which you mean. For a bulk-flow Mach number on AREPO gas, build
    it explicitly, both ingredients are available:

    ```julia
    mach_flow = getvar(gas, :v) ./ getvar(gas, :cs)     # |v|/c_s, the RAMSES convention
    getvar(gas, :mach)                                   # AREPO's shock finder, when present
    ```

    `:mach` exists on AREPO gas only when the run wrote `Machnumber` (a compile-time option);
    without it the column is simply absent. `configflags(info)` tells you what the run was
    built with.

!!! warning "`:subfind_veldisp` is the DARK-MATTER dispersion, not the gas dispersion"
    This is the one most likely to be misread. On a **gas** cell, `:subfind_veldisp` is the
    velocity dispersion of the surrounding **collisionless** matter in the local SUBFIND
    neighbourhood, not the dispersion of the gas. Measured on a full AREPO chunk (45.9 M gas
    cells) it tracks `GFM_WindDMVelDisp`, which is by construction the local DM dispersion used
    to set wind launch velocities, to **0.7 % in the median**.

    The magnitudes make the same point: a ~300 km/s dispersion over a `:subfind_hsml` of
    ~1.2 pkpc would be wildly supersonic for gas and would shock away in a crossing time. It is
    only sensible as virial motion of collisionless particles.

    So it does **not** belong in a σ-vs-ρ or σ-vs-T turbulence plot. For gas turbulence use
    [`localdispersion`](@ref) or [`velocitydispersion`](@ref), which decompose into turbulent
    and thermal parts and make the scale dependence explicit. On the same haloes those give
    `σ_turb` ≈ 159 → 181 km/s as the patch grows from 30 to 200 kpc, a rising cascade, while
    `:subfind_veldisp` sits at ~297 km/s *despite* the smallest kernel, because it is measuring
    a different population.

!!! note "Units of the SUBFIND family, and the wind-particle zero"
    Mera applies no per-column comoving factor to these four, and that is correct rather than
    provisional, verified against the datasets' own attributes on a real snapshot:

    | dataset | `a_scaling` | `h_scaling` | matches |
    |---|---:|---:|---|
    | `SubfindVelDisp` | 0.0 | 0.0 | already a **physical** velocity (km/s) |
    | `SubfindDensity`, `SubfindDMDensity` | −3.0 | 2.0 | byte-identical to `Density` |
    | `SubfindHsml` | 1.0 | −1.0 | byte-identical to `Coordinates` |

    Mera folds `a`/`h` into the **unit system** (`unit_l = ul0·a/h`, `unit_d = ud0·h²/a³`)
    rather than into the columns, so anything matching `Density` or `Coordinates` converts
    correctly with no extra step, `getvar(gas, :subfind_density, :g_cm3)` and
    `getvar(gas, :subfind_hsml, :kpc)` are right as they stand.

    `:subfind_density` is a **neighbour-smoothed** estimate, so it does not equal the cell's own
    `:rho` and should not be used as a drop-in for it. In clumpy star-forming gas the kernel
    biases toward the dense neighbours: measured on an AREPO zoom, the median **per-cell ratio**
    `subfind_density / rho` is about **7**. (The ratio of the two medians is 5.3, a different
    and weaker statistic, since the distribution is strongly skewed. Quote the per-cell one.)

    The exception worth knowing: `Velocities` carry `a_scaling = 0.5` and Mera applies that
    `√a`, but `SubfindVelDisp` carries `a_scaling = 0` and must **not** get it. Applying it at
    z ≈ 3.4 would divide by 2.1 and turn a 388 km/s dispersion into 185.

    **Star particles need masking.** Wind particles (`:aform ≤ 0`) get **zero** in all four
    columns, because SUBFIND assigns them no properties. Averaging without masking drags every
    statistic down:

    ```julia
    using Statistics                     # for `mean`
    s  = getparticles(info; families=[4])
    ok = getvar(s, :aform) .> 0          # real stars; excludes wind
    mean(getvar(s, :subfind_veldisp)[ok])
    ```

    The family appears on every particle type SUBFIND processed, not only gas, and is absent
    altogether when SUBFIND did not run or did not write it back.

### Star particles

| AREPO/TNG dataset | Mera symbol | notes |
|---|---|---|
| `GFM_StellarFormationTime` | `:aform` | formation **scale factor**, not a time; `< 0` marks a wind particle |
| `GFM_InitialMass` | `:minit` | mass at birth, before post-formation mass loss |
| `GFM_Metallicity` | `:metallicity` | same symbol as the gas one, the dataset is written for both |

[`sfr`](@ref) and [`sfr_snapshot`](@ref) work on AREPO star particles. They identify stars by
`:aform > 0` where RAMSES uses `:birth ≠ 0`, which also **excludes wind particles**, on one
R200c cube that is 7.8 % of `PartType4` that a non-zero test would have counted as stellar.

Exposing `GFM_InitialMass` matters for more than completeness: `sfr` already preferred a stored
initial-mass column over the current `:mass` (current mass is reduced by stellar mass loss), but
the column was not read, so AREPO always fell back and every history bin older than ~100 Myr
came out biased low. It now engages automatically, `sfr_snapshot(stars).mass_field` reports
`:minit` rather than `:mass`.

!!! tip "Stellar ages"
    Star particles carry `GFM_StellarFormationTime` as a scale factor, not an age.
    [`age_from_aform`](@ref) converts it: `age_from_aform(info, aform; unit=:Gyr)`. It returns
    `NaN` for the negative `aform` values that mark **wind particles** in IllustrisTNG, so
    they drop out of statistics instead of becoming spurious ages. (The RAMSES equivalent,
    starting from a `:birth` time, is [`stellar_age`](@ref).)

```julia
getvar(gas, :rho, :g_cm3)        # physical density
getvar(gas, :T, :K)              # temperature [K], matches the official TNG formula
                                 # (bare `getvar(gas, :T)` is code units, as for :p/:cs)
getvar(gas, :metallicity)        # metal mass fraction M_Z/M_tot
getvar(gas, :metallicity, :Zsun) # the same, in units of solar metallicity
getvar(gas, :bmag, :muG)         # |B| [μG]; also :pmag (:Ba), :beta, :v_alfven (:km_s), :mach_alfven/fast/slow
pdf(gas, :rho); profile(gas, :r_sphere, :T)   # PDFs / radial profiles on the gas
phase(gas, :rho, :T; xscale=:log, yscale=:log)  # mass-weighted ρ–T phase diagram
```

[`phase`](@ref) bins any two `getvar` quantities and sums the weight (mass by default),
returning `xedges`, `yedges` and the `H` grid, a ρ–T diagram is one call, not a hand-rolled
2-D histogram.

The temperature reproduces IllustrisTNG's documented conversion (density to machine precision,
temperature to sub-percent), so the values match what TNG itself reports.

!!! warning "`:Zsun` is a convention, not a measurement"
    `GFM_Metallicity` is a **metal mass fraction**, and Mera passes it through unscaled. The
    `:Zsun` unit divides it by a solar reference, but that reference is **in no snapshot and in
    no parameter file**. It cannot be read; it has to be declared. Mera declares AREPO/GFM's
    compiled-in value and says so rather than baking it in silently, because the common choices
    differ by ~50 % and the choice moves published numbers:

    | source | Z⊙ |
    |---|---|
    | AREPO / GFM (Mera's default) | 0.0127 |
    | Asplund et al. (2009) | 0.0134 |
    | Grevesse & Sauval (1998) | 0.0201 |

    Re-register the unit to use a different convention, and state which you used:

    ```julia
    add_unit(:Zsun, 1 / 0.0134)      # Asplund et al. (2009)
    ```

    Measured on FilB snapshot 032 with the default: mean Z = 1.625e-3 = 0.128 Z⊙,
    max Z = 0.196 = 15.5 Z⊙.

## Cosmological runs

A run counts as **cosmological** when the file says so (`ComovingIntegrationOn`), or when its time and
redshift fit together, `a = 1/(1+z)`. Then `Time` is the scale factor `a`, and Mera converts to
physical quantities by itself: positions scale with `a/h`, densities with `h²/a³`, masses with `1/h`,
velocities with `√a`. `H₀`, `Ω_m` and `Ω_Λ` come from the `Header`, so [`iscosmological`](@ref),
[`redshift`](@ref) and the cosmology functions work. A run without cosmology, such as an isolated
cluster, has `a = 1`. Its units come from the file, or are GADGET's defaults (1 kpc, 10¹⁰ M⊙, 1 km/s)
when the file holds none; Mera says so.

## Maps, projecting a moving mesh

A Voronoi cell is neither a grid cell nor an SPH particle, so [`projection`](@ref) offers three
depositions (`weighting=`):

- **`:mass`**: deposit each cell at its point; fast, mass-conserving, but speckly.
- **`:sph`** (what the default `:auto` picks for gas cells, which carry `:volume`): smear each cell over an **M4 cubic-spline kernel** ([Monaghan & Lattanzio
  1985](https://ui.adsabs.harvard.edu/abs/1985A%26A...149..135M)) sized from its volume
  (`h = 2.5·(3V/4π)^⅓`; `sph_alpha=` changes the 2.5); smooth and mass-conserving.
- **`:voronoi`**: sample each line of sight through the **nearest cell** (KD-tree, capped at the
  cell radius): sharp, genuinely cell-respecting. **Intensive** maps (`:T`, metallicity) are exact;
  surface density is approximate (use `:sph`/`:mass` for conserving column mass).

```julia
projection(gas, :sd, :Msol_pc2)                 # surface density, smoothed (:sph), mass-conserving
projection(gas, :T)                             # smooth temperature (:sph, chosen automatically)
projection(gas, :T, weighting=:voronoi)         # sharp, cell-respecting temperature
```

A fully Voronoi-exact renderer (re-tessellate + analytic polyhedron–pixel integration, as in AREPO's
`ArepoVTK`) would be more faithful still, but is rarely needed.

`:mass` and `:sph` are quick. `:voronoi` takes much longer, for a map of 513 × 513 pixels for example 9 s
instead of 0.6 s, because it looks up the nearest cell at many points along each line of sight. The numbers,
and how to keep a map cheap, are in [What each scheme costs](gadget_reader.md#What-each-scheme-costs).

## Resampling onto a uniform grid

[`covering_grid`](@ref) accepts moving-mesh gas as well as AMR cells, so you can turn the
tessellation into a plain `Nx×Ny×Nz` array, for an FFT, a power spectrum, or export to a tool
that expects a regular grid:

```julia
covering_grid_memory(gas, [:rho, :T]; lmax=8)            # check the size first, a uniform
cg = covering_grid(gas, [:rho, :T], [:g_cm3, :K]; lmax=8) # grid is dense and can dwarf the mesh
cg[:rho]                                                  # the 3-D array
```

Each output cell centre takes the value of the **nearest generator** that reaches it, capped at
`(√3/2)·V^(1/3)`, the same ownership rule `weighting=:voronoi` uses, so a covering grid and a
Voronoi projection of the same snapshot agree about which cell owns a point. Cells that no
generator reaches come back `NaN` rather than being filled in. Star and dark-matter particles
have no `:volume` and therefore no extent to resample; use [`projection`](@ref) for those.

!!! note "Cutout vs full box"
    An IllustrisTNG **halo cutout** (±400 ckpc around one galaxy) is centrally concentrated, so its
    maps do not fill the frame. That is physical, not a bug. A **full simulation volume** (e.g. an
    AREPO cluster-merger box, or a cosmological box) fills the frame.

## How it maps onto Mera's structs

Gas is a [`PartDataType`](@ref) carrying an explicit `:volume` column, **not** a
[`HydroDataType`](@ref). A Voronoi cell has an independent per-cell volume and arbitrary shape, so it
cannot be placed on Mera's power-of-two AMR octree (where the volume is a function of `level` alone
and the cells tile to `boxlen³`). Keeping gas as points-with-volume is honest: stored columns pass
through `getvar` directly, mass is read (not derived), and the particle analysis works unchanged. The
reader is the [GADGET](gadget_reader.md) frontend (`getinfo_gadget`/`getparticles_gadget`) with the
gas-field and `a/h` handling described above.

## Reference readers

This frontend agrees with the *origin* tools for AREPO/TNG data:

- **[illustris_python](https://github.com/illustristng/illustris_python)**: the official TNG loader;
  the field layout, unit conventions and temperature formula are matched against it.
- **[yt](https://yt-project.org)**: reads AREPO as SPH-like (smoothing length from cell volume),
  the same approach as Mera's `weighting=:sph`.
- **[ArepoVTK](https://github.com/dnelson/ArepoVTK)**: AREPO's own Voronoi ray-tracer (the exact,
  re-tessellating renderer).

## See also

- [Multi-code support](multicode.md), the code-blind architecture and the sibling readers.
- [Reading GADGET data](gadget_reader.md), the shared HDF5 frontend (GADGET, GIZMO, EAGLE).


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/arepo_reader
