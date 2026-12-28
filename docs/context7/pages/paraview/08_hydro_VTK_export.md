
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

```julia
readdir("output01")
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

```julia
readdir("output03")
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

```julia
readdir("output04")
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

```julia
readdir("output05")
```

**Open Scalar vtm File**

**Select rho array, volume rendering and apply**

**Choose a suitable colormap**

**Select value range, opacity and visualize data histogram**

**Change orientation, value range**

```julia
# => save state
```

### Visualize Density & Vector

```julia
# extract a small region of the galaxy
gassub = subregion(gas, :cylinder, radius=1., height=1., range_unit=:kpc, center=[23.,23.,:bc]);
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

```julia
readdir("output06")
```

**Load Scalar**

**Select rho data, volume rendering, color map, choose value range**

**Load Vector data**

**Select velocity data, magnitude volume rendering**

**Edge-on view, apply 3D Glyphs on vector data, choose array and number of sample points**

**Apply streamline tracer, point cloud and its size, number of points**

```julia
# => save state
```


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/paraview/08_hydro_VTK_export
