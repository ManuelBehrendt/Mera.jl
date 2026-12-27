# Data-free: reader-interface registry (multi-code routing + derived capabilities).
# Covers: built-in registrations, supports/capabilities, fail-fast guards on
# getgravity/getrt/getclumps, registry routing of gethydro/getparticles/getinfo,
# the detect_simcode hook, and registration validation. No simulation data needed.

# A bare InfoType with just the fields the entry points touch before any file I/O.
function _registry_stub_info(simcode::String)
    info = Mera.InfoType()
    info.simcode = simcode
    info.levelmax = Int32(6)
    return info
end

@testset "Reader registry" begin

    @testset "built-in registrations" begin
        for code in (:ramses, :pluto, :chombo, :athena, :flash, :gadget)
            @test haskey(Mera._READERS, code)
        end
        @test Mera._READERS[:gadget].simcodes == ["GADGET", "AREPO", "SWIFT", "GIZMO"]
        # every registered simcode string resolves back to its reader
        for (s, code) in Mera._SIMCODE_TO_READER
            @test Mera._reader_by_simcode(s).code === code
        end
    end

    @testset "supports / capabilities" begin
        @test capabilities(_registry_stub_info("RAMSES")) ==
              [:info, :hydro, :particles, :gravity, :rt, :clumps, :physics, :input_files,
               :outputs, :output_files]
        @test capabilities(_registry_stub_info("PLUTO")) == [:info, :hydro, :particles, :physics, :input_files, :outputs, :output_files]
        # the GADGET-HDF5 family gained :groups (SUBFIND/FoF catalogue) — getgroups(info) —
        # and :logs (the run-time ASCII files: sfr.txt, blackholes.txt, info.txt, …)
        @test capabilities(_registry_stub_info("AREPO")) == [:info, :particles, :groups, :logs, :physics, :input_files, :outputs, :output_files]
        # :logs is registered only where a reader exists; RAMSES must report false rather
        # than pretend, since its run-time files are a different set entirely
        @test supports(_registry_stub_info("AREPO"), :logs)
        @test !supports(_registry_stub_info("RAMSES"), :logs)
        @test !supports(_registry_stub_info("PLUTO"), :logs)
        @test capabilities(_registry_stub_info("Athena++")) == [:info, :hydro, :physics, :input_files, :outputs, :output_files]
        # unknown simcode (e.g. from an old mera-file) falls back to RAMSES-native
        @test capabilities(_registry_stub_info("UNKNOWN_LEGACY")) ==
              capabilities(_registry_stub_info("RAMSES"))
        @test supports(_registry_stub_info("PLUTO"), :hydro)
        @test !supports(_registry_stub_info("PLUTO"), :gravity)
        @test !supports(_registry_stub_info("GADGET"), :hydro)
        @test_throws ErrorException supports(_registry_stub_info("RAMSES"), :nonsense)
    end

    @testset "fail-fast guards" begin
        pluto = _registry_stub_info("PLUTO")
        for (f, name) in ((getgravity, "getgravity"), (getrt, "getrt"), (getclumps, "getclumps"))
            err = try; f(pluto); nothing; catch e; e; end
            @test err isa ErrorException
            @test occursin("$name is not available", err.msg)
            @test occursin("PLUTO", err.msg)
        end
        # gethydro on a particle-family code errors with the getparticles hint
        arepo = _registry_stub_info("AREPO")
        err = try; gethydro(arepo); nothing; catch e; e; end
        @test err isa ErrorException
        @test occursin("gethydro is not available", err.msg)
        @test occursin("getparticles", err.msg)   # the reader's note
        # getparticles on a hydro-only grid code errors too
        chombo = _registry_stub_info("CHOMBO")
        err = try; getparticles(chombo); nothing; catch e; e; end
        @test err isa ErrorException
        @test occursin("getparticles is not available", err.msg)
    end

    @testset "dummy reader: routing, detection hook, cleanup" begin
        marker = "__mera_registry_dummy__"
        try
            Mera.register_reader!(:dummycode;
                simcodes = ["DUMMY"],
                name = "Dummy (test)",
                detect = p -> occursin(marker, p),
                priority = 1,
                note = "Test-only reader.",
                info = (out, path; verbose=true) -> (:dummy_info, out, path),
                hydro = (info; kwargs...) -> :dummy_hydro,
                physics = info -> nothing)

            # capability derivation
            dummy = _registry_stub_info("DUMMY")
            @test capabilities(dummy) == [:info, :hydro, :physics]

            # routing: gethydro on the DUMMY simcode reaches the registered closure
            @test gethydro(dummy) === :dummy_hydro
            # missing capability errors and names the reader's note
            err = try; getparticles(dummy); nothing; catch e; e; end
            @test err isa ErrorException
            @test occursin("Dummy (test)", err.msg) && occursin("Test-only reader.", err.msg)
            # only functions that exist are named: there is no getphysics
            @test occursin("Available: getinfo, gethydro.", err.msg)

            # detection hook wins before the built-in chain; getinfo routes through it
            @test Mera.detect_simcode("/no/such/place/$marker") === :dummycode
            @test getinfo(output=3, path="/no/such/place/$marker", verbose=false) ===
                  (:dummy_info, 3, "/no/such/place/$marker")

            # duplicate simcode registration is rejected
            @test_throws ErrorException Mera.register_reader!(:dummy2;
                simcodes = ["PLUTO"], info = (o, p; kw...) -> nothing)
        finally
            Mera.unregister_reader!(:dummycode)
        end
        @test !haskey(Mera._READERS, :dummycode)
        @test Mera._reader_by_simcode("DUMMY") === nothing
        # an empty directory still detects as RAMSES (built-in chain unchanged)
        @test Mera.detect_simcode(mktempdir()) === :ramses
    end

    @testset "getinfo without an output number, and one that is not there" begin
        # a reader for another code: the only output of the folder, else output 1
        marker = "__mera_number_dummy__"
        try
            for (outputs, expected) in ((path -> [7], 7), (path -> [3, 7], 1), (path -> Int[], 1), (nothing, 1))
                Mera.register_reader!(:numbers; simcodes=["NUMBERS"], detect=p -> occursin(marker, p), priority=1,
                                      info=(o, path; verbose=true) -> (o, path), outputs=outputs)
                @test getinfo(marker) == (expected, marker)
                @test getinfo(path=marker) == (expected, marker)
                @test getinfo(marker; output=3) == getinfo(3, marker) == (3, marker)
            end
        finally
            Mera.unregister_reader!(:numbers)
        end

        # RAMSES: the example that comes with Mera holds output 2 only
        example = joinpath(pkgdir(Mera), "assets", "mini_ramses")
        @test getinfo(example; verbose=false).output == 2
        message(args...) = try getinfo(args...; verbose=false); "" catch e; sprint(showerror, e) end
        @test occursin("output_00005", message(5, example)) && endswith(message(5, example), "The folder holds output(s) 2.")
        inside = joinpath(example, "output_00002")
        for path in (inside, inside * "/", joinpath(inside, ""))
            @test endswith(message(2, path), "getinfo(2, $(repr(example))).") && endswith(message(path), "getinfo(2, $(repr(example))).")
        end
        @test endswith(message(mktempdir()), "The folder holds no complete RAMSES output.")
        @test endswith(message(5, joinpath(example, "none")), "info_00005.txt !")
        # with outputs 1 and 2 in the folder, output 1 is read; with many, the message counts them
        two = mktempdir()
        symlink(inside, joinpath(two, "output_00002"))
        cp(inside, joinpath(two, "output_00001"))
        mv(joinpath(two, "output_00001", "info_00002.txt"), joinpath(two, "output_00001", "info_00001.txt"))
        @test Mera._default_output(:ramses, two) == 1
        for i in 11:30
            mkpath(joinpath(two, "output_000$i")); touch(joinpath(two, "output_000$i", "info_000$i.txt"))
        end
        @test endswith(message(5, two), "The folder holds 22 outputs, 1 to 30.")
    end

    @testset "convertdata works for a registered reader without RAMSES folders" begin
        marker = "__mera_convert_dummy__"
        gas = synthetic_clumps(; lmax=4).gas
        gas.info.simcode = "ONEFILE"
        snap = joinpath(mktempdir(), marker)
        write(snap, zeros(UInt8, 5000))
        gas.info.path = snap
        out = mktempdir()
        try
            Mera.register_reader!(:onefile; simcodes=["ONEFILE"], name="One file", detect=p -> occursin(marker, p),
                priority=1, info=(o, path; kwargs...) -> gas.info, hydro=(info; kwargs...) -> gas)
            st = convertdata(gas.info.output, [:hydro]; path=snap, fpath=out, verbose=false, show_progress=false)
            @test st["size"]["folder"][1] == 5000 && st["size"]["selected"][1] == 5000
            back = loaddata(gas.info.output, out, :hydro; verbose=false)
            @test getvar(back, :rho) == getvar(gas, :rho)
        finally
            Mera.unregister_reader!(:onefile)
        end
    end

    # The global switches verbose() and showprogress() are applied before a reader is called, so
    # that every reader follows them, also one that does not ask for them itself.
    @testset "verbose(false) and showprogress(false) reach a registered reader" begin
        marker = "__mera_quiet_dummy__"
        gas = synthetic_clumps(; lmax=4).gas
        gas.info.simcode = "TALKS"
        got = Dict{Symbol,Any}()
        modes = (Mera.verbose_mode, Mera.showprogress_mode)
        try
            Mera.register_reader!(:talks; simcodes=["TALKS"], name="Talks", detect=p -> occursin(marker, p),
                priority=1, select_vars=true,
                info=(o, path; verbose=true) -> (got[:info] = verbose; gas.info),
                hydro=(info; verbose=true, show_progress=true, kwargs...) -> (got[:hydro] = (verbose, show_progress); gas),
                particles=(info; verbose=true, show_progress=true, kwargs...) -> (got[:particles] = (verbose, show_progress); :parts))
            load() = (info = getinfo(1, marker); gethydro(info); getparticles(info))
            verbose(nothing); showprogress(nothing)
            @test occursin("composition", capture_stdout(load))
            @test got == Dict(:info => true, :hydro => (true, true), :particles => (true, true))
            quiet = ArgumentsType(verbose=false, show_progress=false)
            gethydro(gas.info; myargs=quiet)
            @test got[:hydro] == (false, false)
            verbose(false); showprogress(false)
            @test isempty(capture_stdout(load))
            @test got == Dict(:info => false, :hydro => (false, false), :particles => (false, false))
        finally
            verbose(modes[1]); showprogress(modes[2])
            Mera.unregister_reader!(:talks)
        end
    end

    # `vars=` is a NAMED parameter of gethydro, so it never lands in `kwargs...`. A frontend
    # only receives it when it declares `select_vars=true`; otherwise gethydro refuses instead
    # of silently handing back every column.
    @testset "select_vars: column selection is forwarded only when declared" begin
        try
            Mera.register_reader!(:novars; simcodes = ["NOVARS"], name = "No column select",
                hydro = (info; kwargs...) -> :all_columns)
            nov = _registry_stub_info("NOVARS")
            @test Mera._READERS[:novars].select_vars == false     # the default
            @test gethydro(nov) === :all_columns                  # vars=[:all] still routes
            err = try; gethydro(nov; vars=[:rho]); nothing; catch e; e; end
            @test err isa ArgumentError
            @test occursin("column selection", err.msg) && occursin("rho", err.msg)
        finally
            Mera.unregister_reader!(:novars)
        end

        try
            Mera.register_reader!(:yesvars; simcodes = ["YESVARS"], name = "Column select",
                select_vars = true,
                hydro = (info; vars=:all, kwargs...) -> vars)
            yes = _registry_stub_info("YESVARS")
            @test Mera._READERS[:yesvars].select_vars == true
            @test gethydro(yes; vars=[:rho, :vx]) == [:rho, :vx]  # reaches the frontend intact
            @test gethydro(yes) === :all                          # [:all] is normalised to :all
        finally
            Mera.unregister_reader!(:yesvars)
        end
    end

    # The other named keywords of getparticles never reach `kwargs...` either. `show_progress`
    # and `myargs` used to vanish, and `stars=false` returned the stars.
    @testset "getparticles: named keywords reach the reader, or are refused" begin
        got = Ref{Any}(nothing)
        try
            Mera.register_reader!(:kwtoy; simcodes = ["KWTOY"], name = "Keyword toy",
                particles = (info; xrange=[missing, missing], yrange=[missing, missing],
                             zrange=[missing, missing], center=[0., 0., 0.], range_unit=:standard,
                             verbose=true, show_progress=true, vars=:all) ->
                    (got[] = (; xrange, verbose, show_progress); :parts))
            toy = _registry_stub_info("KWTOY")
            @test getparticles(toy; show_progress=false) === :parts
            @test got[].show_progress == false
            getparticles(toy; myargs=ArgumentsType(xrange=[0.1, 0.2], verbose=false, show_progress=false))
            @test got[].xrange == [0.1, 0.2] && got[].verbose == false && got[].show_progress == false
            for kw in ((stars=false,), (subsample=0.5,), (presorted=false,), (print_filenames=true,),
                       (max_threads=Threads.nthreads() + 1,))
                err = try; getparticles(toy; kw...); nothing; catch e; e; end
                @test err isa ArgumentError && occursin(string(first(keys(kw))), err.msg)
            end
            @test getparticles(toy; stars=true) === :parts      # the default value is no request
        finally
            Mera.unregister_reader!(:kwtoy)
        end
    end

    @testset "kwargs passthrough: native RAMSES path rejects leftovers" begin
        ram = _registry_stub_info("RAMSES")
        for f in (gethydro, getparticles)
            err = try; f(ram; families=[0]); nothing; catch e; e; end
            @test err isa ErrorException
            @test occursin("unsupported keyword argument(s) for RAMSES data: families", err.msg)
        end
        err = try; getinfo(output=1, path=mktempdir(), families=[0]); nothing; catch e; e; end
        @test err isa ErrorException
        @test occursin("unsupported keyword argument(s) for RAMSES data: families", err.msg)
    end

    @testset "unknown code / capability matrix" begin
        err = try; getinfo(output=1, path=".", code=:nosuchcode); nothing; catch e; e; end
        @test err isa ErrorException
        @test occursin("unknown code :nosuchcode", err.msg) && occursin(":ramses", err.msg)

        m = Mera.capability_matrix()
        @test occursin("RAMSES", m) && occursin("`:pluto`", m)
        # one header + one separator + one row per registered reader
        @test count(==('\n'), m) == 2 + length(Mera._READERS)
        # a column is headed by a function only if Mera has it, the others by the capability
        getters = [Symbol(g.match) for g in eachmatch(r"(?<=`)get\w+(?=` \|)", first(split(m, '\n')))]
        @test :gethydro in getters && all(g -> isdefined(Mera, g), getters)
        @test occursin("`:physics`", m)
    end

    @testset "an external reader runs the whole analysis (docs: Adding a Reader)" begin
        # The toy reader from docs/src/adding_a_reader.md, registered from outside the package.
        # The claim on that page is that the analysis layer does not care which code wrote the data;
        # this checks it end to end: routing, units, projections on and off axis, and regions.
        function getinfo_toy(output::Int, path::String; verbose=true, kwargs...)
            info = InfoType()
            info.simcode = "TOYEXT"; info.output = output; info.path = path; info.ndim = 3
            info.levelmin = 3; info.levelmax = 3; info.boxlen = 10.0
            info.time = 0.0; info.aexp = 1.0; info.H0 = 0.0; info.omega_m = 0.0; info.omega_l = 0.0
            info.unit_l = 3.086e21; info.unit_d = 1.67e-24; info.unit_t = 3.156e13   # kpc, m_p, Myr
            info.gamma = 5/3; info.hydro = true; info.nvarh = 1; info.variable_list = [:rho]
            info.descriptor = DescriptorType()
            createconstants!(info); createscales!(info)
            return info
        end
        function gethydro_toy(info::InfoType; kwargs...)
            n = 2^info.levelmin
            lv, cx, cy, cz, rho = Int[], Int[], Int[], Int[], Float64[]
            for i in 1:n, j in 1:n, k in 1:n
                push!(lv, info.levelmin); push!(cx, i); push!(cy, j); push!(cz, k); push!(rho, 1.0)
            end
            d = HydroDataType()
            d.data = Mera.IndexedTables.table((level=lv, cx=cx, cy=cy, cz=cz, rho=rho);
                                              pkey=[:level, :cx, :cy, :cz])
            d.info = info; d.lmin = info.levelmin; d.lmax = info.levelmax; d.boxlen = info.boxlen
            d.ranges = [0.,1.,0.,1.,0.,1.]; d.selected_hydrovars = [1]
            d.used_descriptors = Dict(); d.smallr = 0.0; d.smallc = 0.0; d.scale = info.scale
            return d
        end
        try
            register_reader!(:toyext; simcodes = ["TOYEXT"], name = "Toy (external package)",
                             info = getinfo_toy, hydro = gethydro_toy)
            info = getinfo_toy(1, "/nowhere"; verbose=false)
            gas  = gethydro(info)                                   # routed through the registry
            @test length(gas.data) == 512
            # a 10 kpc box at one proton per cm³, computed by hand from the CGS units above
            Mbox = 1.67e-24 * (10 * 3.086e21)^3 / info.constants.Msol
            @test isapprox(msum(gas, :Msol), Mbox; rtol=1e-10)
            @test capabilities(info) == [:info, :hydro]
            @test !supports(info, :gravity)
            for kw in ((direction=:z,), (inclination=40.0, azimuth=20.0, axis=[0.0, 0.0, 1.0]))
                pr = projection(gas, :mass, :Msol; verbose=false, show_progress=false, kw...)
                @test isapprox(sum(pr.maps[:mass]), Mbox; rtol=1e-10)
            end
            # a uniform medium: the enclosed mass of a sphere is its volume fraction of the box
            sub = subregion(gas, sphere(3.0; range_unit=:kpc); verbose=false)   # 3 of 10 kpc
            @test isapprox(msum(sub, :Msol) / Mbox, 4π/3 * 0.3^3; rtol=0.02)
        finally
            Mera.unregister_reader!(:toyext)
        end
        @test !haskey(Mera._READERS, :toyext)
    end
end
