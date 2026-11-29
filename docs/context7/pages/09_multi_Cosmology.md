
# 9. Cosmological Simulations

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `09_multi_Cosmology.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/09_multi_Cosmology.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

RAMSES writes the *same* info-file fields for every run, so Mera reads them for
both idealised and cosmological simulations. A **non-cosmological** run carries
sentinel values (`aexp = 1`, `H0 = 1`, `omega_m = 1`, `omega_l = 0`); a
**cosmological** run carries physical values (e.g. `aexp = 0.875`, `H0 = 70.3`,
`omega_m = 0.276`, `omega_l = 0.724`).

This tutorial shows the cosmology-aware tools Mera builds on top of that:

- detect a cosmological run and get its redshift / full cosmological state
- `gettime` returning the **age of the universe** (cosmological `info.time` is
  conformal time, not proper time)
- **stellar ages**, **formation redshift** and **formation time** from the
  particle birth times (RAMSES stores these as conformal time)
- the gas **overdensity** field
- **comoving ↔ proper** conversions

All of these are *derived* from fields that have always existed on `InfoType`, so
they also work on `MERA` files of any age (see *Backward compatibility* below).

## Test simulation and reference

The example below uses the public **yt project sample** output `output_00080`
a cosmological zoom simulation (gas, dark matter and stars), provided by the
yt project (Turk et al. 2011, *yt: A Multi-code Analysis Toolkit for
Astrophysical Simulation Data*, ApJS 192, 9). It is **not**
redistributed with Mera; download it once with:

```bash
mkdir -p yt_cosmo && cd yt_cosmo
curl -OL https://yt-project.org/data/output_00080.tar.gz
tar xzf output_00080.tar.gz
```

Snapshot properties: `z ≈ 0.143` (`aexp ≈ 0.875`), `H0 = 70.3`, `Ωm = 0.276`,
`ΩΛ = 0.724`, flat (`Ωk = 0`).

## Reading a cosmological run

`getinfo` automatically detects a cosmological run and prints a dedicated
cosmology block (redshift, scale factor, density parameters, age, lookback and
Hubble time). The reported *simulation time* is the **age of the universe** at
the snapshot, not the raw conformal `info.time`.

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/Volumes/FASTStorage/Simulations/Mera-Tests");

using Mera
info = getinfo(80, "$MERA_EXAMPLES/RAMSES/yt_cosmo");
```

## Detecting a cosmological run

`iscosmological` returns `true`/`false`; `redshift` returns `z = 1/aexp − 1`
(`0` for a non-cosmological run).

```julia
iscosmological(info), redshift(info)
```

## Full cosmological state: `cosmology`

`cosmology(info)` returns a `NamedTuple` with the complete state of the snapshot
redshift, scale factor, the density parameters, and derived quantities:
Hubble time, age of the universe, lookback time and the critical density
`ρ_crit = 3H(z)²/8πG`. Everything is computed from the stored info fields.

```julia
c = cosmology(info)
```

## Cosmic time with `gettime`

In a cosmological run `info.time` is **conformal** time (negative), so the naive
`info.time × scale` is meaningless. `gettime` therefore returns the **age of the
universe** at the snapshot, in the requested unit.

```julia
gettime(info, :Gyr)    # age of the universe at this snapshot [Gyr]
```

## Mean and critical densities

`mean_matter_density` and `mean_baryon_density` give the mean (proper) densities
at the snapshot redshift, `ρ̄ = Ω · ρ_crit,0 · (1+z)³`, the reference densities
for overdensities. The critical density at the snapshot is `c.rho_crit_cgs`.

```julia
mean_matter_density(info), mean_baryon_density(info), c.rho_crit_cgs   # [g/cm³]
```

## Stellar ages

RAMSES stores a star particle's **birth time as conformal (super-conformal)
time**, the same variable as `info.time`. A physical age therefore is *not*
`(info.time − birth) × scale`; it is the difference of proper cosmic times at
the snapshot and at birth. Mera does this conversion via a Friedmann
integration table (as in RAMSES' own `friedman` routine), so `getvar(…, :age)`
returns the correct physical age on a cosmological run.

Star particles have `birth < 0`; non-star particles (dark matter) carry the
sentinel `birth = 0` and are reported with age `0`, select stars with
`birth .< 0`.

```julia
particles = getparticles(info);
birth = getvar(particles, :birth)
stars = birth .< 0.0
ages  = getvar(particles, :age, :Gyr)
(n_stars = count(stars), age_min = minimum(ages[stars]), age_max = maximum(ages[stars]))
```

```julia
using PyPlot
rc("figure", dpi=300); rc("savefig", dpi=300)
figure(figsize=(6,4))
hist(ages[stars], bins=40, color="steelblue")
xlabel("stellar age  [Gyr]"); ylabel("number of star particles")
title("Stellar ages (cosmological run)"); tight_layout();
```

## Formation redshift and formation time

`:zform` (alias `:formation_redshift`) gives the redshift at which each star
formed, `:formation_time` the corresponding age of the universe. They satisfy
`formation_time + age = age of the universe at the snapshot`.

**Non-star particles (`birth ≥ 0`) return `NaN`** for both `:zform` and
`:formation_time` (the underlying `formation_redshift` / `formation_time` are
undefined for the `birth = 0` sentinel), so select stars with `birth .< 0` or
filter `!isnan`, **not** `== 0`. (Only `:age` returns `0` for non-stars.)

```julia
zform = getvar(particles, :zform)
ftime = getvar(particles, :formation_time, :Gyr)
(zform_max = maximum(zform[stars]), ftime_min = minimum(ftime[stars]), ftime_max = maximum(ftime[stars]))
```

```julia
figure(figsize=(6,4))
hist(zform[stars], bins=40, color="darkorange")
xlabel("formation redshift  z_form"); ylabel("number of star particles")
title("Star formation vs. redshift"); tight_layout();
```

## Gas overdensity

`:overdensity` (alias `:delta`) is the gas density contrast relative to the
mean baryon density, `δ = ρ/ρ̄_b − 1`. By construction `δ ≥ −1`; it is ≈ 0 in
the mean field and ≫ 1 in collapsed structures.

```julia
gas = gethydro(info);
delta = getvar(gas, :overdensity)
(delta_min = minimum(delta), delta_max = maximum(delta))
```

```julia
figure(figsize=(6,4))
hist(log10.(1.0 .+ delta), bins=60, color="seagreen")
xlabel("log10(1 + δ)"); ylabel("number of cells")
title("Gas overdensity distribution"); tight_layout();
```

## Comoving ↔ proper

RAMSES `unit_l`/`unit_d` (hence all of Mera's length/density scales) are the
**proper (physical)** values at the snapshot's scale factor, so positions,
densities, projections and surface densities returned by Mera are in the proper
frame. Convert to/from comoving with the helpers (identities for a
non-cosmological run, where `aexp = 1`):

```julia
l_proper   = comoving_to_proper_length(info, 1.0)    # comoving → proper  (× aexp)
l_comoving = proper_to_comoving_length(info, 1.0)    # proper → comoving  (÷ aexp)
ρ_proper   = comoving_to_proper_density(info, 1.0)   # × aexp⁻³
(l_proper, l_comoving, ρ_proper)
```

## Backward compatibility

None of this required new stored fields: the accessors read only `aexp`, `H0`
and the `omega_*` parameters, which every `InfoType`, and therefore every
`MERA` file ever written, already contains. Consequently:

- old `MERA`/JLD2 files load unchanged, and `infodata` prints the same cosmology
  block as `getinfo`;
- on a non-cosmological run `iscosmological` is `false`, `redshift` is `0`, and
  the cosmology-only `getvar` variables (`:zform`, `:formation_time`,
  `:overdensity`) raise a clear error.

### Summary of the cosmology API

| call | returns |
|------|---------|
| `iscosmological(info)` | `Bool` |
| `redshift(info)` | `z = 1/aexp − 1` |
| `cosmology(info)` | NamedTuple (z, aexp, H0, Ω's, age, lookback, Hubble time, ρ_crit) |
| `gettime(info, :Gyr)` | age of the universe at the snapshot |
| `getvar(particles, :age)` | physical stellar age |
| `getvar(particles, :zform)` | formation redshift |
| `getvar(particles, :formation_time)` | formation time (age of universe) |
| `getvar(hydro, :overdensity)` | gas overdensity `ρ/ρ̄_b − 1` |
| `mean_matter_density`, `mean_baryon_density` | mean proper densities at z |
| `comoving_to_proper_*`, `proper_to_comoving_*` | frame conversion |

## Times, ages and background densities

The Friedmann table behind `getinfo` answers the ordinary cosmological questions directly, so you
do not have to reimplement them.

!!! warning "These take the scale factor, not the redshift"
    `cosmic_time(info, a)` and `lookback_time(info, a)` expect **`a`**, not `z`. Passing a redshift
    silently returns a number rather than an error, because `a > 1` is simply the future. Convert
    with `a = 1/(1+z)`.

```julia
a(z) = 1 / (1 + z)                       # redshift to scale factor

println("age of the universe now : ", round(age_of_universe(info), digits=3), " Gyr")
for z in (0.0, 1.0, 2.0, 6.0)
    t  = cosmic_time(info, a(z))
    lb = lookback_time(info, a(z))
    println("  z = ", rpad(z, 4),
            "  cosmic time ", rpad(round(t, digits=3), 6), " Gyr",
            "  lookback ", round(lb, digits=3), " Gyr")
end

println()
println("critical density    : ", round(critical_density(info), sigdigits=4), " g/cm^3")
println("mean matter density : ", round(mean_matter_density(info), sigdigits=4), " g/cm^3")
```

### When each star formed

`stellar_age` and `formation_redshift` take `info` and the raw `:birth` column, the super-conformal
time RAMSES writes, and convert it through the same table. `getvar(part, :age)` uses `stellar_age`
internally, so the two agree by construction.

```julia
part  = getparticles(info, verbose=false, show_progress=false)
birth = getvar(part, :birth)
star  = birth .!= 0.0                     # the RAMSES sentinel: non-stars have birth == 0

ages = stellar_age(info, birth, unit=:Myr)
zf   = formation_redshift(info, birth)

println("stars: ", count(star))
println("  age at formation [Myr] : ", round.(ages[star][1:3], digits=1))
println("  formation redshift     : ", round.(zf[star][1:3], digits=3))
println("  oldest star            : ", round(maximum(ages[star]) / 1000, digits=2), " Gyr")
```


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/09_multi_Cosmology
