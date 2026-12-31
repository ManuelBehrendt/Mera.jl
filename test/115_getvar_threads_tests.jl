# ============================================================================
# 115_getvar_threads_tests.jl: getvar computes a long table in parts, on all threads
# ============================================================================
# The reference is the same request in one piece, which is how Mera computed everything up to version 1.15. In parts it
# must give the same bits, the same types, the same errors and the same messages. `Mera._get_quantities` takes the
# number of rows in a part, so small data has many parts here. 90_thread_reproducibility_tests.jl compares long tables,
# in Julia with one thread and with five.

# counts every message, also those with `maxlog=1`
struct _MessageCounter <: Base.CoreLogging.AbstractLogger
    messages::Vector{String}
end
Base.CoreLogging.min_enabled_level(::_MessageCounter) = Base.CoreLogging.Info
Base.CoreLogging.shouldlog(::_MessageCounter, args...) = true
Base.CoreLogging.handle_message(counter::_MessageCounter, level, message, args...; kwargs...) =
    push!(counter.messages, string(message))

@testset "getvar on all threads" begin
    quiet   = (verbose=false, show_progress=false)
    columns = IndexedTables.columns
    rng     = MersenneTwister(115)

    ask(data, vars; gas=nothing, unit=:standard, direction=:z, mask=[false], part_size=typemax(Int)) =
        Mera._get_quantities(data, vars, fill(unit, length(vars)), direction, [0.4, 0.55, 0.5], mask, data.info.time;
                             hydro_data=gas, part_size)
    same(a, b) = typeof(a) == typeof(b) && isequal(a, b)
    same(a::AbstractDict, b::AbstractDict) = keys(a) == keys(b) && all(name -> same(a[name], b[name]), keys(a))

    # all quantities that can be computed for this data
    with_gas = [:gravitational_energy, :total_binding_energy, :Fg, :Fx, :Fr_cylinder, :Fϕ_sphere, :photoionizations,
                :ionization_balance, :rho, :T]
    function quantities(data, gas; kw...)
        names = union(collect(propertynames(data.data.columns)), [f.name for f in list_fields(data) if f.available],
                      Mera._known_quantities(data), gas === nothing ? Symbol[] : with_gas)
        return filter(name -> try ask(data, [name]; gas, kw...); true catch; false end, names)
    end

    # whether two vectors use the same memory, also if they begin at different places
    span(v) = (first = UInt(pointer(v)); first:first + max(sizeof(v), 1) - 1)
    overlap(a, b) = !isempty(intersect(span(a), span(b)))

    function check_all_quantities(data, gas=nothing)
        n = length(data.data); size = max(2, n ÷ 7); mask = rand(rng, n) .< 0.4
        names = quantities(data, gas)
        for kw in ((;), (; mask), (mask=collect(Bool, mask), direction=:y), (direction=:x,))
            some = isempty(kw) || haskey(kw, :mask) && !haskey(kw, :direction) ? names : quantities(data, gas; kw...)
            @test same(ask(data, some; gas, kw...), ask(data, some; gas, kw..., part_size=size))
        end
        some = quantities(data, gas; unit=:cgs)
        @test same(ask(data, some; gas, unit=:cgs), ask(data, some; gas, unit=:cgs, part_size=size))
        @test all(name -> same(ask(data, [name]; gas), ask(data, [name]; gas, part_size=size)), first(names, 5))

        # A part shares the memory of the columns, so a result must never be a column itself.
        views = construct_datatype(view(data.data, 1:n), data)
        greek = unique(Mera._canon_var.(names))
        found = Mera._call_get_data(views, greek, fill(:standard, length(greek)), [0.4, 0.55, 0.5], [false], data.info.time, gas)
        @test [name for (name, values) in found if any(column -> overlap(column, values), columns(data.data))] == Symbol[]
        return length(names)
    end

    # the small output of RAMSES that comes with Mera, and a gravity field for its cells
    small     = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"); verbose=false)
    gas, particles = gethydro(small; quiet...), getparticles(small; quiet...)
    grav = let cells = columns(gas.data)[(:level, :cx, :cy, :cz)], n = length(gas.data)
        data = Mera.GravDataType()
        data.data = IndexedTables.table(merge(cells, (epot=-rand(rng, n), ax=randn(rng, n), ay=randn(rng, n), az=randn(rng, n)));
                                        pkey=[:level, :cx, :cy, :cz])
        for name in (:info, :lmin, :lmax, :boxlen, :ranges, :scale)
            setfield!(data, name, getfield(gas, name))
        end
        data.selected_gravvars, data.used_descriptors = [1, 2, 3, 4], Dict()
        data
    end
    # 262 144 cells, which are two parts of the size that `getvar` takes by itself
    long = let n = 64, cells = vec(collect(Iterators.product(1:n, 1:n, 1:n)))
        data = construct_datatype(IndexedTables.table((level=fill(6, n^3), cx=getindex.(cells, 1), cy=getindex.(cells, 2),
            cz=getindex.(cells, 3), rho=exp.(randn(rng, n^3)), vx=randn(rng, n^3), vy=randn(rng, n^3), vz=randn(rng, n^3),
            p=exp.(randn(rng, n^3))); pkey=[:level, :cx, :cy, :cz]), gas)
        data.info = deepcopy(gas.info)
        data.lmin = data.lmax = data.info.levelmin = data.info.levelmax = 6
        data
    end
    few = construct_datatype(long.data[1:500], long)              # with other values in each cell, unlike the small output

    @testset "every quantity: the same in parts" begin
        @test check_all_quantities(gas) > 80
        @test check_all_quantities(particles) > 40
        @test check_all_quantities(grav) > 20
        @test check_all_quantities(grav, gas) > 40
    end

    if PUBLIC_AVAILABLE
        @testset "every quantity of simulations: $name" for (name, readers) in (
                (:sedov3d_grav_part, (gethydro, getgravity, getparticles)), (:stromgren3d, (gethydro, getrt)),
                (:mhdtube3d, (gethydro,)), (:clumps3d, (getclumps,)), (:sinks3d, (getsinks,)), (:cosmo3d, (gethydro, getparticles)))
            fixture = PUBLIC_FIXTURES[name]
            isdir(fixture.path) || (@test_skip "$name is not here"; continue)
            info = getinfo(last(checkoutputs(fixture.path; verbose=false).outputs), fixture.path; verbose=false)
            region = name === :cosmo3d ? (xrange=[0.3, 0.6], yrange=[0.3, 0.6]) : (;)
            objects = [reader(info; (reader in (getclumps, getsinks) ? (verbose=false,) : (; quiet..., region...))...) for reader in readers]
            for data in objects
                @test check_all_quantities(data) > 10
                data isa Union{Mera.GravDataType,Mera.RtDataType} && @test check_all_quantities(data, first(objects)) > 40
            end
        end
    end

    # ---- fields of the user ------------------------------------------------------------------------------------------
    speed(o, d) = sqrt.(d[:vx] .^ 2 .+ d[:vy] .^ 2 .+ d[:vz] .^ 2)
    added = Symbol[]
    field(name, compute; kw...) = (add_field(name, compute; kw...); push!(added, name); name)

    @testset "a field of the user with rowwise=true" begin
        kinds = [:hydro, :particle]
        whole = field(:t115_speed, speed; depends_on=[:vx, :vy, :vz], unit=:km_s, datatypes=kinds)
        parts = field(:t115_speed_parts, speed; depends_on=[:vx, :vy, :vz], unit=:km_s, datatypes=kinds, rowwise=true)
        @test !field_info(whole).rowwise && field_info(parts).rowwise && field_info(:T).rowwise
        for data in (few, particles), kw in ((;), (mask=rand(rng, length(data.data)) .< 0.5,), (direction=:x,)), part_size in (7, 100, typemax(Int))
            @test same(ask(data, [whole]; kw...), ask(data, [parts]; kw..., part_size))
            both = ask(data, [parts, :vx, whole, :r_sphere]; kw..., part_size)
            @test same(both, ask(data, [parts, :vx, whole, :r_sphere]; kw...)) && isequal(both[whole], both[parts])
        end
        # its unit, and a unit in the call
        @test getvar(long, parts) == getvar(long, whole) ≈ getvar(long, :v, :km_s)
        @test getvar(long, parts, :cm_s) == getvar(long, whole, :cm_s) ≈ getvar(long, :v, :cm_s)
    end

    @testset "which rows the function gets" begin
        rows = Int[]
        noted(o, d) = (push!(rows, length(d[:rho])); d[:rho])
        field(:t115_whole, noted; depends_on=[:rho]); field(:t115_parts, noted; depends_on=[:rho], rowwise=true)
        n = length(few.data)
        ask(few, [:t115_whole]; part_size=70)
        @test rows == [n]                                                    # one call with all rows
        empty!(rows); Mera.@with_threads 1 ask(few, [:t115_parts]; part_size=70)
        @test rows == [n; fill(70, 7); 10]                                   # a sample, here of all rows, then the parts
        # the object has the rows of `deps`, in every case
        field(:t115_object, (o, d) -> IndexedTables.select(o.data, :rho) .- d[:rho]; depends_on=[:rho], rowwise=true)
        for mask in ([false], rand(rng, n) .< 0.5), part_size in (50, typemax(Int))
            @test all(iszero, ask(few, [:t115_object]; mask, part_size))
        end
    end

    @testset "a field that is not row by row, but says so, is an error" begin
        rho(d) = d[:rho]
        for (name, compute) in (:t115_max => (o, d) -> rho(d) ./ maximum(rho(d)), :t115_sum => (o, d) -> rho(d) ./ sum(rho(d)),
                                :t115_sort => (o, d) -> sort(rho(d)), :t115_running => (o, d) -> cumsum(rho(d)))
            field(name, compute; depends_on=[:rho], rowwise=true)
            for data in (few, long)
                @test_throws "the values of :$name change with the rows" ask(data, [name]; part_size=length(data.data) ÷ 5)
            end
            field(name, compute; depends_on=[:rho])                          # without the promise it gets all rows
            @test ask(few, [name]; part_size=50) == compute(few, Dict(:rho => getvar(few, :rho)))
        end
    end

    @testset "fields that need whole columns, in other fields" begin
        norm = field(:t115_norm, (o, d) -> d[:rho] ./ maximum(d[:rho]); depends_on=[:rho])
        twice = field(:t115_twice, (o, d) -> 2 .* d[norm]; depends_on=[norm], rowwise=true)
        rho = getvar(few, :rho)
        @test ask(few, [twice]; part_size=50) == 2 .* (rho ./ maximum(rho))
        # a field with the name of a quantity of Mera takes its place in others, such as the mass in the kinetic energy
        add_field(:mass, (o, d) -> d[:rho] ./ sum(d[:rho]); depends_on=[:rho])
        try
            @test ask(few, [:ekin]; part_size=50) == 0.5 .* (rho ./ sum(rho)) .* getvar(few, :v) .^ 2
        finally
            delete_field(:mass)
        end
        @test ask(few, [:ekin]; part_size=50) == 0.5 .* getvar(few, :mass) .* getvar(few, :v) .^ 2
    end

    @testset "results of other kinds" begin
        one = field(:t115_number, (o, d) -> 2.5; rowwise=true)               # one number, not one for each row
        @test ask(gas, [one]; part_size=50) == ask(gas, [one]) == 2.5
        rho = getvar(few, :rho)
        dense = field(:t115_dense, (o, d) -> d[:rho] .> rho[1]; depends_on=[:rho], rowwise=true)
        @test same(ask(few, [dense]; part_size=50), Float64.(rho .> rho[1]))
        @test isempty(ask(few, [:T]; part_size=50, mask=falses(500))) && ask(few, Symbol[]; part_size=50) == ask(few, Symbol[])
    end

    @testset "errors and messages: as with one thread, and once" begin
        late = getvar(long, :rho)[2]                                         # not in the sample
        field(:t115_late, (o, d) -> map(x -> x == late ? throw(DomainError(x, "late")) : x, d[:rho]); depends_on=[:rho], rowwise=true)
        @test_throws DomainError getvar(long, :t115_late)
        @test_throws DomainError Mera.@with_threads 1 getvar(long, :t115_late)
        message(f) = try f(); "no error" catch e; sprint(showerror, e) end
        for (vars, kw) in (([:no_such_quantity], (;)), ([:metallicity], (;)), ([:rho], (mask=trues(5),)), ([:T], (unit=:km_s,)))
            @test message(() -> ask(gas, vars; kw..., part_size=50)) == message(() -> ask(gas, vars; kw...)) != "no error"
        end
        counter = _MessageCounter(String[])
        Base.CoreLogging.with_logger(() -> ask(gas, [:etherm]; part_size=50), counter)
        @test length(counter.messages) == 1 && occursin("thermal energy", only(counter.messages))
        # a function of the user warns for every part, or for a single row outside of the sample
        field(:t115_warns, (o, d) -> (@warn("every part"); late in d[:rho] && @warn("one row"); d[:rho]); depends_on=[:rho], rowwise=true)
        empty!(counter.messages)
        Base.CoreLogging.with_logger(() -> ask(long, [:t115_warns]; part_size=2^15), counter)
        @test sort(counter.messages) == ["every part", "one row"]
        Mera.reset_hints()
        said = capture_stdout(() -> (verbose(nothing); getvar(long, :r_sphere); getvar(long, :r_sphere)))
        @test count("[Mera] Hint", said) == 1
    end

    @testset "max_threads, also inside of a map" begin
        tasks, note = Set{UInt}(), ReentrantLock()
        noted(o, d) = (lock(() -> push!(tasks, objectid(current_task())), note); speed(o, d))
        name = field(:t115_noted, noted; depends_on=[:vx, :vy, :vz], rowwise=true)
        view = (center=[:bc], res=16)
        maps = [k -> projection(long, name; view..., quiet..., max_threads=k),
                k -> projection(long, name; view..., quiet..., max_threads=k, mask=trues(64^3), fov=0.7),
                k -> projection(long, name; view..., quiet..., max_threads=k, inclination=40, axis=:z),
                k -> volumerender(long, name; view..., verbose=false, max_threads=k, inclination=40, axis=:z, scale=:linear),
                k -> rotation_sequence(long, name; view..., max_threads=k, inclination=40, axis=:z, angles=[0, 30], fov=0.7)]
        task_local_storage(:mera_threads, 4) do                              # as with four threads
            for map in maps
                empty!(tasks); map(1)
                @test tasks == Set(objectid(current_task()))                 # all of it in the task of the call
                empty!(tasks); map(4)
                @test length(tasks) > 1 || Threads.nthreads() == 1
            end
            empty!(tasks); getvar(long, name)                                # the call for the sample, and one task or two for the parts
            @test (Threads.nthreads() == 1 ? 1 : 2) <= length(tasks) <= 3    # `max_threads` is 1 in a Julia with one thread
        end
        # inside of a task that is one of several, the work is not split again
        shares = zeros(Int, 3)
        Mera._each_in_tasks(k -> shares[k] = Mera._threads(), 1:3, 3)
        @test shares == [1, 1, 1] && Mera._threads() == Threads.nthreads()
        @test Mera.@with_threads(1, Mera._threads()) == 1 && Mera.@with_threads(10^6, Mera._threads()) == Threads.nthreads()
    end

    foreach(delete_field, unique(added))
end
