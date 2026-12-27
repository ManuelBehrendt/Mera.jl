# Reading AMReX / BoxLib and Quokka data (experimental)

!!! note "Credits"
    The AMReX and Quokka reader was contributed by
    [ChongChong He](https://github.com/chongchonghe)
    ([PR #273](https://github.com/ManuelBehrendt/Mera.jl/pull/273)).

Mera's analysis layer is **code-blind**: it works on a generic uniform/AMR cell list, not on
RAMSES file formats. This page adds two frontends, layered the way the codes themselves are:

* an **AMReX / BoxLib plotfile** reader, for the `pltNNNNN/` container that
  [AMReX](https://amrex-codes.github.io) applications write (Castro, MAESTROeX, Nyx, Orion, WarpX,
  PeleC, Quokka, …): a plain-text `Header`, one `Level_L/Cell_H` index per AMR level, and the
  binary FABs those indices point into;
* a **[Quokka](https://github.com/quokka-astro/quokka)** layer on top of it, which supplies
  the component names (`gasDensity`, `x-GasMomentum`, `radEnergy-GroupN`, `scalar_N`, …), the
  units from `metadata.yaml`, and the particle-field dimensions from `Fields.yaml`.

Everything about the *container* lives in the AMReX reader, and the Quokka layer only adds
names and units on top, so a new AMReX application needs only a name table.

Both produce the same Mera structs as the RAMSES reader, so [`getvar`](@ref),
[`projection`](@ref), [`slice`](@ref), [`profile`](@ref), [`phase`](@ref),
[`subregion`](@ref), [`filterdata`](@ref) and [`clumpfind`](@ref) run on them unchanged.

!!! note "Scope"
    3-D Cartesian plotfiles (`coord_sys = 0`) with cubic cells, double or single precision,
    either endianness. **AMR is supported**: refinement ratios are read from the `Header`, and
    the hierarchy is flattened to leaf cells. Particles are read from AMReX `Version_Two_*`
    containers; one in the older BoxLib layout (`Version_One_*`) is left out with a warning.
    Checkpoints (`chkNNNNN/`) are not read, plotfiles only.

## Usage

[`getinfo`](@ref) / [`gethydro`](@ref) / [`getparticles`](@ref) auto-detect both codes, so
nothing special is called:

```julia
using Mera
info = getinfo(145664, "/path/to/run")   # finds run/plt0145664, simcode = "Quokka"
gas  = gethydro(info)                     # a HydroDataType in Mera's cell convention
prt  = getparticles(info; ptype="StochasticStellarPop_particles")

projection(gas, :sd, :Msol_pc2)
filterdata(gas, Above(:rho, 100, unit=:nH))
```

`path` may be the run directory (Mera finds `plt<output>` with any zero-padding) or the
plotfile directory itself. An output that is not there is an error that names those that are.
[`getinfo_quokka`](@ref) and [`getinfo_amrex`](@ref) are the
explicit entry points; use the latter for a non-Quokka AMReX application, with its own
`varmap=`.

[`amrex_output_numbers`](@ref) lists a run's plotfile numbers, the AMReX analogue of the
RAMSES `output_*` scan, for timeseries and movie loops.

## The geometry mapping

This is the part that must be exactly right, and it is the one place an AMReX domain and
Mera's convention genuinely differ. Mera describes a **cubic** box of side `boxlen` in which
level `L` has `2^L` cells per side and a cell centre sits at `(cx-0.5)·boxlen/2^L`. An AMReX
domain is an arbitrary `nx × ny × nz` brick anchored at `domain_left_edge`. So:

| AMReX | Mera |
|---|---|
| level-0 cell size `dx0` (equal on all axes) | — |
| `nx, ny, nz` base cells | `levelmin = ceil(log2(max(nx,ny,nz)))`, `boxlen = 2^levelmin · dx0` |
| index `i` (0-based, from `prob_domain.lo`) | `cx = i - prob_domain.lo + 1` |
| AMReX level `L`, refinement ratios `r` | `level = levelmin + Σ log2(r)` |
| `domain_left_edge` | Mera's origin |

Two consequences follow, and `getinfo` prints both when they apply:

**A non-cubic domain fills only part of Mera's box.** Nothing is wrong, the padding simply
holds no cells, but a full-box projection frames the *cube*.
[`amrex_extent`](@ref) returns the box-normalised bounds the data actually spans:

```julia
info = getinfo(145664, "run/")        # a 512×512×2048 Quokka box
amrex_extent(info)                     # [0, 0.25, 0, 0.25, 0, 1]
e = amrex_extent(info)
projection(gas, :sd, :Msol_pc2; xrange=e[1:2], yrange=e[3:4], zrange=e[5:6])
```

**Mera coordinates start at `domain_left_edge`.** `getvar(gas, :x)` is the physical `x` minus
that edge, so a box running `z ∈ [-6.04e21, 6.04e21]` cm becomes `z ∈ [0, 1.21e22]` in Mera.
[`amrex_domain`](@ref) returns the edges to convert back:

```julia
dlo, dhi = amrex_domain(info)
z_physical = getvar(gas, :z) .+ dlo[3]
```

## What ends up in the table

An AMReX plotfile stores *conserved* variables; the analysis layer wants primitives. The
translation is explicit, and [`amrex_provenance`](@ref) reports it per column, so a derived
value never looks stored:

```julia-repl
julia> amrex_provenance(info)
  :rho          "stored: gasDensity"
  :vx           "stored: x-GasMomentum / density"
  :Etot         "stored: gasEnergy"
  :p            "(γ-1)·e_int with e_int = gasEnergy − ½ρv², γ=1.66667"
  :temperature  "stored: temperature  [kelvin, ground truth]"
  :scalar_0     "stored: scalar_0"
  :gpot         "stored: gpot"
```

Every stored component becomes a column, including ones Mera has no opinion about
(`scalar_0`, `Erad_1`, `gpot`), under a sanitised version of their own name. On top of those,
velocities, pressure and temperature are synthesised when the run does not store them. A plotfile
that holds the total energy but no velocity gives no pressure, because the kinetic energy in it is
unknown.

### Temperature

**Quokka's hydro solver has no temperature.** It is a property of the EOS and the cooling
module, so most runs write none. Mera therefore resolves `:temperature` by a cascade, in this
order, and records which branch it took:

1. a stored `temperature` / `gasTemperature` component, scaled by `unit_temperature` to
   kelvin (`unit_temperature = 1` under CGS means the field is already kelvin; under
   Quokka `UnitSystem::CUSTOM` the field is code units and the factor is required);
2. else the stored internal energy density: `T = (γ−1)·e_int/ρ · μ·m_u/k_B`
   (using `k_B` / `amu` from `info.constants`, after any Quokka `metadata.yaml` overlay);
3. else the stored pressure: `T = p/ρ · μ·m_u/k_B`, which needs no `γ` (Orion);
4. else the total energy density minus the kinetic term (and the magnetic term `B²/2` when
   the run stores a field; Quokka and Castro carry the field in units in which `B²/2` is an
   energy density), then as (2).

Branches 2 to 4 need a **mean molecular weight**, which no plotfile records. It is the `mu`
keyword, in atomic mass units, and it defaults to `1.0`:

```julia
info = getinfo(2, "run/"; mu=0.6, gamma=5/3)
amrex_provenance(info)[:temperature]
# "(γ-1)·e_int/ρ·μ·m_u/k_B with e_int = stored: gasInternalEnergy, γ=1.66667, μ=0.6"
```

`getinfo` states the assumption in its summary every time it is used. `gamma` is an assumption
in exactly the same way, and sets the derived pressure.

!!! warning "`:temperature` is in kelvin, not code units"
    It is the one column that is not in the snapshot's own units, because a temperature has no
    natural code unit here. `getvar(gas, :temperature)` is already kelvin, and `:K` changes
    nothing. (Up to Mera 1.12.1 `:K` multiplied the kelvins once more.) Mera's *derived* `:T` (`= p/ρ`, i.e. `T/μ` until you multiply by a unit) is unrelated
    and still available.

### Radiation groups and passive scalars

Discovered from the field list, not hard-coded: `radEnergy-GroupN` → `:Erad_N`,
`{x,y,z}-RadFlux-GroupN` → `:Fradx_N` / `:Frady_N` / `:Fradz_N`, `scalar_N` → `:scalar_N`.
A run with four groups and three scalars needs no change. `Mera.quokka_radiation_groups(fields)`
and `Mera.quokka_scalars(fields)` count them.

From these columns `getvar` derives the radiation fields RAMSES-RT has: `:rad_energy_density`,
`:photon_energy_density<g>` (group `g` is column `N = g - 1`), `:reducedflux<g>` and
`:rad_temperature`. Quokka stores the true flux even with a reduced speed of light, so the reduced
flux divides by c. See [Differences between Codes](differences_between_codes.md#Radiation).

## Units

A **bare AMReX plotfile records no units**, so a run is treated as dimensionless
(`unit_* = 1`) unless you supply the CGS scales, the same convention as
[`getinfo_pluto`](@ref) and [`getinfo_athena`](@ref):

```julia
info = getinfo_amrex(42, "run/"; unit_length=3.086e21, unit_density=1.67e-24, unit_velocity=1e5)
```

A cosmological run of **Nyx** needs none of this. Nyx counts in comoving Mpc, solar masses and km/s and
writes its scale factor and cosmology beside the plotfile (`comoving_a`, `job_info`). Mera takes the
units, the redshift and the density parameters from there, so `getvar(gas, :rho, :g_cm3)` is the
physical density and `gettime(info, :Gyr)` the age of the universe. Two things to know: gravity
(`:phi_grav`, `:grav_x`, …) stays as Nyx stores it, and Nyx does not write its baryon density, so
`getvar(gas, :overdensity)` asks you to set it first (`gas.info.omega_b = 0.048`). A run of Nyx without
expansion (its shock tubes, `h = 0`) has no fixed units and is read like any other plotfile.

A **Quokka** run carries them in `metadata.yaml`: four unit factors (`unit_length` [cm],
`unit_mass` [g], `unit_time` [s], `unit_temperature` [K]) plus a `constants:` block
(`k_B`, `G`, `c`, and radiation constants such as `a_rad` / `c_hat` when present). Mera
reads all four units and overlays the known constants onto `info.constants` before any
temperature derivation. A dimensionless run (`UnitSystem::CONSTANTS`) writes `.nan` for
all four units, which is read as `1` (code units); the physics then lives in `constants:`
alone. Under `UnitSystem::CUSTOM`, a stored temperature field is in code units and is
scaled by `unit_temperature` to kelvin; under CGS (`unit_* = 1`) the field is already
kelvin. The `unit_length` / `unit_mass` / `unit_time` / `unit_temperature` keywords
override the file.

```julia-repl
julia> info = getinfo(145664, "run/");
Quokka version: 25.03   units: unit_length=… cm, unit_mass=… g, unit_time=… s, unit_temperature=… K
metadata constants applied: G, c, k_B
```

Everything downstream (`:kpc`, `:Msol`, `:Myr`, `:g_cm3`, …) follows from these.

## Reading less than the whole file

A production plotfile is large (the 512×512×2048 Quokka box these frontends were developed
against is 33 GB), so the reader is built to read a fraction of it.

**Column selection.** The components of a FAB are stored as contiguous blocks, so asking for
one of eight fields really does read one eighth of the bytes. `vars=` names *Mera columns*,
and a derived column pulls in its inputs automatically:

```julia
gas = gethydro(info; vars=[:rho])              # reads gasDensity, nothing else
gas = gethydro(info; vars=[:temperature])      # reads whatever the cascade needs
```

Column selection is a per-reader capability (`select_vars=true` at registration); the
frontends that cannot honour it still refuse a `vars=` rather than silently returning
everything.

**Spatial windows.** `xrange`/`yrange`/`zrange` (+ `center`, `range_unit`) prune at box
granularity *and* at cell granularity: a box that misses the window is never opened, and the
output columns are sized to the cells that survive rather than to whole boxes.

```julia
gas = gethydro(info; xrange=[0.0, 0.125], yrange=[0.0, 0.125], zrange=[0.4375, 0.5625])
# [Mera]: AMReX plt0145664 → 4/128 boxes, 16777216 leaf cells in the requested range, 2/8 stored components read
```

**Extrema without reading anything.** AMReX writes per-FAB minima and maxima at the end of
each `Cell_H`. [`amrex_extrema`](@ref) returns the global range of every stored component from
those tables: instant, even on a 33 GB plotfile. The keys are the plotfile's own component
names, because these are raw stored values (a momentum density here is not the `:vx` column):

```julia-repl
julia> amrex_extrema(info)["temperature"]
(15.760455532891282, 1.6892008640556124e8)
```

## Particles

A plotfile may hold several containers, each a directory with its own `Header`. They are
listed in `amrex_meta(info)[:particle_types]`, and `ptype=` picks one:

```julia
amrex_meta(info)[:particle_types]           # ["StochasticStellarPop_particles"]
prt = getparticles(info; ptype="StochasticStellarPop_particles")
prt.data                                     # :x,:y,:z, :mass, :vx,…, :id, :cpu, :evolution_stage
```

Positions are Mera coordinates, i.e. measured from `domain_left_edge`, exactly like the cell
data. Columns follow the container's own storage order: `:x,:y,:z`, then the extra real
components, then `:id,:cpu` and the extra integer components. A container written without the
checkpoint flag carries no integer components at all. Castro writes the tracers of its plotfiles in the
form of a checkpoint, with id and cpu packed into one number; Mera unpacks them.

Quokka also writes `<ptype>/Fields.yaml`, the physical **dimensions** `[M, L, T, Θ]` of each
component. [`quokka_particle_units`](@ref) reads it:

```julia-repl
julia> quokka_particle_units(plotdir, "StochasticStellarPop_particles")[:luminosity_0]
(-1, 2, -3, 0)
```

!!! note "Matched by name, not by position"
    `Fields.yaml` is written with its keys sorted **alphabetically**, while the container
    `Header` lists components in **storage** order. Zipping the two lists together relabels
    every field. Mera matches by name, and strips a trailing group index (`luminosity_0` is
    looked up as `luminosity`).

## Reference readers

The frontends were written against the real AMReX format and validated against an independent
reader of the same format. On a 256³ window of a production Quokka plotfile (512×512×2048 cells,
8 components), Mera's cell values agree with that reader's uniform grid **bit for bit** for every
stored component (`gasDensity`, `gasEnergy`, `temperature`, `gpot`, `scalar_0`), and to one ulp for the
momenta, which Mera round-trips through velocity. Particle components (mass, velocities, birth times,
ids, integer stages) agree exactly on all 193 445 particles.

The generic reader was checked by hand on four public samples of yt. In a star formation run of Orion
with six levels, the 1.9 million leaf cells fill the domain exactly, and density, pressure, velocities
and total energy fit together to 15 digits. A Lyman-α run of Nyx at redshift 100 gives back the baryon
density of its input file, Ωb = 0.045, and the temperature of its gas. A small Nyx file and a
radiation test on a brick of 512×8×8 cells complete the set.

## API

```@docs
getinfo_amrex
gethydro_amrex
getparticles_amrex
getinfo_quokka
gethydro_quokka
getparticles_quokka
amrex_field_spec
amrex_meta
amrex_provenance
amrex_domain
amrex_extent
amrex_extrema
amrex_foreach_box
amrex_box_origin
amrex_project
amrex_plotfile
amrex_output_numbers
amrex_particle_types
read_amrex_header
read_quokka_metadata
quokka_varmap
quokka_particle_units
```
