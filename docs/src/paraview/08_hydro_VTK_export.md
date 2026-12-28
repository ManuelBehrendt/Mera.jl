```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 08_hydro_VTK_export.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# Hydro: Export Selected Variables to VTK

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `08_hydro_VTK_export.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/paraview/08_hydro_VTK_export.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


Export hydrodynamical simulation data to VTK format for advanced 3D visualization in ParaView. This tutorial demonstrates how to convert MERA hydro data into VTK files with customizable resolution, variable selection, and coordinate systems.

## Quick Reference

### Essential Functions
```julia
# Basic scalar export
export_vtk(data, "output_prefix",
           scalars=[:rho, :T], scalars_unit=[:nH, :K])

# Scalar export with logarithmic scaling
export_vtk(data, "output_prefix",
           scalars=[:rho], scalars_unit=[:nH],
           scalars_log10=true)

# Vector export
export_vtk(data, "output_prefix",
           vector=[:vx, :vy, :vz], vector_unit=:km_s,
           vector_name="velocity")

# Combined scalar and vector export
export_vtk(data, "output_prefix",
           scalars=[:rho], scalars_unit=[:nH], scalars_log10=true,
           vector=[:vx, :vy, :vz], vector_unit=:km_s, vector_name="velocity")

# Resolution and cell limit control
export_vtk(data, "output_prefix",
           scalars=[:rho], scalars_unit=[:nH],
           lmax=9,                    # Maximum AMR level
           max_cells=100_000,         # Cell count limit
           positions_unit=:kpc)       # Coordinate units
```

### Key Parameters
- **`scalars`** - Array of scalar field symbols: `[:rho, :T, :p]`
- **`scalars_unit`** - Corresponding units: `[:nH, :K, :Pa]`
- **`scalars_log10`** - Apply log₁₀ transformation: `true/false`
- **`vector`** - Vector components: `[:vx, :vy, :vz]`
- **`vector_unit`** - Vector units: `:km_s, :m_s, :cm_s`
- **`vector_name`** - ParaView vector name: `"velocity", "magnetic_field"`
- **`lmax`** - Maximum AMR level for export
- **`max_cells`** - Limit for the number of averaged cells at `lmax`; above it, those that cover the most fine cells stay
- **`positions_unit`** - Coordinate system units: `:kpc, :pc, :Au`

### File Output Types
- **`.vtu`** - Single-level unstructured grid (one file per AMR level)
- **`.vtm`** - Multi-block dataset (combines all levels, ParaView master file)
- **Separate files** - Scalars and vectors exported to different file sets

### Common Scalar Variables
- **`:rho`** - Gas density (use with `:nH` for number density)
- **`:T`** - Temperature (use with `:K` for Kelvin)
- **`:p`** - Gas pressure (use with `:Pa` or `:Ba`)
- **`:cs`** - Sound speed
- **`:metallicity`** - Metal abundance

### ParaView Workflow
1. **Load Data**: Open `.vtm` files in ParaView for multi-level datasets
2. **Volume Rendering**: Apply volume rendering for 3D density visualization
3. **Vector Visualization**: Use 3D Glyphs or Streamlines for velocity fields
4. **Color Mapping**: Choose scientific colormaps and adjust value ranges
5. **Save State**: Preserve visualization settings for reproducibility

## Simulation Overview & Load Hydro Data

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

using Mera
# use compressed Mera file
path = "$MERA_EXAMPLES/RAMSES/AV5CDhr/";
info = infodata(600, path)
gas = loaddata(600, path, :hydro); # load full box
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
[Mera]: 2026-12-28T01:17:29.767
Use datatype: hydro
Code: RAMSES
output [600] summary:
mtime: 2024-09-08T15:29:04
ctime: 2024-09-10T11:23:16.230
=======================================================
simulation time: 891.71 [Myr]
boxlen: 48.0 [kpc]
ncpu: 5120
ndim: 3
cosmological:  false
-------------------------------------------------------
amr:           true
level(s): 6 - 13 --> cellsize(s): 750.0 [pc] - 5.86 [pc]
-------------------------------------------------------
hydro:         true
hydro-variables:  7  --> (:rho, :vx, :vy, :vz, :p, :var6, :var7)
hydro-descriptor: (:density, :velocity_x, :velocity_y, :velocity_z, :pressure, :scalar_00, :scalar_01)
γ: 1.6667
-------------------------------------------------------
gravity:       true
gravity-variables: (:epot, :ax, :ay, :az)
-------------------------------------------------------
particles:     true
- Nstars:   1.353087e+06
particle-variables: 7  --> (:vx, :vy, :vz, :mass, :family, :tag, :birth)
particle-descriptor: (:position_x, :position_y, :position_z, :velocity_x, :velocity_y, :velocity_z, :mass, :identity, :levelp, :family, :tag, :birth_time)
-------------------------------------------------------
rt:            false
clumps:           false
-------------------------------------------------------
namelist-file: ("&AMR_PARAMS", "&BOUNDARY_PARAMS", "&COOLING_PARAMS", "&FEEDBACK_PARAMS", "&HYDRO_PARAMS", "&INIT_PARAMS", "&OUTPUT_PARAMS", "&POISSON_PARAMS", "&REFINE_PARAMS", "&RUN_PARAMS", "&SF_PARAMS")
-------------------------------------------------------
boundaries:       unknown (no namelist; not recorded in info_*.txt)
timer-file:       true
compilation-file: true
makefile:         true
patchfile:        true
=======================================================
[Mera]: 2026-12-28T01:17:35.603
Open Mera-file output_00600.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Memory used for data table :8.637885510921478 GB
-------------------------------------------------------
```

## Export Scalars

### Standard Export

```julia
# Export full box with lmax = 9
# -> interpolating levels 13,12,11,10, down to 9

export_vtk(
    gas,                       # loaded data
    "output01/0600_galaxy";    # prefix for outputfiles; creates folder output01 (if not existing)
    scalars=[:rho, :T],        # load density data in cm^-3 and temperature data in Kelvin
    scalars_unit=[:nH, :K],
    scalars_log10=true,        # apply log10 on the scalars
    positions_unit=:kpc,       # cell positions in kpc (useful in Paraview for region selection)
    lmax=9
);
```

```
[Mera]: 2026-12-28T01:17:55.739
Processing levels: [6, 7, 8, 9]
Will interpolate levels [10, 11, 12, 13] down to 9
Level 6
  wrote 0600_galaxy_L6.vtu (Size: 2.748 MiB)
  ✓ Level 6 completed, memory cleaned
Level 7
  wrote 0600_galaxy_L7.vtu (Size: 14.806 MiB)
  ✓ Level 7 completed, memory cleaned
Level 8
  wrote 0600_galaxy_L8.vtu (Size: 320.654 MiB)
  ✓ Level 8 completed, memory cleaned
Level 9
  97141255 cells of levels 9 to 13 give 13663000 cells of level 9
  wrote 0600_galaxy_L9.vtu (Size: 606.122 MiB)
  ✓ Level 9 completed, memory cleaned
Created multiblock file: 0600_galaxy_scalar.vtm
=== Export Summary ===
VTU files (scalars): 4
Scalar VTM: 0600_galaxy_scalar.vtm
Available scalars: rho, T, AMR_Level
[Mera] Hint: 0600_galaxy_L6.vtu.meta.json records where 0600_galaxy_L6.vtu came from.
             readsidecar("0600_galaxy_L6.vtu") shows it; sidecar(false) stops writing them.
             (shown once per session; verbose(false) silences Mera's messages)
Sidecars: 5 files <file>.meta.json
```

```julia
readdir("output01")
```

```
10-element Vector{String}:
 "0600_galaxy_L6.vtu"
 "0600_galaxy_L6.vtu.meta.json"
 "0600_galaxy_L7.vtu"
 "0600_galaxy_L7.vtu.meta.json"
 "0600_galaxy_L8.vtu"
 "0600_galaxy_L8.vtu.meta.json"
 "0600_galaxy_L9.vtu"
 "0600_galaxy_L9.vtu.meta.json"
 "0600_galaxy_scalar.vtm"
 "0600_galaxy_scalar.vtm.meta.json"
```

```julia
# => in Paraview open 0600_galaxy_scalar.vtm to load the data of all levels
```

### Export Maximum Number of Cells

```julia
# Export full box
# -> limit the number of cells
# here: not reaching levels 11,12,13
export_vtk(
    gas,                       # loaded data
    "output03/0600_galaxy";    # prefix for outputfiles; creates folder output03 (if not existing)
    scalars=[:rho, :T],        # load density data in cm^-3 and temperature data in Kelvin
    scalars_unit=[:nH, :K],
    scalars_log10=true,        # apply log10 on the scalars
    positions_unit=:kpc,       # cell positions in kpc (useful in Paraview for region selection)

    lmax=10,
    max_cells=100_000          # (above it, the cells that cover the most fine cells stay)
);
```

```
[Mera]: 2026-12-28T01:21:04.649
Processing levels: [6, 7, 8, 9, 10]
Will interpolate levels [11, 12, 13] down to 10
Level 6
  wrote 0600_galaxy_L6.vtu (Size: 2.748 MiB)
  ✓ Level 6 completed, memory cleaned
Level 7
  wrote 0600_galaxy_L7.vtu (Size: 14.806 MiB)
  ✓ Level 7 completed, memory cleaned
Level 8
  wrote 0600_galaxy_L8.vtu (Size: 320.654 MiB)
  ✓ Level 8 completed, memory cleaned
Level 9
  wrote 0600_galaxy_L9.vtu (Size: 566.338 MiB)
  ✓ Level 9 completed, memory cleaned
Level 10
  84349291 cells of levels 10 to 13 give 100000 cells of level 10
  wrote 0600_galaxy_L10.vtu (Size: 4.868 MiB)
  ✓ Level 10 completed, memory cleaned
Created multiblock file: 0600_galaxy_scalar.vtm
=== Export Summary ===
VTU files (scalars): 5
Scalar VTM: 0600_galaxy_scalar.vtm
Available scalars: rho, T, AMR_Level
Sidecars: 6 files <file>.meta.json
```

```julia
readdir("output03")
```

```
12-element Vector{String}:
 "0600_galaxy_L10.vtu"
 "0600_galaxy_L10.vtu.meta.json"
 "0600_galaxy_L6.vtu"
 "0600_galaxy_L6.vtu.meta.json"
 "0600_galaxy_L7.vtu"
 "0600_galaxy_L7.vtu.meta.json"
 "0600_galaxy_L8.vtu"
 "0600_galaxy_L8.vtu.meta.json"
 "0600_galaxy_L9.vtu"
 "0600_galaxy_L9.vtu.meta.json"
 "0600_galaxy_scalar.vtm"
 "0600_galaxy_scalar.vtm.meta.json"
```

```julia
# => in Paraview open 0600_galaxy_scalar.vtm to load the data of all levels
```

## Export Scalars and Vector

```julia
# Export full box with lmax = 9
# scalar and vector in separate files
# -> interpolating levels 13,12,11,10, down to 9

export_vtk(
    gas,                       # loaded data
    "output04/0600_galaxy";    # prefix for outputfiles; creates folder output04 (if not existing)
    scalars=[:rho],            # load density data in cm^-3
    scalars_unit=[:nH],
    scalars_log10=true,        # apply log10 on the scalars
    positions_unit=:kpc,       # cell positions in kpc (useful in Paraview for region selection)
    lmax=9 ,

    vector=[:vx, :vy, :vz],    # velocity components and its units
    vector_unit=:km_s,
    vector_name="velocity"     # vector name recognized by Paraview
);
```

```
[Mera]: 2026-12-28T01:24:03.903
Processing levels: [6, 7, 8, 9]
Will interpolate levels [10, 11, 12, 13] down to 9
Level 6
  wrote 0600_galaxy_L6.vtu (Size: 2.291 MiB)
  wrote 0600_galaxy_vec_L6.vtu (Size: 3.290 MiB)
  ✓ Level 6 completed, memory cleaned
Level 7
  wrote 0600_galaxy_L7.vtu (Size: 12.279 MiB)
  wrote 0600_galaxy_vec_L7.vtu (Size: 17.945 MiB)
  ✓ Level 7 completed, memory cleaned
Level 8
  wrote 0600_galaxy_L8.vtu (Size: 267.859 MiB)
  wrote 0600_galaxy_vec_L8.vtu (Size: 385.659 MiB)
  ✓ Level 8 completed, memory cleaned
Level 9
  97141255 cells of levels 9 to 13 give 13663000 cells of level 9
  wrote 0600_galaxy_L9.vtu (Size: 512.227 MiB)
  wrote 0600_galaxy_vec_L9.vtu (Size: 716.385 MiB)
  ✓ Level 9 completed, memory cleaned
Created multiblock file: 0600_galaxy_scalar.vtm
Created multiblock file: 0600_galaxy_vector.vtm
=== Export Summary ===
VTU files (scalars): 4
Scalar VTM: 0600_galaxy_scalar.vtm
VTU files (vector): 4
Vector VTM: 0600_galaxy_vector.vtm
Available scalars: rho, AMR_Level
Available vector, named: velocity
Sidecars: 10 files <file>.meta.json
```

```julia
readdir("output04")
```

```
20-element Vector{String}:
 "0600_galaxy_L6.vtu"
 "0600_galaxy_L6.vtu.meta.json"
 "0600_galaxy_L7.vtu"
 "0600_galaxy_L7.vtu.meta.json"
 "0600_galaxy_L8.vtu"
 "0600_galaxy_L8.vtu.meta.json"
 "0600_galaxy_L9.vtu"
 "0600_galaxy_L9.vtu.meta.json"
 "0600_galaxy_scalar.vtm"
 "0600_galaxy_scalar.vtm.meta.json"
 "0600_galaxy_vec_L6.vtu"
 "0600_galaxy_vec_L6.vtu.meta.json"
 "0600_galaxy_vec_L7.vtu"
 "0600_galaxy_vec_L7.vtu.meta.json"
 "0600_galaxy_vec_L8.vtu"
 "0600_galaxy_vec_L8.vtu.meta.json"
 "0600_galaxy_vec_L9.vtu"
 "0600_galaxy_vec_L9.vtu.meta.json"
 "0600_galaxy_vector.vtm"
 "0600_galaxy_vector.vtm.meta.json"
```

```julia
# => in Paraview open
# - "0600_galaxy_scalar.vtm" for the scalars of all levels
# - "0600_galaxy_vector.vtm" for the vectors of all levels
# - or both vtm files together
```

## Visualisation in Paraview

### Volume Rendering Density

```julia
# for a test on my laptop I use lmax=8 for the full box
# and lmax=9 for the galaxy region
```

```julia
# Export full box with lmax = 8
# scalar and vector in separate files
# -> interpolating levels 13,12,11,10, 9 down to 8

export_vtk(
    gas,                       # loaded data
    "output05/0600_galaxy";    # prefix for outputfiles; creates folder output05 (if not existing)
    scalars=[:rho],            # load density data in cm^-3
    scalars_unit=[:nH],
    scalars_log10=true,        # apply log10 on the scalars
    positions_unit=:kpc,       # cell positions in kpc (useful in Paraview for region selection)
    lmax=8 ,

    vector=[:vx, :vy, :vz],    # velocity components and its units
    vector_unit=:km_s,
    vector_name="velocity"     # vector name recognized by Paraview
);
```

```
[Mera]: 2026-12-28T01:29:59.307
Processing levels: [6, 7, 8]
Will interpolate levels [9, 10, 11, 12, 13] down to 8
Level 6
  wrote 0600_galaxy_L6.vtu (Size: 2.291 MiB)
  wrote 0600_galaxy_vec_L6.vtu (Size: 3.290 MiB)
  ✓ Level 6 completed, memory cleaned
Level 7
  wrote 0600_galaxy_L7.vtu (Size: 12.279 MiB)
  wrote 0600_galaxy_vec_L7.vtu (Size: 17.945 MiB)
  ✓ Level 7 completed, memory cleaned
Level 8
  104950884 cells of levels 8 to 13 give 9517504 cells of level 8
  wrote 0600_galaxy_L8.vtu (Size: 322.637 MiB)
  wrote 0600_galaxy_vec_L8.vtu (Size: 465.834 MiB)
  ✓ Level 8 completed, memory cleaned
Created multiblock file: 0600_galaxy_scalar.vtm
Created multiblock file: 0600_galaxy_vector.vtm
=== Export Summary ===
VTU files (scalars): 3
Scalar VTM: 0600_galaxy_scalar.vtm
VTU files (vector): 3
Vector VTM: 0600_galaxy_vector.vtm
Available scalars: rho, AMR_Level
Available vector, named: velocity
Sidecars: 8 files <file>.meta.json
```

```julia
readdir("output05")
```

```
16-element Vector{String}:
 "0600_galaxy_L6.vtu"
 "0600_galaxy_L6.vtu.meta.json"
 "0600_galaxy_L7.vtu"
 "0600_galaxy_L7.vtu.meta.json"
 "0600_galaxy_L8.vtu"
 "0600_galaxy_L8.vtu.meta.json"
 "0600_galaxy_scalar.vtm"
 "0600_galaxy_scalar.vtm.meta.json"
 "0600_galaxy_vec_L6.vtu"
 "0600_galaxy_vec_L6.vtu.meta.json"
 "0600_galaxy_vec_L7.vtu"
 "0600_galaxy_vec_L7.vtu.meta.json"
 "0600_galaxy_vec_L8.vtu"
 "0600_galaxy_vec_L8.vtu.meta.json"
 "0600_galaxy_vector.vtm"
 "0600_galaxy_vector.vtm.meta.json"
```

**Open Scalar vtm File**

![](images/01_hydro.webp)

**Select rho array, volume rendering and apply**

![](images/02_hydro.webp)

**Choose a suitable colormap**

![](images/03_hydro.webp)

**Select value range, opacity and visualize data histogram**

![](images/04_hydro.webp)

**Change orientation, value range**

![](images/05_hydro.webp)

```julia
# => save state
```

### Visualize Density & Vector

```julia
# extract a small region of the galaxy
gassub = subregion(gas, :cylinder, radius=1., height=1., range_unit=:kpc, center=[23.,23.,:bc]);
```

```
[Mera] Hint: regions also work as value types, which split the cells on the boundary.
             subregion(data, cylinder(1.0, 1.0; center=Any[23.0, 23.0, :bc], range_unit=:kpc))
             weights getvar :mass/:volume/msum by the part inside and composes with ∩ ∪ \ !. The symbol form
             above still works and keeps whole cells; split=false gives the centre test. See ?subregion.
             (shown once per session; verbose(false) silences Mera's messages)
[Mera]: 2026-12-28T01:32:42.991
center: [0.4791667, 0.4791667, 0.5] ==> [23.0 [kpc] :: 23.0 [kpc] :: 24.0 [kpc]]
domain:
xmin::xmax: 0.4583333 :: 0.5  	==> 22.0 [kpc] :: 24.0 [kpc]
ymin::ymax: 0.4583333 :: 0.5  	==> 22.0 [kpc] :: 24.0 [kpc]
zmin::zmax: 0.4791667 :: 0.5208333  	==> 23.0 [kpc] :: 25.0 [kpc]
Radius: 1000.0 [pc]
Height: 1000.0 [pc]
Memory used for data table :148.6677656173706 MB
-------------------------------------------------------
```

```julia
# Export small region with all available AMR levels
# scalar and vector in separate files

export_vtk(
    gassub,                    # loaded data
    "output06/0600_galaxy";    # prefix for outputfiles; creates folder output06 (if not existing)
    scalars=[:rho],            # load density data in cm^-3
    scalars_unit=[:nH],
    scalars_log10=true,        # apply log10 on the scalars
    positions_unit=:kpc,       # cell positions in kpc (useful in Paraview for region selection)

    vector=[:vx, :vy, :vz],    # velocity components and its units
    vector_unit=:km_s,
    vector_name="velocity"     # vector name recognized by Paraview
);
```

```
[Mera]: 2026-12-28T01:32:44.694
Processing levels: [10, 11, 12, 13]
Level 10
  wrote 0600_galaxy_L10.vtu (Size: 300.479 KiB)
  wrote 0600_galaxy_vec_L10.vtu (Size: 433.312 KiB)
  ✓ Level 10 completed, memory cleaned
Level 11
  wrote 0600_galaxy_L11.vtu (Size: 11.289 MiB)
  wrote 0600_galaxy_vec_L11.vtu (Size: 16.571 MiB)
  ✓ Level 11 completed, memory cleaned
Level 12
  wrote 0600_galaxy_L12.vtu (Size: 16.617 MiB)
  wrote 0600_galaxy_vec_L12.vtu (Size: 24.644 MiB)
  ✓ Level 12 completed, memory cleaned
Level 13
  wrote 0600_galaxy_L13.vtu (Size: 32.233 MiB)
  wrote 0600_galaxy_vec_L13.vtu (Size: 44.625 MiB)
  ✓ Level 13 completed, memory cleaned
Created multiblock file: 0600_galaxy_scalar.vtm
Created multiblock file: 0600_galaxy_vector.vtm
=== Export Summary ===
VTU files (scalars): 4
Scalar VTM: 0600_galaxy_scalar.vtm
VTU files (vector): 4
Vector VTM: 0600_galaxy_vector.vtm
Available scalars: rho, AMR_Level
Available vector, named: velocity
Sidecars: 10 files <file>.meta.json
```

```julia
readdir("output06")
```

```
20-element Vector{String}:
 "0600_galaxy_L10.vtu"
 "0600_galaxy_L10.vtu.meta.json"
 "0600_galaxy_L11.vtu"
 "0600_galaxy_L11.vtu.meta.json"
 "0600_galaxy_L12.vtu"
 "0600_galaxy_L12.vtu.meta.json"
 "0600_galaxy_L13.vtu"
 "0600_galaxy_L13.vtu.meta.json"
 "0600_galaxy_scalar.vtm"
 "0600_galaxy_scalar.vtm.meta.json"
 "0600_galaxy_vec_L10.vtu"
 "0600_galaxy_vec_L10.vtu.meta.json"
 "0600_galaxy_vec_L11.vtu"
 "0600_galaxy_vec_L11.vtu.meta.json"
 "0600_galaxy_vec_L12.vtu"
 "0600_galaxy_vec_L12.vtu.meta.json"
 "0600_galaxy_vec_L13.vtu"
 "0600_galaxy_vec_L13.vtu.meta.json"
 "0600_galaxy_vector.vtm"
 "0600_galaxy_vector.vtm.meta.json"
```

**Load Scalar**

![](images/01_hydro2.webp)

**Select rho data, volume rendering, color map, choose value range**

![](images/02_hydro2.webp)

**Load Vector data**

![](images/03_hydro2.webp)

**Select velocity data, magnitude volume rendering**

![](images/04_hydro2.webp)

**Edge-on view, apply 3D Glyphs on vector data, choose array and number of sample points**

![](images/05_hydro2.webp)

**Apply streamline tracer, point cloud and its size, number of points**

![](images/06_hydro2.webp)

```julia
# => save state
```
