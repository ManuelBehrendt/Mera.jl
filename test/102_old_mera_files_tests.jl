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
        local stats
        capture_stdout() do
            redirect_stderr(devnull) do                              # progress bar
                stats = batch_convert_mera(olddir, newdir, 2, 2; requested_threads=1,
                                           show_confirmation=false)
            end
        end
        @test stats["success"] == 1 && stats["failed"] == 0
        overview = viewdata(2, path=newdir, verbose=false)
        for dt in keys(direct)
            @test loaddata(2, newdir, dt, verbose=false).data == direct[dt].data
            @test overview[string(dt)]["compression"] isa Mera.Lz4Filter
        end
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
end
