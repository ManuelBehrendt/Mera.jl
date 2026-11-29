
# First Steps with Mera.jl

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `00_multi_FirstSteps.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/00_multi_FirstSteps.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

This notebook introduces the essential concepts and workflow for inspecting, loading, and analyzing RAMSES simulation outputs using Mera.jl.

## Learning Objectives
- How to load and inspect RAMSES simulation outputs
- Understanding simulation metadata and data structure
- Working with physical units and scaling factors
- Accessing physical constants
- Basic data exploration techniques
- Best practices for memory management and workflow organization

## Getting Started

### Package Import and Setup
Start by importing the Mera package. Mera.jl provides a comprehensive interface for RAMSES data analysis, supporting hydro, gravity, particle, and clump data types.

```julia
using Mera
pkgversion(Mera)
```

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/Volumes/FASTStorage/Simulations/Mera-Tests");

info = getinfo(300, "$MERA_EXAMPLES/RAMSES/mw_L10"); # output=300 in given path
```

## Hands-On Tutorial

This section provides a step-by-step walkthrough of loading and exploring a real simulation dataset, demonstrating the core concepts in practice.

### Loading Simulation Metadata

The `getinfo()` function is your entry point to any RAMSES simulation analysis. You can select simulation outputs in several ways using multiple dispatch:

```julia
# Load specific output number
info = getinfo(300, "path/to/simulation")

# Load latest available output (default)
info = getinfo("path/to/simulation")

# Load with additional options
info = getinfo(250, "path", verbose=false)
```

Let's load a specific simulation output to explore its structure:

### Understanding the InfoType Object

The `getinfo` function returns an `InfoType` object - a comprehensive container holding all simulation metadata and parameters. This composite type provides structured access to:

- **Simulation parameters** (time, redshift, cosmology)
- **Grid information** (AMR levels, box size, resolution)
- **File organization** (CPU count, data types present)
- **Physical units** (scaling factors and constants)
- **Variable descriptors** (field names and types)

Let's examine the object type:

### Exploring InfoType Structure

The `InfoType` object organizes simulation data into logical groups through its fields and sub-fields. Use `viewfields()` to get a hierarchical overview of available data, which is essential for understanding what information you can access from your simulation.

### Field Exploration Examples

For programmatic access to field names (useful for scripting and automation), you can use `propertynames()` and `viewfields()`:

```julia
# Explore the InfoType structure
println("=== InfoType Object Exploration ===")
viewfields(info)

println("\n=== Scaling Factors Available ===")
viewfields(info.scale)

println("\n=== Physical Constants Available ===")
viewfields(info.constants)

# Get field names programmatically
println("\n=== Programmatic Field Access ===")
scale_fields = propertynames(info.scale)
constant_fields = propertynames(info.constants)

println("Number of scaling factors: $(length(scale_fields))")
println("Number of physical constants: $(length(constant_fields))")
println("First 5 scaling factors: $(scale_fields[1:5])")
println("First 5 constants: $(constant_fields[1:5])")
```

## Your first map

Metadata and units are the groundwork; this is the payoff. Load the gas, project it, and
look at the galaxy, three calls.

```julia
using CairoMakie

# a bounded read, cap the level and the box so only what you need is allocated
gas = gethydro(info, lmax=9, xrange=[-15,15], yrange=[-15,15], zrange=[-3,3],
               center=[:bc], range_unit=:kpc, verbose=false, show_progress=false)

p = projection(gas, :sd, :Msol_pc2, pxsize=[0.1, :kpc],
               center=[:bc], verbose=false, show_progress=false)

fig = Figure(size=(500, 420))
ax  = Axis(fig[1, 1], title="gas surface density, face-on", aspect=DataAspect())
hm  = heatmap!(ax, log10.(p.maps[:sd]), colormap=:inferno)
Colorbar(fig[1, 2], hm, label="log₁₀ Σ [M⊙/pc²]")
hidedecorations!(ax)
fig
```

## Units and constants

That map came out in M⊙/pc², not code units, because `projection` was given `:Msol_pc2`. Mera
stores everything in RAMSES code units and converts on request.

The full list of scaling factors, the physical constants, and how to inspect every field an
object carries, is a reference rather than a tutorial, so it lives on its own page:
**[Units, Scaling and Physical Constants](units_and_constants.md)**.

## Data Management and Storage

Now that you understand how to inspect and explore InfoType objects, let's move to practical aspects of managing simulation data. This section covers essential tools for understanding your data storage requirements and managing multiple simulation outputs.

### Storage Analysis

Understanding the disk space requirements of your simulation data is crucial for:
- **Planning data transfers** and storage allocation
- **Optimizing memory usage** during data loading
- **Selecting appropriate data subsets** for analysis
- **Monitoring storage costs** in cloud environments

The `storageoverview()` function provides detailed information about data usage of different components (amr, hydro, gravity, particles, clumps, etc.) and CPU files per component for a specific simulation output:

```julia
# Example: Analyze storage requirements
println("=== Storage Analysis ===")

# Get storage overview for the current simulation
storage_info = storageoverview(info)

println("Storage overview provides information about:")
println("- Data size for each component (hydro, gravity, particles, etc.)")
println("- Number of CPU files per component")
println("- Total disk space usage")
println("- Memory requirements for loading")
println()
println("Use this information to:")
println("✓ Plan data transfers and storage allocation")
println("✓ Optimize memory usage during analysis")
println("✓ Select appropriate data subsets")
println("✓ Monitor storage costs in cloud environments")
```

### Output Inventory and Management

When working with time-series data or parameter studies, you often need to analyze multiple simulation outputs. The `checkoutputs()` function helps you:

- **Inventory available outputs** - Find all valid simulation snapshots
- **Identify missing data** - Detect incomplete or corrupted outputs
- **Plan time-series analysis** - Understand temporal sampling
- **Validate data integrity** - Ensure consistent file structure

This is especially important for large simulations where outputs might be distributed across different storage systems or some snapshots might be incomplete.

#### Understanding Output Inventory Results

The `checkoutputs()` function returns a structured object containing:

- **`.outputs`** - Array of available (complete) simulation snapshots
- **`.miss`** - Array of missing or incomplete output numbers
- **Additional metadata** about the simulation directory structure

This information helps you understand:
- Which snapshots are available for analysis
- Whether there are gaps in your time series
- Data completeness percentage
- Potential issues with specific outputs

```julia
co = checkoutputs("$MERA_EXAMPLES/RAMSES/mw_L10/");
```

#### Analyzing Output Inventory

The `checkoutputs()` function returns a structured object that helps you understand your simulation data availability. Let's examine what it contains:

```julia
# Available (complete) outputs
println("Available outputs: $(length(co.outputs)) snapshots")
println("Output numbers: $(co.outputs)")

# Analyze temporal coverage
if length(co.outputs) > 1
    println("Output range: $(minimum(co.outputs)) to $(maximum(co.outputs))")
    output_gaps = diff(co.outputs)
    if any(output_gaps .> 1)
        println("Warning: Gaps detected in output sequence")
    else
        println("✓ Complete sequence (no gaps)")
    end
end
```

```julia
# Complete analysis of output inventory
println("=== Complete Output Analysis ===")

# Missing or incomplete outputs
println("Missing outputs: $(length(co.miss)) snapshots")
if length(co.miss) > 0
    println("Missing output numbers: $(co.miss)")
    println("⚠️  These outputs may be incomplete, corrupted, or not yet computed")
else
    println("✓ No missing outputs detected")
end

# Summary statistics
total_expected = length(co.outputs) + length(co.miss)
completeness = length(co.outputs) / total_expected * 100
println("\nData completeness: $(round(completeness, digits=1))%")

# Final summary
println("\n=== Output Inventory Summary ===")
println("✓ Available outputs: $(length(co.outputs))")
println("⚠️  Missing outputs: $(length(co.miss))")
println("📊 Completeness: $(round(completeness, digits=1))%")
```

## Make your results repeatable from the start

A result is worth more when you, a co-author or a referee can trace it back: which snapshot,
which Mera version, which script. Mera records this for you; it costs a few lines a day.

!!! tip "FAIR in 5 lines"
    FAIR stands for Findable, Accessible, Interoperable and Reusable: results that others can
    find, open with their own tools, and repeat. Mera does most of the work: every file it saves
    gets a *sidecar*, a small `<file>.meta.json` next to it that records which snapshot, code and
    package versions made the file.

    Start each analysis in its own folder: `meraproject("galaxy_paper")` makes it, then start
    Julia there with `julia --project=.` (the first time: `] instantiate`). The folder keeps its
    own list of package versions, so the sidecars can record exactly what ran. Then:

    ```julia
    exportdata(m, "fig3.h5")                            # 1. saves write their sidecar by themselves
    save("fig3.png", fig); writesidecar("fig3.png", m)  # 2. a figure: one more line
    readsidecar("fig3.png")                             # 3. where a file came from
    sidecaroverview(".")                                # 4. all files of the analysis
    bundle("."; simulation=info)                        # 5. before publishing: one record, and the BibTeX
    ```

    Nothing else has to be switched on. If you skip the first step, Mera reminds you once.

[Reproducibility](reproducibility.md) explains the environment, and
[Sharing Results & Sidecars](export_sidecars.md) shows each line on a real simulation.

## Function Quick Reference

Now that you have run the workflow, here is the same ground as a lookup table, the calls
you will reach for again, common problems, and where to go next.

This section provides a comprehensive reference of essential Mera.jl functions for getting started with simulation analysis.

### Core Simulation Information
```julia
# Load simulation metadata
info = getinfo(output_number, "path/to/simulation")
info = getinfo(300, "/path/to/sim")                    # Specific output
info = getinfo("/path/to/sim")                         # Latest output

# Get simulation time
time_myr = gettime(info, :Myr)                         # In Megayears
time_gyr = gettime(info, :Gyr)                         # In Gigayears

# Check simulation outputs and storage
co = checkoutputs("path/to/simulation")                # Check all outputs
storage = storageoverview(info)                        # Storage analysis
```

### Data Exploration and Structure
```julia
# Explore InfoType object structure
viewfields(info)                                       # InfoType structure
viewfields(info.scale)                                 # Scaling factors
viewfields(info.constants)                             # Physical constants
viewallfields(info)                                    # Complete hierarchy

# Get field names programmatically
propertynames(info.scale)                              # All scaling factors
propertynames(info.constants)                          # All constants
```

### Unit Conversion and Shortcuts
```julia
# Create shortcuts for frequent use
scale = info.scale                                     # Scaling factors
constants = info.constants                             # Physical constants

# Create standalone scaling and constants objects
scales = createscales(info)                            # Independent scale object
consts = createconstants()                         # Independent constants object

# Basic unit conversions
velocity_kms = velocity_code * scale.km_s              # Velocity to km/s
density_gcm3 = density_code * scale.g_cm3             # Density to g/cm³
mass_msol = mass_code * scale.Msol                     # Mass to solar masses
time_myr = sim_time * scale.Myr                       # Time to Megayears
```

### Configuration and File Access
```julia
# RAMSES configuration access
namelist_info = namelist(info)                         # Namelist parameters
make_info = makefile(info)                             # Compilation info
timer_info = timerfile(info)                           # Performance data
patch_info = patchfile(info)                           # AMR patch info
```

### Memory Management
```julia
# Clean up variables to free memory
variable_name = nothing                                # Clear specific variable
GC.gc()                                                # Force garbage collection
```

### Common Workflow Pattern
```julia
# Standard workflow for new simulation inspection
info = getinfo(300, "/path/to/simulation")             # Load metadata
println("Time: $(gettime(info, :Myr)) Myr")           # Check simulation time
scale = info.scale; constants = info.constants         # Create shortcuts
viewfields(info)                                       # Explore structure
co = checkoutputs("/path/to/simulation")               # Check all outputs
storage = storageoverview(info)                        # Analyze storage requirements
```

This quick reference covers the essential functions for getting started with Mera.jl simulation inspection and metadata exploration.

### Troubleshooting Common Issues
Here are some common issues and how to resolve them:
1. **Missing Files**
   - If `getinfo()` fails, verify all required output files of a snapshot (output folder) are present.
   - Use `checkoutputs()` to check output folder integrity.
2. **Memory Management**
   - For large datasets, use data selection and filtering.
   - Monitor memory usage when loading multiple outputs.
3. **Path Issues**
   - Use absolute or correct relative paths.
   - Check file permissions if access is denied.
4. **Version Mismatches**
   - Ensure your Mera version matches your RAMSES version.
   - Update packages as needed with `Pkg.update()`.

### Best Practices and Navigation Tips

1. **Organized Workflow**
   - Use `getinfo()` to understand your data.
   - Check available fields before accessing them.
   - Use clear variable names for different outputs.
2. **Memory Efficiency**
   - Create new variables only when needed.
   - Use shortcuts like `scale` and `constants` for frequently accessed unit conversions.
   - Clear unused variables with `GC.gc()`.
3. **Data Exploration**
   - Use `viewfields()` to discover available properties.
   - Check data types with `typeof()`.
   - Print small samples before processing large datasets.

These tips will help you work efficiently with RAMSES data in Mera.

## Next steps

- [Hydro: First Inspection](01_hydro_First_Inspection.md), the same steps applied to gas
- [Bundling Arguments](bundled_arguments.md), writing a selection once and reusing it
- [Pipelines](pipelines.md), `getinfo` and every getter in a single call


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/00_multi_FirstSteps
