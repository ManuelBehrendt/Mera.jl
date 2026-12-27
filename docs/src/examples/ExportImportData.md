```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: ExportImportData.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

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

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.12.1 | Julia 1.13.5 | 4 threads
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

```
[Mera]: Get hydro data: 2026-12-26T16:06:38.554
Key vars=(:level, :cx, :cy, :cz)
Using var(s)=(1,) = (:rho,)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
📊 Processing Configuration:
   Total CPU files available: 2048
   Files to be processed: 2048
   Compute threads: 4
   GC threads: 4
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:16 ( 7.95 ms/it)
✓ File processing complete! Combining results...
✓ Data combination complete!
Final data size: 849332 cells, 1 variables
Creating Table from 849332 cells with max 4 threads...
✓ Table created in 0.103 seconds
Memory used for data table :32.40007495880127 MB
-------------------------------------------------------
[Mera]: Get particle data: 2026-12-26T16:06:55.626
Using threaded processing with 4 threads
Key vars=(:level, :x, :y, :z, :id)
Using var(s)=(4,) = (:mass,)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Processing 2048 CPU files using 4 threads
Mode: Threaded processing
Combining results from 4 thread(s)...
Found 5.089390e+05 particles
Memory used for data table :19.415205001831055 MB
-------------------------------------------------------
```

```julia
println("Cells: ", length(hydro.data))
println("Particles: ", length(particles.data))
```

```
Cells: 849332
Particles: 508939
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

```
viewheader (generic function with 1 method)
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

```
Dict{Any, Any} with 5 entries:
  :cellsize => [0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75  …  …
  :y        => [-23.625, -23.625, -23.625, -23.625, -23.625, -23.625, -23.625, …
  :rho      => [6.76838e-28, 6.76838e-28, 6.76838e-28, 6.76838e-28, 6.76838e-28…
  :z        => [-23.625, -22.875, -22.125, -21.375, -20.625, -19.875, -19.125, …
  :x        => [-23.625, -23.625, -23.625, -23.625, -23.625, -23.625, -23.625, …
```

```julia
pvals
```

```
Dict{Any, Any} with 4 entries:
  :y    => [-1.61146, -1.62178, 4.75372, -1.24878, -7.76153, 4.20839, -19.4014,…
  :z    => [0.571021, -2.41557, 0.819119, 7.56815, -0.24087, 6.96603, -0.499869…
  :mass => [11357.5, 11357.5, 11357.5, 11357.5, 11357.5, 11357.5, 11357.5, 1135…
  :x    => [-23.9954, -23.8909, -23.7618, -23.7286, -23.6874, -23.685, -23.6717…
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

```
-23.625000000015312,-23.625000000015312,-23.625000000015312,0.7500000000004861,6.768382184513761e-28
-23.625000000015312,-23.625000000015312,-22.875000000014825,0.7500000000004861,6.768382184513761e-28
-23.625000000015312,-23.625000000015312,-22.12500000001434,0.7500000000004861,6.768382184513761e-28
-23.625000000015312,-23.625000000015312,-21.375000000013856,0.7500000000004861,6.768382184513761e-28
-23.625000000015312,-23.625000000015312,-20.62500000001337,0.7500000000004861,6.768382184513761e-28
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

```
x/kpc	y/kpc	z/kpc	cellsize/kpc	rho/g_cm3
-23.625000000015312	-23.625000000015312	-23.625000000015312	0.7500000000004861	6.768382184513761e-28
-23.625000000015312	-23.625000000015312	-22.875000000014825	0.7500000000004861	6.768382184513761e-28
-23.625000000015312	-23.625000000015312	-22.12500000001434	0.7500000000004861	6.768382184513761e-28
-23.625000000015312	-23.625000000015312	-21.375000000013856	0.7500000000004861	6.768382184513761e-28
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

```
x/kpc	y/kpc	z/kpc	mass/Msol
-23.99537052722593	-1.6114560809257696	0.5710214849797175	11357.466103037832
-23.890934094787724	-1.6217803782716511	-2.4155721048718055	11357.466103037832
-23.76178902277973	4.753723953408543	0.8191190992572908	11357.466103037832
-23.728634361690048	-1.2487757321941146	7.568145104292731	11357.466103037832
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

```
Table with 508939 rows, 6 columns:
level  x           y        z        id      mass
───────────────────────────────────────────────────────
6      0.00462947  22.3885  24.571   327957  1.13606e-5
6      0.109066    22.3782  21.5844  116193  1.13606e-5
6      0.238211    28.7537  24.8191  194252  1.13606e-5
6      0.271366    22.7512  31.5681  130805  1.13606e-5
6      0.312574    16.2385  23.7591  162174  1.13606e-5
6      0.314957    28.2084  30.966   320052  1.13606e-5
6      0.328337    4.59858  23.5001  292889  1.13606e-5
6      0.420712    27.6688  26.5735  102940  1.13606e-5
6      0.509144    33.1737  23.9789  183902  1.13606e-5
6      0.565516    25.9409  26.0579  342278  1.13606e-5
6      0.587289    9.60231  23.8477  280020  1.13606e-5
6      0.592878    25.5519  21.3079  64182   1.13606e-5
⋮
14     37.6271     25.857   23.8833  437164  1.13606e-5
14     37.6299     25.8403  23.9383  421177  1.13606e-5
14     37.6301     25.8502  23.9361  478941  1.13606e-5
14     37.6326     25.8544  23.9383  428429  1.13606e-5
14     37.6528     25.8898  23.9928  467148  1.13606e-5
14     37.6643     25.9061  23.9945  496129  1.13606e-5
14     37.6813     25.8743  23.9789  435636  1.13606e-5
14     37.7207     25.8623  23.8775  476398  1.13606e-5
14     38.173      25.8862  23.7978  347919  1.13606e-5
14     38.1738     25.8914  23.7979  403094  1.13606e-5
14     38.1739     25.8905  23.7992  381503  1.13606e-5
```

```julia
FileIO.save("database_particles.csv", particles.data)
```

```julia
viewheader("database_particles.csv", 5)
```

```
"level","x","y","z","id","mass"
6,0.004629472789625229,22.388543919075275,24.571021484979347,327957,1.1360607549574087e-5
6,0.1090659052277639,22.3782196217294,21.58442789512976,116193,1.1360607549574087e-5
6,0.2382109772356709,28.753723953405462,24.81911909925676,194252,1.1360607549574087e-5
6,0.271365638325332,22.751224267806695,31.568145104287826,130805,1.1360607549574087e-5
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

```
"x","y","mass"
0.004629472789625229,22.388543919075275,1.1360607549574087e-5
0.1090659052277639,22.3782196217294,1.1360607549574087e-5
0.2382109772356709,28.753723953405462,1.1360607549574087e-5
0.271365638325332,22.751224267806695,1.1360607549574087e-5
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

```
Julia data file version 0.1.3: mydata.jld
```

```julia
names(file)
```

```
2-element Vector{String}:
 "hydro"
 "particles"
```

```julia
hydrodata = read(file, "hydro")
```

```
Dict{Any, Any} with 5 entries:
  :x        => [-23.625, -23.625, -23.625, -23.625, -23.625, -23.625, -23.625, …
  :y        => [-23.625, -23.625, -23.625, -23.625, -23.625, -23.625, -23.625, …
  :rho      => [6.76838e-28, 6.76838e-28, 6.76838e-28, 6.76838e-28, 6.76838e-28…
  :z        => [-23.625, -22.875, -22.125, -21.375, -20.625, -19.875, -19.125, …
  :cellsize => [0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75  …  …
```

```julia
particledata = read(file, "particles")
```

```
Dict{Any, Any} with 4 entries:
  :y    => [-1.61146, -1.62178, 4.75372, -1.24878, -7.76153, 4.20839, -19.4014,…
  :z    => [0.571021, -2.41557, 0.819119, 7.56815, -0.24087, 6.96603, -0.499869…
  :mass => [11357.5, 11357.5, 11357.5, 11357.5, 11357.5, 11357.5, 11357.5, 1135…
  :x    => [-23.9954, -23.8909, -23.7618, -23.7286, -23.6874, -23.685, -23.6717…
```

Compare stored with original data:

```julia
hydrodata == hvals
```

```
true
```

```julia
particledata == pvals
```

```
true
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

```
Dict{Any, Any} with 5 entries:
  :x        => [-23.625, -23.625, -23.625, -23.625, -23.625, -23.625, -23.625, …
  :y        => [-23.625, -23.625, -23.625, -23.625, -23.625, -23.625, -23.625, …
  :rho      => [6.76838e-28, 6.76838e-28, 6.76838e-28, 6.76838e-28, 6.76838e-28…
  :z        => [-23.625, -22.875, -22.125, -21.375, -20.625, -19.875, -19.125, …
  :cellsize => [0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75  …  …
```

```julia
hydrodata1 == hvals
```

```
true
```

Prepare variable-array:

```julia
varsarray = [hvals[:x] hvals[:y] hvals[:z] hvals[:cellsize] hvals[:rho]]
```

```
849332×5 Matrix{Float64}:
 -23.625   -23.625    -23.625    0.75    6.76838e-28
 -23.625   -23.625    -22.875    0.75    6.76838e-28
 -23.625   -23.625    -22.125    0.75    6.76838e-28
 -23.625   -23.625    -21.375    0.75    6.76838e-28
 -23.625   -23.625    -20.625    0.75    6.76838e-28
 -23.625   -23.625    -19.875    0.75    6.76838e-28
 -23.625   -23.625    -19.125    0.75    6.76838e-28
 -23.625   -23.625    -18.375    0.75    6.76838e-28
 -23.625   -23.625    -17.625    0.75    6.76838e-28
 -23.625   -23.625    -16.875    0.75    6.76838e-28
 -23.625   -23.625    -16.125    0.75    6.76838e-28
 -23.625   -23.625    -15.375    0.75    6.76838e-28
 -23.625   -23.625    -14.625    0.75    6.76838e-28
   ⋮
  16.0313    3.84375    0.09375  0.1875  7.42296e-27
  16.0313    3.84375    0.28125  0.1875  7.36427e-27
  16.0313    3.84375    0.46875  0.1875  7.3881e-27
  16.0313    3.84375    0.65625  0.1875  7.38911e-27
  16.0313    4.03125   -0.65625  0.1875  8.43709e-27
  16.0313    4.03125   -0.46875  0.1875  8.07774e-27
  16.0313    4.03125   -0.28125  0.1875  7.64466e-27
  16.0313    4.03125   -0.09375  0.1875  7.51972e-27
  16.0313    4.03125    0.09375  0.1875  7.37844e-27
  16.0313    4.03125    0.28125  0.1875  7.34329e-27
  16.0313    4.03125    0.46875  0.1875  7.37793e-27
  16.0313    4.03125    0.65625  0.1875  7.38445e-27
```

```julia
fo= GzipCompressorStream( open("sample-data2.jls.gz", "w") ); serialize(fo, varsarray); close(fo)
```

Read the data again:

```julia
hydrodata2 = deserialize( GzipDecompressorStream( open("sample-data2.jls.gz", "r") ) )
```

```
849332×5 Matrix{Float64}:
 -23.625   -23.625    -23.625    0.75    6.76838e-28
 -23.625   -23.625    -22.875    0.75    6.76838e-28
 -23.625   -23.625    -22.125    0.75    6.76838e-28
 -23.625   -23.625    -21.375    0.75    6.76838e-28
 -23.625   -23.625    -20.625    0.75    6.76838e-28
 -23.625   -23.625    -19.875    0.75    6.76838e-28
 -23.625   -23.625    -19.125    0.75    6.76838e-28
 -23.625   -23.625    -18.375    0.75    6.76838e-28
 -23.625   -23.625    -17.625    0.75    6.76838e-28
 -23.625   -23.625    -16.875    0.75    6.76838e-28
 -23.625   -23.625    -16.125    0.75    6.76838e-28
 -23.625   -23.625    -15.375    0.75    6.76838e-28
 -23.625   -23.625    -14.625    0.75    6.76838e-28
   ⋮
  16.0313    3.84375    0.09375  0.1875  7.42296e-27
  16.0313    3.84375    0.28125  0.1875  7.36427e-27
  16.0313    3.84375    0.46875  0.1875  7.3881e-27
  16.0313    3.84375    0.65625  0.1875  7.38911e-27
  16.0313    4.03125   -0.65625  0.1875  8.43709e-27
  16.0313    4.03125   -0.46875  0.1875  8.07774e-27
  16.0313    4.03125   -0.28125  0.1875  7.64466e-27
  16.0313    4.03125   -0.09375  0.1875  7.51972e-27
  16.0313    4.03125    0.09375  0.1875  7.37844e-27
  16.0313    4.03125    0.28125  0.1875  7.34329e-27
  16.0313    4.03125    0.46875  0.1875  7.37793e-27
  16.0313    4.03125    0.65625  0.1875  7.38445e-27
```

Compare original with loaded data:

```julia
hydrodata2 == varsarray
```

```
true
```

Store array with header:

```julia
header = ["x/kpc" "y/kpc" "z/kpc" "cellsize/kpc" "rho/g_cm3"]
fo= GzipCompressorStream( open("sample-data3.jls.gz", "w") ); serialize(fo, [header ; varsarray]); close(fo)
```

```julia
hydrodata3 = deserialize( GzipDecompressorStream( open("sample-data3.jls.gz", "r") ) )
```

```
849333×5 Matrix{Any}:
    "x/kpc"     "y/kpc"     "z/kpc"   "cellsize/kpc"   "rho/g_cm3"
 -23.625     -23.625     -23.625     0.75             6.76838e-28
 -23.625     -23.625     -22.875     0.75             6.76838e-28
 -23.625     -23.625     -22.125     0.75             6.76838e-28
 -23.625     -23.625     -21.375     0.75             6.76838e-28
 -23.625     -23.625     -20.625     0.75             6.76838e-28
 -23.625     -23.625     -19.875     0.75             6.76838e-28
 -23.625     -23.625     -19.125     0.75             6.76838e-28
 -23.625     -23.625     -18.375     0.75             6.76838e-28
 -23.625     -23.625     -17.625     0.75             6.76838e-28
 -23.625     -23.625     -16.875     0.75             6.76838e-28
 -23.625     -23.625     -16.125     0.75             6.76838e-28
 -23.625     -23.625     -15.375     0.75             6.76838e-28
   ⋮
  16.0313      3.84375     0.09375   0.1875           7.42296e-27
  16.0313      3.84375     0.28125   0.1875           7.36427e-27
  16.0313      3.84375     0.46875   0.1875           7.3881e-27
  16.0313      3.84375     0.65625   0.1875           7.38911e-27
  16.0313      4.03125    -0.65625   0.1875           8.43709e-27
  16.0313      4.03125    -0.46875   0.1875           8.07774e-27
  16.0313      4.03125    -0.28125   0.1875           7.64466e-27
  16.0313      4.03125    -0.09375   0.1875           7.51972e-27
  16.0313      4.03125     0.09375   0.1875           7.37844e-27
  16.0313      4.03125     0.28125   0.1875           7.34329e-27
  16.0313      4.03125     0.46875   0.1875           7.37793e-27
  16.0313      4.03125     0.65625   0.1875           7.38445e-27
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
