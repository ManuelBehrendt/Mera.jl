
# Save/Convert/Load Mera Files

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `07_multi_Mera_Files.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/07_multi_Mera_Files.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

Mera stores simulation data in compressed files of the JLD2 format, the Mera files, and loads them again. For our galaxy simulations with high resolution, run on more than 5,000 cores, they take much less disk space than the RAMSES output and load faster. The timings on this page show it for one run.

## Quick Reference

### Essential Functions
```julia
# Convert from RAMSES files multiple data to JLD2
convertdata(output_num, path="ramses_path", fpath="jld2_path")
convertdata(output_num, [:hydro, :particles], path="ramses_path", fpath="jld2_path")

# Save individual loaded datasets
savedata(data_object, "output_path", fmode=:write)   # Create new file
savedata(data_object, "output_path", fmode=:append)  # Add to existing file

# Load from JLD2
loaddata(output_num, "jld2_path", :hydro)
loaddata(output_num, "jld2_path", :particles)
loaddata(output_num, "jld2_path", :gravity)

# Load only some quantities, the positions always come along
loaddata(output_num, "jld2_path", :hydro; vars=[:rho, :p])

# Load with spatial selection
loaddata(output_num, "jld2_path", :hydro,
         xrange=[-10,10], yrange=[-10,10], zrange=[-2,2],
         center=[:boxcenter], range_unit=:kpc)

# View and inspect stored data
viewdata(output_num, "jld2_path")                    # Show file contents
infodata(output_num, "jld2_path", :hydro)           # Data type info
```

### Key File Modes
- `:write` - Create new file or overwrite existing (use for first save)
- `:append` - Add data types to existing file (safe for additional data)

### Data Types
- `:hydro` - Gas density, velocity, pressure and the further variables of the run
- `:particles` - Stars, dark matter and tracers: position, velocity, mass, birth time
- `:gravity` - Gravitational potential and force fields
- `:clumps` - Structure identification data
- `:rt` - Radiative-transfer photon densities and fluxes
- `:sinks` - Sink particles: accreting point masses (see
  [Sink Data: First Inspection](01_sinks_First_Inspection.md))

```julia
using Mera
```

## Load the Data From Ramses

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

info = getinfo(300,  "$MERA_EXAMPLES/RAMSES/mw_L10");
gas  = gethydro(info, verbose=false, show_progress=false);
part = getparticles(info, verbose=false, show_progress=false);
grav = getgravity(info, verbose=false, show_progress=false);
# the same applies for clump-data...
```

## Store the Data Into JLD2 Files
The running number is taken from the original RAMSES outputs.

```julia
savedata(gas, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

!!! note
    Nothing was written. Without `fmode`, `savedata` only shows what it would store, so an existing
    file is safe. `fmode=:write` writes the file:

```julia
savedata(gas, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", fmode=:write);
```

Next to `output_00300.jld2`, Mera also writes `output_00300.jld2.meta.json`, its sidecar: a small
readable record of what the file holds and where it came from, with the snapshot, the SHA-256 of
the file and the Julia and Mera that ran. `readsidecar(file)` prints it; an `:append` below adds
each new data type to it. [Sharing Results & Sidecars](export_sidecars.md) explains it in full.

Add/Append further datatypes:

```julia
savedata(part, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", fmode=:append);
savedata(grav, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", fmode=:append);
```

!!! note
    Data in a file cannot be replaced. `fmode=:write` writes a new file, `fmode=:append` adds another
    data type to it.

## Overview of Stored Data

```julia
vd = viewdata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/")
```

Information about the content, etc. is returned in a dictionary.

Get a detailed tree-view of the data-file:

```julia
vd = viewdata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", showfull=true)
```

## Get Info
`infodata` is the counterpart of `getinfo` for Mera files. It loads the information about the simulation output:

```julia
info = infodata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

Here it took the `InfoType` that is stored with the hydro data. Name another data type to take it from there:

```julia
info = infodata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :particles);
```

## Load The Data from JLD2

### Full Data

```julia
gas = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :hydro);
```

```julia
typeof(gas)
```

```julia
part = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :particles);
```

```julia
typeof(part)
```

### Some Quantities Only
Name the quantities that you need, and `loaddata` reads only these, as `gethydro` and `getparticles` do.
The positions of the cells always come along. This takes less time and less memory: the density alone
needs 1.1 GB here, all quantities together need 2.3 GB.

```julia
gas_rho = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :hydro; vars=[:rho]);
```

The table holds the density and the positions, nothing else:

```julia
propertynames(gas_rho.data.columns)
```

Whatever Mera computes from these columns works as before, for example the mass, a region or a map of
the surface density:

```julia
msum(gas_rho, :Msol)
```

The temperature is made of the density and the pressure, so it needs `vars=[:rho, :p]`. A name that is
not in the file gives an error, which lists the names that are.

### Data Range
Complete data is loaded, and the selected subregion is returned:

```julia
gas = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :hydro,
                    xrange=[-10,10],
                    yrange=[-10,10], zrange=[-2,2],
                    center=[:boxcenter],
                    range_unit=:kpc);
```

## Convert RAMSES Output Into JLD2
`convertdata` reads every data type of an output (hydro, gravity, particles, clumps, RT and sinks) and stores them one after the other in one file. It returns the times and the memory of each step in a dictionary:

### Full Data

```julia
cvd = convertdata(300, path="$MERA_EXAMPLES/RAMSES/mw_L10",
                  fpath="$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

#### Timer
`convertdata` times every reading and writing step. Each entry is the time in seconds, the allocated bytes and the number of calls:

```julia
cvd
```

```julia
cvd["TimerOutputs"]["reading"]
```

```julia
cvd["TimerOutputs"]["writing"]
```

```julia
@time gas  = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :hydro);
@time part = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :particles);
```

!!! note
    Compare these times with the reading times above. In this run the RAMSES files came from an external disk, which
    took most of the time, and the new Mera file was still in the memory of the system. With all files in memory, the
    gas comes from the Mera file about five times faster than from the RAMSES output, 0.5 instead of 2.6 seconds, and
    the particles about ten times faster. From a disk, the smaller size of the Mera file counts as well.

#### Used Memory

```julia
cvd["size"]
```

!!! note
    The compressed Mera file takes much less disk space than the original RAMSES folder.

```julia
factor = cvd["size"]["folder"][1] / cvd["size"]["ondisc"][1]
```

### Selected Datatypes

```julia
cvd = convertdata(300, [:hydro, :particles],
                  path="$MERA_EXAMPLES/RAMSES/mw_L10",
                  fpath="$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

### What survives the round trip

A mera file stores the data **table**, not a reduced summary, so every column comes back exactly as
it was read from RAMSES, including the ones that identify *what* a particle is. `:family` and
`:tag` are ordinary columns and are written and read back unchanged, so particle-type selection
works identically on a mera file and on the original output:

```julia
parts = loaddata(3, "path/to/mera_files", :particles)
getparticlemask(parts, :tracer)      # same result as on the RAMSES output
getmask(parts, :family, ==(2.0))     # :family behaves like any other quantity
```

This is worth knowing before converting a large run: the conversion is lossless for selection
purposes, so you do not have to keep the original output around in order to separate dark matter
from stars, or tracers from either. The same applies to the values themselves, a round trip
reproduces the RAMSES read bit-for-bit, which is one of the properties Mera's own test suite
asserts on every snapshot of a public fixture.

## Compression

Mera files are compressed with LZ4, the only method that Mera offers. `compress=false` writes a file without compression.

!!! note "Other compressors"
    Scripts for older versions may pass `ZlibCompressor()` or `Bzip2Compressor()`. Mera accepts both, but
    writes LZ4 instead and prints a warning. The file does not become smaller with them.

| Argument | What you get |
|---|---|
| `compress=true` (or omitted) | LZ4, the default |
| `compress=false` | no compression |
| `ZlibCompressor()` / `Bzip2Compressor()` | accepted, but **substituted with LZ4** and a warning |
| any other JLD2-accepted filter | passed through to JLD2 unchanged |

A compressor that Mera cannot use does not stop the call. The file is written with LZ4, and a warning says so:

```julia
using Mera.CodecZlib
savedata(gas, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/",
            fmode=:write, compress=ZlibCompressor());
```

## Comments
Add a description to the files:

```julia
comment = "The simulation is...."
cvd = convertdata(300, [:hydro, :particles], comments=comment,
                  path="$MERA_EXAMPLES/RAMSES/mw_L10",
                  fpath="$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

```julia
comment = "The simulation is...."
savedata(gas, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", comments=comment, fmode=:write);
```

Load the comment (hydro) from JLD2 file:

```julia
vd = viewdata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", verbose=false);
```

```julia
vd["hydro"]["comments"]
```


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/07_multi_Mera_Files
