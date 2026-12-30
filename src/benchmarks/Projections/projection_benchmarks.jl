################################################################################
#  projection_benchmarks.jl
#
#  How long projections of your data take, and what more threads gain:
#  benchmark_projection_hydro() times one variable and ten variables at every
#  thread count asked for and saves the results as CSV, JSON and text.
#
#  Origin: https://github.com/ManuelBehrendt/Mera.jl
#  Author: Manuel Behrendt
################################################################################

# The levels of the cells. Data of a uniform grid have no :level column: one level then.
_cell_levels(gas_data) = :level in colnames(gas_data.data) ? select(gas_data.data, :level) :
                         fill(gas_data.lmax, length(gas_data.data))

"""
    analyze_amr_structure(gas_data) → Dict

Print the number of cells, their levels and their memory, the context of a projection benchmark.

# Returns
A `Dict` with
- `total_cells`: the number of cells
- `data_size_gb`: the memory of the table, in GiB
- `level_range`: the lowest and the highest level with cells, `level_count` the number of levels
- `level_stats`: `count`, `percentage` and `relative_size` (cell size / box) of each level
- `complexity_factor`: the mean of `2^level` over the cells, i.e. of box size / cell size

```julia
gas   = gethydro(getinfo(300, "/path/to/simulation"))
stats = Mera.analyze_amr_structure(gas)
stats["level_range"]
```
"""
function analyze_amr_structure(gas_data)
    println("="^80)
    println("AMR STRUCTURE")
    println("="^80)

    total_cells = length(gas_data.data)
    data_size_gb = Base.summarysize(gas_data.data) / 1024^3   # sizeof() measures the wrapper, not the table
    levels = _cell_levels(gas_data)
    unique_levels = sort(unique(levels))
    println("Total cells: $total_cells, $(round(data_size_gb, digits=2)) GiB")

    println(@sprintf("%-8s %-12s %-12s %s", "Level", "Cells", "Percentage", "Cell size / box"))
    level_stats = Dict()
    for level in unique_levels
        n = count(==(level), levels)
        percentage = 100 * n / total_cells
        level_stats[level] = Dict("count" => n, "percentage" => percentage, "relative_size" => 2.0^(-level))
        println(@sprintf("%-8d %-12d %5.1f%%       1/%d", level, n, percentage, 2^level))
    end
    println("Variables: $(join(string.(colnames(gas_data.data)), ", "))")
    println("="^80)
    println()

    return Dict(
        "total_cells" => total_cells,
        "data_size_gb" => data_size_gb,
        "level_range" => extrema(levels),
        "level_count" => length(unique_levels),
        "level_stats" => level_stats,
        "complexity_factor" => sum(s["count"] * 2.0^level for (level, s) in level_stats) / total_cells
    )
end

"""
    perform_sanity_checks(gas_data) → Bool

Check that the data are complete enough for a projection benchmark, and print what was found.

The five checks: more than 1000 cells; the columns `:cx`, `:cy`, `:cz`, `:rho`, `:level`; densities
above 0 and below 1e10 (code units); cells that span more than 10 cells in each direction; at most 20
levels. Returns `true` when at least four of them pass.
"""
function perform_sanity_checks(gas_data)
    columns = colnames(gas_data.data)
    passed = 0
    function check(test, name)
        ok, words = try
            test()
        catch e
            false, "failed with $(typeof(e))"
        end
        println(ok ? "✅ " : "❌ ", name, ": ", words)
        passed += ok
    end
    println("SANITY CHECKS:")
    check("Cells") do
        n = length(gas_data.data)
        n > 1000, "$n"
    end
    check("Variables") do
        lacking = setdiff((:cx, :cy, :cz, :rho, :level), columns)
        isempty(lacking), isempty(lacking) ? "all there" : "missing $(join(lacking, ", "))"
    end
    check("Density") do
        low, high = extrema(select(gas_data.data, :rho))
        low > 0 && high < 1e10, "$low to $high"
    end
    check("Coordinates") do
        spans = map((:cx, :cy, :cz)) do c
            low, high = extrema(select(gas_data.data, c))
            high - low
        end
        all(>(10), spans), "span $(join(spans, " × ")) cells"
    end
    check("AMR levels") do
        low, high = extrema(_cell_levels(gas_data))
        high - low < 20, "$low to $high"
    end
    println("Passed: $passed of 5\n")
    return passed >= 4
end

# `n_runs` timed projections of `vars`, after one that is not timed because it compiles. Each run starts
# from a clean heap. Counted are the bytes the projection allocates and the garbage collection it causes
# itself. A run that fails is reported and left out of the statistics.
function _benchmark_projection(gas_data, vars, unit::Symbol, test_type::String, n_threads::Int, n_runs::Int)
    kw = (verbose=false, show_progress=false, max_threads=n_threads)
    try
        projection(gas_data, vars, unit; res=128, kw...)
    catch e
        println("    Warm-up failed: ", sprint(showerror, e))
    end

    times, memory, gc_times = Float64[], Float64[], Float64[]
    for run in 1:n_runs
        GC.gc()
        allocated, collecting = Base.gc_bytes(), Base.gc_num().total_time
        try
            elapsed = @elapsed projection(gas_data, vars, unit; kw...)
            push!(times, elapsed)
            push!(memory, (Base.gc_bytes() - allocated) / 1024^3)
            push!(gc_times, (Base.gc_num().total_time - collecting) / 1e9)
            println("    Run $run/$n_runs: $(round(elapsed, digits=3)) s, $(round(last(memory), digits=2)) GiB allocated")
        catch e
            println("    Run $run/$n_runs failed: ", sprint(showerror, e))
        end
    end

    n = length(times)
    average(v) = n > 0 ? mean(v) : NaN
    spread = n > 1 ? std(times) : n == 1 ? 0.0 : NaN
    return Dict(
        "n_threads" => n_threads, "test_type" => test_type, "n_runs" => n, "success_rate" => n / n_runs,
        "mean_time" => average(times), "std_time" => spread, "coefficient_variation" => spread / average(times),
        "min_time" => minimum(times; init=n > 0 ? Inf : NaN), "max_time" => maximum(times; init=n > 0 ? -Inf : NaN),
        "mean_memory" => average(memory), "mean_gc_time" => average(gc_times)
    )
end

const _BENCHMARK_VARIABLES = [:v, :σ, :σx, :σy, :σz, :vr_cylinder, :vϕ_cylinder, :σr_cylinder, :σϕ_cylinder, :cs]

"""
    benchmark_single_variable_projection(gas_data, n_threads::Int, n_runs::Int=10) → Dict

Time the projection of one variable, the surface density `:sd` in Msun/pc², along z.

One projection is made first and not counted, because it compiles. Along a box axis one thread adds up the
map of a variable, so a single variable is not expected to gain much from more threads.

# Returns
A `Dict` with
- `mean_time`, `std_time`, `min_time`, `max_time`: seconds
- `coefficient_variation`: `std_time / mean_time`; above about 0.05 the computer was busy with other work
- `mean_memory`: what one projection allocates, in GiB; `mean_gc_time`: seconds of garbage collection
- `success_rate`, `n_runs`: the fraction and the number of runs that did not fail
- `n_threads`, `test_type`

```julia
gas = gethydro(getinfo(300, "/path/to/simulation"))
r   = Mera.benchmark_single_variable_projection(gas, 1, 5)
r["mean_time"], r["coefficient_variation"]
```
"""
benchmark_single_variable_projection(gas_data, n_threads::Int, n_runs::Int=10) =
    _benchmark_projection(gas_data, :sd, :Msun_pc2, "single_variable", n_threads, n_runs)

"""
    benchmark_multi_variable_projection(gas_data, n_threads::Int, n_runs::Int=10) → Dict

Time the projection of ten variables in one call: `:v`, `:σ`, `:σx`, `:σy`, `:σz`, `:vr_cylinder`,
`:vϕ_cylinder`, `:σr_cylinder`, `:σϕ_cylinder` and `:cs`, in km/s, along z.

Each thread projects some of the variables, so this is the case that gains from threads. Returns the same
`Dict` as `benchmark_single_variable_projection`.

```julia
gas = gethydro(getinfo(300, "/path/to/simulation"))
one   = Mera.benchmark_multi_variable_projection(gas, 1, 5)
eight = Mera.benchmark_multi_variable_projection(gas, 8, 5)
one["mean_time"] / eight["mean_time"]          # the speedup of 8 threads
```
"""
benchmark_multi_variable_projection(gas_data, n_threads::Int, n_runs::Int=10) =
    _benchmark_projection(gas_data, _BENCHMARK_VARIABLES, :km_s, "multi_variable", n_threads, n_runs)

const _BENCHMARK_COLUMNS = ("n_threads", "test_type", "mean_time", "std_time", "min_time", "max_time", "mean_memory",
                            "mean_gc_time", "success_rate", "speedup", "efficiency", "n_runs")

"""
    save_benchmark_results(results::Dict, filename::String)

Write the results of [`benchmark_projection_hydro`](@ref) to `filename.csv`, `filename.json` and
`filename_summary.txt`.
"""
function save_benchmark_results(results::Dict, filename::String)
    base = replace(filename, r"\.[^./\\]*$" => "")
    isempty(dirname(base)) || mkpath(dirname(base))
    rows = eachindex(results["n_threads"])

    open(base * ".csv", "w") do io
        println(io, join(_BENCHMARK_COLUMNS, ","))
        for i in rows
            println(io, join((results[c][i] for c in _BENCHMARK_COLUMNS), ","))
        end
    end

    number(x) = x isa AbstractFloat && !isfinite(x) ? nothing : x               # JSON knows no NaN
    open(base * ".json", "w") do io
        JSON3.pretty(io, Dict(
            "metadata" => Dict("timestamp" => string(Dates.now()), "julia_version" => string(VERSION),
                               "hostname" => gethostname(),
                               "system_info" => Dict("cpu_threads" => Sys.CPU_THREADS, "julia_threads" => Threads.nthreads(),
                                                     "total_memory_gb" => round(Sys.total_memory() / 1024^3, digits=2))),
            "results" => [Dict(c => number(results[c][i]) for c in _BENCHMARK_COLUMNS) for i in rows]))
    end

    write(base * "_summary.txt", generate_summary_text(results))
    println("Results saved: $base.csv, $base.json, $(base)_summary.txt")
end

function generate_summary_text(results::Dict)
    io = IOBuffer()
    println(io, "HYDRO PROJECTION BENCHMARK SUMMARY")
    println(io, "="^50)
    println(io, "Date: $(Dates.now())")
    println(io, "Julia: $(VERSION), $(Threads.nthreads()) threads")
    println(io, "System: $(gethostname()), $(Sys.CPU_THREADS) cores, $(round(Sys.total_memory() / 1024^3, digits=2)) GiB RAM")
    println(io)
    println(io, @sprintf("%-8s %-16s %-12s %-8s %s", "Threads", "Test", "Time (s)", "Speedup", "Runs that worked"))
    for i in eachindex(results["n_threads"])
        t, s = results["mean_time"][i], results["speedup"][i]
        println(io, @sprintf("%-8d %-16s %-12s %-8s %.0f%%", results["n_threads"][i], results["test_type"][i],
                             isnan(t) ? "failed" : @sprintf("%.3f", t), isnan(s) ? "-" : @sprintf("%.2f", s),
                             100 * results["success_rate"][i]))
    end
    return String(take!(io))
end

"""
    benchmark_projection_hydro(gas_data, thread_counts::Vector{Int}, n_runs::Int=10, output_file::String="") → Dict

Time projections of your gas data at several thread counts, and save the results.

Two tests run at each thread count, both along z at the full resolution of the data:
- one variable: the surface density `:sd`. One thread adds up the map of a variable, so this one gains little from threads.
- ten variables in one call: `:v`, `:σ`, `:σx`, `:σy`, `:σz`, `:vr_cylinder`, `:vϕ_cylinder`, `:σr_cylinder`,
  `:σϕ_cylinder`, `:cs`. Each thread projects some of them.

# Arguments
- `gas_data`: gas data from [`gethydro`](@ref) or [`loaddata`](@ref).
- `thread_counts`: the thread counts to test, e.g. `[1, 2, 4, 8]`. The first one is the reference of the speedup, so
  begin with 1. Julia has to be started with as many threads (`julia -t 8`).
- `n_runs`: timed projections for each test.
- `output_file`: the name of the files to write, without an ending. By default `benchmark_results_<date and time>` in
  the current folder.

# Returns
A `Dict` with one entry per test in each of its vectors: `n_threads`, `test_type`, `mean_time`, `std_time`, `min_time`,
`max_time` (seconds), `coefficient_variation` (`std_time / mean_time`), `mean_memory` (GiB allocated by one projection),
`mean_gc_time`, `speedup`, `efficiency` (speedup per thread), `success_rate` and `n_runs`.

The same is written to `<output_file>.csv`, `<output_file>.json` and `<output_file>_summary.txt`.

```julia
gas = gethydro(getinfo(300, "/path/to/simulation"))
results = benchmark_projection_hydro(gas, [1, 2, 4, 8], 5, "my_bench")
```
"""
function benchmark_projection_hydro(gas_data, thread_counts::Vector{Int}, n_runs::Int=10, output_file::String="")
    println("="^80)
    println("HYDRO PROJECTION BENCHMARK")
    println("="^80)
    isempty(output_file) && (output_file = "benchmark_results_$(Dates.format(Dates.now(), "yyyymmdd_HHMMSS"))")

    analyze_amr_structure(gas_data)
    perform_sanity_checks(gas_data) || println("⚠️  Some checks failed, the benchmark runs nevertheless.\n")
    println("Thread counts: $(join(thread_counts, ", ")), $n_runs runs each, Julia $VERSION with $(Threads.nthreads()) threads")
    too_many = filter(>(Threads.nthreads()), thread_counts)
    isempty(too_many) || println("⚠️  Julia was started with $(Threads.nthreads()) threads: $(join(too_many, ", ")) will not be faster than that.")

    tests = (("one variable (:sd)", benchmark_single_variable_projection),
             ("$(length(_BENCHMARK_VARIABLES)) variables", benchmark_multi_variable_projection))
    results = Dict{String,Vector}(c => Any[] for c in (_BENCHMARK_COLUMNS..., "coefficient_variation"))
    for (words, test) in tests
        println("\n", words, "\n", "-"^60)
        reference = nothing                                   # threads and time of the first count that worked
        for n_threads in thread_counts
            println("  $n_threads threads")
            r = test(gas_data, n_threads, n_runs)
            reference === nothing && !isnan(r["mean_time"]) && (reference = (n_threads, r["mean_time"]))
            r["speedup"] = reference === nothing ? NaN : reference[2] / r["mean_time"]
            r["efficiency"] = reference === nothing ? NaN : r["speedup"] * reference[1] / n_threads
            for (column, values) in results
                push!(values, r[column])
            end
            isnan(r["mean_time"]) ? println("    all runs failed") :
                println("    mean $(round(r["mean_time"], digits=3)) s ± $(round(r["std_time"], digits=3)) s, ",
                        "speedup $(round(r["speedup"], digits=2))x")
        end
    end
    results = Dict(k => identity.(v) for (k, v) in results)   # concrete element types

    println("\n", "="^80)
    for (i, (words, _)) in enumerate(tests)
        rows = filter(j -> !isnan(results["mean_time"][j]), (1:length(thread_counts)) .+ (i - 1) * length(thread_counts))
        isempty(rows) && continue
        best = rows[argmin(results["mean_time"][rows])]
        println("Fastest, $words: $(results["n_threads"][best]) threads ($(round(results["mean_time"][best], digits=3)) s)")
    end
    save_benchmark_results(results, output_file)
    return results
end
