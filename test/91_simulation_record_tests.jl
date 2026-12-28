# 91_simulation_record_tests.jl: simulationrecord describes a simulation, datacite turns it into
# DataCite metadata.
#
# The Fortran namelist cleaner and the DataCite builder are tested data-free; the records
# themselves on the RAMSES fixtures: a galaxy run with star formation and feedback (one output)
# and the 43-output Sedov run (the run-level part, sizes, namelist changes).

const _J91 = Mera.JSON3

@testset "simulation records" begin
    @testset "Fortran namelist values (data-free)" begin
        fv = Mera._fortran_value
        @test fv(".true.") === true && fv(".false.") === false
        @test fv("10. !H/cc") == 10.0
        @test fv("1d-3") == 0.001 && fv("1.5D2") == 150.0
        @test fv("6") === 6
        @test fv("'hllc'") == "hllc"
        @test fv("'grafic!files' ! a comment") == "grafic!files"      # `!` inside quotes stays
        @test fv("20*2") == fill(2, 20)
        @test fv("0, 0,-1,+1") == [0, 0, -1, 1]
        @test fv("! only a comment") === nothing
        @test fv("'dens', 'temp','a,b!c' ! three") == ["dens", "temp", "a,b!c"]    # a list of strings
        @test fv(" 2*'x', 3") == ["x", "x", 3] && fv("\"file one\"") == "file one" && fv("''") == ""
        @test fv("4. ! f\xfcr") == 4.0                                  # a comment that is not UTF-8
        nl = Dict{Any,Any}("&RUN_PARAMS" => Dict{Any,Any}("hydro" => ".true.", "!old" => "1", "ncontrol" => "10 !every 10"))
        c = Mera._clean_namelist(nl)
        @test c["RUN_PARAMS"] == Dict("hydro" => true, "ncontrol" => 10)   # commented key dropped
    end

    @testset "namelist groups follow the Fortran rules (data-free)" begin
        text = """
        ! Run:  mpirun -np 8 ramses3d test.nml > run.log 2>&1
        &RUN_PARAMS
        hydro=.true.
        !pic=.true.
        ! tracer=.true.   + &TRACER_PARAMS, see the manual
        nsubcycle=1,1,2   ! = no subcycles at first
        /
        outside=1
        &sf_params
        eps_star = 0.02
        /
        !&FEEDBACK_PARAMS
        !eta_sn=0.5
        !/
          & feedback_params    ! T=1d5 K
        eta_sn=0.2
        /
        &RUN_PARAMS
        hydro=.false.
        /
        &UNITS_PARAMS units_time=2.
        units_length=3."""
        lines = split(text, '\n')
        push!(lines, "units_density=4. ! f\xfcr", "\0\0\0&\0\0\0A\xff")      # Latin-1, binary rest
        g = Mera._namelist_groups(lines)
        @test Set(keys(g)) == Set(["&RUN_PARAMS", "&SF_PARAMS", "&FEEDBACK_PARAMS", "&UNITS_PARAMS"])
        @test g["&RUN_PARAMS"]["hydro"] == ".true."                    # the first group counts
        @test g["&RUN_PARAMS"]["nsubcycle"] == "1,1,2   !"
        @test g["&RUN_PARAMS"]["!pic"] == ".true."                     # commented out, kept as such
        @test !haskey(g["&RUN_PARAMS"], "outside")
        @test g["&SF_PARAMS"] == Dict("eps_star" => "0.02")
        @test g["&FEEDBACK_PARAMS"] == Dict("eta_sn" => "0.2")
        @test g["&UNITS_PARAMS"]["units_time"] == "2." && g["&UNITS_PARAMS"]["units_length"] == "3."
        @test startswith(g["&UNITS_PARAMS"]["units_density"], "4.")
        @test isempty(Mera._namelist_groups(String[]))

        # the record of a run with lower-case groups names its star formation and feedback
        info = Mera.InfoType(); info.fnames = Mera.FileNamesType(); info.simcode = "RAMSES"
        info.fnames.namelist = joinpath(mktempdir(), "namelist.txt"); info.fnames.makefile = ""
        write(info.fnames.namelist, text)
        Mera.readnamelistfile!(info)
        @test info.namelist && info.boundaries === :periodic
        info.gamma = 5/3; info.hydro = true; info.gravity = info.particles = info.rt = info.sinks = false
        s = Mera._ramses_physics(info)["summary"]
        @test s["feedback"] == Dict("eta_sn" => 0.2) && s["star_formation"] == Dict("eps_star" => 0.02)
        # which processes ran: as RAMSES decides it, from its switches and their default 0
        function physics(text)
            write(info.fnames.namelist, text)
            Mera.readnamelistfile!(info)
            s = Mera._ramses_physics(info)["summary"]
            return s["cooling"], s["star_formation"], s["feedback"]
        end
        run = "&RUN_PARAMS\nhydro=.true.\n/\n"
        @test physics(run) == (false, false, false)
        @test physics(run * "&SF_PARAMS\neps_star=0.\nn_star=1\n/\n&FEEDBACK_PARAMS\neta_sn=0\n/\n&COOLING_PARAMS\nmetal=.true.\n/") ==
              (false, false, false)
        @test physics(run * "&SF_PARAMS\nsf_new=1\n/")[2] == Dict("sf_new" => 1)      # a changed RAMSES
        # older versions keep the settings of all three in one group
        cool, sf, fb = physics(run * "&PHYSICS_PARAMS\ncooling=.true.\nT2_star=1d4\nt_star=8.\neta_sn=0.1\nunits_time=1.\n/")
        @test cool == Dict("cooling" => true) && sf == Dict("T2_star" => 1e4, "t_star" => 8.0) && fb == Dict("eta_sn" => 0.1)
        write(info.fnames.namelist, text)
        Mera.readnamelistfile!(info)
        printed(content) = mktemp() do file, io
            redirect_stdout(() -> namelist(content), io); flush(io); read(file, String)
        end
        shown = printed(info)
        @test issorted(first.(findfirst.(["&FEEDBACK_PARAMS", "&RUN_PARAMS", "!pic", "hydro", "&SF_PARAMS"], shown)))
        # a parameter file without groups: one list, before the groups if there are any
        shown = printed(Dict{Any,Any}("Softening" => "0.5", "BoxSize" => 50.0, "&RUN" => Dict("hydro" => ".true.")))
        @test issorted(first.(findfirst.(["BoxSize  \t=50.0", "Softening  \t=0.5", "&RUN\nhydro  \t=.true."], shown)))
        write(info.fnames.namelist, "\0\0&RUN\0")                      # a broken copy is no namelist
        Mera.readnamelistfile!(info)
        @test !info.namelist && isempty(info.namelist_content) && info.boundaries === :unknown
        # without a namelist nobody knows whether stars formed: unknown, not false
        s = Mera._ramses_physics(info)["summary"]
        @test all(isnothing, (s["cooling"], s["star_formation"], s["feedback"])) && s["sinks"] === false
        @test occursin("unknown      cooling, star formation, feedback", sprint(show, MIME"text/plain"(), simulationrecord(info)))
    end

    @testset "the physics capability is registered for RAMSES (data-free)" begin
        @test :physics in Mera._READER_CAPABILITIES
        @test haskey(Mera._reader(:ramses).funcs, :physics)
    end

    @testset "a path that ends with a separator still names its folder (data-free)" begin
        # joinpath(..., "") ends with the separator of the system, which is a backslash on Windows
        for path in ("mw", "runs/mw", "runs/mw/", joinpath("runs", "mw", ""), abspath("mw", ""))
            @test Mera._folder_name(path) == "mw"
        end
        @test Mera._sidecar_simpath(joinpath("data", "runs", "mw", ""), true) == joinpath("...", "runs", "mw")
        info = InfoType(); info.path = joinpath("runs", "mw", "")
        @test Mera._sc_snapshot_of(Dict("simulation_path" => info.path, "output" => 3)) == "mw/output_00003"
    end

    @testset "a code without a grid has no refinement levels (data-free)" begin
        stub(code) = (i = Mera.InfoType(); i.simcode = code; i.levelmin = 7; i.levelmax = 12; i.boxlen = 1.0; i)
        Mera.register_reader!(:record_particles; simcodes=["RECORD_PART"], particles = i -> nothing)
        try
            r = simulationrecord(stub("RECORD_PART"))["resolution"]
            @test all(isnothing, (r["levelmin"], r["levelmax"], r["cells_per_dim_finest"], r["finest_cell_pc"]))
            @test occursin("no grid", sprint(show, MIME"text/plain"(), simulationrecord(stub("RECORD_PART"))))
            @test simulationrecord(stub("RAMSES"))["resolution"]["levelmax"] == 12
        finally
            Mera.unregister_reader!(:record_particles)
        end
    end

    @testset "the folder form asks the reader for the outputs and their files (data-free)" begin
        run = mktempdir()
        for o in (3, 1, 2); write(joinpath(run, "snap$o.stub"), "x"^(100o)); end
        write(joinpath(run, "a.par"), "first"); write(joinpath(run, "b.par"), "second")
        stubinfo(o, p; verbose=true, kwargs...) =
            (i = Mera.InfoType(); i.simcode = "RUN_STUB"; i.output = o; i.path = p; i.boxlen = 1.0; i)
        Mera.register_reader!(:run_stub; simcodes=["RUN_STUB"], priority=1,
            detect = p -> isfile(joinpath(p, "snap1.stub")), info = stubinfo,
            outputs = p -> [parse(Int, m.captures[1]) for m in match.(r"^snap(\d+)\.stub$", readdir(p)) if m !== nothing],
            output_files = i -> [joinpath(i.path, "snap$(i.output).stub")],
            input_files = i -> [joinpath(i.path, i.output == 1 ? "a.par" : "b.par")])   # new setup from output 2
        Mera.register_reader!(:run_bare; simcodes=["RUN_BARE"], priority=1,
            detect = p -> isfile(joinpath(p, "bare.stub")), info = stubinfo)
        try
            @test Mera._run_outputs(run) == [1, 2, 3]
            r = simulationrecord(run; verbose=false)["run"]
            @test [o["bytes"] for o in r["output_list"]] == [100, 200, 300]
            @test r["total_bytes"] == 600 && r["namelist_changed_at"] == [2]
            @test simulationrecord(run; outputs=[3, 1], verbose=false)["run"]["first_output"] == 1
            bare = mktempdir(); touch(joinpath(bare, "bare.stub"))
            @test_throws ErrorException Mera._run_outputs(bare)      # the reader cannot list outputs
            b = stubinfo(1, bare); b.simcode = "RUN_BARE"
            @test Mera._output_bytes(b) === nothing                   # nor name its files
        finally
            Mera.unregister_reader!(:run_stub); Mera.unregister_reader!(:run_bare)
        end
    end

    @testset "datacite needs creators and a title (data-free)" begin
        rec = SimulationRecord(Mera.OrderedDict{String,Any}("simulation" => Dict("code" => "RAMSES")), "")
        @test_throws ArgumentError datacite(rec; title="x")
        @test_throws ArgumentError datacite(rec; creators=["A, B"])
        m = datacite(rec; creators=["Doe, Jane", (name="Roe, Rich", orcid="https://orcid.org/0000-0002-1825-0097")],
                     title="A run", license="CC-BY-4.0", year=2030,
                     related=[(identifier="10.1000/paper", relation="IsSupplementTo")])
        @test m["types"]["resourceTypeGeneral"] == "Dataset"
        @test m["creators"][1]["familyName"] == "Doe" && m["creators"][1]["givenName"] == "Jane"
        @test m["creators"][2]["nameIdentifiers"][1]["nameIdentifier"] == "https://orcid.org/0000-0002-1825-0097"
        @test m["publicationYear"] == "2030" && m["publisher"]["name"] == "Zenodo"
        @test m["rightsList"][1]["rightsIdentifier"] == "CC-BY-4.0"
        rel = [r["relatedIdentifier"] for r in m["relatedIdentifiers"]]
        @test "10.1051/0004-6361:20011817" in rel && "10.1000/paper" in rel   # RAMSES paper + user's
        # a simulation.toml supplies the fields; a keyword wins over it
        d = mktempdir()
        write(joinpath(d, "simulation.toml"), """
            title = "From the file"
            license = "CC0-1.0"
            [[creators]]
            name = "File, Author"
            """)
        rec2 = SimulationRecord(rec.data, d)
        m2 = datacite(rec2; license="CC-BY-4.0", file=joinpath(d, "datacite.json"))
        @test m2["titles"][1]["title"] == "From the file"
        @test m2["creators"][1]["name"] == "File, Author"
        @test m2["rightsList"][1]["rightsIdentifier"] == "CC-BY-4.0"
        @test _J91.read(read(joinpath(d, "datacite.json"), String))["titles"][1]["title"] == "From the file"
        @test_throws ArgumentError datacite(rec2; toml=nothing)              # no file read: no title
    end

    @testset "citation: Mera at its version, from a file's sidecar (data-free)" begin
        v = string(pkgversion(Mera))
        c = citation()
        @test c isa Base.Text          # Makie, loaded by other tests, exports the name as well
        bib = string(c)
        @test occursin("@software{Mera_$(replace(v, r"[^0-9A-Za-z]" => "_"))", bib)
        @test occursin("version = {$v}", bib) && occursin("doi     = {10.5281/zenodo.3675254}", bib)
        @test count("@", bib) == 1                                         # Mera alone
        d = mktempdir()
        @test string(citation(; file=joinpath(d, "mera.bib"))) == read(joinpath(d, "mera.bib"), String)
        gas = synthetic_clumps(; lmax=4).gas
        f = joinpath(d, "fig.png"); write(f, "png")
        writesidecar(f, gas; verbose=false)
        @test occursin("version = {$v}", string(citation(f)))
        @test_throws ArgumentError citation(42)
        @test_throws ArgumentError citation(joinpath(d, "nosidecar.png"))
        # the code's papers follow the physics the run used
        phys(s...) = Dict("summary" => Dict(s...))
        @test length(Mera._code_papers("RAMSES", phys("mhd" => false, "radiative_transfer" => false))) == 1
        @test occursin("Rosdahl2013", join(Mera._code_papers("RAMSES", phys("radiative_transfer" => true))))
        @test occursin("Fromang2006", join(Mera._code_papers("ramses", phys("mhd" => true))))
        @test length(Mera._code_papers("RAMSES", nothing)) == 1                # code paper only
        @test isempty(Mera._code_papers("SOMECODE", nothing)) && isempty(Mera._code_papers(nothing, nothing))
        # `when` as a function of the whole physics record
        Mera._CODE_PAPERS["WHENTEST"] = [(when = p -> get(p, "written_by", nothing) == "B", bibtex = "@misc{B,}")]
        try
            @test Mera._code_papers("WHENTEST", Dict("written_by" => "B")) == ["@misc{B,}"]
            @test isempty(Mera._code_papers("WHENTEST", Dict("written_by" => "A")))
            @test isempty(Mera._code_papers("WHENTEST", nothing))
        finally
            delete!(Mera._CODE_PAPERS, "WHENTEST")
        end
    end

    if !DATA_AVAILABLE
        @test_skip "Simulation data not available"
    else
        @testset "one output: a galaxy with star formation and feedback (data)" begin
            info = getinfo(DATASETS[:spiral_clumps].output, DATASETS[:spiral_clumps].path; verbose=false)
            rec = simulationrecord(info)
            @test rec["schema"] == "mera-simulation/1"
            @test rec["simulation"]["code"] == "RAMSES"
            @test rec["output"]["number"] == info.output
            @test rec["box"]["boxlen_kpc"] ≈ info.boxlen * info.scale.kpc
            @test rec["resolution"]["levelmax"] == info.levelmax
            @test rec["resolution"]["finest_cell_pc"] ≈ info.boxlen / 2^info.levelmax * info.scale.pc
            sm = rec["physics"]["summary"]
            @test Set(keys(sm)) == Set(Mera._PHYSICS_KEYS)
            @test sm["hydro"] isa AbstractDict && sm["hydro"]["gamma"] == info.gamma
            @test haskey(rec["physics"], "namelist")
            @test rec["input_files"]["namelist.txt"]["sha256"] ==
                  bytes2hex(open(Mera.SHA.sha256, joinpath(info.fnames.output, "namelist.txt")))
            txt = sprint(show, MIME"text/plain"(), rec)
            @test occursin("Simulation record of spiral_clumps (RAMSES)", txt) && occursin("physics", txt)
            f = joinpath(mktempdir(), "sim.json")
            @test writesimulationrecord(rec, f) == f
            @test _J91.read(read(f, String))["resolution"]["levelmax"] == info.levelmax
        end

        @testset "a whole run: 43 outputs (data)" begin
            path = joinpath(SIMULATION_PATH, "RAMSES/timeseries_sedov3d")
            run = simulationrecord(path; verbose=false)
            r = run["run"]
            @test r["outputs"] == length(r["output_list"]) == 43
            @test r["first_output"] == 1 && r["last_output"] == 43
            @test issorted([o["time_myr"] for o in r["output_list"]])
            @test r["total_bytes"] == sum(o["bytes"] for o in r["output_list"]) > 0
            @test run["output"]["number"] == 43                         # the record of the last output
            sub = simulationrecord(path; outputs=[3, 1, 2], verbose=false)
            @test [o["output"] for o in sub["run"]["output_list"]] == [1, 2, 3]
            runline(outputs) = only(filter(startswith("  run "), split(sprint(show, MIME"text/plain"(),
                                    simulationrecord(path; outputs=outputs, verbose=false)), '\n')))
            @test occursin("3 outputs (1..3), ", runline(1:3))
            @test occursin("1 output (3), ", runline([3])) && !occursin("..", runline([3]))
            m = datacite(run; creators=["Doe, Jane"], title="Sedov", toml=nothing)
            @test m["sizes"][1] == "43 outputs"
            @test any(d -> d["descriptionType"] == "TechnicalInfo" && occursin("43 outputs", d["description"]),
                      m["descriptions"])
        end

        @testset "citation: the papers of the run's code and physics (data)" begin
            for (key, papers) in ((:spiral_clumps, ["Teyssier2002"]),
                                  (:rt_stromgren, ["Teyssier2002", "Rosdahl2013"]),
                                  (:ramses_mhd, ["Teyssier2002", "Fromang2006"]))
                ds = DATASETS[key]
                bib = string(citation(getinfo(ds.output, ds.path; verbose=false)))
                found = [m.captures[1] for m in eachmatch(r"@article\{(\w+),", bib)]
                @test found == papers
            end
        end
    end
end
