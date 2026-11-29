
# Particles: Export Selected Variables to VTK

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `08_particles_VTK_export.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/paraview/08_particles_VTK_export.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

Export particle simulation data to VTK format for advanced 3D visualization in ParaView. This tutorial demonstrates how to convert MERA particle data (stellar particles, dark matter) into VTK point cloud format with customizable variables, units, and coordinate systems.

## Quick Reference

### Essential Functions
```julia
# Basic particle export (default: positions + mass)
export_vtk(particles, "output_prefix")

# Export specific particle properties
export_vtk(particles, "particles_age",
           scalars=[:age], scalars_unit=[:Myr])

# Export velocity as vector field
export_vtk(particles, "particles_velocity",
           vector=[:vx, :vy, :vz], vector_unit=:km_s,
           vector_name="velocity")

# Combined scalar and vector export
export_vtk(particles, "particles_complete",
           scalars=[:age, :mass], scalars_unit=[:Myr, :Msol],
           vector=[:vx, :vy, :vz], vector_unit=:km_s, vector_name="velocity")

# Position coordinate control
export_vtk(particles, "particles_kpc",
           scalars=[:age], scalars_unit=[:Myr],
           positions_unit=:kpc)
```

### Key Parameters
- **`scalars`** - Array of particle property symbols: `[:age, :mass, :metallicity]`
- **`scalars_unit`** - Corresponding units: `[:Myr, :Msol, :standard]`
- **`vector`** - Vector components: `[:vx, :vy, :vz]`
- **`vector_unit`** - Vector units: `:km_s, :m_s, :pc_Myr`
- **`vector_name`** - ParaView vector name: `"velocity", "magnetic_field"`
- **`positions_unit`** - Coordinate system units: `:kpc, :pc, :au`

### File Output Types
- **`.vtu`** - VTK unstructured grid format (point cloud)
- **Point data** - Each particle becomes a point with associated properties
- **Default export** - Always includes 3D positions; mass included if no fields specified

### Common Particle Properties
- **`:age`** - Stellar age (use with `:Myr` or `:Gyr`)
- **`:mass`** - Particle mass (use with `:Msol`)
- **`:birth`** - Formation time (use with `:Myr`)
- **`:metallicity`** - Metal abundance
- **`:vx, :vy, :vz`** - Velocity components (use with `:km_s`)

### ParaView Workflow
1. **Load Data**: Open `.vtu` files as point clouds
2. **Point Visualization**: Use 3D Glyphs (spheres/arrows) to visualize particles
3. **Vector Visualization**: Use 3D Glyphs or Streamlines for velocity fields
4. **Color Mapping**: Color by age, mass, velocity magnitude, or metallicity
5. **Filtering**: Apply Threshold filters to select particle subsets by properties

## Simulation Overview & Load Particle Data

```julia
import Pkg; Pkg.activate("../.")
```

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/Volumes/FASTStorage/Simulations/Mera-Tests");

using Mera
# use compressed Mera file
path = "$MERA_EXAMPLES/RAMSES/AV5CDhr/";
info = infodata(600, path)
particles = loaddata(600, path, :particles); # load full box
```

## Export Scalars

### Standard Export

```julia
# Export full box with all particles (here only stellar particles)

export_vtk(
    particles,                      # loaded data
    "output_part01/0600_galaxy";    # prefix for outputfiles; creates folder output_part01 (if not existing)
    scalars=[:mass, :age],          # load mass data in Msun and particle age data in Myr
    scalars_unit=[:Msun, :Myr],
    scalars_log10=true,             # apply log10 on the scalars
    positions_unit=:kpc,            # particle positions in kpc (useful in Paraview for region selection)
);
```

```julia
readdir("output_part01")
```

```julia
# => in Paraview open the vtu file to load all level data
```

### Export Maximum Number of Particles

```julia
# Export full box (here only stellar particles)
# -> limit the number of particles

export_vtk(
    particles,                      # loaded data
    "output_part03/0600_galaxy";    # prefix for outputfiles; creates folder output_part03 (if not existing)
    scalars=[:age],                 # load age data in Myra
    scalars_unit=[:Myr],
    scalars_log10=true,             # apply log10 on the scalars
    positions_unit=:kpc,            # particle positions in kpc (useful in Paraview for region selection)

    max_particles=1_000             # (caps output if exceeded)
);
```

```julia
readdir("output_part03")
```

```julia
# => in Paraview open the vtu file to load all level data
```

## Export Scalars and Vector

```julia
# Export full box with particles (here only stellar particles)

export_vtk(
    particles,                      # loaded data
    "output_part04/0600_galaxy";    # prefix for outputfiles; creates folder output_part04 (if not existing)
    scalars=[:age],                 # load age data in Myr
    scalars_unit=[:Msun],
    scalars_log10=true,             # apply log10 on the scalars
    positions_unit=:kpc,            # particle positions in kpc (useful in Paraview for region selection)

    vector=[:vx, :vy, :vz],         # velocity components and its units
    vector_unit=:km_s,
    vector_name="velocity"          # vector name recognized by Paraview
);
```

```julia
readdir("output_part04")
```

```julia
# => in Paraview open
# - the vtu file to load all particle scalar and vector data
```

## Visualisation in Paraview

### Visualize Particles in 3D

```julia
# Export full box with scalars and vector data

export_vtk(
    particles,                      # loaded data
    "output_part05/0600_galaxy";    # prefix for outputfiles; creates folder output05 (if not existing)
    scalars=[:id, :age],            # load density data in cm^-3
    scalars_unit=[:standard, :Myr],
    positions_unit=:kpc,            # particle positions in kpc (useful in Paraview for region selection)

    vector=[:vx, :vy, :vz],         # velocity components and its units
    vector_unit=:km_s,
    vector_name="velocity"          # vector name recognized by Paraview
);
```

```julia
readdir("output_part05")
```

**Load Data-File**

**Select age information**

```julia
# => save state
```

### Visualize Particles & Vectors

**Select Glyphs, arrow orientation, number of sample points**

```julia
# => save state
```


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/paraview/08_particles_VTK_export
