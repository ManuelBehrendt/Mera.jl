# The clump files of RAMSES: one text file per process, the first line names the columns. The files here
# are written by hand, so every value that getclumps must return is known.
using Random

@testset verbose=true "clump files" begin

    names  = [:index, :halo, :lev, :parent, :ncell, :peak_x, :peak_y, :peak_z, Symbol("rho-"), :mass_cl]
    boxlen = 100.0

    # an output whose files hold `rows` (one list per process), in a folder per `group` processes if asked
    function output(dir, rows; header=names, group=0)
        folder(cpu) = mkpath(joinpath(dir, "output_00007", group == 0 ? "" : "group_" * lpad(cld(cpu, group), 5, '0')))
        touch(joinpath(folder(1), "info_00007.txt"))
        for (cpu, clumps) in enumerate(rows)
            open(joinpath(folder(cpu), "clump_00007.txt" * lpad(cpu, 5, '0')), "w") do io
                println(io, "   ", join(header, "   "), "   ")
                foreach(clump -> println(io, "   ", join(clump, "   "), "  "), clumps)
            end
        end
        info = Mera.InfoType()
        info.output, info.path, info.ncpu, info.boxlen, info.simcode = 7, dir, length(rows), boxlen, "RAMSES"
        info.constants  = Mera.createconstants()
        info.scale      = Mera.createscales(info.constants.kpc, 1e-24, 1e15, 1e40, info.constants)
        info.fnames     = Mera.createpath(7, dir)
        info.descriptor = Mera.DescriptorType()
        return Mera.readclumpfile1!(info)
    end

    # clump i has the value 1000 i + j in column j, but a peak inside the box
    clump(i, columns=length(names)) = [6 <= j <= 8 ? 10.0i + j : 1000.0i + j for j in 1:columns]
    rows     = [[clump(1), clump(2)], [], [clump(3)], [clump(4), clump(5), clump(6)]]
    expected = reduce(hcat, clump.(1:6))'                    # one row per clump, in the order of the files
    matrix(clumps) = reduce(hcat, [getproperty(clumps.data.columns, n) for n in propertynames(clumps.data.columns)])
    load(info, args...; kw...) = getclumps(info, args...; verbose=false, kw...)

    @testset "all columns, files in $(group == 0 ? "one folder" : "groups of $group")" for group in (0, 1, 2, 16)
        info = output(mktempdir(), rows; group)
        @test info.clumps && info.clumps_variable_list == names
        clumps = load(info)
        @test clumps isa ClumpDataType && clumps.selected_clumpvars == names
        @test collect(propertynames(clumps.data.columns)) == names && matrix(clumps) == expected
    end

    @testset "columns by their names, in any order" begin
        info = output(mktempdir(), rows)
        rnd  = MersenneTwister(3)
        for wanted in [[[n] for n in names]; [[:lev, :mass_cl], [:mass_cl, :lev], [:mass_cl, :all]];
                       [shuffle(rnd, names)[1:rand(rnd, 1:10)] for _ in 1:30]]
            clumps  = load(info, wanted)
            numbers = :all in wanted ? (1:10) : findall(in(wanted), names)
            @test clumps.selected_clumpvars == names[numbers] && matrix(clumps) == expected[:, numbers]
            @test load(info; vars=wanted).data == clumps.data
        end
        @test load(info, :mass_cl).data == load(info, [:mass_cl]).data
        @test_throws "no clump variable :mass, :foo. Available: :index, :halo, :lev" load(info, [:mass, :lev, :foo])
        @test_throws "name at least one clump variable. Available: :index" load(info, Symbol[])
    end

    @testset "columns that the header does not name" begin
        info   = output(mktempdir(), [[clump(1, 13)], [clump(2, 13)]])
        longer = [names; :vx; :vy; :vz]
        clumps = load(info, longer)
        @test clumps.selected_clumpvars == longer && matrix(clumps) == reduce(hcat, clump.(1:2, 13))'
        @test matrix(load(info)) == expected[1:2, :]
        speed = [sqrt(sum(abs2, clump(i, 13)[11:13])) for i in 1:2]
        @test getvar(clumps, :v) ≈ speed && getvar(clumps, :ekin) ≈ 0.5 .* expected[1:2, 10] .* speed .^ 2
        @test_throws "getvar: :v is not a column" getvar(load(info), :v)
        @test_throws "names 14 columns" load(info, [longer; :more])
        @test_throws "no clump variable :vx. Available" load(info, [:index, :vx])     # its place is not known
    end

    @testset "a region keeps the clumps whose peak lies inside" begin
        info = output(mktempdir(), rows)
        x = expected[:, 6]
        for (lo, hi) in ((0.1, 0.4), (0.36, 0.36), (0.0, 0.2), (0.9, 1.0))
            inside = lo * boxlen .<= x .<= hi * boxlen
            @test matrix(load(info; xrange=[lo, hi])) == expected[inside, :]
            @test matrix(load(info, :mass_cl; xrange=[lo, hi])) == expected[inside, 10:10]
        end
        @test getvar(load(info; xrange=[-5, 5], yrange=[-5, 5], center=[26, 27, 0], range_unit=:kpc), :index) == [2001.0]
        # region values: the peaks lie 17.3 kpc apart along the diagonal
        clumps = load(info)
        for (radius, inside) in ((15.0, [2]), (20.0, 1:3))
            region = sphere(radius; center=[26., 27., 28.], range_unit=:kpc)
            @test findall(getmask(clumps, region)) == inside
            @test matrix(subregion(clumps, region; verbose=false)) == expected[inside, :]
            @test matrix(subregion(clumps, region; inverse=true, verbose=false)) == expected[setdiff(1:6, inside), :]
        end
        # the same with a shape by its name; the peaks have a distance of 14.1 kpc in x and y
        B = (center=[26., 27., 28.], range_unit=:kpc, verbose=false)
        for (shape, size, inside) in ((:sphere, (radius=20.0,), 1:3), (:cylinder, (radius=15.0, height=5.0), [2]),
                                      (:cylinder, (radius=15.0, height=12.0), 1:3), (:cuboid, (xrange=[-1, 11], yrange=[-1, 11], zrange=[-1, 11]), 2:3))
            @test matrix(subregion(clumps, shape; size..., B...)) == expected[inside, :]
            @test matrix(subregion(clumps, shape; size..., inverse=true, B...)) == expected[setdiff(1:6, inside), :]
        end
        @test_throws "needs a nonzero `radius`" subregion(clumps, :sphere; B...)
        @test_throws "needs a nonzero `radius` and `height`" subregion(clumps, :cylinder; radius=5.0, B...)
        @test_throws "needs nonzero inner and outer radii" shellregion(clumps, :sphere; radius=[0.0, 5.0], B...)
        short = output(mktempdir(), [[[1.0, 5.0]]]; header=[:index, :ncell])
        @test matrix(load(short)) == [1.0 5.0]
        @test_throws "no :peak_x, :peak_y and :peak_z" load(short; xrange=[0.1, 0.2])
    end

    @testset "no clumps, missing files" begin
        clumps = load(output(mktempdir(), [[], []]))
        @test length(clumps.data) == 0 && collect(propertynames(clumps.data.columns)) == names
        dir  = mktempdir()
        info = output(dir, rows)
        rm(joinpath(dir, "output_00007", "clump_00007.txt00003"))
        @test_throws "1 of the 4 files needed here are missing" load(info)
        @test_throws "clump_00007.txt, number 3. Without them" load(info)
    end

    @testset "a real output" begin
        if PUBLIC_AVAILABLE && isdir(PUBLIC_FIXTURES[:clumps3d].path)
            path = PUBLIC_FIXTURES[:clumps3d].path
            info = getinfo(maximum(checkoutputs(path, verbose=false).outputs), path, verbose=false)
            all_columns = load(info)
            @test length(all_columns.data) > 0 && all_columns.selected_clumpvars == info.clumps_variable_list
            for name in info.clumps_variable_list
                @test getproperty(load(info, name).data.columns, name) == getproperty(all_columns.data.columns, name)
            end
        else
            @test_skip "clumps3d not found"
        end
    end
end
