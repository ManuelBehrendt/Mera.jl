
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
```

## Step 1, convert a RAMSES output to a Mera file

`convertdata(output; datatypes, path, fpath)` reads RAMSES output `output` from `path` and
writes `output_<n>.jld2` into `fpath`. The Sedov run is hydro-only, so we request `[:hydro]`.

```julia
convertdata(1, datatypes=[:hydro], path=run, fpath=jld_dir)

jld_file = joinpath(jld_dir, "output_00001.jld2")
```

Inspect the written file with `viewdata` and read it back with `loaddata`, the round-trip
gives back an ordinary Mera hydro object.

```julia
viewdata(1, jld_dir)

gas = loaddata(1, jld_dir, :hydro)
```

### Convert a few outputs (a small loop)

`convertdata` is per-output; loop over a handful of output numbers to build a small archive
of Mera files. We keep it to three outputs to stay tiny on disk.

```julia
for n in 1:3
    convertdata(n, datatypes=[:hydro], path=run, fpath=jld_dir, verbose=false)
end
made = sort(filter(f -> endswith(f, ".jld2"), readdir(jld_dir)))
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

Confirm the re-saved files load identically to the originals.

```julia
g0 = loaddata(1, jld_dir,        :hydro)
g1 = loaddata(1, converted_dir,  :hydro)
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


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/07_1_multi_Mera_Files_Converter
