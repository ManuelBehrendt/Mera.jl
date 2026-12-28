```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 07_1_multi_Mera_Files_Converter.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# Converting Old Mera Files

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `07_1_multi_Mera_Files_Converter.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/07_1_multi_Mera_Files_Converter.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


`batch_convert_mera` writes a whole folder of older Mera files again, in the current format. It works on several files at the same time and watches the memory while it runs.

!!! note "Usually you do not need this"
    Mera reads the files of older versions directly: `loaddata`, `infodata` and `viewdata` work on them without extra steps, see [Mera Files](07_multi_Mera_Files.md). Convert them when you want a whole archive in one format, for example before you share it.

With each file it does the following:

- It reads everything in the file and brings the stored types to their current form.
- It writes the data into a new file, with the compression that Mera uses today, and a [sidecar](export_sidecars.md) next to it.
- The new file gets its name only when it is complete. An interrupted run leaves no half-written file.
- The old file stays as it is.

One thing can be missing in the new file: the statistics that an old [`convertdata`](@ref) stored next to the data, its times and sizes. Mera leaves them out if today's packages cannot read them.

This page runs on the small test run `timeseries_sedov3d`. `convertdata` first writes three Mera files, then `batch_convert_mera` converts them. Everything goes to a temporary folder.

## Setup

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

using Mera
run  = joinpath(MERA_EXAMPLES, "RAMSES/timeseries_sedov3d")   # RAMSES outputs output_00001 … output_00013

jld_dir = mktempdir()                          # all .jld2 output goes here
println("RAMSES source : ", run)
println("JLD2 target   : ", jld_dir)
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
RAMSES source : /path/to/simulations/RAMSES/timeseries_sedov3d
JLD2 target   : /tmp/jl_RRT4P2
```

## Step 1, convert a RAMSES output to a Mera file

`convertdata(output; datatypes, path, fpath)` reads RAMSES output `output` from `path` and
writes `output_<n>.jld2` into `fpath`. The Sedov run is hydro-only, so we request `[:hydro]`.

```julia
convertdata(1, datatypes=[:hydro], path=run, fpath=jld_dir)

jld_file = joinpath(jld_dir, "output_00001.jld2")
println("wrote          : ", jld_file)
println("size           : ", round(filesize(jld_file)/1024^2, digits=2), " MB")
```

```
[Mera]: 2026-12-27T23:04:34.482
Requested datatypes: [:hydro]
Max threads: 4 of 4 available
Threading applied to: hydro, gravity, particles, rt
Threading NOT applied to: clumps, sinks (single-threaded by design)
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
reading/writing lmax: 6 of 6
-----------------------------------
Compression: JLD2Lz4.Lz4Filter(0x40000000)
-----------------------------------
- hydro (threaded: max_threads=4)
Processing files: 100%|██████████████████████████████████████████████████| Time: 0:00:00 ( 0.62  s/it)
✓ File processing complete! Combining results...
Final Statistics:
================
- total folder size: 2.159 MB
- selected data size: 2.148 MB
- size in memory: 2.279 MB
- compressed file size: 142.109 KB
- compression ratio: 0.065
- data reduction: 93.6%
- total processing time: 5.94 seconds
- effective threads: 4
[Mera] Hint: output_00001.jld2.meta.json records where output_00001.jld2 came from.
             readsidecar("output_00001.jld2") shows it; sidecar(false) stops writing them.
             (shown once per session; verbose(false) silences Mera's messages)
wrote          : /tmp/jl_RRT4P2/output_00001.jld2
size           : 0.16 MB
```

Inspect the written file with `viewdata` and read it back with `loaddata`, the round-trip
gives back an ordinary Mera hydro object.

```julia
viewdata(1, jld_dir)

gas = loaddata(1, jld_dir, :hydro)
println("cells loaded   : ", length(gas.data))
println("total mass     : ", round(msum(gas, :Msol), sigdigits=4), " Msol")
```

```
[Mera]: 2026-12-27T23:04:47.580
Mera-file output_00001.jld2 contains:
Datatype: hydro
merafile_version: 1.0
Compression: JLD2Lz4.Lz4Filter(0x40000000)
CodecBzip2: VersionNumber[v"0.8.5"]
CodecLz4: VersionNumber[v"0.4.7"]
JLD2compatible_versions: (lower = v"0.1.0", upper = v"0.3.0")
CodecZlib: VersionNumber[v"0.7.8"]
Mera: VersionNumber[v"1.13.0"]
merafile_version: 1.0
JLD2: VersionNumber[v"0.6.8"]
-------------------------
Memory: 2.278545379638672 MB (uncompressed)
-----------------------------------
convert stat: true
-----------------------------------
Total file size: 165.345 KB
-----------------------------------
[Mera]: 2026-12-27T23:04:48.076
Open Mera-file output_00001.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
Memory used for data table :2.2764320373535156 MB
-------------------------------------------------------
cells loaded   : 32768
total mass     : 6.284e-35 Msol
```

### Convert a few outputs (a small loop)

`convertdata` is per-output; loop over a handful of output numbers to build a small archive
of Mera files. We keep it to three outputs to stay tiny on disk.

```julia
for n in 1:3
    convertdata(n, datatypes=[:hydro], path=run, fpath=jld_dir, verbose=false)
end
made = sort(filter(f -> endswith(f, ".jld2"), readdir(jld_dir)))
println("mera files     : ", made)
```

```
✓ File processing complete! Combining results...
✓ File processing complete! Combining results...
✓ File processing complete! Combining results...
mera files     : ["output_00001.jld2", "output_00002.jld2", "output_00003.jld2"]
```

## Step 2: convert the archive with `batch_convert_mera`

`batch_convert_mera(input_dir, output_dir, start_output, end_output)` looks for files with names such as `output_00100.jld2` in `input_dir`, takes those with a number in the range, and writes them into `output_dir`. Other files are ignored.

| Argument | Default | Meaning |
| :-- | :-- | :-- |
| `input_dir` | required | folder with the old files |
| `output_dir` | required | folder for the new files, created if needed |
| `start_output`, `end_output` | required | first and last output number |
| `requested_threads` | all Julia threads | how many files are converted at the same time, at most |
| `safety_margin` | `0.8` | the part of the memory that may be in use, 0 to 1 |
| `min_threads`, `max_threads` | `1`, `64` | limits for the number of threads |
| `skip_existing` | `true` | leave out files that are already in `output_dir` |
| `show_confirmation` | `true` | ask before it starts |
| `compress` | LZ4 | `false` writes files without compression |
| `sidecar` | `true` | write a sidecar next to each file |

### Which settings to take

Each thread holds one whole file in memory, uncompressed. So the memory decides how many files can be converted at the same time.

- **Large files or little memory:** few threads, for example `requested_threads=2`. A lower `safety_margin`, for example `0.6`, starts fewer threads and warns earlier.
- **Small files and much memory:** all threads. A higher `safety_margin`, for example `0.9`, uses more of the memory.
- **Convert everything again:** `skip_existing=false`.

`interactive_mera_converter(input_dir, output_dir)` asks you for the range and the number of threads.

### This example

`show_confirmation=false` starts the conversion without a question:

```julia
converted_dir = mktempdir()

results = batch_convert_mera(
    jld_dir,            # input: the .jld2 files from step 1
    converted_dir,     # output: cleanly re-saved files
    1, 3;              # output-number range
    requested_threads = 1,
    safety_margin     = 0.8,
    skip_existing     = true,
    show_confirmation = false,
)

println()
println("return dict    : ", results)
println("converted dir  : ", sort(readdir(converted_dir)))
```

```
================================================================================
Safe Multithreaded JLD2 Batch Converter with Safety Margin Monitoring
================================================================================
Input directory:  /tmp/jl_RRT4P2
Output directory: /tmp/jl_YbFwPo
Output range:     1 to 3
System Memory Information:
  Total memory: 32.0 GB
  Available memory: 19.8 GB
  Current usage: 38.0%
  Safety limit: 80.0%
  ✅ Current memory usage within safety margin
Requested threads: 1
Recommended thread count (with safety margin): 1
Files to be converted (3 total):
  - output_00001.jld2 (output 1)
  - output_00002.jld2 (output 2)
  - output_00003.jld2 (output 3)
Starting multithreaded conversion with safety margin monitoring...
[3/3] Processing: output_00003.jld2 100%|█████████████████████| Time: 0:00:00 ( 0.27  s/it)
================================================================================
Conversion Summary with Safety Margin Report
================================================================================
Files processed:          3
Successfully converted:   3
Failed conversions:       0
Skipped files:            0
Safety margin violations: 0
Total conversion time:    0.9 seconds
Average time per file:    0.3 seconds
Threads used:             1
Final memory usage:       37.0%
✅ No safety margin violations detected during conversion.
System resources were well within limits. You could potentially use more threads for faster processing.
Conversion complete!
return dict    : Dict{String, Real}("skipped" => 0, "final_memory_usage_percent" => 37.0, "conversion_time" => 0.8993971347808838, "failed" => 0, "success" => 3, "threads_used" => 1, "safety_violations" => 0)
converted dir  : ["output_00001.jld2", "output_00001.jld2.meta.json", "output_00002.jld2", "output_00002.jld2.meta.json", "output_00003.jld2", "output_00003.jld2.meta.json"]
```

Next to each converted file the listing shows its sidecar, such as `output_00001.jld2.meta.json`:
a small readable record of what the file holds, where its data came from and which file it was
converted from, see [Sharing Results & Sidecars](export_sidecars.md). `convertdata` above wrote
one for each file in `jld_dir` too.

The returned `Dict` summarises the run, keys include `"success"`, `"failed"`,
`"skipped"`, `"safety_violations"`, `"conversion_time"`, `"threads_used"`, and
`"final_memory_usage_percent"`.

```julia
for k in ("success", "failed", "skipped", "safety_violations", "threads_used")
    haskey(results, k) && println(rpad(k, 20), " => ", results[k])
end
```

```
success              => 3
failed               => 0
skipped              => 0
safety_violations    => 0
threads_used         => 1
```

Confirm the re-saved files load identically to the originals.

```julia
g0 = loaddata(1, jld_dir,        :hydro)
g1 = loaddata(1, converted_dir,  :hydro)
println("cells  (orig / converted) : ", length(g0.data), " / ", length(g1.data))
println("mass   (orig / converted) : ",
        round(msum(g0, :Msol), sigdigits=6), " / ",
        round(msum(g1, :Msol), sigdigits=6))
```

```
[Mera]: 2026-12-27T23:04:51.098
Open Mera-file output_00001.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
Memory used for data table :2.2764320373535156 MB
-------------------------------------------------------
[Mera]: 2026-12-27T23:04:51.105
Open Mera-file output_00001.jld2:
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [cm] :: 0.5 [cm]
Memory used for data table :2.2764320373535156 MB
-------------------------------------------------------
cells  (orig / converted) : 32768 / 32768
mass   (orig / converted) : 6.28425e-35 / 6.28425e-35
```

The new folder holds the same data in the current format. The rest of this page is for large archives.

## When the memory gets short

Before it starts, `batch_convert_mera` compares the used memory with `safety_margin`. It takes a quarter fewer threads if less than 40 % of the memory is left below this limit, and half of them if less than 20 % is left.

It looks again before and after it reads each file. Above the limit it frees memory and prints a warning, but it does not stop. If you see such warnings, take fewer threads, convert fewer files per call, or close other programs. A higher `safety_margin` only moves the limit.

## When a file fails

A file that cannot be converted is reported with the reason, and the others go on. The returned `Dict` counts it in `"failed"`.

| Message | What to do |
| :-- | :-- |
| `OUT OF MEMORY` | take fewer threads |
| `FAILED to convert`, with a reason | often the file was cut off or damaged: take it from your backup |

After an interruption or a failure, run the same call again. With `skip_existing=true` it converts only the files that are missing.

## Before you delete the old files

Compare one or two files as in the last step above, and keep the old ones until you have done that. A conversion needs as much free disk space as the new files take, about the size of the old ones.
