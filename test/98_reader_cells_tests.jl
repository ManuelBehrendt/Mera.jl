# 98_reader_cells_tests.jl: the cells of the hydro, gravity and rt readers, column by column.
#
# Each thread keeps its cells in columns made of chunks, and the table is built from them column
# after column, straight into sorted order (src/read_data/RAMSES/reader_cells.jl). A chunk holds
# 2^20 values, so the fixtures fill one chunk per column at most. Here the chunks hold only a few
# values, and memory is collected after every column, so every path runs.
#
# 1. Data-free: chunked columns keep and drop values in order; cells_table equals sorted_table.
# 2. The public RAMSES fixtures: tiny chunks give the same bits as the default ones.


using Random

@testset "readers keep their cells in chunked columns" begin

    with_chunks(f, n, free) = try
        Mera.CHUNK_VALUES[] = n
        Mera.FREE_EVERY_BYTES[] = free
        f()
    finally
        Mera.CHUNK_VALUES[] = 2^20
        Mera.FREE_EVERY_BYTES[] = 2^29
    end

    @testset "data-free: chunks keep, drop and join values in order" begin
        c = Vector{Int}[]
        foreach(x -> Mera.push_chunked!(c, x, 3), 1:10)
        @test length.(c) == [3, 3, 3, 1]
        @test Mera.nvalues(c) == 10
        Mera.truncate_chunks!(c, 7)
        @test length.(c) == [3, 3, 1]
        Mera.truncate_chunks!(c, 6)
        @test length.(c) == [3, 3]
        foreach(x -> Mera.push_chunked!(c, x, 3), 20:21)
        @test Mera.join_chunks!(c) == [1:6; 20:21]
        @test all(isempty, c)

        # the first chunks are small and double in size, up to the full one
        @test Mera.chunk_capacity.((1, 2, 3, 9, 10, 1000), 2^20) == (2^12, 2^13, 2^14, 2^20, 2^20, 2^20)
        c = Vector{Int}[]
        foreach(x -> Mera.push_chunked!(c, x, 10_000), 1:30_000)
        @test length.(c) == [4096, 8192, 10_000, 7712]
        for n in (30_000, 12_289, 12_288, 4097, 1)                    # drop values, then add some again
            Mera.truncate_chunks!(c, n)
            @test Mera.nvalues(c) == n && reduce(vcat, c) == 1:n
        end
        foreach(x -> Mera.push_chunked!(c, x, 10_000), 2:5000)
        @test length.(c) == [4096, 904] && Mera.join_chunks!(c) == 1:5000
        @test isempty(Mera.truncate_chunks!([[1, 2], [3]], 0))

        # a reader undoes what a file added before it gave up
        cells = with_chunks(() -> Mera.CellColumns(2, true), 2, 0)
        for i in 1:5
            foreach(p -> Mera.push_chunked!(p, 10i, cells.chunk), cells.pos)
            foreach(v -> Mera.push_chunked!(v, i + 0.5, cells.chunk), cells.vars)
            Mera.push_chunked!(cells.cpus, i, cells.chunk)
        end
        Mera.drop_cells!(cells, 3)
        @test Mera.ncells(cells) == 3
        @test Mera.join_chunks!(cells.vars[2]) == [1.5, 2.5, 3.5]
        @test Mera.join_chunks!(cells.cpus) == [1, 2, 3]

        # value number g goes to place[g]
        c = [[1.0, 2.0], [3.0], [4.0, 5.0]]
        @test Mera.place_chunks!(c, [5, 1, 4, 2, 3], 2) == [2.0, 4.0, 5.0, 3.0, 1.0]
    end

    @testset "data-free: cells_table is sorted_table, with the same ties" begin
        rnd = Random.MersenneTwister(98)
        for read_cpu in (false, true), chunk in (1, 4, 2^20), sorted in (false, true)
            n = 50
            level, cx, cy, cz = rand(rnd, 2:3, n), rand(rnd, 1:4, n), rand(rnd, 1:3, n), rand(rnd, 1:2, n)
            if sorted
                p = sortperm(collect(zip(level, cx, cy, cz)))
                level, cx, cy, cz = level[p], cx[p], cy[p], cz[p]
            end
            v1, v2, cpu = rand(rnd, n), collect(1.0:n), rand(rnd, 1:9, n)   # v2 shows the order of ties

            # two threads' parts, the first with 20 cells, the second with 30
            parts = [with_chunks(() -> Mera.CellColumns(2, true), chunk, 0) for _ in 1:2]
            for (k, p) in zip((1:20, 21:n), parts)
                for i in k
                    foreach((col, x) -> Mera.push_chunked!(col, x, chunk), p.pos, (cx[i], cy[i], cz[i], level[i]))
                    Mera.push_chunked!(p.vars[1], v1[i], chunk)
                    Mera.push_chunked!(p.vars[2], v2[i], chunk)
                    Mera.push_chunked!(p.cpus, cpu[i], chunk)
                end
            end
            names = read_cpu ? [:level, :cpu, :cx, :cy, :cz, :a, :b] : [:level, :cx, :cy, :cz, :a, :b]
            cols = read_cpu ? (level, cpu, cx, cy, cz, v2, v1) : (level, cx, cy, cz, v2, v1)
            expected = Mera.sorted_table(copy.(cols)...; names = names, pkey = [:level, :cx, :cy, :cz])
            got = with_chunks(2^20, 0) do
                Mera.cells_table(parts, [1, 2], [2, 1], read_cpu, true; names = names)
            end
            ce, cg = Mera.IndexedTables.columns(expected), Mera.IndexedTables.columns(got)
            @test keys(ce) == keys(cg)
            @test all(k -> ce[k] == cg[k], keys(ce))
            @test isempty(parts)
        end
    end

    @testset "data-free: which variables a call reads" begin
        names = [:rho, :vx, :vy, :vz, :bx_left, :bx_right, :p, :metallicity]
        ask(vars...) = Mera.prepvariablelist(names, :hydro, collect(Symbol, vars), true, false)
        @test ask(:all) == (1:8, 1:8, false) && ask(:cpu, :all) == (1:8, 1:8, true)
        @test ask(:p, :rho) == ([1, 7], [1, 0, 0, 0, 0, 0, 2, 0], false)      # in the order of the file
        @test ask(:var7, :p, :varn1) == ([7], [0, 0, 0, 0, 0, 0, 1, 0], true) # a name, its place, the old name of :cpu
        @test ask(:level, :cx, :p) == ask(:p)                                 # these are read anyway
        @test_throws "no hydro variable :foo, :var9. Available: :rho, :vx" ask(:p, :foo, :var9)
        @test_throws "name at least one hydro variable. Available: :rho" ask(:cpu)
        @test_throws "name at least one hydro variable. Available: :rho" ask()
        @test Mera.column_names(names, [1, 7], true, true) == [:level, :cpu, :cx, :cy, :cz, :rho, :p]
        @test Mera.column_names(names, [7], false, false) == [:cx, :cy, :cz, :p]
    end

    if !PUBLIC_AVAILABLE
        @info "RAMSES-PUBLIC fixtures not present at $PUBLIC_PATH: skipping the fixture comparison."
    else
        lastoutput(path) = maximum(parse(Int, d[8:end]) for d in readdir(path)
                                   if startswith(d, "output_") && isdir(joinpath(path, d)))
        cases = [(:sedov3d_amr, [gethydro]),
                 (:sedov3d_grav_part, [gethydro, getgravity]),
                 (:stromgren3d, [gethydro, getrt]),
                 (:ramses_rt_dirac, [getrt])]
        same(a, b) = begin
            ca, cb = Mera.IndexedTables.columns(a), Mera.IndexedTables.columns(b)
            keys(ca) == keys(cb) && all(k -> isequal(ca[k], cb[k]), keys(ca))
        end
        @testset "fixture $name" for (name, getters) in cases
            path = PUBLIC_FIXTURES[name].path
            info = getinfo(lastoutput(path), path, verbose = false)
            for getter in getters, kw in ((;), (; vars = [:cpu, :all]),
                                          (; xrange = [0.1, 0.6], yrange = [0.2, 0.9], zrange = [0.0, 0.7]))
                read(chunk, free) = with_chunks(chunk, free) do
                    getter(info; kw..., verbose = false, show_progress = false)
                end
                default, tiny = read(2^20, 2^29), read(7, 0)
                @test length(default.data) > 0
                @test same(default.data, tiny.data)
            end
        end
        # the floors work on every chunk
        path = PUBLIC_FIXTURES[:sedov3d_amr].path
        info = getinfo(lastoutput(path), path, verbose = false)
        floor = with_chunks(5, 0) do
            gethydro(info; smallr = 1e10, smallc = 1e10, verbose = false, show_progress = false)
        end
        @test all(==(1e10), getvar(floor, :rho, unit = :standard))
        @test all(==(1e10), getvar(floor, :p, unit = :standard))
        # they go to the density and the pressure of an MHD run, where variable 5 is a magnetic field
        path = PUBLIC_FIXTURES[:mhdtube3d].path
        info = getinfo(lastoutput(path), path, verbose = false)
        plain = gethydro(info; verbose = false, show_progress = false).data.columns
        floor = gethydro(info; smallr = 0.5, smallc = 2.0, verbose = false, show_progress = false).data.columns
        lowest(v) = v === :rho ? 0.5 : v === :p ? 2.0 : -Inf
        @test info.variable_list[5] === :bx_left && minimum(plain.p) < 2 && minimum(plain.bx_left) < 2
        @test all(v -> getproperty(floor, v) == max.(getproperty(plain, v), lowest(v)), info.variable_list)

        # a name that the output does not have is an error for every kind of data
        for (run, kind, load) in ((:sedov3d_amr, "hydro", gethydro), (:sedov3d_grav_part, "gravity", getgravity), (:stromgren3d, "rt", getrt))
            path = PUBLIC_FIXTURES[run].path
            info = getinfo(lastoutput(path), path, verbose = false)
            @test_throws "no $kind variable :foo. Available: :" load(info, [:var1, :foo]; verbose = false, show_progress = false)
        end

        # a small region reserves little memory, not a large chunk per column and thread
        path = PUBLIC_FIXTURES[:sedov3d_amr].path
        info = getinfo(lastoutput(path), path, verbose = false)
        region = (xrange = [0.4, 0.42], yrange = [0.4, 0.42], zrange = [0.4, 0.42], verbose = false, show_progress = false)
        gethydro(info; region...)
        @test (@allocated gethydro(info; region...)) < 2^25
    end
end
