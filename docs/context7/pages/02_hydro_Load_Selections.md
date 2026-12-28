
# Hydro Data: Load Selected Variables and Spatial Ranges

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `02_hydro_Load_Selections.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/02_hydro_Load_Selections.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

This notebook provides a comprehensive guide to selective data loading and spatial filtering in Mera.jl. You'll learn advanced techniques for efficiently loading only the data you need from large hydrodynamic simulations.

## Learning Objectives

- Master selective variable loading for memory optimization
- Apply spatial filtering and region selection techniques
- Work with different coordinates and units
- Understand center-relative coordinate systems
- Optimize data loading for large simulations

## Quick Reference: Data Selection Functions

This section provides a comprehensive reference of Mera.jl functions for selective data loading and spatial filtering.

### Variable Selection
```julia
# Load all variables (default behavior)
gas = gethydro(info)

# Select specific variables by name
gas = gethydro(info, vars=[:rho, :p, :vx])            # Density, pressure, x-velocity
gas = gethydro(info, vars=[:var1, :var5, :var2])      # Using variable numbers

# Select variables without keyword (order matters: info, variables)
gas = gethydro(info, [:rho, :p])                      # Multiple variables
gas = gethydro(info, :vx)                             # Single variable

# Common variable names and numbers
# :cpu or :varn1  → Number of the file that holds the cell
# :var1 or :rho   → Density
# :var2 or :vx    → X-velocity
# :var3 or :vy    → Y-velocity
# :var4 or :vz    → Z-velocity
# :var5 or :p     → Pressure
# :var6, :var7... → Further variables, also by name (info.variable_list)
```

### Spatial Range Selection
```julia
# RAMSES standard notation (domain: [0:1]³)
gas = gethydro(info, xrange=[0.2, 0.8],              # X-range filter
                     yrange=[0.2, 0.8],              # Y-range filter
                     zrange=[0.4, 0.6])              # Z-range filter

# Center-relative coordinates (RAMSES units)
gas = gethydro(info, xrange=[-0.3, 0.3],             # Relative to center
                     yrange=[-0.3, 0.3],
                     zrange=[-0.1, 0.1],
                     center=[0.5, 0.5, 0.5])

# Physical units (e.g., kpc)
gas = gethydro(info, xrange=[2., 22.],                # Physical coordinates
                     yrange=[2., 22.],
                     zrange=[22., 26.],
                     range_unit=:kpc)

# Center-relative with physical units
gas = gethydro(info, xrange=[-16., 16.],              # Relative to center in kpc
                     yrange=[-16., 16.],
                     zrange=[-2., 2.],
                     center=[24., 24., 24.],
                     range_unit=:kpc)

# The box center has a short form, for all axes or for single ones.
# A center only has an effect together with a range.
gas = gethydro(info, zrange=[-2., 2.], center=[:bc], range_unit=:kpc)
gas = gethydro(info, zrange=[-2., 2.], center=[:bc, :bc, 20.], range_unit=:kpc)
```

### Performance Optimization
```julia
# Limit refinement levels for faster loading
gas = gethydro(info, lmax=8)                         # Maximum level 8 (existing higher levels are scaled down)

# Combined optimizations
gas = gethydro(info, [:rho, :p],                     # Select variables
                     lmax=10,                        # Limit levels
                     xrange=[-10., 10.],             # Spatial range
                     yrange=[-10., 10.],
                     zrange=[-2., 2.],
                     center=[:bc],                   # Box center
                     range_unit=:kpc)                # Physical units
```

### Available Physical Units
```julia
# Check available units in simulation
viewfields(info.scale)

# Common length units
:m, :km, :cm, :mm, :μm, :Mpc, :kpc, :pc, :ly, :Au
```

## Getting Started: Simulation Setup

Before exploring data selection techniques, let's load our simulation and examine its properties. This establishes the foundation for all subsequent data loading operations.

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

using Mera
info = getinfo(300, "$MERA_EXAMPLES/RAMSES/mw_L10");
```

## Variable Selection Techniques

Understanding how to selectively load variables is crucial for efficient memory usage and faster analysis. Mera provides flexible approaches to variable selection, from loading everything to precise variable targeting.

### Understanding Variable References

Mera provides flexible ways to reference hydrodynamic variables. Understanding these reference methods enables precise control over data loading.

**Core Variable References:**

| Variable | Symbol Format | Number Format | Description |
|----------|---------------|---------------|-------------|
| File number | `:cpu` | `:varn1` | Number of the file that holds the cell, one per process |
| Density | `:rho` | `:var1` | Mass density |
| X-Velocity | `:vx` | `:var2` | Velocity component in x-direction |
| Y-Velocity | `:vy` | `:var3` | Velocity component in y-direction |
| Z-Velocity | `:vz` | `:var4` | Velocity component in z-direction |
| Pressure | `:p` | `:var5` | Gas pressure |
| Further variables | their name in the descriptor file, here `:scalar_00`, `:scalar_01` | `:var6`, `:var7`, ... | What else the run wrote |

**Key Features:**
- Variable order is flexible in function calls
- Both symbolic (`:rho`) and numeric (`:var1`) formats supported
- `info.variable_list` shows the names of all variables of the run
- Consistent naming across all Mera hydro functions

### Loading All Variables (Default Behavior)

The simplest approach is to load all available variables. This is the default behavior when no specific variables are requested.

```julia
gas = gethydro(info);
```

```julia
gas.data
```

### Selecting Multiple Variables

Mera provides multiple ways to select specific variables. You can use keyword arguments or positional arguments with flexible syntax.

```julia
gas_a = gethydro(info, vars=[:rho, :p]);
```

**Alternative:** Use variable numbers instead of symbolic names. This approach provides identical functionality:

```julia
gas_a = gethydro(info, vars=[:var1, :var5]);
```

**Keyword-free syntax:** When following the specific order (InfoType object, then variables), keyword arguments are optional:

```julia
gas_a = gethydro(info, [:rho, :p]);
```

```julia
gas_a.data
```

### Selecting Single Variables

For single variable selection, arrays and keywords are unnecessary. Maintain the order: InfoType object, then variable symbol:

```julia
gas_c = gethydro(info, :vx );
```

```julia
gas_c.data
```

## Spatial Range Selection Techniques

Spatial filtering is essential for focusing analysis on specific regions of interest. Mera offers multiple coordinate systems and reference methods to accommodate different analysis needs.

**Available Coordinate Systems:**
- **RAMSES Standard:** Normalized domain [0:1]³
- **Center-Relative:** Coordinates relative to specified points
- **Physical Units:** Real astronomical units (kpc, pc, etc.)
- **Box-Centered:** Convenient shortcuts for simulation center

This flexibility allows precise region selection for targeted analysis while optimizing memory usage and computational efficiency.

### RAMSES Standard Coordinate System

The RAMSES standard provides a normalized coordinate system that simplifies numerical calculations and ensures consistency across different simulation scales.

**Coordinate System Properties:**
- **Domain Range:** [0:1]³ in all dimensions
- **Origin:** Located at [0., 0., 0.]
- **Benefits:** Scale-independent, numerically stable
- **Usage:** Ideal for relative positioning and grid calculations

**Performance Optimization:** Use `lmax` to limit maximum refinement levels for faster loading and preview analysis. This example demonstrates level 8 restriction:

```julia
gas = gethydro(info, lmax=8,
                xrange=[0.2,0.8],
                yrange=[0.2,0.8],
                zrange=[0.4,0.6]);
```

**Range Verification:** The loaded data ranges are stored in the `ranges` field using RAMSES standard notation (domain: [0:1]³):

```julia
gas.ranges
```

### Center-Relative Coordinate Selection

Define spatial ranges relative to a specified center point. This approach is particularly useful for analyzing regions around specific features or objects:

```julia
gas = gethydro(info, lmax=8,
                xrange=[-0.3, 0.3],
                yrange=[-0.3, 0.3],
                zrange=[-0.1, 0.1],
                center=[0.5, 0.5, 0.5]);
```

### Physical Unit Coordinate System

Working with physical units provides intuitive scale references for astronomical analysis. This system automatically handles unit conversions and maintains physical meaning.

**Key Advantages:**
- **Intuitive Scaling:** Use familiar astronomical units (kpc, pc, Mpc)
- **Automatic Conversion:** Mera handles unit transformations internally
- **Reference Point:** Coordinates measured from box corner [0., 0., 0.]
- **Flexibility:** Mix different units as needed for analysis

The following example demonstrates kiloparsec (kpc) coordinate selection:

```julia
gas = gethydro(info, lmax=8,
                xrange=[2.,22.],
                yrange=[2.,22.],
                zrange=[22.,26.],
                range_unit=:kpc);
```

**Available Physical Units:** The `range_unit` keyword accepts various length units defined in the simulation's `scale` field:

```julia
viewfields(info.scale)  # or e.g.: gas.info.scale
```

**Center-Relative with Physical Units:** Combine center-relative positioning with physical unit specifications for precise regional analysis:

```julia
gas = gethydro(info, lmax=8,
                xrange=[-16.,16.],
                yrange=[-16.,16.],
                zrange=[-2.,2.],
                center=[24.,24.,24.],
                range_unit=:kpc);
```

### Box Center Coordinate Shortcuts

Mera provides convenient shortcuts for box-centered coordinate systems, simplifying analysis focused on the simulation center.

**Available Shortcuts:**
- `:bc` or `:boxcenter` - Center coordinate for all dimensions
- Can be applied to individual dimensions selectively
- Combines seamlessly with physical units and range specifications
- Ideal for symmetric analysis around simulation center

**Benefits:**
- Eliminates manual center calculation
- Ensures precise geometric centering
- Simplifies symmetric region definitions
- Reduces coordinate specification errors

```julia
gas = gethydro(info, lmax=8,
                xrange=[-16., 16.],
                yrange=[-16., 16.],
                zrange=[-2., 2.],
                center=[:boxcenter],
                range_unit=:kpc);
```

```julia
gas = gethydro(info, lmax=8,
                xrange=[-16., 16.],
                yrange=[-16., 16.],
                zrange=[-2., 2.],
                center=[:bc],
                range_unit=:kpc);
```

**Selective Dimension Centering:** Apply box center notation to specific dimensions while maintaining explicit coordinates for others. This example centers x and z dimensions while fixing y at 24 kpc:

```julia
gas = gethydro(info, lmax=8,
                xrange=[-16., 16.],
                yrange=[-16., 16.],
                zrange=[-2., 2.],
                center=[:bc, 24., :bc],
                range_unit=:kpc);
```

## Summary

This notebook demonstrated comprehensive data selection techniques in Mera.jl, covering both variable selection and spatial filtering strategies. Key concepts covered include:

### Variable Selection Mastery
- **Flexible Reference Systems:** Using both symbolic (`:rho`) and numeric (`:var1`) variable references
- **Selective Loading:** Choosing specific variables to optimize memory usage
- **Syntax Variations:** Keyword and positional argument approaches for different coding styles
- **Single vs. Multiple Variables:** Appropriate syntax for different selection scenarios

### Spatial Filtering Expertise
- **Coordinate Systems:** RAMSES standard, physical units, center-relative, and box-centered approaches
- **Performance Optimization:** Using `lmax` restrictions and tight spatial bounds
- **Unit Flexibility:** Working with various astronomical length scales
- **Center Definitions:** Absolute positioning and relative coordinate systems

### Advanced Techniques
- **Combined Selection:** Integrating variable selection with spatial filtering
- **Memory Management:** Balancing analysis needs with computational resources
- **Coordinate Shortcuts:** Using box center notation for simplified positioning
- **Quality Assurance:** Verifying loaded data ranges and dimensions

---

**The same steps on the other data types:** [Gravity](02_gravity_Load_Selections.md) · [Particles](02_particles_Load_Selections.md) · [Clumps](02_clumps_Load_Selections.md) · [Sinks](02_sinks_Load_Selections.md)


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/02_hydro_Load_Selections
