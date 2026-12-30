# ============================================================================
# 113_loaddata_vars_tests.jl: loaddata reads chosen quantities from a Mera file
# ============================================================================
# `loaddata(...; vars)` promises what the reader of the simulation gives with the same `vars`: the same table, sorted by
# the same key, and the same notes on the variables. So the readers of RAMSES are the reference, on the small output in
# assets/. JLD2 reads only the columns that are asked for, also from the file of Mera 1.7 in fixtures/.

@testset "loaddata with chosen quantities" begin
    small  = joinpath(pkgdir(Mera), "assets", "mini_ramses")
    olddir = joinpath(@__DIR__, "fixtures", "mera_1.7")
    quiet  = (verbose=false, show_progress=false)
    info   = getinfo(2, small; verbose=false)
    notes(object) = getfield(object, only(filter(f -> startswith(string(f), "selected_"), fieldnames(typeof(object)))))
    cols(object)  = Mera.IndexedTables.columns(object.data)
    key(object)   = Mera.IndexedTables.pkeynames(object.data)
    same(a, b) = typeof(cols(a)) == typeof(cols(b)) && isequal(cols(a), cols(b)) && key(a) == key(b) &&
                 notes(a) == notes(b) && a.ranges == b.ranges

    newdir = mktempdir()
    savedata(gethydro(info; quiet...), newdir, :write; verbose=false)
    savedata(getparticles(info; quiet...), newdir, :append; verbose=false)
    region = (xrange=[0.2, 0.7], yrange=[0.1, 0.8], zrange=[0.3, 0.9])

    @testset "as the readers of RAMSES: $datatype" for (datatype, reader, choices) in (
            (:hydro, gethydro, ([:rho], [:p, :rho], [:vx, :vy, :vz], [:var1], [:var5, :var1], [:cx, :level, :p], [:p, :p])),
            (:particles, getparticles, ([:mass], [:birth, :vx], [:x, :mass], [:mass, :mass])))
        for vars in choices, dir in (newdir, olddir)
            direct = reader(info; vars, quiet...)
            @test same(loaddata(2, dir, datatype; vars, verbose=false), direct)
            @test same(loaddata(2, dir, datatype; vars, region..., verbose=false),
                       subregion(direct, :cuboid; region..., verbose=false))
        end
    end

    @testset "the names that gethydro notes" begin                  # Mera 1.7 did not note them
        for vars in ([:rho], [:p, :vx], [:all])
            names = gethydro(info; vars, quiet...).used_descriptors
            @test !isempty(names) && loaddata(2, newdir, :hydro; vars, verbose=false).used_descriptors == names
            @test isempty(loaddata(2, olddir, :hydro; vars, verbose=false).used_descriptors)
        end
    end

    @testset "everything, and positions only" begin
        for dir in (newdir, olddir), vars in ([:all], [:rho, :all])
            @test loaddata(2, dir, :hydro; vars, verbose=false).data == gethydro(info; quiet...).data
        end
        cells = loaddata(2, newdir, :hydro; vars=[:level], verbose=false)
        @test keys(cols(cells)) == (:level, :cx, :cy, :cz) && isempty(notes(cells))
        @test cols(loaddata(2, newdir, :hydro; vars=Symbol[], verbose=false)) == cols(cells)
    end

    @testset "all forms of the call, loadall" begin
        wanted = cols(gethydro(info, :p; quiet...))
        for gas in (loaddata(2, newdir, :hydro; vars=[:p], verbose=false),
                    loaddata(2, :hydro; path=newdir, vars=[:p], verbose=false),
                    loaddata(2, newdir; datatype=:hydro, vars=[:p], verbose=false),
                    loaddata(2; path=newdir, datatype=:hydro, vars=[:p], verbose=false),
                    loadall(newdir, 2; components=(:hydro,), vars=[:p], verbose=false).hydro)
            @test cols(gas) == wanted
        end
        shown = capture_stdout(() -> loaddata(2, newdir, :hydro; vars=[:p]))
        @test occursin("Columns: level, cx, cy, cz, p\n", shown)
        loader(info) = loaddata(info.output, newdir, :hydro; vars=[:p], verbose=false)       # as in the docstring
        series = Mera.timeseries(newdir, gas -> length(cols(gas)); mera_files=true, loader, verbose=false)
        @test only(Mera.IndexedTables.select(series, :value)) == 5
    end

    # what was computed from a file with chosen quantities is the same as from all of them
    @testset "analysis" begin
        gas, all_ = loaddata(2, newdir, :hydro; vars=[:rho, :p], verbose=false), loaddata(2, newdir, :hydro; verbose=false)
        @test msum(gas, :Msol) == msum(all_, :Msol) && getvar(gas, :T, :K) == getvar(all_, :T, :K)
        @test projection(gas, :sd; res=16, quiet...).maps[:sd] == projection(all_, :sd; res=16, quiet...).maps[:sd]
        again = mktempdir()
        savedata(gas, again, :write; verbose=false)                 # and it can be saved, and loaded in part, again
        @test same(loaddata(2, again, :hydro; verbose=false), gas)
        @test same(loaddata(2, again, :hydro; vars=[:var5], verbose=false), gethydro(info, :p; quiet...))
    end

    @testset "names that are not in the file" begin
        for dir in (newdir, olddir)
            err = try loaddata(2, dir, :hydro; vars=[:rho, :foo, :var9], verbose=false) catch e; e end
            @test err isa ErrorException
            @test occursin("no hydro column :foo, :var9", err.msg) && occursin(":level, :cx, :cy, :cz, :rho", err.msg)
        end
        @test_throws ":mass" loaddata(2, newdir, :particles; vars=[:rho], verbose=false)
    end

    # the column :cpu lies between the positions, so without it the key has other numbers
    @testset "the file numbers of the cells" begin
        dir, gas = mktempdir(), gethydro(info, [:cpu, :rho, :p]; quiet...)
        savedata(gas, dir, :write; verbose=false)
        for vars in ([:p], [:cpu, :p], [:varn1, :rho])
            @test same(loaddata(2, dir, :hydro; vars, verbose=false), gethydro(info; vars, quiet...))
        end
    end

    # what the small output does not have, made by hand
    function made(T; columns, fields...)
        object = T()
        usual = (; info, lmin=info.levelmin, lmax=info.levelmax, info.boxlen, ranges=[0., 1., 0., 1., 0., 1.], info.scale,
                 used_descriptors=Dict{Any,Any}(), data=Mera.IndexedTables.table(columns))
        for (name, value) in pairs(merge(usual, (; fields...)))
            hasfield(T, name) && setproperty!(object, name, value)
        end
        return object
    end

    @testset "clumps and sinks: the named columns only" begin
        dir, L = mktempdir(), info.boxlen
        found = (index=[1., 2., 3.], peak_x=[.1, .5, .6]L, peak_y=[.5, .5, .2]L, peak_z=[.5, .5, .5]L, mass_cl=[3., 2., 1.])
        formed = (id=[1., 2.], msink=[7., 8.], x=[.1, .5]L, y=[.5, .5]L, z=[.5, .5]L)
        savedata(made(Mera.ClumpDataType; columns=found, selected_clumpvars=collect(keys(found))), dir, :write; verbose=false)
        savedata(made(Mera.SinkDataType; columns=formed, selected_sinkvars=collect(keys(formed))), dir, :append; verbose=false)
        for (kw, rows) in ((;) => 1:3, (; xrange=[0.4, 0.8]) => 2:3)
            part = loaddata(2, dir, :clumps; vars=[:mass_cl, :index], kw..., verbose=false)
            @test cols(part) == (index=found.index[rows], mass_cl=found.mass_cl[rows]) && notes(part) == [:index, :mass_cl]
        end
        part = loaddata(2, dir, :sinks; vars=[:msink], xrange=[0.4, 0.8], verbose=false)
        @test cols(part) == (msink=[8.],) && notes(part) == [:msink]
        @test_throws "name at least one column" loaddata(2, dir, :clumps; vars=Symbol[], verbose=false)
    end

    # `getgravity(...; parents=true)` keeps the values of the refined cells beside the table; they are no part of it
    @testset "gravity and radiation" begin
        dir, gas = mktempdir(), gethydro(info; quiet...)
        cells = cols(gas)[(:level, :cx, :cy, :cz)]
        extended = deepcopy(info)
        extended.gravity_variable_list = [:epot, :ax, :ay, :az]; extended.rt_variable_list = [:Np1, :Fx1]
        parents = (level=Int8[1], cx=Int32[1], cy=Int32[1], cz=Int32[1], values=[[1.0]], vars=[:epot, :ax, :ay, :az])
        (; rho, vx, vy, vz, p) = cols(gas)
        gravity = made(Mera.GravDataType; info=extended, columns=merge(cells, (epot=rho, ax=vx, ay=vy, az=vz)),
                       selected_gravvars=1:4, used_descriptors=Dict{Any,Any}(:parents => parents))
        photons = made(Mera.RtDataType; info=extended, columns=merge(cells, (Np1=p, Fx1=vx)), selected_rtvars=1:2)
        savedata(gravity, dir, :write; verbose=false); savedata(photons, dir, :append; verbose=false)
        part = loaddata(2, dir, :gravity; vars=[:az, :epot], verbose=false)
        @test cols(part) == merge(cells, (epot=rho, az=vz)) && notes(part) == [1, 4]
        @test isequal(part.used_descriptors[:parents], parents)
        part = loaddata(2, dir, :rt; vars=[:Np1], verbose=false)
        @test cols(part) == merge(cells, (Np1=p,)) && notes(part) == [1]
    end

    @testset "the other columns are not read" begin
        dir, n = mktempdir(), 50_000
        many = NamedTuple(Symbol("q", i) => rand(n) for i in 1:20)
        gas = made(Mera.HydroDataType; smallr=0.0, smallc=0.0, selected_hydrovars=Int[],
                   columns=merge((level=fill(3, n), cx=ones(Int, n), cy=ones(Int, n), cz=ones(Int, n)), many))
        savedata(gas, dir, :write; verbose=false)
        used(vars) = (f() = loaddata(2, dir, :hydro; vars, verbose=false); f(); minimum(@allocated(f()) for _ in 1:3))
        @test cols(loaddata(2, dir, :hydro; vars=[:q7], verbose=false)).q7 == many.q7
        # 19 of the 24 columns stay in the file. What every call needs besides differs between systems, and cancels out here.
        @test used([:all]) - used([:q7]) > 19 * sizeof(many.q7)

        # a table with a column of text is read whole, and the chosen columns are taken from it
        gas.data = Mera.IndexedTables.transform(gas.data, :note => fill("a", n))
        savedata(gas, dir, :write; verbose=false)
        @test keys(cols(loaddata(2, dir, :hydro; vars=[:q7], verbose=false))) == (:level, :cx, :cy, :cz, :q7)
        # so is one from a file that is open already, as JLD2 has its types in use
        Mera.JLD2.jldopen(joinpath(dir, "output_00002.jld2")) do file
            @test cols(loaddata(2, dir, :hydro; vars=[:q7], verbose=false)).q7 == many.q7
        end
    end
end
