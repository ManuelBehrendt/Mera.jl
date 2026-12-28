# conversion_benchmark.jl
#
# Every page in the performance documentation recommends converting a snapshot you
# touch more than once into a MERA file. That advice had no break-even behind it:
# the re-read speedup was measured, the cost of the conversion itself never was.
#
# This measures both halves on the user's own data, so the recommendation becomes a
# number rather than a slogan: after how many re-reads has converting paid for itself.

# What one read costs in memory. Three different things, reported separately because
# they answer different questions:
#   retained  : what the result holds afterwards. Both paths end with the SAME data in
#               memory, so this is a check that the comparison is fair, not a saving.
#   allocated : total bytes churned through during the read. This is where the two
#               differ: RAMSES parsing needs per-file buffers for every one of the
#               (often thousands of) Fortran files, the MERA path deserialises one table.
#   gctime    : garbage collection the read provoked, which is the cost of that churn.
# Resident set size right now, in bytes. Sys.maxrss() is a high-water mark that never
# falls, so it cannot compare two operations inside one process: the second always
# inherits the first one's peak. Current RSS does fall after a collection, so sampling
# it during each read gives peaks that can honestly be put side by side.
# Linux exposes it in /proc; elsewhere this returns NaN and the peak is simply not shown.
function _current_rss()
    @static if Sys.islinux()
        try
            fields = split(read("/proc/self/statm", String))
            return parse(Float64, fields[2]) * Float64(Sys.PAGESIZE)
        catch
            return NaN
        end
    else
        return NaN
    end
end

# Run `f`, sampling RSS while it works, and report time, allocation, GC and peak memory.
function _read_cost(f)
    GC.gc()
    live0  = Base.gc_live_bytes()
    # gc_bytes() is the monotonic total-allocated counter, which is what @allocated
    # uses. gc_num().allocd resets at every collection, so differencing it across a
    # read that triggers GC reports near zero.
    alloc0 = Base.gc_bytes()
    gc0    = Base.gc_num().total_time
    rss0   = _current_rss()

    peak    = Threads.Atomic{Float64}(isnan(rss0) ? 0.0 : rss0)
    sampling = Threads.Atomic{Bool}(true)
    sampler = isnan(rss0) ? nothing : Threads.@spawn begin
        while sampling[]
            r = _current_rss()
            isnan(r) || (peak[] = max(peak[], r))
            sleep(0.05)
        end
    end

    t = @elapsed f()

    sampling[] = false
    sampler === nothing || wait(sampler)
    gc1    = Base.gc_num().total_time
    alloc1 = Base.gc_bytes()
    live1  = Base.gc_live_bytes()
    return (time=t,
            retained  = Float64(live1 - live0),
            allocated = Float64(alloc1 - alloc0),
            gctime    = (gc1 - gc0) / 1e9,
            peak_rss  = isnan(rss0) ? NaN : peak[],
            rss_delta = isnan(rss0) ? NaN : peak[] - rss0)
end

_fmt_bytes(b) = !isfinite(b) ? "n/a" :
    b >= 1024^3 ? string(round(b/1024^3, digits=2), " GB") :
    b >= 1024^2 ? string(round(b/1024^2, digits=1), " MB") :
                  string(round(b/1024,   digits=1), " KB")

_fmt_secs(t) = t >= 1 ? string(round(t, digits=2), " s") :
                        string(round(t*1000, digits=1), " ms")

# total bytes under a directory; 0.0 when it is not there
function _dirsize(dir::AbstractString)
    isdir(dir) || return 0.0
    total = 0.0
    for (root, _, files) in walkdir(dir), f in files
        total += filesize(joinpath(root, f))
    end
    return total
end

"""
    benchmark_conversion(path, output; merapath, components, runs=3, verbose=true)

Measure what converting a snapshot to a MERA file costs, and how quickly that cost
is repaid by faster re-reads.

Reads `output` from the RAMSES simulation in `path`, writes it out with
[`savedata`](@ref), then reads it back `runs` times. Reports the one-off conversion
cost, the warm re-read time, and the **break-even**: the number of re-reads after
which converting was worth it.

The break-even is the number to act on. Below it, read the RAMSES output directly.
Above it, convert.

# Keywords
- `merapath`: where to write the MERA file. It stays there, so you can go on with it; with `lmax`
  or a selection it holds only that part of the output. A MERA file of this output that is already
  in the folder is not touched, the benchmark then writes into the subfolder `benchmark`. Defaults
  to a temporary directory, which Julia deletes when it ends.
- `components`: which of `:hydro`, `:gravity`, `:particles` to include. Defaults to
  every component the snapshot actually has, so a run without gravity is fine.
- `lmax`, and any selection keyword (`xrange`, `center`, `range_unit`), forwarded to
  the readers. Without them the conversion reads the whole box, which on a large
  snapshot is slow and not comparable with a sweep that was capped.
- `runs`: how many times to read the MERA file back. The first is reported separately,
  the warm figure is the minimum of the rest.
- `verbose`: print the report. The values are returned either way.

# Returns
A `NamedTuple` with `read_time`, `write_time`, `convert_total`, `first_read`,
`warm_read`, `size_ramses`, `size_mera`, `size_ratio`, `breakeven`, `components` and `merafile`.
`breakeven` is `NaN` when the MERA file is not faster to read, as on a very small snapshot.

```julia
# on your own simulation
benchmark_conversion("/path/to/simulation", 300)

# or on a public test simulation, to see what it reports
path = download_testdata("sedov3d_amr")
benchmark_conversion(path, 7)
```

!!! warning "This loads the snapshot into memory"
    All requested components are held at once, so the peak is roughly the size of the
    snapshot in memory. On a large output, pass `components=[:hydro]` first.

See also: [`run_reading_benchmark`](@ref), [`run_merafile_benchmark`](@ref).

`max_threads` limits the threads used; `0` (the default) uses all available threads, at most the
allocated CPUs.
"""
function benchmark_conversion(path::AbstractString, output::Int;
                              merapath::AbstractString=mktempdir(),
                              components=nothing,
                              runs::Int=3,
                              max_threads::Int=0,
                              lmax=missing,
                              verbose::Bool=true,
                              kwargs...)
    verbose = checkverbose(verbose)
    nthr = max_threads > 0 ? min(max_threads, Threads.nthreads()) :
                             min(Threads.nthreads(), allocated_cpus())
    info = getinfo(output, string(path), verbose=false)

    # Create the destination rather than failing after the read: a path like
    # /scratch/merafiles usually does not exist yet on a server. A file that is already
    # there may be the user's own, with other data or more levels: it is never replaced.
    filename = "output_$(lpad(output, 5, '0')).jld2"
    isfile(joinpath(merapath, filename)) && (merapath = joinpath(merapath, "benchmark"))
    mkpath(merapath)
    mfile = joinpath(merapath, filename)

    # Only convert what the snapshot has. Asking for an absent component would throw
    # in the middle of a timed section.
    avail = Symbol[]
    info.hydro     && push!(avail, :hydro)
    info.gravity   && push!(avail, :gravity)
    info.particles && push!(avail, :particles)
    comps = components === nothing ? avail : intersect(Symbol.(components), avail)
    isempty(comps) && error("output $output in $path has none of the requested components. " *
                            "Available: $(isempty(avail) ? "none" : join(avail, ", ")).")

    verbose && println("\n", "="^64,
                       "\nConversion benchmark: output $output",
                       "\n  threads    : ", nthr,
                       ismissing(lmax) ? "" : "\n  lmax       : $lmax",
                       "\n  components : ", join(comps, ", "),
                       "\n  MERA file  : ", mfile, "\n", "="^64)

    # One untimed read of every component first. Without it the RAMSES side carries
    # first-call compilation, which inflates the ratio enormously on a small snapshot:
    # an unwarmed run on a 2 MB fixture reports several hundred x, none of which is the
    # file format. It also brings the files into the page cache, where the MERA file
    # written below lies as well.
    verbose && println("\nWarm-up read (not timed) ...")
    for c in comps
        _read_component(info, string(c), nthr, lmax; kwargs...)
        GC.gc()
    end

    # read the RAMSES output, which is the cost conversion has to beat
    verbose && println("Reading from the RAMSES output ...")
    loaded = Dict{Symbol,Any}()
    rss0 = Sys.maxrss()
    ramses_cost = _read_cost() do
        for c in comps
            loaded[c] = _read_component(info, string(c), nthr, lmax; kwargs...)
        end
    end
    read_time  = ramses_cost.time
    ramses_rss = Float64(Sys.maxrss() - rss0)
    verbose && @printf("  %s, allocated %s, GC %s\n", _fmt_secs(read_time),
                       _fmt_bytes(ramses_cost.allocated), _fmt_secs(ramses_cost.gctime))

    # savedata and loaddata need the same courtesy as the readers: their first calls in a
    # session are dominated by compilation, which would otherwise push the break-even far
    # too high on a small snapshot. A few rows compile the same code as the whole table.
    mktempdir() do warmdir
        for (i, c) in enumerate(comps)
            obj = loaded[c]
            few = _copy_with_data(obj, _subset_table_keyed(obj.data, (1:length(obj.data)) .<= 100))
            savedata(few, warmdir, i == 1 ? :write : :append, verbose=false, sidecar=false)
            loaddata(output, warmdir, c, verbose=false)
        end
    end

    verbose && println("Writing the MERA file ...")
    write_time = @elapsed for (i, c) in enumerate(comps)
        savedata(loaded[c], merapath, i == 1 ? :write : :append, verbose=false,
                 sidecar=false)              # time the write alone, not the sidecar's SHA-256
    end
    verbose && @printf("  %.2f s\n", write_time)

    empty!(loaded); GC.gc()

    verbose && println("Reading the MERA file back, $runs times ...")
    back = Float64[]
    mera_cost = nothing
    for i in 1:runs
        cost = _read_cost() do
            for c in comps
                loaddata(output, merapath, c, verbose=false)
            end
        end
        push!(back, cost.time)
        # keep the cheapest run's memory figures, matching how the warm time is taken
        if mera_cost === nothing || cost.time < mera_cost.time
            mera_cost = cost
        end
        verbose && @printf("  read %d: %s, allocated %s\n", i,
                           _fmt_secs(cost.time), _fmt_bytes(cost.allocated))
        GC.gc()
    end
    first_read = first(back)
    warm_read  = length(back) > 1 ? minimum(back[2:end]) : first_read

    # Compare like with like. The whole snapshot directory is the wrong denominator:
    # converting hydro means you needed the hydro files AND the amr files that describe
    # the grid, but not gravity, particles, sinks or RT. Charging those to the RAMSES
    # side inflates the saving.
    size_ramses = try
        so = storageoverview(info, verbose=false)
        needed = Symbol[:amr]                       # every field component needs the grid
        for c in comps
            c === :hydro     && push!(needed, :hydro)
            c === :gravity   && push!(needed, :gravity)
            c === :particles && push!(needed, :particle)
        end
        v = sum(Float64(get(so, k, 0.0)) for k in unique(needed))
        v > 0 ? v : _dirsize(joinpath(string(path), "output_$(lpad(output,5,'0'))"))
    catch
        _dirsize(joinpath(string(path), "output_$(lpad(output,5,'0'))"))
    end
    size_mera = isfile(mfile) ? Float64(filesize(mfile)) : NaN

    # A cap only makes the two sides incomparable when it actually removes levels.
    # lmax == levelmax is a no-op, and suppressing the percentage there hides a
    # comparison that is perfectly fair.
    capped = !ismissing(lmax) && lmax < info.levelmax

    # Converting costs (read + write) once. Each later re-read saves (read - warm).
    saving    = read_time - warm_read
    breakeven = saving > 0 ? (read_time + write_time) / saving : NaN

    if verbose
        println("\n", "-"^64)
        @printf("  read from RAMSES     : %10s\n", _fmt_secs(read_time))
        @printf("  savedata write       : %10s\n", _fmt_secs(write_time))
        @printf("  one-off conversion   : %10s\n", _fmt_secs(read_time + write_time))
        @printf("  MERA re-read (warm)  : %10s   (%.1fx faster)\n",
                _fmt_secs(warm_read), warm_read > 0 ? read_time / warm_read : NaN)
        if isfinite(size_mera) && size_ramses > 0
            @printf("  size on disk         : %10s -> %s%s\n",
                    _fmt_bytes(size_ramses), _fmt_bytes(size_mera),
                    capped ? "" : @sprintf("  (%.0f%% smaller)",
                                            100 * (1 - size_mera/size_ramses)))
            if capped
                println("    (no percentage: the RAMSES files hold every level, the MERA file")
                println("     only the levels up to lmax=$lmax, so the two are not comparable)")
            end
        end
        println("-"^64)
        println("  Memory to get the same data into RAM:")
        @printf("    allocated, RAMSES  : %10s\n", _fmt_bytes(ramses_cost.allocated))
        @printf("    allocated, MERA    : %10s", _fmt_bytes(mera_cost.allocated))
        if ramses_cost.allocated > 0 && mera_cost.allocated > 0
            @printf("   (%.1fx less churn)", ramses_cost.allocated / mera_cost.allocated)
        end
        println()
        @printf("    GC time, RAMSES    : %10s\n", _fmt_secs(ramses_cost.gctime))
        @printf("    GC time, MERA      : %10s\n", _fmt_secs(mera_cost.gctime))
        if isfinite(ramses_cost.peak_rss) && isfinite(mera_cost.peak_rss)
            @printf("    peak RSS, RAMSES   : %10s\n", _fmt_bytes(ramses_cost.peak_rss))
            @printf("    peak RSS, MERA     : %10s", _fmt_bytes(mera_cost.peak_rss))
            mera_cost.peak_rss > 0 && @printf("   (%.1fx lower)",
                                              ramses_cost.peak_rss / mera_cost.peak_rss)
            println()
        end
        if ramses_cost.allocated > 0
            @printf("    allocated per byte on disk, RAMSES: %.1fx\n",
                    ramses_cost.allocated / max(size_ramses, 1))
        end
        println("-"^64)
        println("  Compilation is not counted: everything was called once before the clock started.")
        if isfinite(breakeven)
            @printf("  Converting pays for itself after %.1f re-reads.\n", breakeven)
            println("  Below that, read the RAMSES output directly.")
        else
            println("  No speedup measured here, so converting does not pay back.")
            println("  Expected on a small snapshot: the per-file parsing cost that the")
            println("  MERA format avoids is only a small share of the total.")
        end
        println("="^64, "\n")
    end

    return (read_time=read_time, write_time=write_time,
            ramses_allocated=ramses_cost.allocated, mera_allocated=mera_cost.allocated,
            ramses_gctime=ramses_cost.gctime,       mera_gctime=mera_cost.gctime,
            ramses_peak_rss=ramses_cost.peak_rss,   mera_peak_rss=mera_cost.peak_rss,
            ramses_retained=ramses_cost.retained,   mera_retained=mera_cost.retained,
            ramses_rss=ramses_rss,
            convert_total=read_time + write_time,
            first_read=first_read, warm_read=warm_read,
            size_ramses=size_ramses, size_mera=size_mera,
            size_ratio=(size_ramses > 0 ? size_mera/size_ramses : NaN),
            breakeven=breakeven, components=comps, merafile=mfile)
end
