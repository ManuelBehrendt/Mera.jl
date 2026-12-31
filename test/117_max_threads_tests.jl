# 117_max_threads_tests.jl: max_threads in getvar, getmask, filterdata, subregion, shellregion, profile, phase (DATA-FREE)
# ======================================================================================================================
# `max_threads` is the most threads that a call may use. That the results do not depend on it is shown in test 90, which
# makes these calls with several limits and compares them bit by bit (thread_calls.jl). Here: does the limit hold? The
# columns of the data note the tasks that read them. With `max_threads=1` this is the task of the call and no other.

using Random

const _ROW_READERS, _ROW_READERS_LOCK = Set{Task}(), ReentrantLock()

struct _NotedColumn{T} <: AbstractVector{T}
    values::Vector{T}
end
Base.size(c::_NotedColumn) = size(c.values)
Base.@propagate_inbounds function Base.getindex(c::_NotedColumn, i::Int)
    i % 1024 == 1 && lock(() -> push!(_ROW_READERS, current_task()), _ROW_READERS_LOCK)
    return c.values[i]
end

@testset "max_threads limits a call, whatever it does" begin
    n = 64^3                                                       # two parts for the threads
    F = synthetic_clumps(; lmax=5); rng = MersenneTwister(5)
    cells = vec(collect(Iterators.product(1:64, 1:64, 1:64)))
    place = (level=fill(6, n), cx=getindex.(cells, 1), cy=getindex.(cells, 2), cz=getindex.(cells, 3))
    velocity = (vx=randn(rng, n), vy=randn(rng, n), vz=randn(rng, n))
    points = (id=collect(1:n), level=fill(6, n), x=rand(rng, n), y=rand(rng, n), z=rand(rng, n), velocity...,
              mass=rand(rng, n))
    noted(columns, pkey) = Mera.IndexedTables.table(map(_NotedColumn, columns); pkey, presorted=true, copy=false)

    F.info.levelmin = F.info.levelmax = 6
    gas = F.gas; gas.lmin = gas.lmax = 6
    gas.data = noted((; place..., rho=exp.(randn(rng, n)), velocity..., p=rand(rng, n)), collect(keys(place)))
    stars = F.particles; stars.data = noted(points, [:id])
    mesh = deepcopy(stars); mesh.data = noted((; points..., volume=fill(1 / n, n), rho=rand(rng, n)), [:id])
    gravity = Mera.GravDataType()
    gravity.data = noted((; place..., epot=-rand(rng, n), ax=velocity.vx, ay=velocity.vy, az=velocity.vz),
                         collect(keys(place)))
    clumps, sinks = Mera.ClumpDataType(), Mera.SinkDataType()
    clumps.data = noted((index=points.id, peak_x=points.x, peak_y=points.y, peak_z=points.z, mass_cl=points.mass), [:index])
    sinks.data = noted((id=points.id, msink=points.mass, x=points.x, y=points.y, z=points.z), [:id])
    for data in (gravity, clumps, sinks), name in (:info, :lmin, :lmax, :boxlen, :ranges, :scale)
        hasfield(typeof(data), name) && setfield!(data, name, getfield(gas, name))
    end

    quiet, middle = (verbose=false,), (center=[:bc], range_unit=:standard)
    ball = sphere(0.3; middle...)
    calls = Pair{String,Function}[
        "getvar" => (; limit...) -> getvar(gas, [:T, :r_sphere], [:K, :kpc]; center=[:bc], limit...),
        "getvar, one quantity" => (; limit...) -> getvar(stars, :v, :km_s; limit...),
        "getvar, gravity with gas" => (; limit...) -> getvar(gravity, gas, :Fg; limit...),
        "getmask, condition" => (; limit...) -> getmask(gas, Above(:T, 1e3; unit=:K) & !Below(:rho, 0.5); limit...),
        "getmask, function" => (; limit...) -> getmask(stars, :r_sphere, <(0.3); center=[:bc], limit...),
        "getmask, region" => (; limit...) -> (getmask(gas, ball; limit...), getmask(stars, ball; limit...)),
        "filterdata" => (; limit...) -> filterdata(gas, Above(:T, 1e3; unit=:K); quiet..., limit...),
        "filterdata, two conditions" => (; limit...) -> filterdata(stars, Above(:v, 1), Below(:x, 0.5); quiet..., limit...),
        "filterdata, function" => (; limit...) -> filterdata(gas, :mach, >(1); quiet..., limit...),
        "subregion of cells" => (; limit...) -> subregion(gas, ball; quiet..., limit...),
        "subregion, refined" => (; limit...) -> subregion(gas, ball; refine=1, quiet..., limit...),
        ("subregion of $kind" => (; limit...) -> subregion(data, ball; quiet..., limit...)
         for (kind, data) in ("particles" => stars, "clumps" => clumps, "sinks" => sinks))...,
        "subregion of a moving mesh" => (; limit...) -> subregion(mesh, ball; split=true, quiet..., limit...),
        ("$how(:$shape) of $kind" => (; limit...) -> how(data, shape; size..., middle..., quiet..., limit...)
         for (how, shape, size) in ((subregion, :cuboid, (xrange=[-0.2, 0.3],)), (subregion, :sphere, (radius=0.3,)),
                                    (subregion, :cylinder, (radius=0.3, height=0.1)),
                                    (shellregion, :sphere, (radius=[0.1, 0.3],)),
                                    (shellregion, :cylinder, (radius=[0.1, 0.3], height=0.1))),
             (kind, data) in ("cells" => gas, "particles" => stars))...,
        "profile" => (; limit...) -> profile(gas, :r_sphere, :T; center=[:bc], nbins=20, limit...),
        "phase" => (; limit...) -> phase(gas, :rho, :T; xscale=:log, yscale=:log, nbins=20, limit...),
    ]
    here = current_task()
    readers(call) = (empty!(_ROW_READERS); call(); copy(_ROW_READERS))
    value(result) = result isa Mera.DataSetType ? result.data : result

    @testset "$name" for (name, call) in calls
        @test readers(() -> call(; max_threads=1)) == Set([here])
        @test Threads.nthreads() == 1 || any(!=(here), readers(call))              # without a limit other tasks help
        @test isequal(value(call(; max_threads=1)), value(call())) && Mera._threads() == Threads.nthreads()
    end

    # A map has no columns to note anything. One task calls the functions of the user, and they can ask for the limit.
    @testset "profile and phase of a map" begin
        picture = projection(gas, [:sd, :vx]; res=64, verbose=false, show_progress=false)
        seen = Int[]
        ask(values, weights) = (push!(seen, Mera._threads()); sum(values))
        for limit in (1, 2, 99), call in (() -> profile(picture, :sd; statistic=ask, max_threads=limit),
                                          () -> phase(picture, :sd, :vx, :sd; nbins=20, cstat=ask, max_threads=limit))
            empty!(seen); call()
            @test Set(seen) == Set([min(limit, Threads.nthreads())])
        end
    end

    @testset "a limit within a limit, and after an error" begin
        temperature(; limit...) = getvar(gas, :T; limit...)
        @test readers(() -> Mera.@with_threads 1 temperature(max_threads=99)) == Set([here])   # never above the outer limit
        @test readers(() -> temperature(max_threads=0)) == readers(() -> temperature(max_threads=-3)) == Set([here])
        for wrong in (() -> getvar(gas, :no_such_quantity; max_threads=1), () -> subregion(gas, :tube; max_threads=1),
                      () -> filterdata(gas, :rho, x -> error("mine"); max_threads=1, quiet...),
                      () -> profile(gas, :rho, :p; statistic=(v, w) -> error("mine"), max_threads=1))
            @test_throws Exception wrong()
            @test Mera._threads() == Threads.nthreads()
        end
    end

    @testset "every method takes it" begin
        for f in (getvar, getmask, filterdata, subregion, shellregion, profile, phase), method in methods(f)
            keywords = Base.kwarg_decl(method)                     # one that ends in `...` hands them on
            @test :max_threads in keywords || any(k -> endswith(string(k), "..."), keywords) || method.nargs == 1
        end
    end
end
