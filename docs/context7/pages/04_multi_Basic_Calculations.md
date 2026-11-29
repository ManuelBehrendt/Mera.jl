
# 4. Multi-Physics Basic Calculations and Statistical Analysis

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `04_multi_Basic_Calculations.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/04_multi_Basic_Calculations.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

This comprehensive tutorial demonstrates essential computational methods for analyzing multi-physics simulation data using MERA.jl. Learn to calculate fundamental quantities, statistical measures, and derived properties across hydro, particle, and clump datasets with proper unit handling and weighting schemes.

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

### MERA Data Type Hierarchy

MERA organizes simulation data through a sophisticated type system that enables unified computational methods across different physics components:

**Core Data Types:**
- `ContainMassDataSetType` - Abstract supertype for mass-containing datasets
- `HydroDataType` - Hydrodynamic data with fluid properties (density, velocity, pressure)
- `PartDataType` - Particle data with discrete mass elements and positions
- `ClumpDataType` - Clump catalog data
- `HydroPartType` - Combined hydro-particle data for mixed-physics analysis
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
- `average_mweighted(data, var, unit)` - General mass-weighted averaging

**Statistical Analysis Functions:**
- `wstat(values, weights)` - Comprehensive weighted statistical analysis
- `getvar(data, vars, units)` - Variable extraction with unit conversion
- `getpositions(data, unit, center)` - Position extraction with coordinate transformation
- `getextent(data, unit, center)` - Domain boundary calculation

### Unit System Architecture

**Code Units (Default):**
- Internal simulation units optimized for numerical precision
- Dimensionless or normalized to characteristic scales
- Direct output from computational algorithms

**Physical Units (Converted):**
- Standard astronomical units (Msol, kpc, Myr, km/s, etc.)
- Automatic scaling using `info.scale` conversion factors
- User-specified through function parameters

**Conversion Hierarchy:**
```julia
# Manual scaling (explicit)
result_physical = result_code * info.scale.unit

# Automatic scaling (recommended)
result_physical = function(data, :unit)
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
msum([gas, particles], :Msol)       # Combined mass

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
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/Volumes/FASTStorage/Simulations/Mera-Tests");

using Mera
info = getinfo(400, "$MERA_EXAMPLES/RAMSES/manu_sim_sf_L14");
gas       = gethydro(info, [:rho, :vx, :vy, :vz], lmax=8);
particles = getparticles(info, [:mass, :vx, :vy, :vz])
clumps    = getclumps(info);
```

### Unit Conversion System

MERA provides comprehensive unit conversion capabilities through the `info.scale` object, which contains conversion factors between code units and physical units. Understanding this system is crucial for accurate scientific analysis.

**Core Conversion Principles:**
- **Code units** - Internal simulation units optimized for numerical stability
- **Physical units** - Standard astronomical units for scientific interpretation
- **Automatic scaling** - Functions handle conversions internally when units are specified
- **Consistent framework** - Same unit system across all data types and functions

Many functions can provide results in selected units through automatic internal scaling:

```julia
viewfields(info.scale)
```

## Total Mass Calculations

Mass calculations form the foundation of astrophysical analysis, providing essential information about the distribution of matter across different simulation components. MERA's `msum()` function offers sophisticated mass calculation capabilities with automatic unit conversion and support for multi-physics datasets.

### Key Features:
- **Universal data type support** - Works with hydro, particle, and clump data
- **Automatic unit conversion** - Built-in scaling to physical units
- **Multi-dataset combinations** - Joint mass calculations across data types
- **Precision handling** - Optimized algorithms for numerical accuracy

### Physical Basis:
- **Hydrodynamic mass** - Derived from density and cell volume (ρ × V)
- **Particle mass** - Direct summation of discrete particle masses
- **Clump mass** - Hierarchical structure mass accounting

### Basic Mass Calculation

The `msum()` function calculates the total mass of data assigned to any MERA object. For hydrodynamic data, mass is derived from density and cell-size (level) of all elements, while particle data uses direct mass summation.

**Manual Unit Conversion:**
The traditional approach requires manual scaling using `info.scale.Msol` (or equivalent):

```julia
println( "Gas Mtot:       ", msum(gas)       * info.scale.Msol, " Msol" )
println( "Particles Mtot: ", msum(particles) * info.scale.Msol, " Msol" )
println( "Clumps Mtot:    ", msum(clumps)    * info.scale.Msol, " Msol" )
```

### Automatic Unit Conversion

**Recommended Approach:**
The modern approach uses built-in unit conversion by providing a unit argument directly to the function:

```julia
println( "Gas Mtot:       ", msum(gas, :Msol)       , " Msol" )
println( "Particles Mtot: ", msum(particles, :Msol) , " Msol" )
println( "Clumps Mtot:    ", msum(clumps, :Msol)    , " Msol" )
```

The following methods are defined on the function `msum`:

```julia
methods(msum)
```

**Available methods for `msum`:**

```julia
# 2 methods for generic function "msum" from Mera:
 [1] msum(dataobject::ContainMassDataSetType, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:63
 [2] msum(dataobject::ContainMassDataSetType; unit, mask)
     @ src/functions/basic_calc.jl:67
```

## Center-Of-Mass
The function `center_of_mass` or `com` calculates the center-of-mass of the data that is assigned to the provided object.

```julia
println( "Gas COM:       ", center_of_mass(gas)       .* info.scale.kpc, " kpc" )
println( "Particles COM: ", center_of_mass(particles) .* info.scale.kpc, " kpc" )
println( "Clumps COM:    ", center_of_mass(clumps)    .* info.scale.kpc, " kpc" );
```

The units for the results can be calculated by the function itself by providing a unit-argument:

```julia
println( "Gas COM:       ", center_of_mass(gas, :kpc)       , " kpc" )
println( "Particles COM: ", center_of_mass(particles, :kpc) , " kpc" )
println( "Clumps COM:    ", center_of_mass(clumps, :kpc)    , " kpc" );
```

A shorter name for the function `center_of_mass` is defined as `com` :

```julia
println( "Gas COM:       ", com(gas, :kpc)       , " kpc" )
println( "Particles COM: ", com(particles, :kpc) , " kpc" )
println( "Clumps COM:    ", com(clumps, :kpc)    , " kpc" );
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

Calculate the joint centre-of-mass from the hydro and particle data. Provide the hydro and particle data with an array (independent order):

```julia
println( "Joint COM (Gas + Particles): ", center_of_mass([gas,particles], :kpc) , " kpc" )
println( "Joint COM (Particles + Gas): ", center_of_mass([particles,gas], :kpc) , " kpc" )
```

Use the shorter name `com` that is defined as the function `center_of_mass` :

```julia
println( "Joint COM (Gas + Particles): ", com([gas,particles], :kpc) , " kpc" )
println( "Joint COM (Particles + Gas): ", com([particles,gas], :kpc) , " kpc" )
```

```julia
methods(center_of_mass)
```

**Available methods for `center_of_mass`:**

```julia
# 4 methods for generic function "center_of_mass" from Mera:
 [1] center_of_mass(dataobject::Vector{HydroPartType}, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:242
 [2] center_of_mass(dataobject::Vector{HydroPartType}; unit, mask)
     @ src/functions/basic_calc.jl:246
 [3] center_of_mass(dataobject::ContainMassDataSetType, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:124
 [4] center_of_mass(dataobject::ContainMassDataSetType; unit, mask)
     @ src/functions/basic_calc.jl:128
```

```julia
methods(com)
```

**Available methods for `com`:**

```julia
# 4 methods for generic function "com" from Mera:
 [1] com(dataobject::Vector{HydroPartType}, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:274
 [2] com(dataobject::Vector{HydroPartType}; unit, mask)
     @ src/functions/basic_calc.jl:278
 [3] com(dataobject::ContainMassDataSetType, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:157
 [4] com(dataobject::ContainMassDataSetType; unit, mask)
     @ src/functions/basic_calc.jl:161
```

## Bulk Velocity

The function `bulk_velocity` or `average_velocity` calculates the average velocity (with and without mass-weight) of the data that is assigned to the provided object. It can also be used for the clump data if it has velocity components: vx, vy, vz. The default is with mass-weighting:

```julia
println( "Gas:       ", bulk_velocity(gas, :km_s)       , " km/s" )
println( "Particles: ", bulk_velocity(particles, :km_s) , " km/s" )
```

```julia
println( "Gas:       ", average_velocity(gas, :km_s)       , " km/s" )
println( "Particles: ", average_velocity(particles, :km_s) , " km/s" )
```

Without mass-weighting:
- gas: volume or :no weighting
- particles: no weighting

```julia
println( "Gas:       ", bulk_velocity(gas, :km_s, weighting=:volume)       , " km/s" )
println( "Particles: ", bulk_velocity(particles, :km_s, weighting=:no) , " km/s" )
```

```julia
println( "Gas:       ", average_velocity(gas, :km_s, weighting=:volume)       , " km/s" )
println( "Particles: ", average_velocity(particles, :km_s, weighting=:no) , " km/s" )
```

```julia
methods(bulk_velocity)
```

**Available methods for `bulk_velocity`:**

```julia
# 2 methods for generic function "bulk_velocity" from Mera:
 [1] bulk_velocity(dataobject::ContainMassDataSetType, unit::Symbol; weighting, mask)
     @ src/functions/basic_calc.jl:420
 [2] bulk_velocity(dataobject::ContainMassDataSetType; unit, weighting, mask)
     @ src/functions/basic_calc.jl:425
```

```julia
methods(average_velocity)
```

**Available methods for `average_velocity`:**

```julia
# 2 methods for generic function "average_velocity" from Mera:
 [1] average_velocity(dataobject::ContainMassDataSetType, unit::Symbol; weighting, mask)
     @ src/functions/basic_calc.jl:452
 [2] average_velocity(dataobject::ContainMassDataSetType; unit, weighting, mask)
     @ src/functions/basic_calc.jl:456
```

## Mass Weighted Average
The functions `center_of_mass` and `bulk_velocity` use the function `average_mweighted` (average_mass-weighted) in the backend which can be feeded with any kind of variable that is pre-defined for the `getvar()` function or exists in the datatable. See the defined method and at getvar() below:

```julia
methods( average_mweighted )
```

**Available methods for `average_mweighted`:**

```julia
# 1 method for generic function "average_mweighted" from Mera:
 [1] average_mweighted(dataobject::ContainMassDataSetType, var::Symbol; mask)
     @ src/functions/basic_calc.jl:316
```

<a id="Statistics"></a>

## Get Predefined Quantities
Here, we only show the examples with the hydro-data:

```julia
info = getinfo(1, "$MERA_EXAMPLES/RAMSES/manu_stable_2019", verbose=false);
gas = gethydro(info, [:rho, :vx, :vy, :vz], verbose=false);
```

Use `getvar` to extract variables or derive predefined quantities from the database, dependent on the data type.
See the possible variables:

```julia
getvar()
```

### Get a Single Quantity
In the following example, we calculate the mass for each cell of the hydro data.
- The output is a 1dim array in code units by default (mass1).
- Each element/cell can be scaled to Msol units by the elementwise multiplikation **gas.scale.Msol** (mass2).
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
 [1] msum(dataobject::ContainMassDataSetType, unit::Symbol; mask)
     @ src/functions/basic_calc.jl:63
 [2] msum(dataobject::ContainMassDataSetType; unit, mask)
     @ src/functions/basic_calc.jl:67
```

### Get Multiple Quantities
Get several quantities with one function call by passing an array containing the selected variables.
`getvar` returns a dictionary containing 1dim arrays for each quantity in code units:

```julia
# array of variables -> Dict of 1-dim arrays, in code units
quantities = getvar(gas, [:mass, :ekin])
```

The units for each quantity can by passed as an array to the keyword argument "units" (plural, compare with single quantitiy call above) by preserving the order of the vars argument:

```julia
# units (plural) takes one unit per requested quantity
quantities = getvar(gas, [:mass, :ekin], units=[:Msol, :erg])
```

The function can be called without any keywords by preserving the following order: dataobject, variables, units

```julia
quantities = getvar(gas, [:mass, :ekin], [:Msol, :erg])
```

The arrays of the single quantities can be accessed from the dictionary:

```julia
# each quantity is one entry of the returned dictionary
quantities[:mass]
```

If all selected variables should be of the same unit use the following arguments: dataobject, array of quantities, unit (no array needed):

```julia
# one unit for every quantity: dataobject, variables, unit
velocities = getvar(gas, [:vx, :vy, :vz], :km_s)
```

### Get Quantities related to a center

Some quantities are related to a given center, e.g. radius in cylindrical coordinates, see the overview :

```julia
getvar()
```

The unit of the provided center-array (in cartesian coordinates: x,y.z) is given by the keyword argument `center_unit` (default: code units).
The function returns the quantitites in code units:

```julia
cv = (gas.boxlen / 2.) * gas.scale.kpc # provide the box-center in kpc
# e.g. for :mass the center keyword is ignored
quantities = getvar(gas, [:mass, :r_cylinder], center=[cv, cv, cv], center_unit=:kpc)
```

Here, the function returns the result in the units that are provided. Note: E.g. the quantities :mass and :v (velocity) are not affected by the given center.

```julia
quantities = getvar(gas, [:mass, :r_cylinder, :v], units=[:Msol, :kpc, :km_s], center=[cv, cv, cv], center_unit=:kpc)
```

Use the short notation for the box center :bc or :boxcenter for all dimensions (x,y,z). In this case the keyword `center_unit` is ignored:

```julia
quantities = getvar(gas, [:mass, :r_cylinder, :v], units=[:Msol, :kpc, :km_s], center=[:boxcenter])
```

```julia
quantities = getvar(gas, [:mass, :r_cylinder, :v], units=[:Msol, :kpc, :km_s], center=[:bc])
```

Use the box center notation for individual dimensions, here x,z. The keyword `center_unit` is needed for the y-coordinates:

```julia
quantities = getvar(gas, [:mass, :r_cylinder, :v], units=[:Msol, :kpc, :km_s], center=[:bc, 24., :bc], center_unit=:kpc)
```

## Create Costum Quantities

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

### Use IndexedTables Functions
see <https://juliadb.juliadata.org/stable/>

```julia
using Mera.IndexedTables
```

Example: Get the mass for each gas cell:
m_i  = ρ_i * cell_volume_i = ρ_i * (boxlen / 2^level)^3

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

## Statistical Analysis

Statistical analysis provides essential insights into the distribution and characteristics of simulation data. MERA's `wstat` function offers comprehensive statistical calculations with support for both unweighted and mass-weighted analysis across all data types.

### Key Features

- **Comprehensive Statistics**: Mean, median, standard deviation, min/max, quartiles, and more
- **Weighted Analysis**: Mass-weighted, volume-weighted, or custom weighting schemes
- **Multi-Physics Support**: Consistent interface across hydro, particle, and clump data
- **Memory Efficient**: Optimized calculations for large datasets
- **Physical Units**: Automatic unit conversion for all statistical quantities

### Statistical Quantities Available

The `wstat` function returns a structured object containing:
- **mean**: Arithmetic or weighted mean
- **median**: 50th percentile value
- **std**: Standard deviation
- **min/max**: Extreme values
- **q25/q75**: 25th and 75th percentiles
- **count**: Number of data points

### Quick Reference

```julia
# Unweighted statistics
stats = wstat(getvar(data, :variable, :unit))

# Weighted statistics
stats = wstat(getvar(data, :variable, :unit), weight=getvar(data, :mass))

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

```julia
println( "Gas        <vx>_allcells     : ",  stats_gas.mean,       " km/s" )
println( "Particles  <vx>_allparticles : ",  stats_particles.mean, " km/s" )
println( "Clumps <rho_av>_allclumps    : ",  stats_clumps.mean,    " Msol/pc^3" )
```

```julia
println( "Gas        min/max_allcells     : ",  stats_gas.min,      "/", stats_gas.max,       " km/s" )
println( "Particles  min/max_allparticles : ",  stats_particles.min,"/", stats_particles.max, " km/s" )
println( "Clumps     min/max_allclumps    : ",  stats_clumps.min,   "/", stats_clumps.max,    " Msol/pc^3" )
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

```julia
println( "Gas        <vx>_allcells     : ",  stats_gas.mean,       " km/s (mass weighted)" )
println( "Particles  <vx>_allparticles : ",  stats_particles.mean, " km/s (mass weighted)" )
println( "Clumps <peak_x>_allclumps    : ",  stats_clumps.mean,    " kpc  (mass weighted)" )
```

```julia
println( "Gas        min/max_allcells     : ",  stats_gas.min,      "/", stats_gas.max,       " km/s" )
println( "Particles  min/max_allparticles : ",  stats_particles.min,"/", stats_particles.max, " km/s" )
println( "Clumps     min/max_allclumps    : ",  stats_clumps.min,   "/", stats_clumps.max,    " Msol/pc^3" )
```

For the average of the gas-density use volume weighting:

```julia
stats_gas = wstat( getvar(gas, :rho, :g_cm3), weight=getvar(gas, :volume) );
```

```julia
println( "Gas  <rho>_allcells : ",  stats_gas.mean,  " g/cm^3 (volume weighted)" )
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

Get the extent of the dataset-domain:

```julia
getextent(gas) # returns Tuple of (xmin, xmax), (ymin ,ymax ), (zmin ,zmax )
```

Get the extent relative to a given center:

```julia
getextent(gas, center=[:boxcenter])
```

Get simulation time in code unit oder physical unit

```julia
gettime(info)
```

```julia
gettime(info, :Myr)
```

```julia
gettime(gas, :Myr)
```

## Summary

This tutorial demonstrated MERA's powerful capabilities for basic calculations and statistical analysis across multi-physics simulation data. The unified interface enables seamless analysis of hydro, particle, and clump data with consistent syntax and automatic unit handling.

### Key Takeaways

#### Essential Functions Covered
- **`msum`**: Mass summation with automatic unit conversion
- **`center_of_mass`**: Mass-weighted spatial averaging
- **`bulk_velocity`**: Mass-weighted velocity centroids
- **`wstat`**: Comprehensive statistical analysis with weighting options
- **`getvar`**: Flexible variable extraction with unit conversion


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/04_multi_Basic_Calculations
