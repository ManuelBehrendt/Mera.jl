# 105_reader_particles_tests.jl: the particle reader follows the list of fields that RAMSES writes.
#
# Which fields a particle file holds, in which order and of which type, depends on the namelist and
# the compile options of the run. Here one small output for each kind of run is written by hand,
# record by record as pm/output_part.f90 does it, and every value has to come back. The particles
# lie in the files as RAMSES deals them out: each in the file of the grid where it started the last
# step, and up to one cell away from there. So regions are tested as well.

using Random

@testset "particle files of every kind of run" begin

    W = Mera.RamsesWriter
    ncpu, nlevelmax, boxlen, npart = 4, 5, 50.0, 400
    walls = 8.0^(nlevelmax + 1) .* [0, 0.2, 0.45, 0.8, 1]       # the piece of the Hilbert curve of each file

    function write_file(path, nstar, fields, rows)
        f = Mera.FortranFiles.FortranFile(path, "w")
        write(f, Int32(ncpu)); write(f, Int32(3)); write(f, Int32(length(rows))); write(f, Int32[1, 2, 3, 4])
        write(f, Int32(nstar)); write(f, 0.0); write(f, 0.0); write(f, Int32(0))
        foreach(((name, v),) -> write(f, v[rows]), fields)
        close(f)
    end

    # name => values; the fixed type keeps Julia from converting all vectors to one number type
    list(fields...) = Pair{String,AbstractVector}[fields...]

    # an output with these fields after the mass; `info` as getinfo fills it for the particles
    letter = Dict(Float64 => "d", Float32 => "f", Int64 => "q", Int32 => "i", Int8 => "b")
    function write_output(fields; nstar = 150, descriptor = true, header = "", outside = Int[])
        local info, truth                                           # not those of the testset below
        local rnd = MersenneTwister(105)
        start = rand(rnd, 3, npart)
        ngrid = 2.0 .^ (rand(rnd, 3:nlevelmax, npart) .- 1)         # grids per box side at the particle's level
        file  = map(1:npart) do i
            centre = Tuple((floor.(start[:, i] .* ngrid[i]) .+ 0.5) ./ ngrid[i] .* boxlen)
            W.domain_of_key(W.point_key(centre, boxlen, 1, nlevelmax), walls)
        end
        place = mod.(start .+ (rand(rnd, 3, npart) .- 0.5) ./ ngrid', 1)    # half a grid is one cell
        p = [boxlen .* place[d, :] for d in 1:3]
        p[1][outside] .= -0.01
        all = list(("position_$k" => c for (k, c) in zip("xyz", p))..., ("velocity_$k" => randn(rnd, npart) for k in "xyz")...,
                   "mass" => rand(rnd, npart), fields...)

        path = mktempdir(); folder = mkdir(joinpath(path, "output_00001"))
        foreach(c -> write_file(joinpath(folder, "part_00001.out0000$c"), nstar, all, findall(==(c), file)), 1:ncpu)
        descriptor && open(joinpath(folder, "part_file_descriptor.txt"), "w") do io
            println(io, "# version:  1\n# ivar, variable_name, variable_type")
            foreach(((i, (name, v)),) -> println(io, " $i, $name, $(letter[eltype(v)])"), enumerate(all))
        end
        isempty(header) || write(joinpath(folder, "header_00001.txt"), header)

        info = Mera.InfoType()
        info.simcode = "RAMSES"; info.output = 1; info.path = path; info.ncpu = ncpu; info.ndim = 3
        info.levelmin = 3; info.levelmax = nlevelmax; info.boxlen = boxlen; info.time = 0.0
        info.constants = Mera.createconstants()
        info.scale = Mera.createscales(info.constants.kpc, 1e-24, 1e15, 1e40, info.constants)
        info.hydro = info.gravity = info.rt = info.clumps = info.sinks = info.namelist = false
        info.namelist_content = Dict{Any,Any}()
        info.grid_info = Mera.GridInfoType(); info.grid_info.nlevelmax = nlevelmax; info.grid_info.bound_key = walls
        info.descriptor = Mera.DescriptorType(); info.fnames = Mera.createpath(1, path)
        Mera.readparticlesfile1!(info)

        truth = Dict{Symbol,AbstractVector}(Mera._partcol(name) => v for (name, v) in all)
        truth[:cpu] = file
        return info, truth
    end

    kw = (verbose = false, show_progress = false)
    columns(part) = propertynames(part.data.columns)
    column(part, c) = collect(getproperty(part.data.columns, c))

    # every column of `part` holds the values of the particles `rows`, in the order of the table's key
    function same(part, truth, rows)
        keycols = filter(in(columns(part)), [:level, :x, :y, :z, :id, :family, :tag])
        order = rows[sortperm(collect(zip((truth[c][rows] for c in keycols)...)))]
        return length(part.data) == length(rows) &&
               all(c -> column(part, c) == truth[c][order] && eltype(column(part, c)) == eltype(truth[c]), columns(part))
    end

    rnd = MersenneTwister(1)
    ids, level  = Int32.(randperm(rnd, npart)), rand(rnd, Int32(3):Int32(5), npart)
    family, tag = rand(rnd, Int8(0):Int8(2), npart), rand(rnd, Int8(0):Int8(1), npart)
    birth, metals, potential = rand(rnd, npart), rand(rnd, npart), -rand(rnd, npart)
    partp, extra = rand(rnd, Int32(1):Int32(9999), npart), rand(rnd, Float32, npart)

    new(id, more...) = list("identity" => id, "levelp" => level, "family" => family, "tag" => tag, more...)
    old(id, more...) = list("identity" => id, "levelp" => level, more...)
    stars = ("birth_time" => birth, "metallicity" => metals)
    fields_line = "\n Particle fields\npos vel mass iord level family tag tform metal\n"
    new_header = "#      Family     Count\n" * join(("  family$k   0" for k in 1:12), "\n") * fields_line
    old_header = " Total number of particles\n 400\n Total number of dark matter particles\n 250\n" *
                 " Total number of star particles\n 150\n Total number of sink particles\n 0\n"
    big = Int64.(ids) .+ 5_000_000_000

    # name => output, the columns after the key, the columns that the files do not hold
    kinds = [
        "stars and metals"          => (write_output(new(ids, stars...)), (:vx, :vy, :vz, :mass, :birth, :metals), ()),
        "8-byte identities"         => (write_output(new(big, stars...)), (:vx, :vy, :vz, :mass, :birth, :metals), ()),
        "potential"                 => (write_output(new(ids, "potential" => potential, stars...)),
                                        (:vx, :vy, :vz, :mass, :birth, :metals, :potential), ()),
        "potential, no metals"      => (write_output(new(ids, "potential" => potential, stars[1])),
                                        (:vx, :vy, :vz, :mass, :birth, :potential), ()),
        "gas tracers"               => (write_output(new(big, stars..., "partp" => partp)),
                                        (:vx, :vy, :vz, :mass, :birth, :metals, :partp), ()),
        "gas tracers, no stars yet" => (write_output(new(ids, stars..., "partp" => partp); nstar = 0),
                                        (:vx, :vy, :vz, :mass, :birth, :metals, :partp), ()),
        "a field of a patch"        => (write_output(new(ids, stars..., "chem" => extra)),
                                        (:vx, :vy, :vz, :mass, :birth, :metals, :chem), ()),
        "dark matter only"          => (write_output(new(ids); nstar = 0), (:vx, :vy, :vz, :mass, :birth), (:birth,)),
        "fields from the header"    => (write_output(new(big, stars...); descriptor = false, header = new_header),
                                        (:vx, :vy, :vz, :mass, :birth, :metals), ()),
        "old version"               => (write_output(old(ids, stars...); descriptor = false, header = old_header),
                                        (:vx, :vy, :vz, :mass, :birth, :metals), ()),
        "old version, 8-byte ids"   => (write_output(old(big, stars[1]); descriptor = false), (:vx, :vy, :vz, :mass, :birth), ()),
        "old version, dark matter"  => (write_output(old(ids); nstar = 0, descriptor = false), (:vx, :vy, :vz, :mass, :birth), (:birth,)),
        "old version, dark matter and potential" =>
                                       (write_output(old(ids, "potential" => potential); nstar = 0, descriptor = false),
                                        (:vx, :vy, :vz, :mass, :birth), (:birth,)),
    ]

    @testset "$name" for (name, ((info, truth), vars, missing_columns)) in kinds
        foreach(c -> truth[c] = zeros(npart), missing_columns)
        keycols = haskey(truth, :family) ? (:level, :x, :y, :z, :id, :family, :tag) : (:level, :x, :y, :z, :id)
        for max_threads in unique((1, Threads.nthreads()))
            part = getparticles(info; max_threads, kw...)
            @test columns(part) == (keycols..., vars...)
            @test part.selected_partvars == collect(columns(part))
            @test same(part, truth, collect(1:npart))

            # a region and the number of the file each particle comes from
            region = (xrange = [0.1, 0.45], yrange = [0.3, 0.8], zrange = [0.5, 0.9])
            inside = findall(i -> all(r[1] * boxlen <= truth[c][i] <= r[2] * boxlen for (c, r) in zip((:x, :y, :z), region)), 1:npart)
            @test 0 < length(inside) < npart
            part = getparticles(info, [:cpu, vars[end], :mass]; region..., max_threads, kw...)
            @test columns(part) == (keycols..., :cpu, filter(in((:mass, vars[end])), vars)...)
            @test same(part, truth, inside)
            nothing_there = getparticles(info; xrange = [0.5, 0.5 + 1e-9], yrange = [0.5, 0.5 + 1e-9], max_threads, kw...)
            @test length(nothing_there.data) == 0 && columns(nothing_there) == (keycols..., vars...)
        end
    end

    info, truth = last(kinds[5])[1]                                  # the run with gas tracers

    @testset "names of variables" begin
        @test info.particles_variable_list == [:vx, :vy, :vz, :mass, :family, :tag, :birth, :metals, :partp]
        keycols = (:level, :x, :y, :z, :id, :family, :tag)
        for (vars, want) in (:mass => (:mass,), [:partp, :vz] => (:vz, :partp), :metallicity => (:metals,), [:var8, :var1] => (:vx, :metals),
                             [:x, :id, :mass] => (:mass,), [:family] => (), [:all, :cpu] => (:cpu, :vx, :vy, :vz, :mass, :birth, :metals, :partp),
                             [:varn1, :birth] => (:cpu, :birth))
            part = @test_logs getparticles(info, vars; kw...)
            @test columns(part) == (keycols..., want...)
            @test same(part, truth, collect(1:npart))
        end
        part = @test_logs (:warn, r"no particle variable :mas, :var12\. Available: :vx, .*:partp\.") getparticles(info, [:mas, :vx, :var12]; kw...)
        @test columns(part) == (keycols..., :vx)
        @test_throws r"no particle variable :foo" getparticles(info, :foo; kw...)
        without_metals = last(kinds[4])[1][1]
        @test_logs (:warn, r"no particle variable :metallicity\.") getparticles(without_metals, [:mass, :metallicity]; kw...)
        @test_throws r"unsupported keyword" getparticles(info, :mass; lmaxx = 3, kw...)
    end

    @testset "a file is missing" begin
        copy = deepcopy(info); copy.path = joinpath(mktempdir(), "run"); cp(info.path, copy.path)
        foreach(c -> rm(joinpath(copy.path, "output_00001", "part_00001.out0000$c")), 2:3)
        @test_throws r"2 of the 4 files needed here are missing in .*: part_00001\.out, number 2-3\." getparticles(copy; kw...)
    end

    # what a call prints
    function printed(f)
        path, io = mktemp()
        redirect_stdout(f, io); close(io)
        return read(path, String)
    end

    @testset "keywords and messages" begin
        # every n-th file, in all three forms of the call
        for part in (getparticles(info; vars = [:cpu], subsample = 0.5, kw...), getparticles(info, :cpu; subsample = 0.5, kw...),
                     getparticles(info, [:cpu]; subsample = 0.5, kw...))
            @test sort!(unique(column(part, :cpu))) == [1, 3]
            @test same(part, truth, findall(in((1, 3)), truth[:cpu]))
        end
        @test Mera._subsample_files(1:10, 1.0) == 1:10
        @test Mera._subsample_files(1:10, 0.2) == [1, 6]
        @test Mera._subsample_files(1:10, 0.0) == [1]

        # one bundle for cells and particles: its lmax is for the cells
        part = @test_logs getparticles(info; myargs = ArgumentsType(lmax = 3, xrange = [0.0, 0.5]), kw...)
        @test same(part, truth, findall(<=(0.5boxlen), truth[:x]))
        @test_logs (:warn, r"`lmax`") getparticles(info; lmax = 3, kw...)

        # unsorted: the order of the files
        part = getparticles(info, [:mass, :cpu]; presorted = false, kw...)
        @test issorted(column(part, :cpu)) && isempty(Mera.IndexedTables.pkeynames(part.data))
        @test column(part, :mass) == reduce(vcat, [truth[:mass][truth[:cpu] .== c] for c in 1:ncpu])

        text = printed(() -> getparticles(info, [:metals, :cpu]; print_filenames = true, show_progress = false))
        @test occursin("Key vars=(:level, :x, :y, :z, :id, :family, :tag)", text)
        @test occursin("Using var(s)=(-1, 8) = (:cpu, :metals)", text)
        @test occursin("Found 4.000000e+02 particles", text)
        @test all(c -> occursin("part_00001.out0000$c", text), 1:ncpu)
    end

    # stars have a family or, in old files, a birth time other than 0: a negative one in cosmological runs
    @testset "without the stars" begin
        times = [k % 3 == 0 ? 0.0 : k % 3 == 1 ? -rand(rnd) : rand(rnd) for k in 1:npart]
        info_old, truth_old = write_output(old(ids, "birth_time" => times); descriptor = false)
        @test same(getparticles(info_old; stars = false, kw...), truth_old, findall(iszero, times))
        @test same(getparticles(info; stars = false, kw...), truth, findall(!=(2), family))
        part = @test_logs (:warn, r"star filter was skipped") getparticles(info_old, :mass; stars = false, kw...)
        @test length(part.data) == npart
    end

    @testset "particles outside the box are counted, not loaded" begin
        header = replace(new_header, "family7   0" => "DM   250", "family8   0" => "star   150")
        output, truth = write_output(new(ids, stars...); header, outside = [7, 21, 300])
        @test Mera._particles_listed(output) == npart
        @test same(getparticles(output; kw...), truth, setdiff(1:npart, [7, 21, 300]))
        text(; kwargs...) = printed(() -> getparticles(output; show_progress = false, kwargs...))
        @test occursin("3 more lie outside the box and are not loaded", text())
        @test !occursin("outside the box", text(xrange = [0.0, 0.5])) && !occursin("outside the box", text(subsample = 0.5))
    end

    @testset "writeramses keeps the length of the identities" begin
        for (k, letter) in (1 => 'i', 2 => 'q', 5 => 'q', 10 => 'i', 11 => 'q')
            output = last(kinds[k])[1][1]
            names, types, _ = Mera._particle_layout(output, getparticles(output; kw...).data.columns)
            @test types[findfirst(==("identity"), names)] == letter
        end
    end

    @testset "a file that ends too early is an error" begin
        damaged, _ = write_output(new(ids, stars...))
        path = joinpath(damaged.path, "output_00001", "part_00001.out00002")
        open(io -> truncate(io, filesize(path) ÷ 2), path, "r+")
        @test_throws Exception getparticles(damaged; kw...)
    end
end
