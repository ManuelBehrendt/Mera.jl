# ============================================================================
# 102_old_mera_files_tests.jl: files of an older Mera stay readable
# ============================================================================
# fixtures/mera_1.7/output_00002.jld2 was written by Mera 1.7.0 (JLD2 0.5.13, CodecLz4 0.4.6) from
# assets/mini_ramses: 512 cells and 64 particles, its paths shortened to "mini_ramses". It holds the
# structs of that version and, like every file up to Mera 1.7, the LZ4 compressor as an object of
# CodecLz4. Everything is in the repository, so CI reads a real old file with the packages a new
# installation gets. CodecLz4 0.4.7 changed that object, and viewdata and batch_convert_mera failed.

# an object that is written without trouble and cannot be read back
struct _Unreadable
    x::Int
end
Mera.JLD2.writeas(::Type{_Unreadable}) = Int
Mera.JLD2.wconvert(::Type{Int}, u::_Unreadable) = u.x
Mera.JLD2.rconvert(::Type{_Unreadable}, ::Int) = error("this entry cannot be read")

# what `work()` returns, and the warnings it gives about the file. What it prints is dropped, and so are
# the warnings of the converter that this computer has little free memory left.
function _with_warnings(work)
    logger, result = Test.TestLogger(min_level=Base.CoreLogging.Warn), Ref{Any}()
    Base.CoreLogging.with_logger(logger) do
        capture_stdout() do
            redirect_stderr(() -> (result[] = work()), devnull)          # progress bars
        end
    end
    return result[], filter(w -> !occursin(r"memory|safety margin"i, string(w.message)), logger.logs)
end

@testset "files of an older Mera stay readable" begin
    olddir = joinpath(@__DIR__, "fixtures", "mera_1.7")
    info   = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"), verbose=false)
    direct = (hydro     = gethydro(info, verbose=false, show_progress=false),
              particles = getparticles(info, verbose=false, show_progress=false))

    @testset "loaddata and infodata" begin
        old = infodata(2, path=olddir, verbose=false)
        @test old isa InfoType
        @test (old.boxlen, old.time, old.levelmax) == (info.boxlen, info.time, info.levelmax)
        for dt in keys(direct)
            @test loaddata(2, olddir, dt, verbose=false).data == direct[dt].data
        end
    end

    # Only the scales of a file know the composition of the gas. Up to 1.12.1 loaddata replaced it by the
    # default, so :nH and :T of a run with another one changed on the way through a file.
    @testset "the composition of the gas is kept" begin
        factors(info) = (info.scale.nH, info.scale.NH_cm2, info.scale.K, info.scale.T_mu)
        gas, dir = deepcopy(direct.hydro), mktempdir()
        for composition in ((X_frac=0.711, mu=0.614), (X_frac=0.76, mu=0.6), (X_frac=1.0, mu=1.0), (X_frac=0.76, mu=1/0.76))
            setcomposition!(gas; composition...)
            savedata(gas, dir; fmode=:write, verbose=false)
            loaded = loaddata(2, dir, :hydro; verbose=false)
            @test all(factors(loaded.info) .≈ factors(gas.info)) && loaded.scale === loaded.info.scale
            @test all(factors(infodata(2, dir, :hydro; verbose=false)) .≈ factors(gas.info))
        end

        # a file of Mera 1.7, and one without :T (Mera 1.1), have the default composition
        @test factors(infodata(2; path=olddir, verbose=false)) == factors(info)
        older = deepcopy(info); older.scale.T = older.scale.K = 1.0
        @test factors(Mera._renew_scales!(older)) == factors(info)
        # unless it is a run with radiative transfer that states its own
        older.rt = true; older.descriptor.rt = Dict(:X_fraction => 1.0)
        @test Mera._renew_scales!(older).scale.nH ≈ info.scale.nH / 0.76
    end

    @testset "viewdata" begin
        overview = viewdata(2, path=olddir, verbose=false)
        for dt in ("hydro", "particles")
            @test overview[dt]["versions"]["Mera"] == [v"1.7.0"]
            @test overview[dt]["memory"][1] > 0
            @test startswith(Mera._compression_label(overview[dt]["compression"]), "LZ4FrameCompressor")
        end
    end

    @testset "batch_convert_mera writes it in the current format" begin
        newdir = mktempdir()
        stats, warnings = _with_warnings(() -> batch_convert_mera(olddir, newdir, 2, 2; requested_threads=1,
                                                                  show_confirmation=false))
        @test stats["success"] == 1 && stats["failed"] == 0
        @test isempty(warnings)                                      # up to 1.13.0 a page of them
        overview = viewdata(2, path=newdir, verbose=false)
        for dt in keys(direct)
            @test loaddata(2, newdir, dt, verbose=false).data == direct[dt].data
            @test overview[string(dt)]["compression"] isa Mera.Lz4Filter
        end
    end

    # JLD2 looks through all types of a file before it adds to it. Up to 1.13.0 it failed at the compressor
    # in a file of Mera 1.7, with an error that did not tell why.
    @testset "savedata adds to it" begin
        dir = mktempdir()
        chmod(cp(joinpath(olddir, "output_00002.jld2"), joinpath(dir, "output_00002.jld2")), 0o644)
        gravity = Mera.GravDataType()
        gas = direct.hydro
        for field in (:info, :lmin, :lmax, :boxlen, :ranges, :scale)
            setfield!(gravity, field, getfield(gas, field))
        end
        cells = Mera.IndexedTables.columns(gas.data)
        gravity.data = Mera.IndexedTables.table(cells.level, cells.cx, cells.cy, cells.cz, 2 .* cells.rho;
                                                names=[:level, :cx, :cy, :cz, :epot], pkey=[:level, :cx, :cy, :cz])
        gravity.selected_gravvars, gravity.used_descriptors = [1], Dict{Any,Any}()
        _, warnings = _with_warnings(() -> savedata(gravity, dir; fmode=:append))
        @test isempty(warnings)
        @test loaddata(2, dir, :gravity; verbose=false).data == gravity.data
        for dt in keys(direct)
            @test loaddata(2, dir, dt; verbose=false).data == direct[dt].data
        end
    end

    # `convertdata` adds its statistics to a file. Up to 1.8.0 they held objects of TimerOutputs, which
    # Mera no longer loads.
    @testset "batch_convert_mera leaves out statistics that it cannot read" begin
        dir, newdir = mktempdir(), mktempdir()
        old = chmod(cp(joinpath(olddir, "output_00002.jld2"), joinpath(dir, "output_00002.jld2")), 0o644)
        Mera._write_jld2(old, ("convertstat" => Dict("TimerOutputs" => _Unreadable(1)),); mode="a+")
        stats, warnings = _with_warnings(() -> batch_convert_mera(dir, newdir, 2, 2; requested_threads=1,
                                                                  show_confirmation=false))
        @test stats["success"] == 1 && stats["failed"] == 0
        @test !haskey(viewdata(2, newdir; verbose=false), "convertstat")
        for dt in keys(direct)
            @test loaddata(2, newdir, dt, verbose=false).data == direct[dt].data
        end
        @test all(w -> occursin("statistics in output_00002.jld2 cannot be read", w.message), warnings)
    end

    @testset "batch_convert_mera keeps the statistics of convertdata" begin
        dir, newdir = mktempdir(), mktempdir()
        _with_warnings() do
            convertdata(2; path=joinpath(pkgdir(Mera), "assets", "mini_ramses"), fpath=dir, verbose=false, show_progress=false)
            batch_convert_mera(dir, newdir, 2, 2; requested_threads=1, show_confirmation=false)
        end
        before, after = (viewdata(2, d; verbose=false)["convertstat"] for d in (dir, newdir))
        @test keys(before) == keys(after) && before["size"] == after["size"]
    end

    @testset "viewdata: an unreadable entry costs only itself" begin
        dir = mktempdir()
        Mera.JLD2.jldopen(joinpath(dir, "output_00001.jld2"), "w") do f
            f["hydro/information/compression"] = _Unreadable(1)
            f["hydro/information/memory"] = (1.0, "KB")
            f["hydro/information/versions/merafile_version"] = 1.0
        end
        overview = @test_logs (:warn, r"could not read 'hydro/information/compression'") match_mode=:any begin
            viewdata(1, path=dir, verbose=false)
        end
        @test !haskey(overview["hydro"], "compression")
        @test overview["hydro"]["memory"] == (1.0, "KB")
        @test overview["hydro"]["versions"]["merafile_version"] == 1.0
    end

    # JLD2 stops at such a file with an error that does not name it, which is no help in a loop
    @testset "a damaged file is named in the error" begin
        dir = mktempdir(); file = joinpath(dir, "output_00002.jld2")
        # on Windows one path can hold both separators
        slashes(text) = replace(text, '\\' => '/')
        says(text) = message -> occursin(slashes(text), slashes(message))
        savedata(direct.hydro, dir; fmode=:write, verbose=false)
        whole = read(file)
        readers = (() -> loaddata(2, dir, :hydro; verbose=false), () -> infodata(2, dir; verbose=false),
                   () -> viewdata(2, dir; verbose=false), () -> loadall(dir, 2; verbose=false),
                   () -> upgrade_merafile(2, dir; verbose=false))
        for (content, reason) in ((whole[1:end÷2], "EOFError"), (UInt8[], "EOFError"),
                                  (vcat(whole[1:end÷2], zeros(UInt8, length(whole) - length(whole) ÷ 2)), "Invalid"))
            write(file, content)
            for read in readers
                message = redirect_stderr(devnull) do                       # JLD2 warns about an empty file
                    try read(); "" catch err sprint(showerror, err) end
                end
                @test message |> says("cannot read $file, it may be cut off or damaged ($reason")
            end
        end
        write(file, whole)
        @test readers[1]().data == direct.hydro.data
        @test_throws says("$file holds no gravity data, only: hydro") loaddata(2, dir, :gravity; verbose=false)
        @test_throws says("there is no file $(joinpath(dir, "output_00003.jld2"))") infodata(3, dir; verbose=false)
    end
end
