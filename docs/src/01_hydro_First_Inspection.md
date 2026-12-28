```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 01_hydro_First_Inspection.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# Hydro Data: First Inspection

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `01_hydro_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/01_hydro_First_Inspection.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


This notebook provides a comprehensive introduction to loading and analyzing hydrodynamic simulation data using Mera.jl. You'll learn the fundamentals of working with RAMSES hydro data and AMR (Adaptive Mesh Refinement) structures.

## Learning Objectives

- Load and inspect hydrodynamic simulation data
- Understand AMR (Adaptive Mesh Refinement) grid structures
- Analyze basic properties and statistics of hydro data
- Handle different variable types and unit conversions
- Work with IndexedTables data structures
- Apply memory management best practices

## Quick Reference: Essential Hydro Functions

This section provides a comprehensive reference of key Mera.jl functions for hydro data analysis.

### Data Loading Functions
```julia
# Load simulation metadata with hydro information
info = getinfo(output_number, "path/to/simulation")
info = getinfo(300, "/path/to/sim")                    # Specific output
info = getinfo("/path/to/sim")                         # Output 1, or the only one in the folder

# Load hydro data - basic usage
gas = gethydro(info)                                   # Load all variables, all levels

```

### Data Exploration Functions
```julia
# Analyze data structure and properties
overview_amr = amroverview(gas)                        # AMR grid structure analysis
amroverview(info)                                      # the same from the file headers, before loading
data_overview = dataoverview(gas)                     # Statistical overview of variables
usedmemory(gas)                                        # Memory usage analysis

# Explore object structure
viewfields(gas)                                        # View HydroDataType structure
viewfields(info.descriptor)                           # View descriptor properties
propertynames(gas)                                     # List all available fields
```

### Variable Names
```julia
info.variable_list                                     # The names to use in Mera
info.descriptor.hydro                                  # The names in the descriptor file of the run

# :rho, :vx, :vy, :vz, :p                              # In every run
# :scalar_00, :metallicity, ...                        # Further variables, named by the descriptor file
# :var6, :var7, ...                                    # Further variables without a descriptor file
```

### IndexedTables Operations
```julia
# Work with data tables
using Mera.IndexedTables

# Select specific columns
select(gas.data, (:level, :cx, :cy, :cz, :rho))      # View spatial coordinates + density
select(data_overview, (:level, :mass, :rho_min, :rho_max)) # Statistical summary (table from before)

# Extract column data
column(data_overview, :mass)                          # Extract mass column as array
column(data_overview, :mass) * info.scale.Msol       # Convert to solar masses

# Convert a column (returns a new table, the old one stays as it is)
data_overview = transform(data_overview, :mass => :mass => value->value * info.scale.Msol)
```

### Unit Conversion
```julia
# Access scaling factors
scale = gas.scale                                      # Shortcut to scaling factors
constants = gas.info.constants                        # Physical constants

```

### Memory Management
```julia
# Monitor and optimize memory usage
usedmemory(gas)                                        # Check current memory usage
gas = nothing; GC.gc()                                # Clear variable and garbage collect

```

### Common Analysis Workflow
```julia
# Standard hydro data analysis workflow
info = getinfo(300, "/path/to/simulation")            # Load simulation metadata
gas = gethydro(info)                                  # Load hydro data
usedmemory(gas)                                        # Check memory usage

# Analyze structure and properties
amr_overview = amroverview(gas)                        # AMR grid analysis
data_overview = dataoverview(gas)                     # Variable statistics
viewfields(gas)                                        # Explore data structure

# Convert units and extract specific data
scale = gas.scale                                      # Create scaling shortcut
density_gcm3 = select(gas.data, :rho) * scale.g_cm3   # Physical density
mass_dist = select(data_overview, (:level, :mass))    # Mass distribution by level
```

### Data Quality and Constraints
```julia
# Set physical constraints during loading
gas = gethydro(info, smallr=1e-11)                    # Raise lower densities to this value (code units)
gas = gethydro(info, smallc=1e-9)                     # The same for the thermal pressure

# Check data integrity
data_overview = dataoverview(gas)                     # Look for unrealistic values
select(data_overview, (:rho_min, :rho_max))          # Check density ranges
```

## Getting Started

This tutorial section will walk you through practical examples of hydro data analysis. We'll start with basic setup and progress through increasingly sophisticated analysis techniques.

### Initial Setup and Data Loading

We'll begin by loading simulation data and exploring its properties to understand:

- Basic simulation parameters and hydro configuration
- Available hydrodynamic variables and their organization
- File structure and data layout
- AMR grid properties and refinement levels

### Package Import and Initial Setup

Let's start by importing Mera.jl and loading simulation information for output 300:

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

using Mera
info = getinfo(300, "$MERA_EXAMPLES/RAMSES/mw_L10");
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
[Mera]: 2026-12-27T22:07:12.716
Code: RAMSES
output [300] summary:
mtime: 2023-04-09T05:34:09
ctime: 2025-06-21T18:31:24.020
=======================================================
simulation time: 445.89 [Myr]
boxlen: 48.0 [kpc]
ncpu: 640
ndim: 3
cosmological:  false
-------------------------------------------------------
amr:           true
level(s): 6 - 10 --> cellsize(s): 750.0 [pc] - 46.88 [pc]
-------------------------------------------------------
hydro:         true
hydro-variables:  7  --> (:rho, :vx, :vy, :vz, :p, :scalar_00, :scalar_01)
hydro-descriptor: (:density, :velocity_x, :velocity_y, :velocity_z, :pressure, :scalar_00, :scalar_01)
γ: 1.6667
-------------------------------------------------------
gravity:       true
gravity-variables: (:epot, :ax, :ay, :az)
-------------------------------------------------------
particles:     true
- Nstars:   5.445150e+05
particle-variables: 7  --> (:vx, :vy, :vz, :mass, :family, :tag, :birth)
particle-descriptor: (:position_x, :position_y, :position_z, :velocity_x, :velocity_y, :velocity_z, :mass, :identity, :levelp, :family, :tag, :birth_time)
-------------------------------------------------------
rt:            false
clumps:           false
-------------------------------------------------------
namelist-file: ("&AMR_PARAMS", "&BOUNDARY_PARAMS", "&COOLING_PARAMS", "&FEEDBACK_PARAMS", "&HYDRO_PARAMS", "&INIT_PARAMS", "&OUTPUT_PARAMS", "&POISSON_PARAMS", "&REFINE_PARAMS", "&RUN_PARAMS", "&SF_PARAMS")
-------------------------------------------------------
boundaries:       not periodic (&BOUNDARY_PARAMS closes x, y, z)
timer-file:       true
compilation-file: false
makefile:         true
patchfile:        true
=======================================================
```

### Understanding Hydro Properties

The output above provides a comprehensive overview of the loaded hydro data properties:

- **Hydro files status** - Confirms existence and accessibility of hydro data files
- **Variable count** - Shows the number of predefined and available hydro variables
- **Variable names** - Lists the variable names from the RAMSES descriptor file
- **Adiabatic index** - Displays the thermodynamic properties used in the simulation
- **Data organization** - Reveals how the hydro data is structured and stored

## Variable Names and Descriptors

Mera addresses hydro variables by canonical names, `:rho`, `:vx`, `:vy`, `:vz`, `:p` and the
derived quantities built on them, regardless of what the simulation called them.

`info.descriptor.hydro` shows what the RAMSES descriptor file actually declared, which is
useful for checking that a run wrote the variables you expect and in what order:

```julia
info.descriptor.hydro
```

```
7-element Vector{Symbol}:
 :density
 :velocity_x
 :velocity_y
 :velocity_z
 :pressure
 :scalar_00
 :scalar_01
```

!!! note "The names of further variables"
    Density, velocity and pressure always have the names above. Every further variable keeps the
    name that the descriptor file gives it, here `:scalar_00` and `:scalar_01`. A run without a
    descriptor file has `:var6`, `:var7` and so on instead. `info.variable_list` shows the names
    to use. Changing `info.descriptor.hydro` has no effect.

### Exploring Descriptor Properties

`info.descriptor` keeps what the files say about the variables of all data types:

```julia
viewfields(info.descriptor)
```

```
[Mera]: Descriptor overview
=================================
hversion	= 1
hydro	= [:density, :velocity_x, :velocity_y, :velocity_z, :pressure, :scalar_00, :scalar_01]
htypes	= ["d", "d", "d", "d", "d", "d", "d"]
usehydro	= false
hydrofile	= true
pversion	= 1
particles	= [:position_x, :position_y, :position_z, :velocity_x, :velocity_y, :velocity_z, :mass, :identity, :levelp, :family, :tag, :birth_time]
ptypes	= ["d", "d", "d", "d", "d", "d", "d", "i", "i", "b", "b", "d"]
useparticles	= false
particlesfile	= true
gravity	= [:epot, :ax, :ay, :az]
usegravity	= false
gravityfile	= false
rtversion	= 0
rt	= Dict{Any, Any}()
rtPhotonGroups	= Dict{Any, Any}()
usert	= false
rtfile	= false
clumps	= Symbol[]
useclumps	= false
clumpsfile	= false
sinks	= Symbol[]
usesinks	= false
sinksfile	= false
```

For a simple list of all available descriptor fields:

```julia
propertynames(info.descriptor)
```

```
(:hversion, :hydro, :htypes, :usehydro, :hydrofile, :pversion, :particles, :ptypes, :useparticles, :particlesfile, :gravity, :usegravity, :gravityfile, :rtversion, :rt, :rtPhotonGroups, :usert, :rtfile, :clumps, :useclumps, :clumpsfile, :sinks, :usesinks, :sinksfile)
```

## Loading Hydro Data

Now that we understand our simulation's structure and variable organization, let's load the actual hydrodynamic data. We'll use Mera's powerful data loading capabilities to read both the AMR grid structure and the hydrodynamic variables.

### Data Loading Overview

The `gethydro()` function is the primary tool for loading hydrodynamic data from RAMSES simulations. It provides extensive options for:
- **Variable selection** - Choose specific hydro quantities
- **Spatial filtering** - Focus on regions of interest
- **AMR level control** - Select refinement levels
- **Physical constraints** - Set minimum values (e.g., density floors)

## What AMR means for your analysis

RAMSES does not use one uniform grid. Where the flow demands resolution it splits a cell into
eight, repeatedly, so each cell carries a `level`, and its size is `boxlen / 2^level`. In this
simulation that spans **750 pc at level 6 down to 46.9 pc at level 10**, a factor of 16 in
length and roughly 4000 in volume.

Mera stores only **leaf cells**, the finest cell covering each point, never its parents. The
rows therefore tile the box exactly once, with no double counting, which is why you can sum
masses straight from the table.

!!! warning "Rows are not equal-volume, never take a plain `mean()`"
    Because a level-6 cell occupies ~4000× the volume of a level-10 cell, an unweighted
    average over rows silently weights the coarse, mostly-empty regions as heavily as the
    dense refined ones. `mean(getvar(gas, :rho))` is not the mean density of the box, on
    this snapshot it comes out **6.1× too high**.

    Use a weight that reflects what you are averaging over:

    ```julia
    wstat(getvar(gas, :T, :K), weight=getvar(gas, :mass))     # mass-weighted temperature
    wstat(getvar(gas, :rho, :g_cm3), weight=getvar(gas, :volume))  # volume-weighted density
    ```

    The same applies to projections, which is why `weighting=[:mass]` is the default there.

### Loading Complete Hydro Dataset

Now let's load the AMR and hydro data from all files. This will read:
- **Full simulation box** - All spatial regions
- **All available variables** - All hydro quantities present in the files
- **All AMR levels** - Complete refinement hierarchy
- **Cell positions** - Only leaf cells (actual data cells, not parent cells)

!!! warning "This loads the whole box"
    `gethydro(info)` with no keywords reads every leaf cell at every refinement level. That is
    fine for the tutorial fixture, but a production output can exhaust memory. Cap the level or
    the region and the selection happens *during* the read, so the memory is never allocated:

    ```julia
    gas = gethydro(info, lmax=10)                                  # cap refinement
    gas = gethydro(info, xrange=[-10,10], yrange=[-10,10],
                   zrange=[-2,2], center=[:bc], range_unit=:kpc)   # or a spatial window
    ```

    `usedmemory(gas)` reports what an object costs. See
    [Load by Selection](02_hydro_Load_Selections.md).

```julia
gas = gethydro(info);
```

```
[Mera]: Get hydro data: 2026-12-27T22:07:15.967
Key vars=(:level, :cx, :cy, :cz)
Using var(s)=(1, 2, 3, 4, 5, 6, 7) = (:rho, :vx, :vy, :vz, :p, :scalar_00, :scalar_01)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
📊 Processing Configuration:
   Total CPU files available: 640
   Files to be processed: 640
   Compute threads: 4
   GC threads: 4
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:19 (31.11 ms/it)
✓ File processing complete! Combining results...
✓ Data combination complete!
Final data size: 28320979 cells, 7 variables
Creating Table from 28320979 cells with max 4 threads...
✓ Table created in 2.45 seconds
Memory used for data table :2.321086215786636 GB
-------------------------------------------------------
```

### Memory Usage Analysis

The memory consumption of the loaded data is displayed automatically. For detailed memory analysis of any object, Mera.jl provides the `usedmemory()` function:

```julia
usedmemory(gas);
```

```
Memory used: 2.321 GB
```

## Understanding Data Types

The loaded data object is now of type `HydroDataType`, which is specifically defined for hydro simulation data:

```julia
typeof(gas)
```

```
HydroDataType
```

### Type Hierarchy

`HydroDataType` is part of a type hierarchy. The next cells climb it, one step at a time:

```julia
# HydroPartType: gas and particle data, for functions that take both
supertype( HydroDataType )
```

```
HydroPartType
```

```julia
# ContainMassDataSetType: all data that have a mass, also clumps and sinks
supertype( HydroPartType )
```

```
ContainMassDataSetType
```

```julia
# DataSetType: all data, also gravity and radiation
supertype( ContainMassDataSetType )
```

```
DataSetType
```

![TypeHierarchy](./assets/TypeHierarchy.webp)

## Data Organization and Structure

The hydro data is stored in an **IndexedTables** format, with user-selected variables and parameters organized into accessible fields. Let's explore the structure:

```julia
viewfields(gas)
```

```
data ==> IndexedTables: (:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p, :scalar_00, :scalar_01)
info ==> subfields: (:output, :path, :fnames, :simcode, :mtime, :ctime, :ncpu, :ndim, :levelmin, :levelmax, :boxlen, :time, :aexp, :H0, :omega_m, :omega_l, :omega_k, :omega_b, :unit_l, :unit_d, :unit_m, :unit_v, :unit_t, :gamma, :hydro, :nvarh, :nvarp, :nvarrt, :variable_list, :gravity_variable_list, :particles_variable_list, :rt_variable_list, :clumps_variable_list, :sinks_variable_list, :descriptor, :amr, :gravity, :particles, :rt, :clumps, :sinks, :namelist, :namelist_content, :boundaries, :headerfile, :makefile, :files_content, :timerfile, :compilationfile, :patchfile, :Narraysize, :scale, :grid_info, :part_info, :compilation, :constants)
lmin	= 6
lmax	= 10
boxlen	= 48.0
ranges	= [0.0, 1.0, 0.0, 1.0, 0.0, 1.0]
selected_hydrovars	= [1, 2, 3, 4, 5, 6, 7]
smallr	= 0.0
smallc	= 0.0
scale ==> subfields: (:Mpc, :kpc, :pc, :mpc, :ly, :Au, :km, :m, :cm, :mm, :μm, :Mpc3, :kpc3, :pc3, :mpc3, :ly3, :Au3, :km3, :m3, :cm3, :mm3, :μm3, :Msol_pc3, :Msun_pc3, :g_cm3, :Msol_pc2, :Msun_pc2, :g_cm2, :Gyr, :Myr, :yr, :s, :ms, :Msol, :Msun, :Mearth, :Mjupiter, :g, :km_s, :m_s, :cm_s, :nH, :erg, :g_cms2, :T_mu, :K_mu, :T, :K, :Ba, :g_cm_s2, :p_kB, :K_cm3, :erg_g_K, :keV_cm2, :erg_K, :J_K, :erg_cm3_K, :J_m3_K, :kB_per_particle, :J_s, :g_cm2_s, :kg_m2_s, :Gauss, :muG, :microG, :nG, :Tesla, :eV, :keV, :MeV, :erg_s, :Lsol, :Lsun, :cm_3, :pc_3, :n_e, :erg_g_s, :erg_cm3_s, :erg_cm2_s, :Jy, :mJy, :microJy, :atoms_cm2, :NH_cm2, :cm_s2, :m_s2, :km_s2, :pc_Myr2, :erg_g, :J_kg, :km2_s2, :u_grav, :erg_cell, :dyne, :s_2, :lambda_J, :M_J, :t_ff, :alpha_vir, :delta_rho, :a_mag, :v_esc, :ax, :ay, :az, :epot, :a_magnitude, :escape_speed, :gravitational_redshift, :gravitational_energy_density, :gravitational_binding_energy, :total_binding_energy, :specific_gravitational_energy, :gravitational_work, :jeans_length_gravity, :jeans_mass_gravity, :jeansmass, :freefall_time_gravity, :ekin, :etherm, :virial_parameter_local, :Fg, :poisson_source, :ar_cylinder, :aϕ_cylinder, :ar_sphere, :aθ_sphere, :aϕ_sphere, :r_cylinder, :r_sphere, :ϕ, :dimensionless, :rad, :deg, :kg, :kg_m3, :kg_m2, :m_3, :m2_s, :m2_s2, :Pa, :J, :J_m3, :J_kg_K, :N, :W, :cm2_s, :cm2_s2, :erg_cm3, :s_1, :cm_2_s_1, :m_2_s_1, :cm_3_s_1, :m_3_s_1, :cm_6, :m_6)
```

### Convenient Data Access

For convenience, all fields from the original `InfoType` object are now accessible through:
- **`gas.info`** - All simulation metadata and parameters
- **`gas.scale`** - Scaling relations for converting from code units to physical units

The data object also retains important structural information:
- Minimum and maximum AMR levels of the loaded data
- Box dimensions and coordinate ranges
- Selected spatial regions and filtering parameters
- Number and names of loaded hydro variables

### Setting Physical Constraints

You can set minimum values for the density and the thermal pressure when loading data. This is useful for:
- **Overwriting negative densities** that may arise from numerical errors
- **Setting physical floors** to prevent unphysical values

Both are given in code units, and the loaded object keeps them in the fields `smallr` (density) and
`smallc` (pressure). Example:

```julia
gas = gethydro(info, smallr=1e-11);
```

```
[Mera]: Get hydro data: 2026-12-27T22:07:39.448
Key vars=(:level, :cx, :cy, :cz)
Using var(s)=(1, 2, 3, 4, 5, 6, 7) = (:rho, :vx, :vy, :vz, :p, :scalar_00, :scalar_01)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
📊 Processing Configuration:
   Total CPU files available: 640
   Files to be processed: 640
   Compute threads: 4
   GC threads: 4
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:19 (30.87 ms/it)
✓ File processing complete! Combining results...
✓ Data combination complete!
Final data size: 28320979 cells, 7 variables
Creating Table from 28320979 cells with max 4 threads...
✓ Table created in 2.598 seconds
Memory used for data table :2.321086215786636 GB
-------------------------------------------------------
```

### Quick Field Reference

For a simple list of all available fields in the hydro data object:

```julia
propertynames(gas)
```

```
(:data, :info, :lmin, :lmax, :boxlen, :ranges, :selected_hydrovars, :used_descriptors, :smallr, :smallc, :scale)
```

## Data Analysis and Exploration

Now that we have loaded our hydro data, let's explore its structure and properties in detail. This section demonstrates the key analysis functions available in Mera.jl.

### Analysis Overview

We'll cover two main types of analysis:

- **AMR Structure Analysis** - Understanding the adaptive mesh refinement hierarchy, analyzing refinement level distribution, and examining grid properties and spatial organization

- **Statistical Data Overview** - Computing basic statistical properties of hydro variables, understanding data ranges and distributions, and assessing data quality

### AMR Grid Structure Analysis

The `amroverview()` function provides detailed information about the adaptive mesh refinement structure associated with our hydro data. The analysis includes:

- **Level distribution** - Number of cells at each refinement level

The results are returned as an **IndexedTables** in code units, ready for further analysis:

```julia
overview_amr = amroverview(gas)
```

```
Counting...
```

```
Table with 5 rows, 3 columns:
level  cells     cellsize
─────────────────────────
6      66568     0.75
7      374908    0.375
8      7806793   0.1875
9      12774134  0.09375
10     7298576   0.046875
```

#### Visual overview

`overviewplot` is the visual companion to `amroverview`/`dataoverview`: a one-figure summary computed in
a single pass, cells and mass per AMR level, the mass-weighted density PDF, and the ρ-T phase diagram.
It needs a Makie backend (`using CairoMakie`).

```julia
using CairoMakie
overviewplot(gas)
```

![](01_hydro_First_Inspection_files/01_hydro_First_Inspection_37_1.webp)

#### Before loading: the structure from the file headers

`amroverview` also takes the `info` object. Then it reads no cell, only the headers of the amr files, which list how many grids of each domain every file holds. That takes well under a second even for thousands of files, so call it before a large read to see how many cells each `lmax` would give.

The column `cells` agrees with `amroverview(gas)` above. `cells_upto` is the number of cells that `gethydro(info, lmax=level)` returns, `domains` counts the domains with grids on the level, and `copies` and `emptyblocks` describe what the files hold besides the grids of their own domain.

```julia
ov = amroverview(info);
```

```
AMR structure from the headers of 640 amr files (no cells read)
 level     cellsize          cells     cells_upto   domains         copies  emptyblocks
     6         0.75          66568         262144       618          77999        95.8%
     7        0.375         374908        1631176       640         203757        96.3%
     8       0.1875        7806793        9959076       640         611865        96.5%
     9      0.09375       12774134       21934725       620         918414        96.9%
    10      0.04688        7298576       28320979       426         507856        98.3%
leaf cells in total: 28320979
```

`amrplot` draws it: the cells each `lmax` loads, split by level; the cells every domain owns on every level; and the grids the files hold for their own domain and as copies of other domains, with the share of empty blocks that the readers jump over.

```julia
amrplot(ov, unit=:pc)
```

![](01_hydro_First_Inspection_files/01_hydro_First_Inspection_41_1.webp)

### Statistical Data Analysis

The `dataoverview()` function computes comprehensive statistics for all hydro variables in our dataset. This analysis provides:

- **Variable ranges** - Minimum and maximum values for each quantity

The calculated information is stored in code units and can be accessed for further analysis:

```julia
data_overview = dataoverview(gas)
```

```
Calculating...
 100%|███████████████████████████████████████████████████| Time: 0:00:01
```

```
Table with 5 rows, 16 columns:
Columns:
#   colname        type
───────────────────────
1   level          Any
2   mass           Any
3   rho_min        Any
4   rho_max        Any
5   vx_min         Any
6   vx_max         Any
7   vy_min         Any
8   vy_max         Any
9   vz_min         Any
10  vz_max         Any
11  p_min          Any
12  p_max          Any
13  scalar_00_min  Any
14  scalar_00_max  Any
15  scalar_01_min  Any
16  scalar_01_max  Any
```

### Working with IndexedTables

When dealing with tables containing many columns, only a summary view is typically displayed. To access specific columns, use the `select()` function.

**Important Notes:**
- Column names are specified as quoted Symbols (`:column_name`)
- For more details, see the [Julia documentation on Symbols](https://docs.julialang.org/en/v1/manual/metaprogramming/#Symbols-1)
- The `select()` function maintains data order and relationships

Let's select specific columns to examine level-wise mass and density statistics:

```julia
using Mera.IndexedTables # to import the IndexedTables package, which is a dependency of Mera
```

```julia
select(data_overview, (:level,:mass, :rho_min, :rho_max ) )
```

```
Table with 5 rows, 4 columns:
level  mass         rho_min     rho_max
───────────────────────────────────────────
6      0.000698165  2.61776e-9  1.16831e-7
7      0.00126374   1.15139e-8  2.21103e-7
8      0.0201245    2.44071e-8  0.000222309
9      0.204407     1.2142e-7   0.0141484
10     6.83618      4.49036e-7  3.32984
```

### Unit Conversion Example

Extract mass data from a specific column and convert it to solar masses. The `column()` function retrieves data from a specific table column, maintaining the order consistent with the table structure:

```julia
column(data_overview, :mass) * info.scale.Msol
```

```
5-element Vector{Float64}:
 697971.5415380469
      1.2633877595077453e6
      2.01189316548175e7
      2.0435047070331135e8
      6.834288803451587e9
```

### Converting a Column of the Table

Alternatively, convert the column with the `transform()` function. It returns a new table with the `:mass` column in solar mass units; the old table stays as it is. Here the new table takes the name of the old one:

```julia
data_overview = transform(data_overview, :mass => :mass => value->value * info.scale.Msol);
```

```julia
select(data_overview, (:level, :mass, :rho_min, :rho_max ) )
```

```
Table with 5 rows, 4 columns:
level  mass       rho_min     rho_max
─────────────────────────────────────────
6      6.97972e5  2.61776e-9  1.16831e-7
7      1.26339e6  1.15139e-8  2.21103e-7
8      2.01189e7  2.44071e-8  0.000222309
9      2.0435e8   1.2142e-7   0.0141484
10     6.83429e9  4.49036e-7  3.32984
```

## Data Structure Deep Dive

Now let's examine the detailed structure of our hydro data. Understanding this organization is crucial for effective data manipulation and analysis.

### IndexedTables Storage Format

The data is stored in `gas.data` as an **IndexedTables** table (in code units), which provides several key advantages:

- **Row-based organization**: Each row represents a single cell in the simulation
- **Column-based access**: Each column represents a specific physical property
- **Efficient operations**: Built-in support for filtering, mapping, and aggregation
- **Memory efficiency**: Optimized storage and access patterns
- **Functional interface**: Clean, composable operations for data manipulation

For comprehensive information on working with this data structure:
- Mera.jl documentation and tutorials
- [JuliaDB API Reference](https://juliadb.juliadata.org/latest/)
- IndexedTables.jl documentation

### Understanding the Data Layout

The table structure reflects the AMR grid organization:

**Spatial Coordinates**
- **Integer cell positions** (cx, cy, cz) form a uniform 3D array within each refinement level
- **Level-specific ranges**: Each refinement level has its own coordinate system
  - Level 8: coordinates range from 1-256
  - Level 14: coordinates range from 1-16384
- **Sparse occupancy**: Not all coordinate positions exist due to adaptive refinement

**Critical Data Integrity Notes**
- **Coordinate preservation**: The integers cx, cy, cz are essential for grid reconstruction
- **Do not modify**: These coordinates maintain the AMR spatial relationships
- **Unique identifiers**: Each (level, cx, cy, cz) combination uniquely identifies a cell

Let's examine the complete data table:

```julia
gas.data
```

```
Table with 28320979 rows, 11 columns:
Columns:
#   colname    type
──────────────────────
1   level      Int64
2   cx         Int64
3   cy         Int64
4   cz         Int64
5   rho        Float64
6   vx         Float64
7   vy         Float64
8   vz         Float64
9   p          Float64
10  scalar_00  Float64
11  scalar_01  Float64
```

### Focused Data Examination

For a more detailed view of specific columns, we can select key fields to understand the data organization better:

```julia
select(gas.data, (:level,:cx, :cy, :cz, :rho) )
```

```
Table with 28320979 rows, 5 columns:
level  cx   cy   cz   rho
─────────────────────────────────
6      1    1    1    3.18647e-9
6      1    1    2    3.58591e-9
6      1    1    3    3.906e-9
6      1    1    4    4.27441e-9
6      1    1    5    4.61042e-9
6      1    1    6    4.83977e-9
6      1    1    7    4.974e-9
6      1    1    8    5.08112e-9
6      1    1    9    5.20596e-9
6      1    1    10   5.38372e-9
6      1    1    11   5.67209e-9
6      1    1    12   6.14423e-9
⋮
10     814  493  514  0.000321702
10     814  494  509  1.42963e-6
10     814  494  510  1.4351e-6
10     814  494  511  0.00029515
10     814  494  512  0.000395273
10     814  494  513  0.000321133
10     814  494  514  0.000319678
10     814  495  511  0.00024646
10     814  495  512  0.000269009
10     814  496  511  0.000235329
10     814  496  512  0.000242422
```

## Summary and Next Steps

### What You've Learned

In this tutorial, you've mastered the fundamentals of working with hydrodynamic data in Mera.jl:

1. **Data Loading**: How to load hydro data using `gethydro()` with various options
2. **Structure Understanding**: The organization of AMR grids and IndexedTables
3. **Variable Management**: Working with predefined and custom variable names
4. **Data Analysis**: Using `amroverview()` and `dataoverview()` for comprehensive analysis
5. **Unit Handling**: Converting between code units and physical units
6. **Memory Management**: Monitoring and optimizing memory usage
7. **Data Manipulation**: Using IndexedTables operations for efficient data processing

### Key Takeaways

- Hydro data is stored in IndexedTables format for efficient access and manipulation
- AMR coordinates (level, cx, cy, cz) are critical for spatial relationships
- Always be conscious of units - raw data is in code units
- Memory management is crucial for large datasets
- Mera.jl provides powerful tools for statistical analysis and data exploration

### Continue Your Learning

Now that you understand hydro data fundamentals, you can explore:

- **Advanced hydro analysis**: Spatial filtering, custom calculations, and derived quantities
- **Data visualization**: Creating plots and visualizations of your hydro data
- **Multi-physics analysis**: Combining hydro data with gravity and particle data
- **Time series analysis**: Working with multiple simulation outputs
- **Performance optimization**: Advanced techniques for large-scale data processing

---

**The same steps on the other data types:** [Gravity](01_gravity_First_Inspection.md) · [Particles](01_particles_First_Inspection.md) · [Clumps](01_clumps_First_Inspection.md) · [Sinks](01_sinks_First_Inspection.md) · [RT](01_rt_First_Inspection.md)
