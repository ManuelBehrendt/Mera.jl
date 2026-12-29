```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 04_multi_Basic_Calculations.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# 4. Multi-Physics Basic Calculations and Statistical Analysis

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `04_multi_Basic_Calculations.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/04_multi_Basic_Calculations.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


This comprehensive tutorial demonstrates essential computational methods for analyzing multi-physics simulation data using Mera.jl. Learn to calculate fundamental quantities, statistical measures, and derived properties across hydro, particle, and clump datasets with proper unit handling and weighting schemes.

## Learning Objectives

By the end of this tutorial, you will be able to:

- **Calculate fundamental quantities** - Total mass, center-of-mass, and bulk velocities across all data types
- **Apply proper unit conversions** - Seamlessly work with physical units and automatic scaling
- **Perform statistical analysis** - Compute weighted and unweighted statistical measures
- **Extract derived quantities** - Use `getvar()` for predefined and custom variable calculations
- **Implement weighting schemes** - Apply mass, volume, and density weighting for accurate averages
- **Combine multi-physics data** - Joint calculations across hydro, particle, and clump datasets
- **Optimize computational workflows** - Efficient data processing and memory management

## Technical Foundation

### Data Type Hierarchy

Mera gives each kind of simulation data its own type, and sorts the types into groups. A function written for a group works for every type in it:

**Core Data Types:**
- `ContainMassDataSetType` - The group of all data that have a mass: gas, particles, clumps and sinks
- `HydroPartType` - The group of gas and particle data
- `HydroDataType` - Gas cells with density, velocity and pressure
- `PartDataType` - Particles with mass, position and velocity
- `ClumpDataType` - Clump catalogue

![TypeHierarchy](./assets/TypeHierarchy.webp)
**Unified Interface Benefits:**
- **Consistent function signatures** - Same functions work across all data types
- **Automatic unit handling** - Built-in scaling between code and physical units
- **Type-aware calculations** - Optimized algorithms for each data structure
- **Extensible framework** - Easy addition of new calculation methods

### Fundamental Calculation Functions

**Mass and Position Functions:**
- `msum(data, unit)` - Total mass calculation with automatic unit conversion
- `center_of_mass(data, unit)` / `com(data, unit)` - Mass-weighted center calculation
- `bulk_velocity(data, unit)` - Mass-weighted average velocity calculation
- `angmom(data; center, range_unit, radius, mask)` returns the net angular-momentum vector;
  `angmom([gas, stars, dm])` adds several components
- `average_mweighted(data, var)` - Mass-weighted mean of any variable, in code units

**Statistical Analysis Functions:**
- `wstat(values, weights)` - Comprehensive weighted statistical analysis
- `getvar(data, vars, units)` - Variable extraction with unit conversion
- `getpositions(data, unit; center)` - Positions relative to a center
- `getextent(data, unit; center)` - Boundaries of the region that was read

### Unit System Architecture

**Code Units (Default):**
- Internal simulation units optimized for numerical precision
- Dimensionless or normalized to characteristic scales
- Direct output from computational algorithms

**Physical Units (Converted):**
- Standard astronomical units (Msol, kpc, Myr, km/s, etc.)
- Automatic scaling using `info.scale` conversion factors
- User-specified through function parameters
- `:SI` or `:cgs` for the unit of each quantity in that system: `msum(gas, :SI)` is in kg

**Conversion Hierarchy:**
```julia
# By hand: the result in code units times the scaling factor
msum(gas) * info.scale.Msol

# Recommended: name the unit in the call
msum(gas, :Msol)
```

### Weighting Schemes

**Mass Weighting (Default):**
- Appropriate for most physical quantities
- Emphasizes high-mass regions
- Standard for velocity, position averaging

**Volume Weighting:**
- Used for density-related quantities
- Accounts for spatial resolution effects
- Important for grid-based hydrodynamic data

**No Weighting:**
- Simple arithmetic averaging
- Useful for discrete particle properties
- Equal treatment of all data elements

## Quick Reference

```julia
# Basic mass calculations
msum(gas, :Msol)                    # Total gas mass
msum(gas, :Msol) + msum(particles, :Msol)  # Combined mass

# Center-of-mass calculations
com(gas, :kpc)                      # Gas center-of-mass
com([gas, particles], :kpc)         # Joint center-of-mass

# Velocity analysis
bulk_velocity(gas, :km_s)           # Mass-weighted velocity
bulk_velocity(gas, :km_s, weighting=:volume)  # Volume-weighted

# Statistical analysis
wstat(getvar(gas, :rho, :g_cm3))    # Unweighted statistics
wstat(getvar(gas, :vx, :km_s), weight=getvar(gas, :mass))  # Weighted

# Variable extraction
getvar(gas, :mass, :Msol)           # Single variable
getvar(gas, [:mass, :ekin], [:Msol, :erg])  # Multiple variables

# Coordinate related
getpositions(gas, :kpc, center=[:boxcenter])  # Position arrays
getextent(gas, :kpc, center=[:boxcenter])     # Domain boundaries

# Time and scaling information
gettime(info, :Myr)                 # Simulation time
viewfields(info.scale)              # Available unit conversions
```

## Data Setup and Initialization

Load multi-physics simulation data for comprehensive analysis demonstrations:

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

using Mera
info = getinfo(400, "$MERA_EXAMPLES/RAMSES/manu_sim_sf_L14");
gas       = gethydro(info, [:rho, :vx, :vy, :vz], lmax=8);
particles = getparticles(info, [:mass, :vx, :vy, :vz])
clumps    = getclumps(info);
```

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.13.0 | Julia 1.13.5 | 4 threads
[Mera]: 2026-12-27T22:51:11.295
Code: RAMSES
output [400] summary:
mtime: 2018-09-05T09:51:55
ctime: 2025-06-29T20:06:45.267
=======================================================
simulation time: 594.98 [Myr]
boxlen: 48.0 [kpc]
ncpu: 2048
ndim: 3
cosmological:  false
-------------------------------------------------------
amr:           true
level(s): 6 - 14 --> cellsize(s): 750.0 [pc] - 2.93 [pc]
-------------------------------------------------------
hydro:         true
hydro-variables:  7  --> (:rho, :vx, :vy, :vz, :p, :passive_scalar_1, :passive_scalar_2)
hydro-descriptor: (:density, :velocity_x, :velocity_y, :velocity_z, :thermal_pressure, :passive_scalar_1, :passive_scalar_2)
γ: 1.6667
-------------------------------------------------------
gravity:       true
gravity-variables: (:epot, :ax, :ay, :az)
-------------------------------------------------------
particles:     true
- Npart:    5.091500e+05
- Nstars:   5.066030e+05
- Ndm:      2.547000e+03
particle-variables: 6  --> (:vx, :vy, :vz, :mass, :birth, :metals)
-------------------------------------------------------
rt:            false
-------------------------------------------------------
clumps:           true
clump-variables: (:index, :lev, :parent, :ncell, :peak_x, :peak_y, :peak_z, Symbol("rho-"), Symbol("rho+"), :rho_av, :mass_cl, :relevance)
-------------------------------------------------------
namelist-file:    false
boundaries:       unknown (no namelist; not recorded in info_*.txt)
timer-file:       false
compilation-file: true
makefile:         true
patchfile:        true
=======================================================
[Mera]: Get hydro data: 2026-12-27T22:51:12.570
Key vars=(:level, :cx, :cy, :cz)
Using var(s)=(1, 2, 3, 4) = (:rho, :vx, :vy, :vz)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
📊 Processing Configuration:
   Total CPU files available: 2048
   Files to be processed: 2048
   Compute threads: 4
   GC threads: 4
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:16 ( 8.14 ms/it)
✓ File processing complete! Combining results...
✓ Data combination complete!
Final data size: 849332 cells, 4 variables
Creating Table from 849332 cells with max 4 threads...
✓ Table created in 0.176 seconds
Memory used for data table :51.839996337890625 MB
-------------------------------------------------------
[Mera]: Get particle data: 2026-12-27T22:51:29.565
Using threaded processing with 4 threads
Key vars=(:level, :x, :y, :z, :id)
Using var(s)=(1, 2, 3, 4) = (:vx, :vy, :vz, :mass)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Processing 2048 CPU files using 4 threads
Found 5.089390e+05 particles
211 more lie outside the box and are not loaded
Memory used for data table :31.064148902893066 MB
-------------------------------------------------------
[Mera]: Get clump data: 2026-12-27T22:51:30.808
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Read 12 columns:
[:index, :lev, :parent, :ncell, :peak_x, :peak_y, :peak_z, Symbol("rho-"), Symbol("rho+"), :rho_av, :mass_cl, :relevance]
Memory used for data table :61.58203125 KB
-------------------------------------------------------
```

### Unit Conversion System

Mera provides comprehensive unit conversion capabilities through the `info.scale` object, which contains conversion factors between code units and physical units. Understanding this system is crucial for accurate scientific analysis.

**Core Conversion Principles:**
- **Code units** - Internal simulation units optimized for numerical stability
- **Physical units** - Standard astronomical units for scientific interpretation
- **Automatic scaling** - Functions handle conversions internally when units are specified
- **Consistent framework** - Same unit system across all data types and functions

Many functions can provide results in selected units through automatic internal scaling:

```julia
viewfields(info.scale)
```

```
[Mera]: Fields to scale from user/code units to selected units
=======================================================================
Mpc	= 0.0010000000000006482
kpc	= 1.0000000000006481
pc	= 1000.0000000006482
mpc	= 1.0000000000006482e6
ly	= 3261.5637769461323
Au	= 2.0626480623310104e8
km	= 3.0856775812820004e16
m	= 3.085677581282e19
cm	= 3.085677581282e21
mm	= 3.085677581282e22
μm	= 3.085677581282e25
Mpc3	= 1.0000000000019446e-9
kpc3	= 1.0000000000019444
pc3	= 1.0000000000019448e9
mpc3	= 1.0000000000019446e18
ly3	= 3.469585750743794e10
Au3	= 8.775571306099254e24
km3	= 2.9379989454983075e49
m3	= 2.9379989454983063e58
cm3	= 2.9379989454983065e64
mm3	= 2.937998945498306e67
μm3	= 2.937998945498306e76
Msol_pc3	= 0.9997234790001649
Msun_pc3	= 0.9997234790001649
g_cm3	= 6.76838218451376e-23
Msol_pc2	= 999.7234790008131
Msun_pc2	= 999.7234790008131
g_cm2	= 0.20885045168302602
Gyr	= 0.014910986463557083
Myr	= 14.910986463557084
yr	= 1.4910986463557083e7
s	= 4.70554946422349e14
ms	= 4.70554946422349e17
Msol	= 9.99723479002109e8
Msun	= 9.99723479002109e8
Mearth	= 3.329677459032007e14
Mjupiter	= 1.0476363431814971e12
g	= 1.9885499720830952e42
km_s	= 65.57528732282063
m_s	= 65575.28732282063
cm_s	= 6.557528732282063e6
nH	= 30.987773856809987
erg	= 8.551000140274429e55
g_cms2	= 2.9104844143584656e-9
T_mu	= 517017.45993377
K_mu	= 517017.45993377
T	= 680286.1314918026
K	= 680286.1314918026
Ba	= 2.910484414358466e-9
g_cm_s2	= 2.910484414358466e-9
p_kB	= 2.1080552800592083e7
K_cm3	= 2.1080552800592083e7
erg_g_K	= 1.0
keV_cm2	= 1.0
erg_K	= 1.9885499720830952e42
J_K	= 1.988549972083095e35
erg_cm3_K	= 6.76838218451376e-23
J_m3_K	= 6.76838218451376e-24
kB_per_particle	= 7.24297051603992e15
J_s	= 4.023715412864333e63
g_cm2_s	= 4.023715412864333e70
kg_m2_s	= 4.023715412864333e63
Gauss	= 0.00019124389093025845
muG	= 191.24389093025846
microG	= 191.24389093025846
nG	= 191243.89093025847
Tesla	= 1.9124389093025845e-8
eV	= 5.3371144971238105e67
keV	= 5.33711449712381e64
MeV	= 5.33711449712381e61
erg_s	= 1.8172160775884043e41
Lsol	= 4.747168436751317e7
Lsun	= 4.747168436751317e7
cm_3	= 3.4036771916893676e-65
pc_3	= 9.999999999980552e-10
n_e	= 30.987773856809987
erg_g_s	= 0.09138397843151959
erg_cm3_s	= 6.185216915658869e-24
erg_cm2_s	= 0.019085585172014773
Jy	= 8.98081650805659e35
mJy	= 8.980816508056591e38
microJy	= 8.98081650805659e41
atoms_cm2	= 1.2581352511025663e23
NH_cm2	= 9.561827908379504e22
cm_s2	= 1.3935734353956443e-8
m_s2	= 1.3935734353956443e-10
km_s2	= 1.3935734353956443e-13
pc_Myr2	= 4.497666485038892
erg_g	= 4.30011830747048e13
J_kg	= 4.30011830747048e9
km2_s2	= 4300.1183074704795
u_grav	= 2.910484414358466e-9
erg_cell	= 8.55100014027443e55
dyne	= 2.7711904160517516e34
s_2	= 4.516263928056473e-30
lambda_J	= 3.085677581282e21
M_J	= 1.9885499720830952e42
t_ff	= 4.70554946422349e14
alpha_vir	= 1.0
delta_rho	= 1.0
a_mag	= 1.3935734353956443e-8
v_esc	= 6.557528732282063e6
ax	= 1.3935734353956443e-8
ay	= 1.3935734353956443e-8
az	= 1.3935734353956443e-8
epot	= 4.30011830747048e13
a_magnitude	= 1.3935734353956443e-8
escape_speed	= 6.557528732282063e6
gravitational_redshift	= 1.0
gravitational_energy_density	= 2.910484414358466e-9
gravitational_binding_energy	= 2.910484414358466e-9
total_binding_energy	= 8.55100014027443e55
specific_gravitational_energy	= 4.30011830747048e13
gravitational_work	= 8.551000140274429e55
jeans_length_gravity	= 3.085677581282e21
jeans_mass_gravity	= 1.9885499720830952e42
jeansmass	= 1.9885499720830952e42
freefall_time_gravity	= 4.70554946422349e14
ekin	= 8.551000140274429e55
etherm	= 8.551000140274429e55
virial_parameter_local	= 1.0
Fg	= 2.7711904160517516e34
poisson_source	= 4.5162639280564735e-30
ar_cylinder	= 1.3935734353956443e-8
aϕ_cylinder	= 1.3935734353956443e-8
ar_sphere	= 1.3935734353956443e-8
aθ_sphere	= 1.3935734353956443e-8
aϕ_sphere	= 1.3935734353956443e-8
r_cylinder	= 3.085677581282e21
r_sphere	= 3.085677581282e21
ϕ	= 1.0
dimensionless	= 1.0
rad	= 1.0
deg	= 57.29577951308232
kg	= 1.9885499720830952e39
kg_m3	= 6.768382184513761e-20
kg_m2	= 2.0885045168302603
m_3	= 3.403677191689368e-59
m2_s	= 2.0234419397815337e24
m2_s2	= 4.30011830747048e9
Pa	= 2.910484414358466e-10
J	= 8.551000140274429e48
J_m3	= 2.910484414358466e-10
J_kg_K	= 0.0001
N	= 2.7711904160517515e29
W	= 1.8172160775884044e34
cm2_s	= 2.023441939781534e28
cm2_s2	= 4.30011830747048e13
erg_cm3	= 2.910484414358466e-9
s_1	= 2.125150330695801e-15
cm_2_s_1	= 2.231971097991615e-58
m_2_s_1	= 2.2319710979916152e-54
cm_3_s_1	= 7.233325709500416e-80
m_3_s_1	= 7.233325709500416e-74
cm_6	= 1.158501842522642e-129
m_6	= 1.1585018425226422e-117
```

## Total Mass Calculations

Mass calculations form the foundation of astrophysical analysis, providing essential information about the distribution of matter across different simulation components. Mera's `msum()` function offers sophisticated mass calculation capabilities with automatic unit conversion and support for multi-physics datasets.

### Key Features:
- **Universal data type support** - Works with hydro, particle, and clump data
- **Automatic unit conversion** - Built-in scaling to physical units
- **Selections** - With a `mask`, the mass of a part of the data
- **Precision handling** - Optimized algorithms for numerical accuracy

### Physical Basis:
- **Hydrodynamic mass** - Derived from density and cell volume (ρ × V)
- **Particle mass** - Direct summation of discrete particle masses
- **Clump mass** - Hierarchical structure mass accounting

### Basic Mass Calculation

The `msum()` function calculates the total mass of data assigned to any Mera object. For hydrodynamic data, mass is derived from density and cell-size (level) of all elements, while particle data uses direct mass summation.

**Manual Unit Conversion:**
The traditional approach requires manual scaling using `info.scale.Msol` (or equivalent):

```julia
println( "Gas Mtot:       ", msum(gas)       * info.scale.Msol, " Msol" )
println( "Particles Mtot: ", msum(particles) * info.scale.Msol, " Msol" )
println( "Clumps Mtot:    ", msum(clumps)    * info.scale.Msol, " Msol" )
```

```
Gas Mtot:       2.6703951073850353e10 Msol
Particles Mtot: 5.804426008528429e9 Msol
Clumps Mtot:    1.3743280681841675e10 Msol
```

### Automatic Unit Conversion

**Recommended Approach:**
The modern approach uses built-in unit conversion by providing a unit argument directly to the function:

```julia
println( "Gas Mtot:       ", msum(gas, :Msol)       , " Msol" )
println( "Particles Mtot: ", msum(particles, :Msol) , " Msol" )
println( "Clumps Mtot:    ", msum(clumps, :Msol)    , " Msol" )
```

```
Gas Mtot:       2.6703951073850353e10 Msol
Particles Mtot: 5.804426008528429e9 Msol
Clumps Mtot:    1.3743280681841675e10 Msol
```

The following methods are defined on the function `msum`:

```julia
methods(msum)
```

**Available methods for `msum`:**

```julia
# 2 methods for generic function "msum" from Mera:
 [1] msum(dataobject::ContainMassDataSetType; unit, mask)
     @ src/functions/basic_calc.jl:34
 [2] msum(dataobject::ContainMassDataSetType, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:38
```

## Center-Of-Mass
The function `center_of_mass` or `com` calculates the center-of-mass of the data that is assigned to the provided object.

```julia
println( "Gas COM:       ", center_of_mass(gas)       .* info.scale.kpc, " kpc" )
println( "Particles COM: ", center_of_mass(particles) .* info.scale.kpc, " kpc" )
println( "Clumps COM:    ", center_of_mass(clumps)    .* info.scale.kpc, " kpc" );
```

```
Gas COM:       (23.258011243936238, 23.76594380898452, 23.972244037494438) kpc
Particles COM: (22.891354761211396, 24.17414728268034, 24.003205056545642) kpc
Clumps COM:    (23.135765457064572, 23.741712325649264, 24.0050127185862) kpc
```

The units for the results can be calculated by the function itself by providing a unit-argument:

```julia
println( "Gas COM:       ", center_of_mass(gas, :kpc)       , " kpc" )
println( "Particles COM: ", center_of_mass(particles, :kpc) , " kpc" )
println( "Clumps COM:    ", center_of_mass(clumps, :kpc)    , " kpc" );
```

```
Gas COM:       (23.258011243936238, 23.76594380898452, 23.972244037494438) kpc
Particles COM: (22.891354761211396, 24.17414728268034, 24.003205056545642) kpc
Clumps COM:    (23.135765457064572, 23.741712325649264, 24.0050127185862) kpc
```

A shorter name for the function `center_of_mass` is defined as `com` :

```julia
println( "Gas COM:       ", com(gas, :kpc)       , " kpc" )
println( "Particles COM: ", com(particles, :kpc) , " kpc" )
println( "Clumps COM:    ", com(clumps, :kpc)    , " kpc" );
```

```
Gas COM:       (23.258011243936238, 23.76594380898452, 23.972244037494438) kpc
Particles COM: (22.891354761211396, 24.17414728268034, 24.003205056545642) kpc
Clumps COM:    (23.135765457064572, 23.741712325649264, 24.0050127185862) kpc
```

The result of the coordinates (x, y, z) can be assigned e.g. to a tuple or to three single variables:

```julia
# return coordinates in a tuple
com_gas = com(gas, :kpc)
println( "Tuple:      ", com_gas, " kpc" )

# return coordinates into variables
x_pos, y_pos, z_pos = com(gas, :kpc);  #create variables
println("Single vars: ", x_pos, "  ", y_pos, "  ", z_pos, "  kpc")
```

```
Tuple:      (23.258011243936238, 23.76594380898452, 23.972244037494438) kpc
Single vars: 23.258011243936238  23.76594380898452  23.972244037494438  kpc
```

Calculate the joint centre-of-mass from the hydro and particle data. Provide the hydro and particle data with an array (independent order):

```julia
println( "Joint COM (Gas + Particles): ", center_of_mass([gas,particles], :kpc) , " kpc" )
println( "Joint COM (Particles + Gas): ", center_of_mass([particles,gas], :kpc) , " kpc" )
```

```
Joint COM (Gas + Particles): (23.192544105446657, 23.8388292333626, 23.977772180095222) kpc
Joint COM (Particles + Gas): (23.192544105446657, 23.8388292333626, 23.977772180095222) kpc
```

Use the shorter name `com` that is defined as the function `center_of_mass` :

```julia
println( "Joint COM (Gas + Particles): ", com([gas,particles], :kpc) , " kpc" )
println( "Joint COM (Particles + Gas): ", com([particles,gas], :kpc) , " kpc" )
```

```
Joint COM (Gas + Particles): (23.192544105446657, 23.8388292333626, 23.977772180095222) kpc
Joint COM (Particles + Gas): (23.192544105446657, 23.8388292333626, 23.977772180095222) kpc
```

```julia
methods(center_of_mass)
```

**Available methods for `center_of_mass`:**

```julia
# 4 methods for generic function "center_of_mass" from Mera:
 [1] center_of_mass(dataobject::ContainMassDataSetType; unit, mask, periodic)
     @ src/functions/basic_calc.jl:100
 [2] center_of_mass(dataobjects::AbstractVector{<:ContainMassDataSetType}; unit, mask)
     @ src/functions/basic_calc.jl:113
 [3] center_of_mass(dataobject::ContainMassDataSetType, unit::Symbol; mask, periodic)
     @ src/functions/basic_calc.jl:129
 [4] center_of_mass(dataobjects::AbstractVector{<:ContainMassDataSetType}, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:131
```

```julia
methods(com)
```

**Available methods for `com`:**

```julia
# 1 method for generic function "com" from Mera:
 [1] com(dataobject::Union{ContainMassDataSetType, AbstractVector{<:ContainMassDataSetType}}, args...; kwargs...)
     @ src/functions/basic_calc.jl:140
```

## Bulk Velocity

The function `bulk_velocity` or `average_velocity` calculates the average velocity (with and without mass-weight) of the data that is assigned to the provided object. It can also be used for the clump data if it has velocity components: vx, vy, vz. The default is with mass-weighting:

```julia
println( "Gas:       ", bulk_velocity(gas, :km_s)       , " km/s" )
println( "Particles: ", bulk_velocity(particles, :km_s) , " km/s" )
```

```
Gas:       (-1.441830310542467, -11.708719305767854, -0.5393243496862989) km/s
Particles: (-11.623422700314567, -18.440572802490294, -0.32919277314175355) km/s
```

```julia
println( "Gas:       ", average_velocity(gas, :km_s)       , " km/s" )
println( "Particles: ", average_velocity(particles, :km_s) , " km/s" )
```

```
Gas:       (-1.441830310542467, -11.708719305767854, -0.5393243496862989) km/s
Particles: (-11.623422700314567, -18.440572802490294, -0.32919277314175355) km/s
```

Without mass-weighting:
- gas: volume or :no weighting
- particles: no weighting

```julia
println( "Gas:       ", bulk_velocity(gas, :km_s, weighting=:volume)       , " km/s" )
println( "Particles: ", bulk_velocity(particles, :km_s, weighting=:no) , " km/s" )
```

```
Gas:       (1.5248458901822848, -8.770913864354457, -0.5037635305158429) km/s
Particles: (-11.594477384589647, -18.38859118719373, -0.3097746295267971) km/s
```

```julia
println( "Gas:       ", average_velocity(gas, :km_s, weighting=:volume)       , " km/s" )
println( "Particles: ", average_velocity(particles, :km_s, weighting=:no) , " km/s" )
```

```
Gas:       (1.5248458901822848, -8.770913864354457, -0.5037635305158429) km/s
Particles: (-11.594477384589647, -18.38859118719373, -0.3097746295267971) km/s
```

```julia
methods(bulk_velocity)
```

**Available methods for `bulk_velocity`:**

```julia
# 2 methods for generic function "bulk_velocity" from Mera:
 [1] bulk_velocity(dataobject::ContainMassDataSetType; unit, weighting, mask)
     @ src/functions/basic_calc.jl:196
 [2] bulk_velocity(dataobject::ContainMassDataSetType, unit::Symbol; weighting, mask)
     @ src/functions/basic_calc.jl:210
```

```julia
methods(average_velocity)
```

**Available methods for `average_velocity`:**

```julia
# 1 method for generic function "average_velocity" from Mera:
 [1] average_velocity(dataobject::ContainMassDataSetType, args...; kwargs...)
     @ src/functions/basic_calc.jl:219
```

## Mass Weighted Average
The functions `center_of_mass` and `bulk_velocity` use the function `average_mweighted` (average_mass-weighted) internally. It takes every variable that `getvar()` knows (see below) or that is a column of the data table. Its methods:

```julia
methods( average_mweighted )
```

**Available methods for `average_mweighted`:**

```julia
# 1 method for generic function "average_mweighted" from Mera:
 [1] average_mweighted(dataobject::ContainMassDataSetType, var::Symbol; mask)
     @ src/functions/basic_calc.jl:161
```

## Get Predefined Quantities
Here, we only show the examples with the hydro-data:

```julia
info = getinfo(1, "$MERA_EXAMPLES/RAMSES/manu_stable_2019", verbose=false);
gas = gethydro(info, [:rho, :vx, :vy, :vz], verbose=false);
```

```
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:10 ( 0.33  s/it)
✓ File processing complete! Combining results...
```

Use `getvar` to extract variables or derive predefined quantities from the database, dependent on the data type.
See the possible variables:

```julia
getvar()
```

```
Predefined vars that can be calculated for each cell/particle:
----------------------------------------------------------------
=============================[gas]:=============================
       -all the non derived hydro vars-
:cpu, :level, :rho, :cx, :cy, :cz, :vx, :vy, :vz, :p, var6,...
              -derived hydro vars-
:x, :y, :z
:mass, :cellsize, :volume, :freefall_time
:ncell  (one per cell; ask for it in an off-axis projection to get a count map)
:cs, :mach, :machx, :machy, :machz, :jeanslength, :jeansnumber, :jeansmass
:jeanslength_iso, :jeanslength_ad, :jeansnumber_iso, :jeansnumber_ad, :jeansnumber_truelove
:virial_parameter_local
:T, :Temp, :Temperature with p/rho
:etherm (thermal energy of each cell, p·V/(γ-1))
:overdensity, :delta (gas overdensity ρ/ρ̄_b−1; cosmological runs only)
:entropy_specific (specific entropy)
:entropy_index (dimensionless adiabatic constant)
:entropy_density (entropy per unit volume)
:entropy_per_particle (entropy per particle)
:entropy_total (total entropy per cell/particle)
                    -magnetic field-
:bx, :by, :bz (cell-centred components), :b or :bmag (magnitude)
:pmag (magnetic pressure), :e_magnetic, :beta (plasma beta)
:v_alfven
:br_cylinder, :bϕ_cylinder, :b_magnitude_cylinder (components about a center)
:br_sphere, :bθ_sphere, :bϕ_sphere
          -magnetohydrodynamic Mach numbers-
:mach_alfven, :mach_fast, :mach_slow
            -other derived hydro quantities-
:pressure, :sound_speed, :mu (mean molecular weight)
:σ_thermal or :sigma_thermal (thermal velocity dispersion)
:t_cool, :l_cool (cooling time and length)
==========================[particles]:==========================
       -all the non derived particle vars-
:cpu, :level, :id, :family, :tag
:x, :y, :z, :vx, :vy, :vz, :mass, :birth, :metal....
              -derived particle vars-
:age (cosmology-aware: physical age from conformal birth time)
:zform, :formation_redshift, :formation_time (stars; cosmological runs only)
:npart  (one per particle; ask for it in an off-axis projection to get a count map)
:metals, :metallicity (the same quantity; either name reads the column the data has)
===========================[gravity]:===========================
       -all the non derived gravity vars-
:cpu, :level, cx, cy, cz, :epot, :ax, :ay, :az
              -derived gravity vars-
:x, :y, :z
:cellsize, :volume
     -gravitational field properties-
:a_magnitude, :a_magnitude_cylinder
:specific_gravitational_energy
:Fg (force magnitude), :Fx, :Fy, :Fz (components)
:gravitational_energy, :total_binding_energy
======================[radiative transfer]:=====================
:xHI, :xHII, :xH2, :xHeII, :xHeIII (ionisation fractions)
:n_HI, :n_HII, :n_H2, :n_e (number densities, in cm⁻³ without a unit)
:Np_total, :rad_energy_density, :rad_temperature
  (also on gas that stores radiation as energy density, e.g. Quokka's :Erad_<n>:
   :rad_energy_density, :photon_energy_density<g>, :reducedflux<g>, :rad_temperature)
:Gamma_HI, :photoionizations, :photoheating_HI
:recomb_rate, :em_recomb, :ionization_balance
:T_rt
===========================[clumps]:===========================
:peak_x or :x, :peak_y or :y, :peak_z or :z
:v, :ekin,...
=====================[gas, particles or gravity]:=======================
:v, :ekin
related to a given center:
---------------------------
:r_cylinder, :r_sphere (radial distances)
:r_cylinder_periodic, :r_sphere_periodic (minimum-image, for a periodic box)
:ϕ (azimuthal angle)
     -squared velocity components (for dispersions)-
:v2, :vx2, :vy2, :vz2 (:km_s and :km2_s2 both give km²/s²)
:vr_cylinder2, :vϕ_cylinder2, :vr_sphere2, :vθ_sphere2, :vϕ_sphere2
     -cylindrical velocity components-
:vr_cylinder, :vϕ_cylinder
     -spherical velocity components-
:vr_sphere, :vθ_sphere, :vϕ_sphere
     -coordinate-dependent Mach numbers-
:mach_r_cylinder, :mach_phi_cylinder
:mach_r_sphere, :mach_theta_sphere, :mach_phi_sphere
     -specific angular momentum-
:h, :hx, :hy, :hz
     -angular momentum-
:l, :lx, :ly, :lz (Cartesian components)
:lr_cylinder, :lϕ_cylinder (cylindrical components)
:lr_sphere, :lθ_sphere, :lϕ_sphere (spherical components)
     -cylindrical acceleration components, gravity-
:ar_cylinder, :aϕ_cylinder
     -spherical acceleration components, gravity-
:ar_sphere, :aθ_sphere, :aϕ_sphere
----------------------------------------------------------------
:cellsize is V^(1/3) — the side of the EQUAL-VOLUME CUBE, comparable to a
Cartesian grid spacing. A published Voronoi "cell radius" is usually the
sphere-equivalent (3V/4pi)^(1/3) = 0.62x this, not the same number.
----------------------------------------------------------------
Velocity-derived quantities are BOX-FRAME unless you pass vcenter=.
center= sets the origin; vcenter= sets the frame — you need both.
  v0 = bulk_velocity(halo)         # or vcenter=:auto
  getvar(halo, :lz; center=c, vcenter=v0)
----------------------------------------------------------------
```

### Get a Single Quantity
In the following example, we calculate the mass for each cell of the hydro data.
- The output is a 1dim array in code units by default (mass1).
- Each element/cell can be scaled to Msol units by the elementwise multiplication with **gas.scale.Msol** (mass2).
- The `getvar` function supports intrinsic scaling to a selected unit (mass3).
- The selected unit does not need a keyword argument if the following order is maintained: dataobject, variable, unit

```julia
mass1 = getvar(gas, :mass) # [code units]
mass2 = getvar(gas, :mass) * gas.scale.Msol # scale the result (1dim array) from code units to solar masses
mass3 = getvar(gas, :mass, unit=:Msol) # unit calculation, provided by a keyword argument [Msol]
mass4 = getvar(gas, :mass, :Msol) # unit calculation provided by an argument [Msol]

# construct a three dimensional array to compare the three created arrays column wise:
mass_overview = [mass1 mass2 mass3 mass4]
```

```
37898393×4 Matrix{Float64}:
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 8.9407e-7   894.07     894.07     894.07
 ⋮
 1.02889e-7  102.889    102.889    102.889
 1.02889e-7  102.889    102.889    102.889
 1.94423e-7  194.423    194.423    194.423
 1.94423e-7  194.423    194.423    194.423
 8.90454e-8   89.0454    89.0454    89.0454
 8.90454e-8   89.0454    89.0454    89.0454
 2.27641e-8   22.7641    22.7641    22.7641
 2.27641e-8   22.7641    22.7641    22.7641
 8.42157e-9    8.42157    8.42157    8.42157
 8.42157e-9    8.42157    8.42157    8.42157
 3.65085e-8   36.5085    36.5085    36.5085
 3.65085e-8   36.5085    36.5085    36.5085
```

Furthermore, we provide a simple function to get the mass of each cell in code units:

```julia
mass_cells = getmass(gas); # [code units]
```

### Available Methods

To see all available methods for the `msum` function, we can use Julia's introspection:

```julia
methods(msum)
```

**Available methods for `msum`:**

```julia
# 2 methods for generic function "msum" from Mera:
 [1] msum(dataobject::ContainMassDataSetType; unit, mask)
     @ src/functions/basic_calc.jl:34
 [2] msum(dataobject::ContainMassDataSetType, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:38
```

### Get Multiple Quantities
Get several quantities with one function call by passing an array containing the selected variables.
`getvar` returns a dictionary containing 1dim arrays for each quantity in code units:

```julia
# array of variables -> Dict of 1-dim arrays, in code units
quantities = getvar(gas, [:mass, :ekin])
```

```
[Mera] Hint: :ekin: velocities are in the BOX frame, because no `vcenter` was given.
             For an object with bulk motion use getvar(...; vcenter=:auto). For a projection, profile or phase
             diagram take the motion out of the data first: data = restframe(data; vcenter=:auto).
             (`center=` sets only the origin.)
             (shown once per session; verbose(false) silences Mera's messages)
```

```
Dict{Any, Any} with 2 entries:
  :mass => [8.9407e-7, 8.9407e-7, 8.9407e-7, 8.9407e-7, 8.9407e-7, 8.9407e-7, 8…
  :ekin => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  2.28274e-7, 2.…
```

The units for each quantity can be passed as an array to the keyword argument "units" (plural, compare with the call for a single quantity above), in the order of the vars argument:

```julia
# units (plural) takes one unit per requested quantity
quantities = getvar(gas, [:mass, :ekin], units=[:Msol, :erg])
```

```
Dict{Any, Any} with 2 entries:
  :mass => [894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894…
  :ekin => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  1.95354e49, 1.…
```

The function can be called without any keywords by preserving the following order: dataobject, variables, units

```julia
quantities = getvar(gas, [:mass, :ekin], [:Msol, :erg])
```

```
Dict{Any, Any} with 2 entries:
  :mass => [894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894…
  :ekin => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  1.95354e49, 1.…
```

The arrays of the single quantities can be accessed from the dictionary:

```julia
# each quantity is one entry of the returned dictionary
quantities[:mass]
```

```
37898393-element Vector{Float64}:
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
 894.0696716308591
   ⋮
 102.88910576564386
 102.88910576564386
 194.42336261293337
 194.42336261293337
  89.04538915743468
  89.04538915743468
  22.764121923068824
  22.764121923068824
   8.421571563820482
   8.421571563820482
  36.50851622718897
  36.50851622718897
```

If all selected variables should be of the same unit use the following arguments: dataobject, array of quantities, unit (no array needed):

```julia
# one unit for every quantity: dataobject, variables, unit
velocities = getvar(gas, [:vx, :vy, :vz], :km_s)
```

```
Dict{Any, Any} with 3 entries:
  :vy => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  -97.5301, -97.53…
  :vz => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  0.0, 0.0, 0.0, 0…
  :vx => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  -24.307, -24.307…
```

### Get Quantities related to a center

Some quantities are related to a given center, e.g. radius in cylindrical coordinates, see the overview :

```julia
getvar()
```

```
Predefined vars that can be calculated for each cell/particle:
----------------------------------------------------------------
=============================[gas]:=============================
       -all the non derived hydro vars-
:cpu, :level, :rho, :cx, :cy, :cz, :vx, :vy, :vz, :p, var6,...
              -derived hydro vars-
:x, :y, :z
:mass, :cellsize, :volume, :freefall_time
:ncell  (one per cell; ask for it in an off-axis projection to get a count map)
:cs, :mach, :machx, :machy, :machz, :jeanslength, :jeansnumber, :jeansmass
:jeanslength_iso, :jeanslength_ad, :jeansnumber_iso, :jeansnumber_ad, :jeansnumber_truelove
:virial_parameter_local
:T, :Temp, :Temperature with p/rho
:etherm (thermal energy of each cell, p·V/(γ-1))
:overdensity, :delta (gas overdensity ρ/ρ̄_b−1; cosmological runs only)
:entropy_specific (specific entropy)
:entropy_index (dimensionless adiabatic constant)
:entropy_density (entropy per unit volume)
:entropy_per_particle (entropy per particle)
:entropy_total (total entropy per cell/particle)
                    -magnetic field-
:bx, :by, :bz (cell-centred components), :b or :bmag (magnitude)
:pmag (magnetic pressure), :e_magnetic, :beta (plasma beta)
:v_alfven
:br_cylinder, :bϕ_cylinder, :b_magnitude_cylinder (components about a center)
:br_sphere, :bθ_sphere, :bϕ_sphere
          -magnetohydrodynamic Mach numbers-
:mach_alfven, :mach_fast, :mach_slow
            -other derived hydro quantities-
:pressure, :sound_speed, :mu (mean molecular weight)
:σ_thermal or :sigma_thermal (thermal velocity dispersion)
:t_cool, :l_cool (cooling time and length)
==========================[particles]:==========================
       -all the non derived particle vars-
:cpu, :level, :id, :family, :tag
:x, :y, :z, :vx, :vy, :vz, :mass, :birth, :metal....
              -derived particle vars-
:age (cosmology-aware: physical age from conformal birth time)
:zform, :formation_redshift, :formation_time (stars; cosmological runs only)
:npart  (one per particle; ask for it in an off-axis projection to get a count map)
:metals, :metallicity (the same quantity; either name reads the column the data has)
===========================[gravity]:===========================
       -all the non derived gravity vars-
:cpu, :level, cx, cy, cz, :epot, :ax, :ay, :az
              -derived gravity vars-
:x, :y, :z
:cellsize, :volume
     -gravitational field properties-
:a_magnitude, :a_magnitude_cylinder
:specific_gravitational_energy
:Fg (force magnitude), :Fx, :Fy, :Fz (components)
:gravitational_energy, :total_binding_energy
======================[radiative transfer]:=====================
:xHI, :xHII, :xH2, :xHeII, :xHeIII (ionisation fractions)
:n_HI, :n_HII, :n_H2, :n_e (number densities, in cm⁻³ without a unit)
:Np_total, :rad_energy_density, :rad_temperature
  (also on gas that stores radiation as energy density, e.g. Quokka's :Erad_<n>:
   :rad_energy_density, :photon_energy_density<g>, :reducedflux<g>, :rad_temperature)
:Gamma_HI, :photoionizations, :photoheating_HI
:recomb_rate, :em_recomb, :ionization_balance
:T_rt
===========================[clumps]:===========================
:peak_x or :x, :peak_y or :y, :peak_z or :z
:v, :ekin,...
=====================[gas, particles or gravity]:=======================
:v, :ekin
related to a given center:
---------------------------
:r_cylinder, :r_sphere (radial distances)
:r_cylinder_periodic, :r_sphere_periodic (minimum-image, for a periodic box)
:ϕ (azimuthal angle)
     -squared velocity components (for dispersions)-
:v2, :vx2, :vy2, :vz2 (:km_s and :km2_s2 both give km²/s²)
:vr_cylinder2, :vϕ_cylinder2, :vr_sphere2, :vθ_sphere2, :vϕ_sphere2
     -cylindrical velocity components-
:vr_cylinder, :vϕ_cylinder
     -spherical velocity components-
:vr_sphere, :vθ_sphere, :vϕ_sphere
     -coordinate-dependent Mach numbers-
:mach_r_cylinder, :mach_phi_cylinder
:mach_r_sphere, :mach_theta_sphere, :mach_phi_sphere
     -specific angular momentum-
:h, :hx, :hy, :hz
     -angular momentum-
:l, :lx, :ly, :lz (Cartesian components)
:lr_cylinder, :lϕ_cylinder (cylindrical components)
:lr_sphere, :lθ_sphere, :lϕ_sphere (spherical components)
     -cylindrical acceleration components, gravity-
:ar_cylinder, :aϕ_cylinder
     -spherical acceleration components, gravity-
:ar_sphere, :aθ_sphere, :aϕ_sphere
----------------------------------------------------------------
:cellsize is V^(1/3) — the side of the EQUAL-VOLUME CUBE, comparable to a
Cartesian grid spacing. A published Voronoi "cell radius" is usually the
sphere-equivalent (3V/4pi)^(1/3) = 0.62x this, not the same number.
----------------------------------------------------------------
Velocity-derived quantities are BOX-FRAME unless you pass vcenter=.
center= sets the origin; vcenter= sets the frame — you need both.
  v0 = bulk_velocity(halo)         # or vcenter=:auto
  getvar(halo, :lz; center=c, vcenter=v0)
----------------------------------------------------------------
```

The unit of the provided center-array (in cartesian coordinates: x,y,z) is given by the keyword argument `center_unit` (default: fractions of the box, 0 to 1).
The function returns the quantities in code units:

```julia
cv = (gas.boxlen / 2.) * gas.scale.kpc # provide the box-center in kpc
# e.g. for :mass the center keyword is ignored
quantities = getvar(gas, [:mass, :r_cylinder], center=[cv, cv, cv], center_unit=:kpc)
```

```
Dict{Any, Any} with 2 entries:
  :r_cylinder => [70.4345, 70.4345, 70.4345, 70.4345, 70.4345, 70.4345, 70.4345…
  :mass       => [8.9407e-7, 8.9407e-7, 8.9407e-7, 8.9407e-7, 8.9407e-7, 8.9407…
```

Here, the function returns the result in the units that are provided. Note: E.g. the quantities :mass and :v (velocity) are not affected by the given center.

```julia
quantities = getvar(gas, [:mass, :r_cylinder, :v], units=[:Msol, :kpc, :km_s], center=[cv, cv, cv], center_unit=:kpc)
```

```
Dict{Any, Any} with 3 entries:
  :r_cylinder => [70.4345, 70.4345, 70.4345, 70.4345, 70.4345, 70.4345, 70.4345…
  :v          => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  100.513,…
  :mass       => [894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.0…
```

Use the short notation for the box center :bc or :boxcenter for all dimensions (x,y,z). In this case the keyword `center_unit` is ignored:

```julia
quantities = getvar(gas, [:mass, :r_cylinder, :v], units=[:Msol, :kpc, :km_s], center=[:boxcenter])
```

```
Dict{Any, Any} with 3 entries:
  :r_cylinder => [70.4345, 70.4345, 70.4345, 70.4345, 70.4345, 70.4345, 70.4345…
  :v          => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  100.513,…
  :mass       => [894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.0…
```

```julia
quantities = getvar(gas, [:mass, :r_cylinder, :v], units=[:Msol, :kpc, :km_s], center=[:bc])
```

```
Dict{Any, Any} with 3 entries:
  :r_cylinder => [70.4345, 70.4345, 70.4345, 70.4345, 70.4345, 70.4345, 70.4345…
  :v          => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  100.513,…
  :mass       => [894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.0…
```

Use the box center notation for individual dimensions, here x,z. The keyword `center_unit` is needed for the y-coordinates:

```julia
quantities = getvar(gas, [:mass, :r_cylinder, :v], units=[:Msol, :kpc, :km_s], center=[:bc, 24., :bc], center_unit=:kpc)
```

```
Dict{Any, Any} with 3 entries:
  :r_cylinder => [55.2012, 55.2012, 55.2012, 55.2012, 55.2012, 55.2012, 55.2012…
  :v          => [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0  …  100.513,…
  :mass       => [894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.07, 894.0…
```

## Create Custom Quantities

**Example1:** Represent the positions of the data as the radius for a disk, centred in the simulation box (cylindrical coordinates):

```julia
boxlen = info.boxlen
cv = boxlen / 2. # box-center
levels = getvar(gas, :level) # get the level of each cell
cellsize = boxlen ./ 2 .^levels # calculate the cellsize for each cell (code units)

# or use the predefined quantity
cellsize = getvar(gas, :cellsize)

# convert the cell-number (related to the levels) into positions (code units), relative to the box center
x = getvar(gas, :cx) .* cellsize .- cv # (code units)
y = getvar(gas, :cy) .* cellsize .- cv # (code units)

# or use the predefined quantity
x = getvar(gas, :x, center=[:bc])
y = getvar(gas, :y, center=[:bc])

# calculate the cylindrical radius and scale from code units to kpc
radius = sqrt.(x.^2 .+ y.^2) .* info.scale.kpc
```

```
37898393-element Vector{Float64}:
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
 70.4344645322994
  ⋮
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
 20.049876962806174
```

### Use the Functions for Tables
see the [Tables API Reference](api/tables.md)

```julia
using Mera.IndexedTables
```

Example: get the mass of each gas cell, `m_i = ρ_i * cell_volume_i = ρ_i * (boxlen / 2^level)^3`:

#### Version 1
Use the `select` function and calculate the mass for each cell:

```julia
boxlen = gas.boxlen
level = select(gas.data, :level ) # get level information from each cell
cellvol = (boxlen ./ 2 .^level).^3 # calculate volume for each cell
mass1 = select(gas.data, :rho) .* cellvol .* info.scale.Msol; # calculate the mass for each cell in Msol units
```

#### Version 2
Use a single time the `select` function to do the calculations from above :

```julia
mass2 = select( gas.data, (:rho, :level)=>p->p.rho * (boxlen / 2^p.level)^3 ) .* info.scale.Msol;
```

#### Version 3
Use the `map` function to do the calculations from above :

```julia
mass3 = map(p->p.rho * (boxlen / 2^p.level)^3, gas.data) .* info.scale.Msol;
```

Comparison of the results:

```julia
[mass1 mass2 mass3]
```

```
37898393×3 Matrix{Float64}:
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
 894.07     894.07     894.07
   ⋮
 102.889    102.889    102.889
 102.889    102.889    102.889
 194.423    194.423    194.423
 194.423    194.423    194.423
  89.0454    89.0454    89.0454
  89.0454    89.0454    89.0454
  22.7641    22.7641    22.7641
  22.7641    22.7641    22.7641
   8.42157    8.42157    8.42157
   8.42157    8.42157    8.42157
  36.5085    36.5085    36.5085
  36.5085    36.5085    36.5085
```

## Statistical Analysis

Statistical analysis provides essential insights into the distribution and characteristics of simulation data. Mera's `wstat` function takes a vector of values, for example from `getvar`, and returns its statistics, with or without weights.

### Key Features

- **Comprehensive Statistics**: Mean, median, standard deviation, skewness, kurtosis, min/max
- **Weighted Analysis**: Mass-weighted, volume-weighted, or custom weighting schemes
- **Multi-Physics Support**: Consistent interface across hydro, particle, and clump data
- **Memory Efficient**: Optimized calculations for large datasets
- **Physical Units**: The results are in the unit of the values you pass

### Statistical Quantities Available

The `wstat` function returns a structured object containing:
- **mean**: Arithmetic or weighted mean
- **median**: 50th percentile value
- **std**: Standard deviation
- **skewness/kurtosis**: Asymmetry and tails of the distribution
- **min/max**: Extreme values

### Quick Reference

```julia
# Unweighted statistics
stats = wstat(getvar(gas, :vx, :km_s))

# Weighted statistics
stats = wstat(getvar(gas, :vx, :km_s), weight=getvar(gas, :mass))

# Access results
println("Mean: ", stats.mean)
println("Std:  ", stats.std)
println("Range: ", stats.min, " to ", stats.max)
```

```julia
info = getinfo(400, "$MERA_EXAMPLES/RAMSES/manu_sim_sf_L14", verbose=false);
gas       = gethydro(info, [:rho, :vx, :vy, :vz], lmax=8, smallr=1e-5, verbose=false);
particles = getparticles(info, [:mass, :vx, :vy, :vz], verbose=false)
clumps    = getclumps(info, verbose=false);
```

```
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:29 (14.22 ms/it)
✓ File processing complete! Combining results...
```

Pass any kind of Array{<:Real,1} (Float, Integer,...) to the `wstat` function to get several unweighted statistical quantities at once:

```julia
stats_gas       = wstat( getvar(gas,       :vx,     :km_s)     )
stats_particles = wstat( getvar(particles, :vx,     :km_s)     )
stats_clumps    = wstat( getvar(clumps,    :rho_av, :Msol_pc3) );
```

The result is an object that contains several fields with the statistical quantities:

```julia
println( typeof(stats_gas) )
println( typeof(stats_particles) )
println( typeof(stats_clumps) )
propertynames(stats_gas)
```

```
Mera.WStatType
Mera.WStatType
Mera.WStatType
```

```
(:mean, :median, :std, :skewness, :kurtosis, :min, :max)
```

```julia
println( "Gas        <vx>_allcells     : ",  stats_gas.mean,       " km/s" )
println( "Particles  <vx>_allparticles : ",  stats_particles.mean, " km/s" )
println( "Clumps <rho_av>_allclumps    : ",  stats_clumps.mean,    " Msol/pc^3" )
```

```
Gas        <vx>_allcells     : -2.931877465071372 km/s
Particles  <vx>_allparticles : -11.594477384589647 km/s
Clumps <rho_av>_allclumps    : 594.7315900915924 Msol/pc^3
```

```julia
println( "Gas        min/max_allcells     : ",  stats_gas.min,      "/", stats_gas.max,       " km/s" )
println( "Particles  min/max_allparticles : ",  stats_particles.min,"/", stats_particles.max, " km/s" )
println( "Clumps     min/max_allclumps    : ",  stats_clumps.min,   "/", stats_clumps.max,    " Msol/pc^3" )
```

```
Gas        min/max_allcells     : -676.5464963488397/894.9181733956399 km/s
Particles  min/max_allparticles : -874.6440509326601/670.7956741234592 km/s
Clumps     min/max_allclumps    : 125.4809686796669/5357.370234867635 Msol/pc^3
```

## Weighted Statistics
Pass any kind of Array{<:Real,1} (Float, Integer,...) for the given variables and one for the weighting with the same length. The weighting goes cell by cell, particle by particle, clump by clump, etc...:

```julia
stats_gas       = wstat( getvar(gas,       :vx,     :km_s), weight=getvar(gas,       :mass  ));
stats_particles = wstat( getvar(particles, :vx,     :km_s), weight=getvar(particles, :mass   ));
stats_clumps    = wstat( getvar(clumps,    :peak_x, :kpc ), weight=getvar(clumps,    :mass_cl))  ;
```

Without the keyword `weight` the following order for the given arrays has to be maintained: values, weight

```julia
stats_gas       = wstat( getvar(gas,       :vx,     :km_s), getvar(gas,       :mass  ));
stats_particles = wstat( getvar(particles, :vx,     :km_s), getvar(particles, :mass   ));
stats_clumps    = wstat( getvar(clumps,    :peak_x, :kpc ), getvar(clumps,    :mass_cl))  ;
```

```julia
propertynames(stats_gas)
```

```
(:mean, :median, :std, :skewness, :kurtosis, :min, :max)
```

```julia
println( "Gas        <vx>_allcells     : ",  stats_gas.mean,       " km/s (mass weighted)" )
println( "Particles  <vx>_allparticles : ",  stats_particles.mean, " km/s (mass weighted)" )
println( "Clumps <peak_x>_allclumps    : ",  stats_clumps.mean,    " kpc  (mass weighted)" )
```

```
Gas        <vx>_allcells     : -1.1999253584798235 km/s (mass weighted)
Particles  <vx>_allparticles : -11.623422700314565 km/s (mass weighted)
Clumps <peak_x>_allclumps    : 23.135765457064576 kpc  (mass weighted)
```

```julia
println( "Gas        min/max_allcells     : ",  stats_gas.min,      "/", stats_gas.max,       " km/s" )
println( "Particles  min/max_allparticles : ",  stats_particles.min,"/", stats_particles.max, " km/s" )
println( "Clumps     min/max_allclumps    : ",  stats_clumps.min,   "/", stats_clumps.max,    " Msol/pc^3" )
```

```
Gas        min/max_allcells     : -676.5464963488397/894.9181733956399 km/s
Particles  min/max_allparticles : -874.6440509326601/670.7956741234592 km/s
Clumps     min/max_allclumps    : 10.29199219000667/38.17382813002474 Msol/pc^3
```

For the average of the gas-density use volume weighting:

```julia
stats_gas = wstat( getvar(gas, :rho, :g_cm3), weight=getvar(gas, :volume) );
```

```julia
println( "Gas  <rho>_allcells : ",  stats_gas.mean,  " g/cm^3 (volume weighted)" )
```

```
Gas  <rho>_allcells : 1.8958545012297404e-26 g/cm^3 (volume weighted)
```

## Helpful Functions

Get the x,y,z positions of every cell relative to a given center:

```julia
x,y,z = getpositions(gas, :kpc, center=[24.,24.,24.], center_unit=:kpc); # returns a Tuple of 3 arrays
```

The box-center can be calculated automatically:

```julia
x,y,z = getpositions(gas, :kpc, center=[:boxcenter]);
```

```julia
[x y z] # preview of the output
```

```
849332×3 Matrix{Float64}:
 -23.625   -23.625    -23.625
 -23.625   -23.625    -22.875
 -23.625   -23.625    -22.125
 -23.625   -23.625    -21.375
 -23.625   -23.625    -20.625
 -23.625   -23.625    -19.875
 -23.625   -23.625    -19.125
 -23.625   -23.625    -18.375
 -23.625   -23.625    -17.625
 -23.625   -23.625    -16.875
 -23.625   -23.625    -16.125
 -23.625   -23.625    -15.375
 -23.625   -23.625    -14.625
   ⋮
  16.0313    3.84375    0.09375
  16.0313    3.84375    0.28125
  16.0313    3.84375    0.46875
  16.0313    3.84375    0.65625
  16.0313    4.03125   -0.65625
  16.0313    4.03125   -0.46875
  16.0313    4.03125   -0.28125
  16.0313    4.03125   -0.09375
  16.0313    4.03125    0.09375
  16.0313    4.03125    0.28125
  16.0313    4.03125    0.46875
  16.0313    4.03125    0.65625
```

Get the extent of the dataset-domain:

```julia
getextent(gas) # returns Tuple of (xmin, xmax), (ymin ,ymax ), (zmin ,zmax )
```

```
((0.0, 48.0), (0.0, 48.0), (0.0, 48.0))
```

Get the extent relative to a given center:

```julia
getextent(gas, center=[:boxcenter])
```

```
((-24.0, 24.0), (-24.0, 24.0), (-24.0, 24.0))
```

Get the simulation time in code units or in a physical unit:

```julia
gettime(info)
```

```
39.9019537349027
```

```julia
gettime(info, :Myr)
```

```
594.9774920106152
```

```julia
gettime(gas, :Myr)
```

```
594.9774920106152
```

## Summary

This tutorial demonstrated Mera's powerful capabilities for basic calculations and statistical analysis across multi-physics simulation data. The unified interface enables seamless analysis of hydro, particle, and clump data with consistent syntax and automatic unit handling.

### Key Takeaways

#### Essential Functions Covered
- **`msum`**: Mass summation with automatic unit conversion
- **`center_of_mass`**: Mass-weighted spatial averaging
- **`bulk_velocity`**: Mass-weighted velocity centroids
- **`wstat`**: Comprehensive statistical analysis with weighting options
- **`getvar`**: Flexible variable extraction with unit conversion
