```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 07_multi_Mera_Files.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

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

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.15.0 | Julia 1.13.5 | 4 threads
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

```
[Mera]: 2026-12-30T16:16:54.328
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

## Store the Data Into JLD2 Files
The running number is taken from the original RAMSES outputs.

```julia
savedata(gas, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

```
[Mera]: 2026-12-30T16:17:35.985
Existing file: output_00300.jld2
Directory: /path/to/simulations/MERA-FILES/JLD2_files
Simulation: /path/to/simulations/RAMSES/mw_L10
-----------------------------------
merafile_version: 1.0  -  Simulation code: RAMSES
-----------------------------------
DataType: hydro  -  Data variables: (:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p, :scalar_00, :scalar_01)
-----------------------------------
I/O mode: nothing  -  Compression: false
Nothing is written. Give fmode=:write or fmode=:append to save the data.
-----------------------------------
-----------------------------------
Memory size: 2.321 GB (uncompressed)
-----------------------------------
```

!!! note
    Nothing was written. Without `fmode`, `savedata` only shows what it would store, so an existing
    file is safe. `fmode=:write` writes the file:

```julia
savedata(gas, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", fmode=:write);
```

```
[Mera]: 2026-12-30T16:17:38.575
Replace file: output_00300.jld2
Directory: /path/to/simulations/MERA-FILES/JLD2_files
Simulation: /path/to/simulations/RAMSES/mw_L10
-----------------------------------
merafile_version: 1.0  -  Simulation code: RAMSES
-----------------------------------
DataType: hydro  -  Data variables: (:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p, :scalar_00, :scalar_01)
-----------------------------------
I/O mode: write  -  Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
Mera  1.15.0
CodecZlib  0.7.9
CodecLz4  0.4.7
JLD2  0.6.8
CodecBzip2  0.8.5
[Mera] Hint: output_00300.jld2.meta.json records where output_00300.jld2 came from.
             readsidecar("output_00300.jld2") shows it; sidecar(false) stops writing them.
             (shown once per session; verbose(false) silences Mera's messages)
-----------------------------------
Memory size: 2.321 GB (uncompressed)
Total file size: 1.275 GB
-----------------------------------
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

```
[Mera]: 2026-12-30T16:17:52.306
Append to file: output_00300.jld2
Directory: /path/to/simulations/MERA-FILES/JLD2_files
Simulation: /path/to/simulations/RAMSES/mw_L10
-----------------------------------
merafile_version: 1.0  -  Simulation code: RAMSES
-----------------------------------
DataType: particles  -  Data variables: (:level, :x, :y, :z, :id, :family, :tag, :vx, :vy, :vz, :mass, :birth)
-----------------------------------
I/O mode: append  -  Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
Mera  1.15.0
CodecZlib  0.7.9
CodecLz4  0.4.7
JLD2  0.6.8
CodecBzip2  0.8.5
-----------------------------------
Memory size: 38.512 MB (uncompressed)
Total file size: 1.306 GB
-----------------------------------
[Mera]: 2026-12-30T16:17:58.007
Append to file: output_00300.jld2
Directory: /path/to/simulations/MERA-FILES/JLD2_files
Simulation: /path/to/simulations/RAMSES/mw_L10
-----------------------------------
merafile_version: 1.0  -  Simulation code: RAMSES
-----------------------------------
DataType: gravity  -  Data variables: (:level, :cx, :cy, :cz, :epot, :ax, :ay, :az)
-----------------------------------
I/O mode: append  -  Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
Mera  1.15.0
CodecZlib  0.7.9
CodecLz4  0.4.7
JLD2  0.6.8
CodecBzip2  0.8.5
-----------------------------------
Memory size: 1.688 GB (uncompressed)
Total file size: 2.158 GB
-----------------------------------
```

!!! note
    Data in a file cannot be replaced. `fmode=:write` writes a new file, `fmode=:append` adds another
    data type to it.

## Overview of Stored Data

```julia
vd = viewdata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/")
```

```
[Mera]: 2026-12-30T16:18:08.709
Mera-file output_00300.jld2 contains:
Datatype: hydro
merafile_version: 1.0
Compression: JLD2Lz4.Lz4Filter(0x40000000)
CodecBzip2: VersionNumber[v"0.8.5"]
CodecLz4: VersionNumber[v"0.4.7"]
JLD2compatible_versions: (lower = v"0.1.0", upper = v"0.3.0")
CodecZlib: VersionNumber[v"0.7.9"]
Mera: VersionNumber[v"1.15.0"]
merafile_version: 1.0
JLD2: VersionNumber[v"0.6.8"]
-------------------------
Memory: 2.3211674597114325 GB (uncompressed)
Datatype: particles
merafile_version: 1.0
Compression: JLD2Lz4.Lz4Filter(0x40000000)
CodecBzip2: VersionNumber[v"0.8.5"]
CodecLz4: VersionNumber[v"0.4.7"]
JLD2compatible_versions: (lower = v"0.1.0", upper = v"0.3.0")
CodecZlib: VersionNumber[v"0.7.9"]
Mera: VersionNumber[v"1.15.0"]
merafile_version: 1.0
JLD2: VersionNumber[v"0.6.8"]
-------------------------
Memory: 38.5115327835083 MB (uncompressed)
Datatype: gravity
merafile_version: 1.0
Compression: JLD2Lz4.Lz4Filter(0x40000000)
CodecBzip2: VersionNumber[v"0.8.5"]
CodecLz4: VersionNumber[v"0.4.7"]
JLD2compatible_versions: (lower = v"0.1.0", upper = v"0.3.0")
CodecZlib: VersionNumber[v"0.7.9"]
Mera: VersionNumber[v"1.15.0"]
merafile_version: 1.0
JLD2: VersionNumber[v"0.6.8"]
-------------------------
Memory: 1.6881437031552196 GB (uncompressed)
-----------------------------------
convert stat: false
-----------------------------------
Total file size: 2.158 GB
-----------------------------------
```

```
Dict{Any, Any} with 4 entries:
  "FileSize"  => (2.158, "GB")
  "hydro"     => Dict{Any, Any}("comments"=>nothing, "storage"=>Dict{Any, Any}(…
  "particles" => Dict{Any, Any}("comments"=>nothing, "storage"=>Dict{Any, Any}(…
  "gravity"   => Dict{Any, Any}("comments"=>nothing, "storage"=>Dict{Any, Any}(…
```

Information about the content, etc. is returned in a dictionary.

Get a detailed tree-view of the data-file:

```julia
vd = viewdata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", showfull=true)
```

```
[Mera]: 2026-12-30T16:18:10.307
Mera-file output_00300.jld2 contains:
 ├─📂 hydro
 │  ├─🔢 data
 │  ├─🔢 info
 │  └─📂 information
 │     ├─🔢 compression
 │     ├─🔢 comments
 │     ├─🔢 storage
 │     ├─🔢 memory
 │     └─📂 versions
 │        ├─🔢 merafile_version
 │        ├─🔢 JLD2compatible_versions
 │        ├─🔢 Mera
 │        ├─🔢 CodecZlib
 │        ├─🔢 CodecLz4
 │        ├─🔢 JLD2
 │        └─🔢 CodecBzip2
 ├─📂 particles
 │  ├─🔢 data
 │  ├─🔢 info
 │  └─📂 information
 │     ├─🔢 compression
 │     ├─🔢 comments
 │     ├─🔢 storage
 │     ├─🔢 memory
 │     └─📂 versions
 │        ├─🔢 merafile_version
 │        ├─🔢 JLD2compatible_versions
 │        ├─🔢 Mera
 │        ├─🔢 CodecZlib
 │        ├─🔢 CodecLz4
 │        ├─🔢 JLD2
 │        └─🔢 CodecBzip2
 └─📂 gravity
    ├─🔢 data
    ├─🔢 info
    └─📂 information
       ├─🔢 compression
       ├─🔢 comments
       ├─🔢 storage
       ├─🔢 memory
       └─📂 versions
          ├─🔢 merafile_version
          ├─🔢 JLD2compatible_versions
          ├─🔢 Mera
          ├─🔢 CodecZlib
          ├─🔢 CodecLz4
          ├─🔢 JLD2
          └─🔢 CodecBzip2
Datatype: hydro
merafile_version: 1.0
Compression: JLD2Lz4.Lz4Filter(0x40000000)
CodecBzip2: VersionNumber[v"0.8.5"]
CodecLz4: VersionNumber[v"0.4.7"]
JLD2compatible_versions: (lower = v"0.1.0", upper = v"0.3.0")
CodecZlib: VersionNumber[v"0.7.9"]
Mera: VersionNumber[v"1.15.0"]
merafile_version: 1.0
JLD2: VersionNumber[v"0.6.8"]
-------------------------
Memory: 2.3211674597114325 GB (uncompressed)
Datatype: particles
merafile_version: 1.0
Compression: JLD2Lz4.Lz4Filter(0x40000000)
CodecBzip2: VersionNumber[v"0.8.5"]
CodecLz4: VersionNumber[v"0.4.7"]
JLD2compatible_versions: (lower = v"0.1.0", upper = v"0.3.0")
CodecZlib: VersionNumber[v"0.7.9"]
Mera: VersionNumber[v"1.15.0"]
merafile_version: 1.0
JLD2: VersionNumber[v"0.6.8"]
-------------------------
Memory: 38.5115327835083 MB (uncompressed)
Datatype: gravity
merafile_version: 1.0
Compression: JLD2Lz4.Lz4Filter(0x40000000)
CodecBzip2: VersionNumber[v"0.8.5"]
CodecLz4: VersionNumber[v"0.4.7"]
JLD2compatible_versions: (lower = v"0.1.0", upper = v"0.3.0")
CodecZlib: VersionNumber[v"0.7.9"]
Mera: VersionNumber[v"1.15.0"]
merafile_version: 1.0
JLD2: VersionNumber[v"0.6.8"]
-------------------------
Memory: 1.6881437031552196 GB (uncompressed)
-----------------------------------
convert stat: false
-----------------------------------
Total file size: 2.158 GB
-----------------------------------
```

```
Dict{Any, Any} with 4 entries:
  "FileSize"  => (2.158, "GB")
  "hydro"     => Dict{Any, Any}("comments"=>nothing, "storage"=>Dict{Any, Any}(…
  "particles" => Dict{Any, Any}("comments"=>nothing, "storage"=>Dict{Any, Any}(…
  "gravity"   => Dict{Any, Any}("comments"=>nothing, "storage"=>Dict{Any, Any}(…
```

## Get Info
`infodata` is the counterpart of `getinfo` for Mera files. It loads the information about the simulation output:

```julia
info = infodata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

```
[Mera]: 2026-12-30T16:18:10.432
Use datatype: hydro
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

Here it took the `InfoType` that is stored with the hydro data. Name another data type to take it from there:

```julia
info = infodata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :particles);
```

```
[Mera]: 2026-12-30T16:18:11.040
Use datatype: particles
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

## Load The Data from JLD2

### Full Data

```julia
gas = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :hydro);
```

```
[Mera]: 2026-12-30T16:18:11.181
Open Mera-file output_00300.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Memory used for data table :2.3211673106998205 GB
-------------------------------------------------------
```

```julia
typeof(gas)
```

```
HydroDataType
```

```julia
part = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :particles);
```

```
[Mera]: 2026-12-30T16:18:15.257
Open Mera-file output_00300.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Memory used for data table :38.511685371398926 MB
-------------------------------------------------------
```

```julia
typeof(part)
```

```
PartDataType
```

### Some Quantities Only
Name the quantities that you need, and `loaddata` reads only these, as `gethydro` and `getparticles` do.
The positions of the cells always come along. This takes less time and less memory: the density alone
needs 1.1 GB here, all quantities together need 2.3 GB.

```julia
gas_rho = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :hydro; vars=[:rho]);
```

```
[Mera]: 2026-12-30T16:18:15.484
Open Mera-file output_00300.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Columns: level, cx, cy, cz, rho
Memory used for data table :1.0551204979419708 GB
-------------------------------------------------------
```

The table holds the density and the positions, nothing else:

```julia
propertynames(gas_rho.data.columns)
```

```
(:level, :cx, :cy, :cz, :rho)
```

Whatever Mera computes from these columns works as before, for example the mass, a region or a map of
the surface density:

```julia
msum(gas_rho, :Msol)
```

```
7.060719565110762e9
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

```
[Mera]: 2026-12-30T16:18:16.858
Open Mera-file output_00300.jld2:
center: [0.5, 0.5, 0.5] ==> [24.0 [kpc] :: 24.0 [kpc] :: 24.0 [kpc]]
domain:
xmin::xmax: 0.2916667 :: 0.7083333  	==> 14.0 [kpc] :: 34.0 [kpc]
ymin::ymax: 0.2916667 :: 0.7083333  	==> 14.0 [kpc] :: 34.0 [kpc]
zmin::zmax: 0.4583333 :: 0.5416667  	==> 22.0 [kpc] :: 26.0 [kpc]
Memory used for data table :580.3602504730225 MB
-------------------------------------------------------
```

## Convert RAMSES Output Into JLD2
`convertdata` reads every data type of an output (hydro, gravity, particles, clumps, RT and sinks) and stores them one after the other in one file. It returns the times and the memory of each step in a dictionary:

### Full Data

```julia
cvd = convertdata(300, path="$MERA_EXAMPLES/RAMSES/mw_L10",
                  fpath="$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

```
[Mera]: 2026-12-30T16:18:19.420
Requested datatypes: [:hydro, :gravity, :particles, :clumps, :rt, :sinks]
Max threads: 4 of 4 available
Threading applied to: hydro, gravity, particles, rt
Threading NOT applied to: clumps, sinks (single-threaded by design)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
reading/writing lmax: 10 of 10
-----------------------------------
Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
- hydro (threaded: max_threads=4)
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:22 (35.86 ms/it)
✓ File processing complete! Combining results...
- gravity (threaded: max_threads=4)
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:19 (30.94 ms/it)
✓ File processing complete! Combining results...
- particles (threaded: max_threads=4)
Progress: 100%|█████████████████████████████████████████| Time: 0:00:01
Final Statistics:
================
- total folder size: 5.682 GB
- selected data size: 5.68 GB
- size in memory: 4.047 GB
- compressed file size: 2.158 GB
- compression ratio: 0.38
- data reduction: 62.0%
- total processing time: 55.0 seconds
- effective threads: 4
```

#### Timer
`convertdata` times every reading and writing step. Each entry is the time in seconds, the allocated bytes and the number of calls:

```julia
cvd
```

```
Dict{Any, Any} with 5 entries:
  "viewdata"     => Dict{Any, Any}("FileSize"=>(2.158, "GB"), "hydro"=>Dict{Any…
  "threading"    => Dict{Any, Any}("threading_disabled_for"=>["clumps", "sinks"…
  "benchmark"    => Dict{Any, Any}("zrange"=>[missing, missing], "lmax_availabl…
  "TimerOutputs" => Dict{Any, Any}("writing"=>Dict{String, Any}("hydro"=>(3.788…
  "size"         => Dict{Any, Any}("folder"=>Any[6101111252, "Bytes"], "ondisc"…
```

```julia
cvd["TimerOutputs"]["reading"]
```

```
Dict{String, Any} with 3 entries:
  "hydro"     => (24.8328, 9094242896, 1)
  "particles" => (1.65506, 273926160, 1)
  "gravity"   => (21.2645, 6739944496, 1)
```

```julia
cvd["TimerOutputs"]["writing"]
```

```
Dict{String, Any} with 3 entries:
  "hydro"     => (3.78895, 2518480992, 1)
  "particles" => (0.299065, 98914176, 1)
  "gravity"   => (2.79476, 1838435616, 1)
```

```julia
@time gas  = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :hydro);
@time part = loaddata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", :particles);
```

```
[Mera]: 2026-12-30T16:19:23.496
Open Mera-file output_00300.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Memory used for data table :2.3211673106998205 GB
-------------------------------------------------------
  0.602131 seconds (37.03 k allocations: 4.649 GiB, 9.42% gc time)
[Mera]: 2026-12-30T16:19:24.133
Open Mera-file output_00300.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
Memory used for data table :38.511685371398926 MB
-------------------------------------------------------
  0.011202 seconds (36.76 k allocations: 148.271 MiB)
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

```
Dict{Any, Any} with 4 entries:
  "folder"   => Any[6101111252, "Bytes"]
  "ondisc"   => Any[2317604592, "Bytes"]
  "selected" => Any[6.09885e9, "Bytes"]
  "used"     => Any[4.34535e9, "Bytes"]
```

!!! note
    The compressed Mera file takes much less disk space than the original RAMSES folder.

```julia
factor = cvd["size"]["folder"][1] / cvd["size"]["ondisc"][1]
println("==============================================================================")
println("In this example, the disk space is reduced by a factor of $factor !!")
println("==============================================================================")
```

```
==============================================================================
In this example, the disk space is reduced by a factor of 2.6325074057326514 !!
==============================================================================
```

### Selected Datatypes

```julia
cvd = convertdata(300, [:hydro, :particles],
                  path="$MERA_EXAMPLES/RAMSES/mw_L10",
                  fpath="$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

```
[Mera]: 2026-12-30T16:19:24.224
Requested datatypes: [:hydro, :particles]
Max threads: 4 of 4 available
Threading applied to: hydro, gravity, particles, rt
Threading NOT applied to: clumps, sinks (single-threaded by design)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
reading/writing lmax: 10 of 10
-----------------------------------
Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
- hydro (threaded: max_threads=4)
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:27 (42.52 ms/it)
✓ File processing complete! Combining results...
- particles (threaded: max_threads=4)
Final Statistics:
================
- total folder size: 5.682 GB
- selected data size: 4.002 GB
- size in memory: 2.359 GB
- compressed file size: 1.306 GB
- compression ratio: 0.326
- data reduction: 77.0%
- total processing time: 43.3 seconds
- effective threads: 4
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

```
[Mera]: 2026-12-30T16:20:11.904
Replace file: output_00300.jld2
Directory: /path/to/simulations/MERA-FILES/JLD2_files
┌ Warning: This Mera build (JLD2 0.6) supports LZ4 compression only and uses LZ4 instead of ZlibCompressor.
└ @ Mera src/functions/data/data_save.jl:291
Simulation: /path/to/simulations/RAMSES/mw_L10
-----------------------------------
merafile_version: 1.0  -  Simulation code: RAMSES
-----------------------------------
DataType: hydro  -  Data variables: (:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p, :scalar_00, :scalar_01)
-----------------------------------
I/O mode: write  -  Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
Mera  1.15.0
CodecZlib  0.7.9
CodecLz4  0.4.7
JLD2  0.6.8
CodecBzip2  0.8.5
-----------------------------------
Memory size: 2.321 GB (uncompressed)
Total file size: 1.275 GB
-----------------------------------
```

## Comments
Add a description to the files:

```julia
comment = "The simulation is...."
cvd = convertdata(300, [:hydro, :particles], comments=comment,
                  path="$MERA_EXAMPLES/RAMSES/mw_L10",
                  fpath="$MERA_EXAMPLES/MERA-FILES/JLD2_files/");
```

```
[Mera]: 2026-12-30T16:20:25.450
Requested datatypes: [:hydro, :particles]
Max threads: 4 of 4 available
Threading applied to: hydro, gravity, particles, rt
Threading NOT applied to: clumps, sinks (single-threaded by design)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [kpc] :: 48.0 [kpc]
reading/writing lmax: 10 of 10
-----------------------------------
Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
- hydro (threaded: max_threads=4)
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:20 (31.95 ms/it)
✓ File processing complete! Combining results...
- particles (threaded: max_threads=4)
Final Statistics:
================
- total folder size: 5.682 GB
- selected data size: 4.002 GB
- size in memory: 2.359 GB
- compressed file size: 1.306 GB
- compression ratio: 0.326
- data reduction: 77.0%
- total processing time: 28.96 seconds
- effective threads: 4
```

```julia
comment = "The simulation is...."
savedata(gas, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", comments=comment, fmode=:write);
```

```
[Mera]: 2026-12-30T16:20:58.662
Replace file: output_00300.jld2
Directory: /path/to/simulations/MERA-FILES/JLD2_files
Simulation: /path/to/simulations/RAMSES/mw_L10
-----------------------------------
merafile_version: 1.0  -  Simulation code: RAMSES
-----------------------------------
DataType: hydro  -  Data variables: (:level, :cx, :cy, :cz, :rho, :vx, :vy, :vz, :p, :scalar_00, :scalar_01)
-----------------------------------
I/O mode: write  -  Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
Mera  1.15.0
CodecZlib  0.7.9
CodecLz4  0.4.7
JLD2  0.6.8
CodecBzip2  0.8.5
-----------------------------------
Memory size: 2.321 GB (uncompressed)
Total file size: 1.275 GB
-----------------------------------
```

Load the comment (hydro) from JLD2 file:

```julia
vd = viewdata(300, "$MERA_EXAMPLES/MERA-FILES/JLD2_files/", verbose=false);
```

```julia
vd["hydro"]["comments"]
```

```
"The simulation is...."
```
