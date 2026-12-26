
"""
    run_merafile_benchmark(path, output, num_repeats=10)

Time repeated reads of a compressed mera/JLD2 file and print the resulting statistics.

Used to produce the Mera-Files reading benchmark in the documentation. The file is read once before
the clock starts, so the times hold no compilation, and then `num_repeats` times: point it at a small
dataset.

Returns `(stats, t_total, t_hydro, t_gravity, t_particles)`: a `Dict` with the mean and the standard
deviation of each (`"hydro_mean"`, `"hydro_std"`, ..., `"total_mean"`, `"total_std"`), and the times of
all repetitions in seconds. They are `NaN` for data the file does not hold.
"""
function run_merafile_benchmark(path::String, output::Int, num_repeats::Int=10)
    parts   = (:hydro, :gravity, :particles)
    stored  = keys(viewdata(output, path; verbose=false))
    present = filter(p -> string(p) in stored, parts)
    isempty(present) && error("the MERA file of output $output in $path holds no hydro, gravity or particle data.")

    println("Reading the MERA file of output $output in $path $num_repeats times: ", join(present, ", "))
    foreach(p -> loaddata(output, path, p; verbose=false), present)           # compiles, not timed

    times = Dict(p => fill(NaN, num_repeats) for p in parts)
    for i in 1:num_repeats
        for p in present
            GC.gc()
            times[p][i] = @elapsed loaddata(output, path, p; verbose=false)
        end
        println("  $i: ", join(("$p $(round(times[p][i], digits=3)) s" for p in present), ", "))
    end
    total = [sum(times[p][i] for p in present) for i in 1:num_repeats]

    stats = Dict{String,Float64}()
    for (name, t) in ("total" => total, (string(p) => times[p] for p in parts)...)
        stats[name * "_mean"] = mean(t)
        stats[name * "_std"]  = num_repeats > 1 ? std(t) : 0.0
    end
    println("Mean of $num_repeats reads:")
    for name in ("total", string.(present)...)
        println("  ", rpad(name, 10), round(stats[name * "_mean"], digits=3), " s ± ", round(stats[name * "_std"], digits=3), " s")
    end
    return stats, total, times[:hydro], times[:gravity], times[:particles]
end
