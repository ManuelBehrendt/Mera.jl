
# Units, Scaling and Physical Constants

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `units_and_constants.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/units_and_constants.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

Mera stores simulation data in RAMSES code units and converts on request. This page is the
reference for that: which scaling factors exist, how they are derived, how to reach the physical
constants, and how to inspect every field an object carries.

**SI or cgs for everything?** Write `:SI` or `:cgs` where a unit goes, as in `getvar(gas, :rho, :SI)`. The section
[SI and cgs units](#SI-and-cgs-units) shows how it works and lists the unit of every quantity.

You do not need to read it front to back. Load it when you need a factor or a constant, and use
the tables to find the name.

For the first tour of Mera, see [First Steps](00_multi_FirstSteps.md).

```julia
using Mera
pkgversion(Mera)
```

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

info = getinfo(300, "$MERA_EXAMPLES/RAMSES/mw_L10"); # output=300 in given path
```

## Units, Scaling, and Physical Constants

**Critical Note**: All calculations in Mera.jl use **code units** from your RAMSES simulation. The package provides comprehensive unit conversion through scaling factors and physical constants.

### How Mera.jl Handles Unit Conversion

**Automatic Internal Scaling**: Many Mera.jl functions use these scaling factors internally to provide results in physical units automatically. When you specify units in functions like:

- **`gettime(info, :Myr)`** - Returns simulation time directly in Megayears
- **`projection(gas, :sd, :Msol_pc2)`** - Creates surface density maps in M☉ pc⁻²
- **`projection(particles, [:vx, :vy], [:km_s, :km_s])`** - Projects velocities in km/s
- **Calculation functions** - Many accept unit arguments (e.g., `center_of_mass(gas, :kpc)`)
- **`getvar(gas, [:rho, :vx], :SI)`** - Returns each quantity in its SI unit, `:cgs` in its cgs unit (section *SI and cgs units* below)

**Note**: The basic data loading functions `gethydro()` and `getparticles()` always return data in code units. You convert to physical units by multiplying with the appropriate scaling factors (e.g., `density_physical = gas.data.rho * info.scale.g_cm3`).

The scaling factors you'll learn about below are the foundation that enables this automatic conversion throughout the Mera.jl ecosystem.

### RAMSES Base Units and Scaling Factor Calculation

RAMSES simulations store fundamental scaling factors for:
- **`unit_l`** - Length [cm]
- **`unit_d`** - Density [g cm⁻³]
- **`unit_m`** - Mass [g]
- **`unit_v`** - Velocity [cm s⁻¹]
- **`unit_t`** - Time [s]

These form the basis for all derived physical quantities in your simulation.

**Scaling Factor Implementation**: The conversion factors are calculated from these base units using dimensional analysis. For example:
- **Energy scaling**: `unit_m × unit_v²` → converts to erg
- **Pressure scaling**: `unit_d × unit_v²` → converts to Ba (Barye)
- **Force scaling**: `unit_m × unit_l / unit_t²` → converts to dyn

The complete implementation can be found in the Mera.jl source code at `src/functions/miscellaneous.jl`, which contains the mathematical relationships between RAMSES base units and all derived physical quantities.

### Predefined Scaling Factors

For convenience, Mera.jl provides commonly used astrophysical units in the `scale` sub-field. These are derived from the base RAMSES units and ready for immediate use:

#### Quick Reference: Essential Scaling Factors

**Length and Distance**
```julia
info.scale.kpc     # Kiloparsecs
info.scale.pc      # Parsecs
info.scale.ly      # Light years
info.scale.Au      # Astronomical units
info.scale.km      # Kilometers
info.scale.cm      # Centimeters
```

**Mass and Density**
```julia
info.scale.Msol    # Solar masses
info.scale.g       # Grams
info.scale.g_cm3   # Mass density [g cm⁻³]
info.scale.Msol_pc3 # Mass density [M☉ pc⁻³]
info.scale.g_cm2   # Surface density [g cm⁻²]
info.scale.Msol_pc2 # Surface density [M☉ pc⁻²]
```

**Time**
```julia
info.scale.Gyr     # Gigayears
info.scale.Myr     # Megayears
info.scale.yr      # Years
info.scale.s       # Seconds
```

**Velocity and Kinematics**
```julia
info.scale.km_s    # Velocity [km s⁻¹]
info.scale.cm_s    # Velocity [cm s⁻¹]
info.scale.cm_s2   # Acceleration [cm s⁻²]
```

**Temperature and Pressure**
```julia
info.scale.K       # Temperature [K]
info.scale.Ba      # Pressure [Barye]
info.scale.p_kB    # Pressure/kB [K cm⁻³]
```

**Energy and Power**
```julia
info.scale.erg     # Energy [erg]
info.scale.eV      # Electron volts
info.scale.Lsol    # Solar luminosity
```

**Number Density**
```julia
info.scale.nH      # Hydrogen number density [cm⁻³]
info.scale.cm_3    # Number density [cm⁻³]
```

```julia
# Get list of available scaling factors
scale_fields = propertynames(info.scale)
```

### SI and cgs units

Since Mera 1.13 every function that takes a unit also takes `:SI` and `:cgs`. They stand for the unit of each
quantity in that system. So you choose the system once, and a density, a velocity and a temperature
in the same call each come in their own unit:

```julia
# the inner part of the disk, with cells of 188 pc and larger
gas = gethydro(info; lmax=8, xrange=[-8, 8], yrange=[-8, 8], zrange=[-2, 2],
               center=[:bc], range_unit=:kpc, verbose=false, show_progress=false)

u = :SI                                             # or :cgs
values = getvar(gas, [:rho, :vx, :T], u)            # kg/m³, m/s and K

m = projection(gas, [:sd, :T], u; center=[:bc], pxsize=[200, :pc], verbose=false, show_progress=false)
m.maps_unit                                         # the results hold the names of the units
```

Which unit is meant, and the factor from code units to it, is the answer of `getunit`. It also knows
`:length`, `:time` and `:velocity`:

```julia
for quantity in (:length, :time, :velocity, :volume, :mass, :rho, :sd, :p, :T, :ekin, :epot, :bmag)
    si, name_si = getunit(info, quantity, :SI; uname=true)
    cgs, name_cgs = getunit(info, quantity, :cgs; uname=true)
    println(rpad(quantity, 10), rpad(name_si, 7), rpad(si, 24), rpad(name_cgs, 7), cgs)
end
```

This table has the unit of every kind of quantity. The names read like this: `:kg_m3` is kg/m³, and a number of
its own is a negative exponent, so `:m_3` is m⁻³ and `:m_2_s_1` is m⁻² s⁻¹.

| Quantities | `:SI` | `:cgs` |
|:---|:---|:---|
| lengths: `:x`, `:y`, `:z`, `:r_sphere`, `:r_cylinder`, `:cellsize`, `:jeanslength`, `:l_cool` | `:m` | `:cm` |
| `:volume` | `:m3` | `:cm3` |
| masses: `:mass`, `:jeansmass` | `:kg` | `:g` |
| density: `:rho` | `:kg_m3` | `:g_cm3` |
| surface density: `:sd` | `:kg_m2` | `:g_cm2` |
| temperature: `:T`, `:T_rt` | `:K` | `:K` |
| times: `:age`, `:freefall_time`, `:t_cool` | `:s` | `:s` |
| velocities: `:vx`, `:vy`, `:vz`, `:v`, `:vr_sphere`, `:vϕ_cylinder`, `:vlos`, `:cs`, `:v_alfven` | `:m_s` | `:cm_s` |
| velocity dispersions: `:σ`, `:σx`, `:σlos`, `:σ_thermal` | `:m_s` | `:cm_s` |
| squared velocities: `:v2`, `:vx2` | `:m2_s2` | `:cm2_s2` |
| accelerations: `:ax`, `:a_magnitude`, `:ar_sphere` | `:m_s2` | `:cm_s2` |
| pressure: `:p`, `:pmag` | `:Pa` | `:Ba` |
| magnetic field: `:bx`, `:by`, `:bz`, `:bmag` | `:Tesla` | `:Gauss` |
| forces: `:Fg`, `:Fx`, `:Fr_sphere` | `:N` | `:dyne` |
| energies: `:ekin`, `:etherm`, `:e_magnetic`, `:gravitational_energy` | `:J` | `:erg` |
| potential, an energy per mass: `:epot` | `:J_kg` | `:erg_g` |
| angular momentum: `:l`, `:lx`, `:ly`, `:lz` | `:kg_m2_s` | `:g_cm2_s` |
| angular momentum per mass: `:h`, `:hx`, `:hy`, `:hz` | `:m2_s` | `:cm2_s` |
| entropy: `:entropy_total`, `:entropy_per_particle` | `:J_K` | `:erg_K` |
| entropy per mass: `:entropy_specific` | `:J_kg_K` | `:erg_g_K` |
| entropy per volume: `:entropy_density` | `:J_m3_K` | `:erg_cm3_K` |
| number densities (radiation runs): `:n_HI`, `:n_HII`, `:n_H2`, `:n_e`, `:Np1_cgs` | `:m_3` | `:cm_3` |
| energy density of the radiation: `:rad_energy_density` | `:J_m3` | `:erg_cm3` |
| photon flux: `:Fmag1_cgs` | `:m_2_s_1` | `:cm_2_s_1` |
| photoionization rate: `:Gamma_HI` | `:s_1` | `:s_1` |
| photoheating: `:photoheating_HI` | `:W` | `:erg_s` |
| rates per volume: `:recomb_rate`, `:photoionizations` | `:m_3_s_1` | `:cm_3_s_1` |
| recombination emission measure per length: `:em_recomb` | `:m_6` | `:cm_6` |
| pure numbers: `:mach`, `:beta`, `:metallicity`, `:mu`, `:xHII`, `:level`, `:ncell`, `:npart` | no unit | no unit |

Good to know:

- Ranges, centres and thresholds follow the same rule: `range_unit=:SI` means metres, `time_unit=:SI` seconds, and
  `Above(:T, 1e4, unit=:SI)` compares in kelvin. An angle stays in degrees or radians (`angle_unit`).
- `:rho` is a mass density in both systems. The number density of hydrogen is `getvar(gas, :rho, :nH)`, in cm⁻³.
- The physical constants `info.constants` are in cgs, whatever unit you choose for the data. Use `:cgs` for
  arrays that you combine with them.
- Mera does not know what a field of your own ([`add_field`](@ref)) measures, so `:SI` and `:cgs` are an error there.
  Name the unit: `getvar(gas, :my_density, :kg_m3)`.
- Mera 1.12 and older do not have `:SI` and `:cgs`. A script that has to run there too names the units, such as
  `:g_cm3`.
- The data in memory and in Mera files stay in code units. So nothing changes in the files, and an older Mera
  opens them as before.

### Complete Unit Conversion Reference

**Important**: Mera.jl provides more than **150 scaling factors** covering a comprehensive range of physical units. The underscore in field names represents division (fraction line). Below is a categorized overview of the most commonly used scaling factors:

#### Essential Length Units
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `Mpc` | Mpc | Megaparsec |
| `kpc` | kpc | Kiloparsec |
| `pc` | pc | Parsec |
| `mpc` | mpc | Milliparsec |
| `ly` | ly | Light year |
| `Au` | AU | Astronomical Unit |
| `km` | km | Kilometer |
| `m` | m | Meter |
| `cm` | cm | Centimeter |
| `mm` | mm | Millimeter |
| `μm` | μm | Micrometer |

#### Volume Units
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `Mpc3` | Mpc³ | Cubic Megaparsec |
| `kpc3` | kpc³ | Cubic kiloparsec |
| `pc3` | pc³ | Cubic parsec |
| `mpc3` | mpc³ | Cubic milliparsec |
| `ly3` | ly³ | Cubic light year |
| `km3` | km³ | Cubic kilometer |
| `m3` | m³ | Cubic meter |
| `cm3` | cm³ | Cubic centimeter |

#### Mass and Density
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `Msol` | M☉ | Solar mass |
| `Msun` | M☉ | Solar mass (alternative) |
| `Mearth` | M⊕ | Earth mass |
| `Mjupiter` | M♃ | Jupiter mass |
| `g` | g | Gram |
| `kg` | kg | Kilogram (SI) |
| `Msol_pc3` | M☉ pc⁻³ | Mass density |
| `Msun_pc3` | M☉ pc⁻³ | Mass density (alternative) |
| `g_cm3` | g cm⁻³ | Mass density (CGS) |
| `kg_m3` | kg m⁻³ | Mass density (SI) |
| `Msol_pc2` | M☉ pc⁻² | Surface density |
| `Msun_pc2` | M☉ pc⁻² | Surface density (alternative) |
| `g_cm2` | g cm⁻² | Surface density (CGS) |
| `kg_m2` | kg m⁻² | Surface density (SI) |

#### Time Units
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `Gyr` | Gyr | Gigayear |
| `Myr` | Myr | Megayear |
| `yr` | yr | Year |
| `s` | s | Second |
| `ms` | ms | Millisecond |

#### Velocity and Kinematics
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `km_s` | km s⁻¹ | Velocity |
| `m_s` | m s⁻¹ | Velocity (SI) |
| `cm_s` | cm s⁻¹ | Velocity (CGS) |
| `cm_s2` | cm s⁻² | Acceleration (CGS) |
| `m_s2` | m s⁻² | Acceleration (SI) |
| `km_s2` | km s⁻² | Acceleration |

#### Temperature and Thermodynamics
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `K` | K | Temperature (Kelvin) |
| `T` | K | Temperature (alternative) |
| `T_mu` | K μ⁻¹ | Temperature per mean molecular weight |
| `K_mu` | K μ⁻¹ | Temperature per mean molecular weight (alternative) |

#### Pressure and Force
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `Ba` | Ba (Barye) | Pressure [g cm⁻¹ s⁻²] |
| `Pa` | Pa | Pressure (SI) |
| `g_cm_s2` | g cm⁻¹ s⁻² | Pressure (CGS) |
| `g_cms2` | g cm⁻¹ s⁻² | Pressure (CGS alternative) |
| `dyne` | dyn | Force (CGS) |
| `N` | N | Force (SI) |
| `p_kB` | K cm⁻³ | Pressure over Boltzmann constant |
| `K_cm3` | K cm⁻³ | Pressure over kB (alternative) |

#### Energy and Power
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `erg` | erg | Energy (CGS) |
| `J` | J | Energy (SI) |
| `eV` | eV | Electron volt |
| `keV` | keV | Kilo-electron volt |
| `MeV` | MeV | Mega-electron volt |
| `erg_s` | erg s⁻¹ | Power (CGS) |
| `W` | W | Power (SI) |
| `Lsol` | L☉ | Solar luminosity |
| `Lsun` | L☉ | Solar luminosity (alternative) |
| `erg_g` | erg g⁻¹ | Specific energy |
| `erg_g_K` | erg g⁻¹ K⁻¹ | Specific heat capacity |

#### Number Density and Particles
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `nH` | cm⁻³ | Hydrogen number density |
| `n_e` | cm⁻³ | Electron number density if all hydrogen is ionised (the same number as `nH`) |
| `cm_3` | cm⁻³ | Number density (generic) |
| `m_3` | m⁻³ | Number density (SI) |
| `pc_3` | pc⁻³ | Number density per cubic parsec |

#### Magnetic Field
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `Gauss` | G | Magnetic field (Gauss) |
| `muG` | μG | Micro-Gauss |
| `microG` | μG | Micro-Gauss (alternative) |
| `Tesla` | T | Magnetic field (SI) |

#### Specialized Astrophysical Units
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `Jy` | Jy | Jansky (flux density) |
| `mJy` | mJy | Milli-Jansky |
| `microJy` | μJy | Micro-Jansky |
| `atoms_cm2` | cm⁻² | Column density of all the mass, counted in hydrogen masses |
| `NH_cm2` | cm⁻² | Hydrogen column density, with the hydrogen mass fraction as in `nH` |

#### Gravitational and Dynamical Quantities
| Field Name | Physical Unit | Description |
|------------|---------------|-------------|
| `lambda_J` | cm | Jeans length |
| `M_J` | g | Jeans mass |
| `t_ff` | s | Free-fall time |
| `jeansmass` | g | Jeans mass (alternative) |
| `alpha_vir` | dimensionless | Virial parameter |
| `v_esc` | cm s⁻¹ | Escape velocity |

**Complete List Access**: To see all available scaling factors with their current values, use:
```julia
propertynames(info.scale)  # Get all field names
viewfields(info.scale)     # Hierarchical view
```

#### Hydrogen Number Density Calculation

The `nH` scaling factor converts code density to hydrogen number density using:

Where:
- **`ρ_code`** - Density in code units
- **`X_H`** - Hydrogen mass fraction (`X_frac = 0.76` in RAMSES; primordial composition). On an RT run, `getinfo` takes the run's own value from its RT header (`info_rt_NNNNN.txt`), e.g. `X = 1` for pure hydrogen
- **`mH`** - Hydrogen-atom mass, `info.constants.mH` (RAMSES convention, `1.66e-24` g; ≈ the proton mass `info.constants.mp` = `1.6726e-24` g)

`n_H` is the number density of hydrogen **nuclei** (summed over all ionization states); it depends only on `X_H`, **not** on the ionization state.

**Note on μ (mean molecular weight):** MERA/RAMSES uses the simplified convention `μ = 1/X_H ≈ 1.32`, so the same result can be written `nH = ρ_code × scale.g_cm3 / (μ × mH)` (the `X_H` factor is absorbed into `1/μ`). Be careful: this `μ` is the RAMSES value that enters the **temperature** scale (`scale.T = scale.T_mu × μ`), it is *not* the textbook ionization-dependent mean molecular weight (≈ 0.62 for fully ionized, ≈ 1.22 for neutral H+He gas). Do **not** substitute that ionization-dependent value into the `nH` formula; only `X_H` (equivalently `μ = 1/X_H`) is correct here.

**On an RT run** the ionization state is known, so Mera uses it: `getvar(gas, :T, :K)` takes μ per cell from the stored ionization fractions (`getvar(gas, :mu)` returns it), and the constant μ above is only used where the ionization is not tracked. For pure hydrogen μ runs from 1 (neutral) to 0.5 (fully ionized). The [Radiative Transfer](10_multi_RadiativeTransfer.md) tutorial shows it on the Strömgren test, and [`setcomposition!`](@ref) overrides X and the constant μ.

**Note**: This documentation covers the most commonly used scaling factors and constants. The actual available factors may vary depending on your Mera.jl version and simulation setup. Use `propertynames(info.scale)` and `propertynames(info.constants)` to see all available items for your specific installation.

```julia
# Example: Convert velocity from code units to km/s
velocity_code_units = 1.0  # Some velocity in code units
velocity_physical = velocity_code_units * info.scale.km_s

# Display the scaling factor value
```

```julia
scale = info.scale;
```

```julia
# Now you can use the shortcut directly

# Practical example: convert simulation time to Myr
sim_time_myr = info.time * scale.Myr
```

### Creating Independent Scale and Constants Objects

For advanced workflows or when working with multiple simulations, Mera.jl provides functions to create independent scaling factor and physical constants objects. This is particularly useful when you need to:
- Compare scaling factors between different simulations
- Pass scaling factors to custom functions
- Work with scaling factors independently of the InfoType object
- Perform calculations without keeping the full InfoType in memory

**Key Functions:**
- `createscales(info)` - Creates an independent scaling factors object
- `createconstants()` - Creates an independent physical constants object

These functions extract the scaling factors and constants from an InfoType object and create standalone objects that can be used independently.

```julia
# Create independent scaling factors and constants objects
scales = createscales(info)
consts = createconstants()

# These objects work identically to info.scale and info.constants

# Practical example: Memory-efficient workflow

# Demonstrate independence
```

```julia
# Examine the InfoType object structure
info_type = typeof(info)
```

### Physical Constants Access

Create shortcuts for easier access to physical constants in calculations:

#### Quick Reference: Essential Physical Constants

**Fundamental Constants**
```julia
info.constants.G      # Gravitational constant [cm³ g⁻¹ s⁻²]
info.constants.c      # Speed of light [cm s⁻¹]
info.constants.kB     # Boltzmann constant [erg K⁻¹]
info.constants.h      # Planck constant [erg s]
info.constants.sigma_SB  # Stefan-Boltzmann constant [erg cm⁻² s⁻¹ K⁻⁴]
```

**Masses**
```julia
info.constants.mp     # Proton mass [g]
info.constants.me     # Electron mass [g]
info.constants.mH     # Hydrogen mass [g]
info.constants.Msol   # Solar mass [g]
```

**Astrophysical References**
```julia
info.constants.pc     # Parsec [cm]
info.constants.kpc    # Kiloparsec [cm]
info.constants.yr     # Year [s]
info.constants.Lsol   # Solar luminosity [erg s⁻¹]
```

#### Access Methods
```julia
# Method 1: Direct shortcut (maintains link to InfoType)
constants = info.constants  # Create shortcut

# Method 2: Independent object (breaks link to InfoType)
consts = createconstants()  # Standalone constants object

# Both methods provide identical access to constants
G = constants.G            # Gravitational constant
G = consts.G              # Same value, independent object
```

**When to use each method:**
- Use `info.constants` for most general purposes
- Use `createconstants()` when you need memory optimization or want to pass constants to functions independently

```julia
# Demonstrate both methods for accessing constants
constants = info.constants

consts = createconstants()

# Display all available constants
viewfields(constants)

# Compare both methods

# Example usage of physical constants in astrophysical calculations

# Practical example: Calculate Jeans length scale
# Jeans length = sqrt(π * k_B * T / (G * μ * m_H * ρ))
# (the isothermal Jeans length; for every cell at once use getvar(gas, :jeanslength_iso, :pc))

```

### Additional Analysis Tools

Beyond the core functions already covered, Mera.jl provides several specialized utility functions for deeper simulation analysis and metadata exploration.

#### RAMSES Configuration Access

Access detailed RAMSES configuration parameters and compilation information:

```julia
# Example: Access compilation and build information
try
    make_info = makefile(info)
    println("Compilation information available: ", !isnothing(make_info))

    timer_info = timerfile(info)
    println("Performance timing data available: ", !isnothing(timer_info))

    patch_info = patchfile(info)
    println("AMR patch information available: ", !isnothing(patch_info))

catch
    println("Some compilation/build information files may not be available")
end
```

```julia
# Explore available methods for different functions (simplified for documentation)
```

#### Complete Field Overview

For a comprehensive view of all available fields and sub-fields in your InfoType object, use `viewallfields()`. This provides a complete hierarchical listing of everything available in your simulation metadata:

**Tip**: This function can produce extensive output for complex simulations. Consider redirecting output to a file for large simulations:
```julia
# For very detailed output, you might want to capture it
output = viewallfields(info)
```

```julia
# Example: Use viewallfields to explore complete structure

# Uncomment the line below to see the complete structure
# viewallfields(info)

```

## Accuracy of the scale factors

The scale table was audited dimensionally on 2026-08-31, by checking every expression against the
base units (`unit_l` in cm, `unit_d` in g/cm³, `unit_t` in s, with mass = `unit_d·unit_l³`) rather
than against the formula written next to it. Seven entries were wrong and are now fixed.

| scale | was | error |
|---|---|---|
| `dyne` | density times acceleration, a force **density** | `unit_l³` |
| `J_s` | byte-identical to `g_cm2_s`, a cgs value labelled SI | `1e7` |
| `kg_m2_s` | cm² to m² exponent sign flipped | `1e8` |
| `J_kg` | erg to J applied, g to kg not | `1e3` |
| `J_m3_K` | `1e1` where erg/cm³ to J/m³ needs `1e-1` | `1e2` |
| `erg_cm2_s` | byte-identical to `erg_cm3_s`, a per-volume rate labelled a flux | `unit_l` |
| `pc_Myr2` | both conversions inverted, so every `unit_*` cancelled | ~`1.4e9` |

Two of those are self-proving: a pair of scales that are *exactly equal* while claiming different
dimensions cannot both be right.

They survived because the tests restated each formula (`@test J_kg ≈ erg_g/1e7`) instead of
checking the physics, so they could never fail. The tests now assert **relations**: a flux divided
by a volumetric rate must be one length, `J·s` must equal `kg·m²/s`, and so on.

### Three names to be careful with

**`:g_cms2` is a pressure, not a force.** It reads like g·cm/s² but is g/(cm·s²), and is exactly
equal to `:Ba`. For a force use `:dyne`, for an acceleration `:cm_s2`. Mera's own clump finder had
this wrong and scaled its gravitational accelerations by `unit_d·unit_l`.

**The entropy units are already cgs.** `:entropy_specific` computes `(k_B/m_u)·ln(P/ρ^γ)/(γ-1)`,
which is already in erg/(g·K), unlike every other quantity that comes back in code units. So
`scale.erg_g_K` is `1.0`: asking for that unit is a no-op, not a conversion. `:erg_K` and
`:erg_cm3_K` are built from it as mass and density factors, and `:kB_per_particle` gives
`:entropy_per_particle` in units of k_B.

**`:Jy` needs a spectral quantity.** A Jansky is a *spectral* flux density, erg s⁻¹ cm⁻² Hz⁻¹.
Mera has no per-Hz quantity, so `:Jy` converts one you supply yourself; it does not apply to a
bolometric flux. `:keV_cm2` is likewise the X-ray entropy `kT/n^{2/3}`, a quantity Mera does not
compute, so it is left as the identity rather than given an invented factor.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/units_and_constants
