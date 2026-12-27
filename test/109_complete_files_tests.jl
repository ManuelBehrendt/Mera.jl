# Files that do not fit on the disk: every writer must stop with an error and leave no incomplete file
# (src/functions/data/write_files.jl). A limit on the size of files stands in for the full disk: the
# system then refuses to write more, and Julia's `write` returns a smaller number, as it does there.

# Run `f()` while no file can grow beyond `bytes`.
function with_file_limit(f, bytes::Integer)
    limits = Ref((UInt64(0), UInt64(0)))                                                    # now, at most
    ccall(:getrlimit, Cint, (Cint, Ptr{Cvoid}), 1, limits) == 0 || error("getrlimit")       # 1: RLIMIT_FSIZE
    set(x) = ccall(:setrlimit, Cint, (Cint, Ref{NTuple{2,UInt64}}), 1, (UInt64(x), limits[][2])) == 0
    ignored = ccall(:signal, Ptr{Cvoid}, (Cint, Ptr{Cvoid}), 25, Ptr{Cvoid}(1))             # SIGXFSZ would end Julia
    try
        set(bytes) || error("setrlimit")
        return f()
    finally
        set(limits[][1])
        ccall(:signal, Ptr{Cvoid}, (Cint, Ptr{Cvoid}), 25, ignored)
    end
end

# A copy of a file in which the bytes `gap` were never written, as a full disk leaves it.
function copy_with_gap(file, copy, gap)
    bytes = read(file)
    open(copy, "w") do io
        write(io, view(bytes, 1:first(gap)-1))
        seek(io, last(gap))
        write(io, view(bytes, last(gap)+1:length(bytes)))
    end
    return copy
end

@testset verbose=true "Files are complete or not there" begin
    info = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"); verbose=false)
    gas  = gethydro(info; verbose=false, show_progress=false)
    part = getparticles(info; verbose=false, show_progress=false)
    m    = projection(gas, :sd, :Msol_pc2; res=64, verbose=false, show_progress=false)
    quiet = (verbose=false,)

    @testset "a file written with _write_file" begin
        file = joinpath(mktempdir(), "a.txt")
        @test Mera._write_file(io -> (print(io, "x = ", 1.5); write(io, 0x0a, [1.0, 2.0])), file) == file
        @test read(file) == [codeunits("x = 1.5\n"); reinterpret(UInt8, [1.0, 2.0])]
        # an error in between leaves no file; one that cannot be opened is not touched
        @test_throws "no values" Mera._write_file(io -> (print(io, "x"); error("no values")), file)
        @test !isfile(file)
        @test_throws SystemError Mera._write_file(io -> print(io, "x"), joinpath(dirname(file), "missing", "a.txt"))
    end

    @testset "parts of a JLD2 file that were never written" begin
        dir = mktempdir(); file = joinpath(dir, "a.jld2")
        values, zero_values = collect(1.0:10^6), zeros(10^6)
        for (data, right) in ((values, false), (zero_values, true))
            entries = ("a" => 1, "map" => Dict(:sd => reshape(data, 1000, 1000)))
            @test Mera._write_jld2(file, entries) == file
            @test !Mera._has_hole(file) && Mera._holds(file, entries)
            copy = copy_with_gap(file, joinpath(dir, "b.jld2"), 10^6:7*10^6)
            stat(copy).blocks * 512 < filesize(copy) || continue             # this disk stores no holes
            @test Mera._has_hole(copy) && !Mera._has_hole(copy, 75 * 10^5)
            @test Mera._holds(copy, entries) == right                        # zeros are zeros, stored or not
        end
        # the numbers in Mera's objects are found, a changed one too
        savemap(m, file; quiet...)
        back = loadmap(file; quiet...)
        @test Mera._same_values(m, back) && Mera._same_values(gas, deepcopy(gas))
        back.maps[:sd][end] += 1
        @test !Mera._same_values(m, back)
    end

    @testset "HDF5 needs room for everything before it starts" begin
        file = joinpath(mktempdir(), "a.h5")
        @test Mera._need_room(file, 10) === nothing
        @test_throws "a.h5 can need up to" Mera._need_room(file, 2^60)
    end

    @testset "a file that is replaced or extended" begin
        dir = mktempdir(); file = joinpath(dir, "map.jld2")
        savemap(m, file; quiet...)
        open_file = Mera.jldopen(file)                                       # it would keep the old content
        @test_throws "is open in this session" savemap(m, file; quiet...)
        close(open_file)
        if !Sys.iswindows()
            symlink(file, joinpath(dir, "link.jld2"))                        # a link stays a link
            savemap(projection(gas, :rho; res=64, verbose=false, show_progress=false), joinpath(dir, "link.jld2"); quiet...)
            @test islink(joinpath(dir, "link.jld2")) && haskey(loadmap(file; quiet...).maps, :rho)
        end
        savedata(gas, dir, :write; quiet...)
        @test_throws "already holds hydro data" savedata(gas, dir, :append; quiet...)
        savedata(part, dir, :append; quiet...)
        @test length(loaddata(2, dir, :hydro; quiet...).data) == 512 && length(loaddata(2, dir, :particles; quiet...).data) == 64
    end

    if Sys.isunix()
        @testset "nothing is left of a file that does not fit" begin
            dir = mktempdir(); at(name) = joinpath(dir, name)
            quantities = (vars=[:x, :y, :z, :rho, :p],)
            writers = ["savedata" => () -> savedata(gas, dir, :write; quiet...),
                "savedata, plain" => () -> savedata(gas, dir, :write; compress=false, quiet...),
                "savemap" => () -> savemap(m, at("map.jld2"); quiet...),
                "convertdata" => () -> convertdata(2, :hydro; path=info.path, fpath=dir, show_progress=false, quiet...),
                "jld2" => () -> exportdata(gas, at("gas.jld2"); quantities...),
                "npy" => () -> exportdata(m, at("map.npy"); vars=[:sd]),
                "npz" => () -> exportdata(gas, at("gas.npz"); quantities...),
                "csv" => () -> exportdata(gas, at("gas.csv"); quantities...),
                "csv.gz" => () -> exportdata(gas, at("gas.csv"); compress=true, quantities...),
                "json" => () -> exportdata(m, at("map.json"); vars=[:sd]),
                "vtk" => () -> export_vtk(gas, at("gas"); quiet...),
                "particles to vtk" => () -> export_vtk(part, at("part"); quiet...),
                "RAMSES output" => () -> writeramses(1; hydro=gas, outpath=at("out"), force=true, quiet...)]
            for (name, write_it) in writers
                @testset "$name" begin
                    @test_throws "could not be written" with_file_limit(write_it, 3000)
                    left = [joinpath(d, f) for (d, _, files) in walkdir(dir) for f in files]
                    @test all(f -> filesize(f) < 3000, left)                # only small files that did fit
                    foreach(f -> rm(f; recursive=true), readdir(dir; join=true))
                end
            end
        end

        @testset "what was there before" begin
            dir = mktempdir(); file = joinpath(dir, "output_00002.jld2")
            convertdata(2, :particles; path=info.path, fpath=dir, show_progress=false, quiet...)
            before = read(file)
            # a conversion or a save that fails leaves the older file alone
            @test_throws "could not be written" with_file_limit(3000) do
                convertdata(2; path=info.path, fpath=dir, show_progress=false, quiet...)
            end
            @test_throws "older file of this name is still there" with_file_limit(() -> savedata(gas, dir, :write; quiet...), 3000)
            @test read(file) == before && sort(readdir(dir)) == ["output_00002.jld2", "output_00002.jld2.meta.json"]
            # and so does an append of data that do not fit beside it
            @test !with_file_limit(() -> Mera._fill_jld2(joinpath(dir, "trial.jld2"), "w", ("a" => rand(10^4),), false), 3000)
            @test !isfile(joinpath(dir, "trial.jld2"))
            # with less than that, the append itself fails and says that the file may have suffered
            @test_throws "may be damaged now" with_file_limit(() -> savedata(gas, dir, :append; quiet...), length(before) + 3000)
        end
    end
end
