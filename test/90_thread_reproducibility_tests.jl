# 90_thread_reproducibility_tests.jl: what the thread count may and may not change.
#
# Every result is bit-identical when it is computed again with the same thread count. With another thread count
#   - most functions still give the same bits. Each task writes only into places of its own, and what is added up is
#     added by one task, in the order of the data. `_PLACES` says so for every file that uses threads, and
#     "Julia with other numbers of threads" shows it: thread_calls.jl gives the same with one thread and with many;
#   - off-axis and particle projections and volumerender split the data into one chunk per thread
#     and add the partial maps, so the order of that sum depends on the thread count. They agree
#     to round-off: about 1e-14 relative for densities and temperatures, more for a dispersion where it is
#     small (a difference of two close numbers), below 1e-15 absolute for volume-rendered colours.
#     With `max_threads=1` they give the same bits in a Julia with any number of threads.
# A change that breaks one of these is a real change in what users can repeat.

const _NT = min(Threads.nthreads(), 8)

# All files that use threads, and why the results do not depend on their number, or how much they do
const _PLACES = Dict(
    "threads.jl"                                   => "hands out the work, computes nothing",
    "table.jl"                                     => "each row is copied into its own place",
    "functions/miscellaneous.jl"                   => "each row has its own place in the mask",
    "functions/getvar/getvar_parts.jl"             => "each row has its own place in the result",
    "functions/regions/region_algebra.jl"          => "each row has its own fraction; the pieces of refined cells are joined in the order of the rows, then sorted",
    "functions/profile.jl"                         => "each row finds its own bin; one task adds up a bin, in the order of the rows",
    "functions/projection/projection.jl"           => "one task makes a frame of a movie",
    "functions/projection/projection_hydro.jl"     => "along an axis one task makes a map; off-axis each task has a grid of its own: equal to round-off",
    "functions/projection/projection_particles.jl" => "with :voronoi each pixel is added up by one task; else each task has a grid of its own: equal to round-off",
    "functions/projection/volumerender.jl"         => "each task has an image of its own: equal to round-off",
    "functions/clumpfind.jl"                       => "each clump has its own place",
    "functions/overview_amr.jl"                    => "whole numbers, and each file has its own column",
    "functions/data/export_hydro_to_vtk.jl"        => "each cell has its own corners",
    "functions/data/mera_convert.jl"               => "one task converts an output into a file of its own",
    "functions/ramses_writer/bisection.jl"         => "counts, smallest and largest values, and lists that are sorted afterwards",
    "functions/ramses_writer/cell_files.jl"        => "each file has its own place",
    "functions/ramses_writer/decomposition.jl"     => "each cell has its own place; counts, and lists that are sorted afterwards",
    "functions/ramses_writer/from_leaves.jl"       => "each cell and each level has its own place; counts",
    "functions/ramses_writer/local_tree.jl"        => "each rank has its own row",
    "functions/ramses_writer/particles.jl"         => "each particle has its own place, each rank its own file",
    "functions/ramses_writer/repartition.jl"       => "each rank has its own files",
    "functions/ramses_writer/tree.jl"              => "files are read side by side and merged in their order",
    "functions/ramses_writer/write_ramses.jl"      => "each particle has its own place, each rank its own files",
    "functions/ramses_writer/writeramses.jl"       => "each cell has its own place",
    "read_data/AMReX/reader_amrex.jl"              => "each box has its own place; in amrex_project a box goes into any image that is free: equal to round-off",
    "read_data/RAMSES/reader_amr.jl"               => "each task reads files that follow each other; the cells are joined in the order of the files, then sorted",
    "read_data/RAMSES/reader_cells.jl"             => "each cell has its own place in the sorted table",
    "read_data/RAMSES/reader_particles.jl"         => "each file has its own place; the particles are joined in the order of the files",
    "read_data/RAMSES/sorted_table.jl"             => "one task sorts a column",
)

@testset "every file that uses threads is listed" begin
    # a new one needs a line in `_PLACES`, and what it computes a call in thread_calls.jl
    src = joinpath(pkgdir(Mera), "src")
    threaded = r"@(spawn|threads)\b|_on_threads\(|_each_in_tasks\(|_map_parts\("
    files = [replace(relpath(joinpath(dir, file), src), '\\' => '/') for (dir, _, names) in walkdir(src) for file in names
             if endswith(file, ".jl") && occursin(threaded, read(joinpath(dir, file), String))]
    filter!(file -> !startswith(file, r"dev/|benchmarks/"), files)      # local modules, and code that measures
    @test sort(files) == sort(collect(keys(_PLACES)))
end

@testset "Julia with other numbers of threads: the same results, bit for bit" begin
    # Julia as a user starts it. With the options of this process, such as a measurement of the coverage, it takes minutes.
    julia, script = joinpath(Sys.BINDIR, Base.julia_exename()), joinpath(@__DIR__, "thread_calls.jl")
    calls(threads) = readlines(`$julia -t $threads --startup-file=no --project=$(Base.active_project()) $script`)
    # both at the same time, where the memory allows it: each takes up to 2 GB, and the Macs of GitHub have only 7
    one, many = asyncmap(calls, (1, 5); ntasks=(Sys.total_memory() > 10 * 2^30 ? 2 : 1))
    @test length(one) == length(many) > 40
    for (a, b) in zip(one, many)                                        # the name of a call and the fingerprint of its result,
        @test a == b                                                    # which must be the same with max_threads=1 and 2 of 5
    end
end

@testset "the help on threads is right" begin
    text = capture_stdout(show_threading_info)
    takes_limit(f) = any(m -> :max_threads in Base.kwarg_decl(m), methods(f))
    for f in (gethydro, getgravity, getparticles, getrt, getvar, projection, volumerender, profile, phase, subregion,
              shellregion, getmask, filterdata, clumpfind)
        @test occursin(string(nameof(f)), text) && takes_limit(f)
    end
    @test occursin("only profile3d has no such keyword", text) && !takes_limit(profile3d)
end

# same NaN pattern, and the finite values within `rtol` of each other
function _roundoff_equal(a, b; rtol)
    fa = isfinite.(a)
    fa == isfinite.(b) || return false
    return all(isapprox.(a[fa], b[fa]; rtol=rtol, atol=0.0) .| (a[fa] .== b[fa]))
end

@testset "each thread gets a chunk of similar work" begin
    # (work of cell i, number of cells, number of chunks)
    for (work, n, chunks) in ((i -> 1.0, 1000, 8), (i -> i <= 10 ? 1000.0 : 1.0, 10_000, 4),
                              (i -> Float64(i), 200_000, 8), (i -> 0.0, 5, 3), (i -> 1.0, 2, 8), (i -> 1.0, 0, 2))
        bounds = Mera._work_bounds(work, n, chunks)
        @test length(bounds) == chunks + 1 && issorted(bounds) && (bounds[1], bounds[end]) == (1, n + 1)
        share = [sum(work, bounds[t]:bounds[t+1]-1; init=0.0) for t in 1:chunks]
        @test maximum(share) <= 1.01 * sum(share) / chunks + maximum(work, 1:n; init=0.0)
    end
end

@testset "thread reproducibility" begin
    if _NT < 2
        @test_skip "needs more than one thread (started with $(Threads.nthreads()))"
    else
        gas = synthetic_clumps(; lmax=5).gas
        vars = [:sd, :rho, :vx, :vy]
        proj(t; kw...) = projection(gas, vars; max_threads=t, verbose=false, show_progress=false, kw...).maps

        @testset "axis-aligned projection: bit-identical at any thread count" begin
            a, b = proj(1), proj(_NT)
            @test all(isequal(a[k], b[k]) for k in vars)
        end

        @testset "off-axis projection: repeatable, and round-off across thread counts" begin
            a, b, c = proj(1; inclination=40, axis=:z), proj(_NT; inclination=40, axis=:z),
                      proj(_NT; inclination=40, axis=:z)
            @test all(isequal(b[k], c[k]) for k in vars)                    # same thread count
            @test all(_roundoff_equal(a[k], b[k]; rtol=1e-10) for k in vars)
        end

        @testset "quiet blocks on several threads leave the user's verbose setting alone" begin
            # Regression: _quietly saved and restored the global setting, so blocks that overlapped
            # on threads left it at `false` and silenced Mera for the rest of the session.
            for setting in (nothing, true)
                verbose(setting)
                inside = fill(false, 4 * _NT)                      # not a BitVector: threads write it
                Threads.@threads for k in eachindex(inside)
                    Mera._quietly() do
                        sleep(0.01 * (k % 3))                      # make the blocks overlap
                        inside[k] = !Mera.checkverbose(true)       # silent inside
                    end
                end
                @test all(inside)
                @test Mera.verbose_mode === setting && Mera.checkverbose(true)
            end
            verbose(nothing)
            frames = rotation_sequence(gas, :sd; angles=0:30:90, inclination=40, axis=:angmom,
                                       fov=0.3, parallel_frames=true)
            @test length(frames) == 4 && Mera.verbose_mode === nothing && Mera.checkverbose(true)
        end

        @testset "the frames of a movie use no more than max_threads threads" begin
            for parallel_frames in (false, true), max_threads in (1, 2)
                limit = min(max_threads, _NT)
                running = Threads.Atomic{Int}(0); most = Threads.Atomic{Int}(0); given = zeros(Int, 9)
                Mera._each_frame(length(given); parallel_frames, max_threads) do k, threads
                    Threads.atomic_max!(most, Threads.atomic_add!(running, 1) + 1)
                    sleep(0.002)
                    given[k] = threads
                    Threads.atomic_sub!(running, 1)
                end
                @test given == fill(parallel_frames ? 1 : limit, 9)          # each frame is made once
                @test 1 <= most[] <= (parallel_frames ? limit : 1)
            end
            view = (angles=[0, 40, 80], inclination=40, axis=:z, fov=0.3, res=16)
            all_threads = rotation_sequence(gas, :sd; view...)
            for kw in ((max_threads=1,), (max_threads=1, parallel_frames=true), (max_threads=2, parallel_frames=true))
                frames = rotation_sequence(gas, :sd; view..., kw...)
                @test all(a.maps[:sd] ≈ b.maps[:sd] for (a, b) in zip(frames, all_threads))
            end
        end

        @testset "volumerender: repeatable, and round-off across thread counts" begin
            kw = (scale=:linear, colorrange=(0.5, 2.0), opacity=(1.0, 1.0), verbose=false)
            ch(v) = Float64.(reinterpret(reshape, Float64, v.image))
            a = volumerender(gas, :rho; kw..., max_threads=1)
            b = volumerender(gas, :rho; kw..., max_threads=_NT)
            c = volumerender(gas, :rho; kw..., max_threads=_NT)
            @test isequal(b.image, c.image)
            @test maximum(abs.(ch(a) .- ch(b))) < 1e-14
        end

        if !DATA_AVAILABLE
            @test_skip "Simulation data not available"
        else
            ds = DATASETS[:spiral_clumps]
            info = getinfo(ds.output, ds.path; verbose=false)

            @testset "reading: bit-identical at any thread count (data)" begin
                g1 = gethydro(info; max_threads=1, verbose=false, show_progress=false)
                gn = gethydro(info; max_threads=_NT, verbose=false, show_progress=false)
                @test g1.data == gn.data
                pinfo = getinfo(1, DATASETS[:spiral_ugrid].path; verbose=false)
                p1 = getparticles(pinfo; max_threads=1, verbose=false, show_progress=false)
                pn = getparticles(pinfo; max_threads=_NT, verbose=false, show_progress=false)
                @test p1.data == pn.data

                pv = [:sd, :vx, :vy]
                pm(t) = projection(pn, pv; max_threads=t, verbose=false, show_progress=false).maps
                a, b, c = pm(1), pm(_NT), pm(_NT)
                @test all(isequal(b[k], c[k]) for k in pv)
                @test all(_roundoff_equal(a[k], b[k]; rtol=1e-10) for k in pv)
            end

            @testset "clumpfind: the same catalogue at any thread count (data)" begin
                g = gethydro(info; lmax=6, verbose=false, show_progress=false)
                rho = getvar(g, :rho, :nH)
                fin = ThresholdFoF(:rho; threshold=sort(rho)[round(Int, 0.99 * length(rho))],
                                   threshold_unit=:nH, linking_length=3 * g.boxlen / 2^g.lmax)
                key(cat) = [(c.n_members, c.mass, c.com) for c in cat.clumps]
                @test isequal(key(clumpfind(g, fin; max_threads=1)), key(clumpfind(g, fin; max_threads=_NT)))
            end
        end
    end
end

# More threads than files: the parallel particle reader left the result slots of idle threads
# unset, failed on them and read everything again with one thread, with a warning.
if PUBLIC_AVAILABLE
    @testset "particles: more threads than files" begin
        info = getinfo(1, PUBLIC_FIXTURES[:legacy_particles3d].path; verbose=false)
        @test info.ncpu < 4
        p1 = getparticles(info; max_threads=1, verbose=false, show_progress=false)
        p4 = @test_logs min_level=Base.CoreLogging.Warn getparticles(info; max_threads=4, verbose=true, show_progress=false)
        @test p1.data == p4.data
    end
end
