
# Export/Import Data (ASCII/Binary)

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `ExportImportData.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/examples/ExportImportData.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

This page writes Mera data to files with other Julia packages, as text and in binary form, and reads
it back.

!!! tip "One call for the common formats"
    Mera's own [`exportdata`](@ref) writes HDF5, CSV, NumPy, JSON and FITS files, with the units and a
    record of where the data came from: see [Exporting data](../exporting_data.md). Use the packages
    on this page when you want to build the file yourself.

Used packages:
- DelimitedFiles, Serialization: come with Julia
- IndexedTables, CodecZlib: come with Mera
- FileIO, CSVFiles, JLD: install them with `Pkg.add`

## Load The Data

```julia
using Mera
```

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

info = getinfo(400, "$MERA_EXAMPLES/RAMSES/manu_sim_sf_L14", verbose=false)
hydro = gethydro(info, :rho, smallr=1e-5, lmax=8)
particles = getparticles(info, :mass);

# All files of this page go to a fresh folder, and the page works inside it.
cd(mktempdir())
```

Define a function to preview the first lines of the created ASCII files:

```julia
function viewheader(filename, lines)
    open(filename) do f
        line = 1
        while line<=lines
            x = readline(f)
            println(x)
            line += 1
        end
    end
end
```

## Collect The Data For Export

```julia
# Get the cell and particle positions relative to the box-center
# Choose the relevant units
# The function getvar returns a dictionary containing a 1d-array for each quantity
hvals = getvar(hydro, [:x,:y,:z,:cellsize,:rho], [:kpc,:kpc,:kpc,:kpc,:g_cm3], center=[:boxcenter]);
pvals = getvar(particles, [:x,:y,:z,:mass], [:kpc,:kpc,:kpc,:Msol], center=[:boxcenter]);
```

```julia
hvals
```

```julia
pvals
```

## ASCII: DelimitedFiles Library

```julia
using DelimitedFiles
```

Save into an ASCII file with no header, comma separated:

```julia
open("simulation_hydro.csv", "w") do io
    writedlm(io, [hvals[:x] hvals[:y] hvals[:z] hvals[:cellsize] hvals[:rho]], ",")
end
```

Check the first lines in the file:

```julia
viewheader("simulation_hydro.csv", 5)
```

Use a different syntax; save into file with header and tab-separated values:

```julia
header = ["x/kpc" "y/kpc" "z/kpc" "cellsize/kpc" "rho/g_cm3"]
valsrray = [hvals[:x] hvals[:y] hvals[:z] hvals[:cellsize] hvals[:rho]] # Array with the columns
writedlm("simulation_hydro.dat", [header ; valsrray], "\t")
```

```julia
viewheader("simulation_hydro.dat", 5)
```

Write the particles data into an ASCII file with header:

```julia
header = ["x/kpc" "y/kpc" "z/kpc" "mass/Msol"]
valsrray = [pvals[:x] pvals[:y] pvals[:z] pvals[:mass]]
writedlm("simulation_particles.dat", [header ; valsrray], "\t")
```

```julia
viewheader("simulation_particles.dat", 5)
```

## ASCII: Save IndexedTables Database into a CSV-File with FileIO

```julia
using FileIO
```

Documentation: https://juliaio.github.io/FileIO.jl/stable/

Mera keeps the simulation data in a table of the package IndexedTables:

```julia
particles.data
```

```julia
FileIO.save("database_particles.csv", particles.data)
```

```julia
viewheader("database_particles.csv", 5)
```

Export selected variables from the datatable:

```julia
using Mera.IndexedTables
```

Documentation: https://github.com/JuliaData/IndexedTables.jl

```julia
FileIO.save("database_particles.csv", select(particles.data, (:x,:y,:mass)) )
```

```julia
viewheader("database_particles.csv", 5)
```

## Binary: Save Multiple Data into a JLD File
Documentation: https://github.com/JuliaIO/JLD.jl

Its successor JLD2 comes with Mera. [`savedata`](@ref) writes JLD2 files.

```julia
using JLD
```

```julia
jldopen("mydata.jld", "w") do file
    write(file, "hydro", hvals )
    write(file, "particles", pvals )
end
```

Open file for read and get an overview of the stored dataset:

```julia
file = jldopen("mydata.jld","r")
```

```julia
names(file)
```

```julia
hydrodata = read(file, "hydro")
```

```julia
particledata = read(file, "particles")
```

Compare stored with original data:

```julia
hydrodata == hvals
```

```julia
particledata == pvals
```

```julia
close(file)
```

## Binary: Compress Data into a gz-File

```julia
using Mera.CodecZlib, Serialization
```

Documentation: https://github.com/JuliaIO/CodecZlib.jl

!!! note "Not for long-term storage"
    `serialize` stores the data as Julia holds it in memory. Only the same Julia version is sure to
    read such a file again. For files to keep, take HDF5 or JLD2.

```julia
fo= GzipCompressorStream( open("sample-data.jls.gz", "w") ); serialize(fo, hvals); close(fo)
```

```julia
hydrodata1 = deserialize( GzipDecompressorStream( open("sample-data.jls.gz", "r") ) )
```

```julia
hydrodata1 == hvals
```

Prepare variable-array:

```julia
varsarray = [hvals[:x] hvals[:y] hvals[:z] hvals[:cellsize] hvals[:rho]]
```

```julia
fo= GzipCompressorStream( open("sample-data2.jls.gz", "w") ); serialize(fo, varsarray); close(fo)
```

Read the data again:

```julia
hydrodata2 = deserialize( GzipDecompressorStream( open("sample-data2.jls.gz", "r") ) )
```

Compare original with loaded data:

```julia
hydrodata2 == varsarray
```

Store array with header:

```julia
header = ["x/kpc" "y/kpc" "z/kpc" "cellsize/kpc" "rho/g_cm3"]
fo= GzipCompressorStream( open("sample-data3.jls.gz", "w") ); serialize(fo, [header ; varsarray]); close(fo)
```

```julia
hydrodata3 = deserialize( GzipDecompressorStream( open("sample-data3.jls.gz", "r") ) )
```

## Other File Formats
`exportdata` writes HDF5, NumPy and JLD2 files without another package, and FITS files after
`using FITSIO`.

- JLD2 https://github.com/JuliaIO/JLD2.jl
- HDF5 https://github.com/JuliaIO/HDF5.jl
- Numpy https://github.com/fhs/NPZ.jl
- FITS https://github.com/JuliaAstro/FITSIO.jl
- FITS https://github.com/emmt/EasyFITS.jl
- Matlab https://github.com/JuliaIO/MAT.jl
- GZip https://github.com/JuliaIO/GZip.jl


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/examples/ExportImportData
