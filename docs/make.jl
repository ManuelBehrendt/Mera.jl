using Documenter, Mera, Dates

const _YEAR = year(now())   # keep the footer copyright current automatically

# ---------------------------------------------------------------------------
# Undocumented-export gate.
#
# Every exported function should appear in some `@docs` block, so that it is
# reachable from a curated page rather than only from the autodocs dump on
# api.md. This drifted badly once: 82 exports had no entry, and nothing
# reported it, because `checkdocs` was off.
#
# Documenter's own `checkdocs` cannot exempt individual names, and a few are
# legitimately exempt, so the gate is here instead: anything undocumented that
# is NOT on the list below fails the build.
#
# Only add a name here with a reason. Removing one is always an improvement.
const UNDOCUMENTED_OK = Set([
    # development-only, lives in the git-ignored src/dev and never ships
    :bubble, :bubbletimeseries,
    # exported, deliberately left undocumented for now
    :createconstants!,
    # flux budgets, moved to the git-ignored src/dev while the method is being worked on: present
    # on this machine, absent from master and from any release, so they have no docs page
    :fluxbudget, :fluxtimeseries, :fluxprofile, :fluxshell, :fluxmap, :fluxmapplot,
    # rotationcurve, moved to the git-ignored src/dev while the spherical enclosed-mass estimate
    # is reconciled with the curve solved from the gravity field: same situation as the flux budgets
    :rotationcurve,
])

let
    exported = filter(n -> isdefined(Mera, n) && getfield(Mera, n) isa Function, names(Mera))
    blocks = String[]
    for (root, _, files) in walkdir(joinpath(@__DIR__, "src")), f in files
        endswith(f, ".md") || continue
        for m in eachmatch(r"```@docs(.*?)```"s, read(joinpath(root, f), String))
            push!(blocks, m.captures[1])
        end
    end
    haystack = join(blocks, "\n")
    documented(n) = occursin(Regex("(^|[^A-Za-z0-9_.])" * string(n) * "(\\s|\\(|\$)", "m"), haystack)

    missing_docs = sort([n for n in exported if !documented(n) && !(n in UNDOCUMENTED_OK)])
    if !isempty(missing_docs)
        error("""
              $(length(missing_docs)) exported function(s) have no @docs entry on any page:

                $(join(missing_docs, "\n  "))

              Add each to the API page it belongs to, or, if it should not be
              public, drop it from the export list in src/Mera.jl. To exempt one
              deliberately, add it to UNDOCUMENTED_OK in docs/make.jl with a reason.
              """)
    end
    @info "Undocumented-export gate: all $(length(exported)) exported functions documented \
           ($(length(UNDOCUMENTED_OK)) deliberately exempt)"
end

# The multicode site is the frontends and what they need, nothing else. It publishes to its own
# folder. The tutorials stay on the RAMSES site, so that each of them exists only once.
# The API section stays: the reader pages carry 111 `@ref` links into it, and dropping it
# would break every one of them.
# Frontend pages for the multicode site. A page listed as OPTIONAL appears only once its
# file exists, so someone contributing a reader adds one markdown file and nothing here, and
# does not collide with this nav in a merge. Remove the guard once the page is permanent.
# Each code gets a first-look notebook (what the data is) and a reader page (what the format
# stores and what it does not). The notebook is the way in; the reader page is the reference.
const _READER_PAGES = Any[ "Overview" => "multicode.md",
                           "Differences between Codes" => "differences_between_codes.md",
                           "PLUTO"    => Any["First Inspection" => "40_pluto_First_Inspection.md",
                                             "Reader"           => "pluto_reader.md"],
                           "Chombo"   => Any["First Inspection" => "41_chombo_First_Inspection.md",
                                             "Reader"           => "chombo_reader.md"],
                           "Athena++" => Any["First Inspection" => "42_athena_First_Inspection.md",
                                             "Reader"           => "athena_reader.md"],
                           "FLASH"    => Any["First Inspection" => "43_flash_First_Inspection.md",
                                             "Reader"           => "flash_reader.md"],
                           "GADGET"   => Any["First Inspection" => "44_gadget_First_Inspection.md",
                                             "Reader"           => "gadget_reader.md"],
                           "AREPO"    => Any["First Inspection" => "45_arepo_First_Inspection.md",
                                             "Reader"           => "arepo_reader.md"]]
for (label, file) in ["AMReX / Quokka" => "amrex_reader.md"]        # OPTIONAL, see above
    isfile(joinpath(@__DIR__, "src", file)) && push!(_READER_PAGES, label => file)
end

# How the readers are checked: the test overview and the two comparisons on real data.
const _VALIDATION_PAGES = Any["How the Readers Are Tested" => "validation.md",
                              "AGORA CosmoRun, four codes" => "46_multi_AGORA_CosmoRun.md",
                              "Sedov Blast, five codes"    => "47_multi_Sedov_CodeComparison.md"]

# All pages that master does not have. Their address for search engines is set after the build.
_page_files(entry) = entry isa Pair ? _page_files(entry.second) : entry isa AbstractString ? [entry] :
                     reduce(vcat, map(_page_files, entry))
const _ONLY_MULTICODE = vcat(_page_files(_READER_PAGES), _page_files(_VALIDATION_PAGES),
    ["multicode_contributing.md", "gadget_logs.md", "cosmological_units.md", "zoom_simulations.md"])

const _MULTICODE_SITE = get(ENV, "GITHUB_REF_NAME", "") == "multicode" ||
                        get(ENV, "MERA_MULTICODE_SITE", "0") == "1"

# ---------------------------------------------------------------------------------------------
# llms-full.txt: the conceptual pages concatenated into one file, for attaching to an AI
# assistant. Conceptual pages only, including three short generated ones (first_look, pipelines,
# derived_fields). The tutorial pages are mostly printed output, which costs an assistant a great
# deal of context and teaches it little. EXPERIMENTAL: see docs/src/assistant.md.
# Written into src/ (git ignores it) before makedocs, so Documenter knows the file and the link
# on the assistant page resolves in every docs version.
let conceptual = ["index.md", "where_to_start.md", "ramses_howto.md", "first_look.md", "computation_reference.md",
                  "projection_which_tool.md", "offaxis_cheatsheet.md", "subregions_cheatsheet.md",
                  "profiles_phase.md",
                  "derived_fields.md", "bundled_arguments.md", "pipelines.md", "periodic_boxes.md",
                  "reproducibility.md", "report.md", "troubleshooting.md", "recommended_packages.md",
                  "verbose_progress_switches.md", "gallery.md"]
    out = IOBuffer()
    println(out, "# Mera.jl: conceptual documentation, concatenated\n")
    println(out, "Generated by docs/make.jl. Start from llms.txt for a compact grounding.\n")
    for page in conceptual
        src = joinpath(@__DIR__, "src", page)
        isfile(src) || (@warn "llms-full.txt: page not found, skipped" page; continue)
        println(out, "\n\n<!-- ===== ", page, " ===== -->\n")
        write(out, read(src, String))
    end
    write(joinpath(@__DIR__, "src", "llms-full.txt"), String(take!(out)))
    @info "wrote llms-full.txt"
end

# llms-functions.txt: every exported function with the defaults of its keywords, for looking up.
include("function_index.jl")
let n = FunctionIndex.write_index(joinpath(@__DIR__, "src", "llms-functions.txt"))
    @info "wrote llms-functions.txt: $n names"
end

# mera_skill.txt: llms.txt as an Agent Skill, the SKILL.md format that coding assistants load from
# their skills folder (docs/src/assistant.md says where). Generated like llms-full.txt, so it never
# drifts from llms.txt. Not named .md, or Documenter would render it as a page.
let llms = read(joinpath(@__DIR__, "src", "llms.txt"), String)
    # on multicode the skill also carries the part about the other readers, as llms.txt does
    mc = joinpath(@__DIR__, "src", "llms_multicode.txt")
    isfile(mc) && (llms *= read(mc, String))
    head = """
    ---
    name: mera
    description: Analyse astrophysical simulation output with the Julia package Mera.jl (RAMSES \
    hydro, particles, gravity, clumps, sinks, radiative transfer). Use when loading or analysing \
    RAMSES data in Julia, or when writing code that calls Mera functions such as getinfo, \
    gethydro, getparticles, getvar, subregion, filterdata, projection, profile, phase, msum or \
    savedata. Gives the data model, units, regions, selections and the common traps.
    ---

    ## Keeping this skill current

    This copy was made for Mera $(pkgversion(Mera)). A user's copy does not update itself. When the
    project uses a newer Mera (check with `pkgversion(Mera)`), read the current rules from
    https://manuelbehrendt.github.io/Mera.jl/stable/llms.txt or from Context7
    (`/manuelbehrendt/mera.jl`) before relying on this file, and tell the user that installing the
    skill again updates it:
    https://manuelbehrendt.github.io/Mera.jl/stable/assistant/#Install-the-Mera-skill

    Next to this file lies `llms-functions.txt`, the list of all functions that is described below. If it
    is missing, read it at https://manuelbehrendt.github.io/Mera.jl/stable/llms-functions.txt

    """
    write(joinpath(@__DIR__, "src", "mera_skill.txt"), head * llms)
    @info "wrote mera_skill.txt"
    # the same as a ZIP with the folder layout a chat app expects when a skill is uploaded
    if Sys.which("zip") === nothing
        @warn "zip not found, mera_skill.zip not written"
    else
        zipfile = abspath(joinpath(@__DIR__, "src", "mera_skill.zip"))
        rm(zipfile; force=true)
        mktempdir() do tmp
            mkpath(joinpath(tmp, "mera"))
            write(joinpath(tmp, "mera", "SKILL.md"), head * llms)
            cp(joinpath(@__DIR__, "src", "llms-functions.txt"), joinpath(tmp, "mera", "llms-functions.txt"))
            run(Cmd(`zip -q -r $zipfile mera`; dir=tmp))
        end
        @info "wrote mera_skill.zip"
    end
end

makedocs(modules = [Mera],
         sitename = "Mera.jl",
         doctest = false,
         clean = true,
         checkdocs = :exports,
         linkcheck = false,
         warnonly = [:cross_references, :missing_docs],
         remotes = nothing,
         format = Documenter.HTML(
		prettyurls = get(ENV, "CI", nothing) == "true", 
		sidebar_sitename = false,  # Keep false - custom sidebar replaces default
		edit_link = nothing,
		# Page-size limits. Documenter's defaults (warn 100 KiB, error ~976 KiB) are tuned for
		# typical docs; several pages here are legitimately large: the API page autodocs the
		# whole package (~600 KiB), and the tutorials are continuous narratives that would lose
		# their argument if chopped up to satisfy a byte count. Raised so the build is quiet for
		# the sizes this project actually produces, while a page that suddenly BALLOONS still
		# trips the warning well before the hard error stops the build.
		size_threshold        = 3_000_000,   # hard error  (~2.9 MiB); was 1 MiB, api page ~0.6
		size_threshold_warn   = 1_000_000,   # warn        (~976 KiB); default was 100 KiB
		# The search index scales with TOTAL content, not per-page size, so splitting pages
		# would not shrink it; currently ~2.3 MiB.
		search_size_threshold_warn = 5_000_000,   # ~4.8 MiB; default was 500 KiB
		assets = ["assets/custom.css", "assets/custom.js"],
		canonical = "https://manuelbehrendt.github.io/Mera.jl/stable/",  # the address search engines should list; without stable/ it is a 404
		footer = "© $(_YEAR) Manuel Behrendt. Built with [Documenter.jl](https://github.com/JuliaDocs/Documenter.jl) and [Julia](https://julialang.org). [Privacy](https://manuelbehrendt.github.io/Mera.jl/dev/privacy/): page views are counted without cookies or personal data.",
		collapselevel = 1,  # Optimize section collapsing for left sidebar
		mathengine = Documenter.KaTeX(),  # Better math rendering performance
		repolink = "https://github.com/ManuelBehrendt/Mera.jl"),  # Add repository link
         
		authors = "Manuel Behrendt",
		pages = _MULTICODE_SITE ? Any[
                         "Home" => "index.md",
                         "Other Simulation Codes" => _READER_PAGES,
                         "Validation" => _VALIDATION_PAGES,

                         # Contributing sits on its own: adding a reader is a different job from
                         # using one, and the people doing it arrive from the README, not from a
                         # reader page.
                         "Contributing a Reader" => Any[
                             "How to Add a Reader" => "adding_a_reader.md",
                             "Helping, Credits and the Badge" => "multicode_contributing.md"],

                         # Topics, not codes. These used to sit under "Other Simulation Codes",
                         # where a reader looking for a format found a cosmology page instead.
                         "Topics" => Any[
                             "AREPO/GADGET Run-time Logs" => "gadget_logs.md",
                             "Cosmological Units"         => "cosmological_units.md",
                             "Zoom Simulations"           => "zoom_simulations.md",
                             "Derived Fields"             => "derived_fields.md"],
                         "API Reference" => Any[
                             "Data Inspection"     => "api/data_inspection.md",
                             "Data Loading"        => "api/data_loading.md",
                             "Subregions"          => "api/subregions.md",
                             "Calculations"        => "api/calculations.md",
                             "Masking & Filtering" => "api/masking_filtering.md",
                             "Structure Finding"   => "api/structure_finding.md",
                             "Profiles & Phase"    => "profiles_phase.md",
                             "Projections"         => "api/projections.md",
                             "Off-axis Projection" => "api/offaxis.md",
                             "Mera-Files"          => "api/mera_files.md",
                             "Volume Rendering"    => "api/volume_rendering.md",
                             "Multi-Threading"     => "api/multithreading.md",
                             "Cosmology"           => "api/cosmology.md",
                             "Movies"              => "api/movies.md",
                             "Configuration"       => "api/configuration.md",
                             "Notifications"       => "api/notifications.md",
                             "Complete API"        => "api.md"],
                       ] : Any[ "Home"                  => "index.md",
		              "Where to Start"         => "where_to_start.md",
		              "How to Analyze RAMSES Output" => "ramses_howto.md",
		              "First Look"             => "first_look.md",
		              "Composable Reports"     => "report.md",
		              "Test Simulations & Testing" => Any[
		                  "Checking Mera's Claims" => "checking_claims.md",
		                  "The Test Simulations"   => "test_simulations.md",
		                  "Testing Framework"      => "advanced_features/testing_guide.md"],
		              "Getting Started"        => Any[
		                  "First Steps"                    => "00_multi_FirstSteps.md",
		                  "Coming from Other Tools"        => "switching_to_mera.md",
		                  "Julia for Simulation Analysis"  => "julia_for_simulation_analysis.md",
		                  # first-hour errors, with the message Mera actually prints
		                  "Troubleshooting"                => "troubleshooting.md" ],

                      # --- Tutorials (API moved to its own top-level section, below) ---
                      "Core Workflows" => Any[
                          "Data Inspection"   => Any[ "Hydro"     => "01_hydro_First_Inspection.md",
                                                      "Gravity"   => "01_gravity_First_Inspection.md",
                                                      "Particles" => "01_particles_First_Inspection.md",
                                                      "Clumps"    => "01_clumps_First_Inspection.md",
                                                      "Sinks"     => "01_sinks_First_Inspection.md",
                                                          "RT"        => "01_rt_First_Inspection.md"],
                          "Load by Selection" => Any[ "Hydro"     => "02_hydro_Load_Selections.md",
                                                      "Gravity"   => "02_gravity_Load_Selections.md",
                                                      "Particles" => "02_particles_Load_Selections.md",
                                                      "Clumps"    => "02_clumps_Load_Selections.md",
                                                      "Sinks"     => "02_sinks_Load_Selections.md"],
                          "Get Subregions"    => Any[ "Cheatsheet" => "subregions_cheatsheet.md",
                                                      "Hydro"     => "03_hydro_Get_Subregions.md",
                                                      "Gravity"   => "03_gravity_Get_Subregions.md",
                                                      "Particles" => "03_particles_Get_Subregions.md",
                                                      "Clumps"    => "03_clumps_Get_Subregions.md",
                                                      "Sinks"     => "03_sinks_Get_Subregions.md"],
                          # shaping the loaded data into another representation
                          "Uniform Grid / Resampling" => "covering_grid.md",
                          # working with a cosmological run (redshift, scale factor, comoving units)
                          "Cosmological Runs" => "09_multi_Cosmology.md",
                          # Physics that the simulation itself carries: MHD is extra columns on
                          # hydro, RT is a data type of its own. Both used to sit two levels deep
                          # under Analysis & Calculations, where readers did not find them.
                          "Simulation Physics" => Any[
                              "Magnetic Fields (MHD)" => "magnetic_fields.md",
                              "Radiative Transfer"    => "10_multi_RadiativeTransfer.md"]],

                      "Analysis & Calculations" => Any[
                          "Quantities & Fields" => Any[
                              "Basic Calculations"          => "04_multi_Basic_Calculations.md",
                              "How Quantities Are Computed" => "computation_reference.md",
                              # the unit tables and constants, split out of First Steps, which
                              # they had grown to dominate
                              "Units & Constants"           => "units_and_constants.md",
                              "Derived Fields & add_field"  => "derived_fields.md"],
                          "Selection, Statistics & Metadata" => Any[
                              "Mask/Filter/Meta"            => "05_multi_Masking_Filtering.md",
                              "Statistics (PDFs)"           => "statistics.md",
                              "Profiles & Phase Diagrams"   => "15_multi_Profiles_Phase.md",
                              "Provenance"                  => "provenance.md",
                              "Exporting Data"              => "exporting_data.md",
                              "Sharing Results & Sidecars"  => "export_sidecars.md"],
                          "Structure Finding" => Any[
                              "Clump Finding"               => "clumpfind.md",
                              "Clump Finding: Synthetic Example" => "clumpfind_synthetic.md"],
                          "Gas Flows & Star Formation" => Any[
                              "Star-Formation Rate"         => "sfr.md"],
                          "Time Series & Movies" => Any[
                              "Time Series (multi-snapshot)"=> "timeseries.md",
                              "Movies (getmovie)"           => "movie.md"]],

                      # projection IS map-making; overlay/absorption/mock-observe operate on its
                      # output and auto-frame sets up the view, so they live together here.
                      "Projection & Maps" => Any[
                          # A router, not a tutorial. "Make a rotating movie" used to land on
                          # movie.md, which does not mention rotation_sequence, and the off-axis
                          # page was reachable only from the nav: index.md and both axis-aligned
                          # tutorials link to it nowhere.
                          "Which tool?"                  => "projection_which_tool.md",
                          "Auto-Frame (center & orient)" => "galaxyframe.md",
                          "Axis-aligned (x/y/z)" => Any[ "Hydro"     => "06_hydro_Projection.md",
                                                         "Particles" => "06_particles_Projection.md"],
                          # The tutorial is ONE page by design: six pages became three (the
                          # notebook duplicates), then three became one, because a review found the
                          # guide re-taught what the other two derived. Pipeline detail lives in
                          # ?projection, the guarantees in the test suite (listed at the end of
                          # the tutorial). The analytic validation page and the conservation
                          # chapter left the docs on 2026-09-28; a separate paper presents them.
                          "Off-axis" => Any[ "Cheatsheet" => "offaxis_cheatsheet.md",
                                             "Tutorial"   => "06_offaxis_Projection.md"],
                          # Both ways of making a volume rendering sit together: Mera's own
                          # renderer, and the VTK export for ParaView. They used to be one nav
                          # group apart, which hid the choice from the reader.
                          "Volume Rendering" => Any[
                              "In Mera"             => "17_multi_Volume_Rendering.md",
                              "ParaView: Intro"     => "paraview/paraview_intro.md",
                              "ParaView: Hydro"     => "paraview/08_hydro_VTK_export.md",
                              "ParaView: Particles" => "paraview/08_particles_VTK_export.md"]],

                      "Data" => Any[
                          "MERA-Files"          => Any[ "Mera-Files" => "07_multi_Mera_Files.md",
                                                        "Converter"  => "07_1_multi_Mera_Files_Converter.md"],
                          "RAMSES restart, any CPUs" => "07_2_multi_RAMSES_Restart.md",
                          "Export/Import (ASCII, binary)" => "examples/ExportImportData.md"],

                      # --- code-agnostic readers: their own top-level section, not buried under Data ---
                      "Other Simulation Codes" => Any[ "Overview" => "multicode.md",
                                                       "Differences between Codes" => "differences_between_codes.md",
                                                       "Validation" => _VALIDATION_PAGES,
                                                       "PLUTO"    => "pluto_reader.md",
                                                       "Athena++" => "athena_reader.md",
                                                       "AMReX / Quokka" => "amrex_reader.md",
                                                       "FLASH"    => "flash_reader.md",
                                                       "GADGET"   => "gadget_reader.md",
                                                       "AREPO"    => "arepo_reader.md",
                                                       "AREPO/GADGET run-time logs" => "gadget_logs.md",
                                                       "Cosmological Units" => "cosmological_units.md",
                                                       "Zoom Simulations"   => "zoom_simulations.md"],

                      # Grouped by what the reader is trying to do, not by how advanced it is.
                      # Notifications sit here because telling you a long read has finished is part
                      # of running one, and multi-threading sits with the benchmarks because one
                      # measures the other.
                      "Working Efficiently" => Any[
                          "Bundling Arguments (myargs)" => "bundled_arguments.md",
                          "Pipelines"                   => "pipelines.md",
                          "Verbose & Progress Switches" => "verbose_progress_switches.md",
                          "Notifications"       => Any[ "Overview"      => "notifications/index.md",
                                                        "Setup & Usage" => "notifications/setup_and_usage.md",
                                                        "Examples"      => "notifications/examples.md"]],
                      "Performance & Benchmarks" => Any[
                          "Multi-Threading"          => "multi-threading/multi-threading_intro.md",
                          "Measured Performance"     => "benchmarks/performance.md",
                          "Run Your Own Benchmarks"  => "benchmarks/run_your_own.md"],
                      # Getting Started already answers "coming from another tool"
                      # (switching_to_mera) and "Julia for this kind of work"
                      # (julia_for_simulation_analysis), in curated pages roughly a tenth of
                      # the length. Only the pages adding something beyond those stay listed.
                      # The rest are still built and still reachable by link.
                      "Julia & Ecosystem" => Any[
                          # one package list, not two: the former "Essential Packages" page now
                          # covers only the mechanics (environments, where to search)
                          "Recommended Packages"           => "recommended_packages.md",
                          "Finding & Installing Packages"  => "quickreference/03_packages.md",
                          "Julia Cheat Sheet (all-in-one)" => "quickreference/Julia_Quick_Reference.md",
                          "Resources & Community"          => "quickreference/06_resources.md"],
                      # The old "Miscellaneous" page was retired in favour of the four pages that
                      # cover its topics properly: bundled_arguments.md (myargs),
                      # verbose_progress_switches.md, and api/notifications.md for bell/notifyme.
                      # Its notebook is parked in the notebooks repo under _superseded/.
                      "Project & Misc" => Any[
                          "Gallery & Workflows" => "gallery.md",
                            "Using an AI Assistant" => "assistant.md",
                          "Adding a Reader"     => "adding_a_reader.md",
                          "Logo"                => "logo.md",
                          "Privacy"             => "privacy.md"],

                      # --- one home for all the formerly-scattered per-topic API pages ---
                      "API Reference" => Any[
                          "Data Inspection"     => "api/data_inspection.md",
                          "Data Loading"        => "api/data_loading.md",
                          "Subregions"          => "api/subregions.md",
                          "Calculations"        => "api/calculations.md",
                          "Masking & Filtering" => "api/masking_filtering.md",
                          "Tables"              => "api/tables.md",
                          "Structure Finding"   => "api/structure_finding.md",
                          "Profiles & Phase"    => "profiles_phase.md",
                          "Projections"         => "api/projections.md",
                          "Off-axis Projection" => "api/offaxis.md",
                          "Mera-Files"          => "api/mera_files.md",
                          "Writing RAMSES"      => "api/ramses_writer.md",
                          "Volume Rendering"    => "api/volume_rendering.md",
                          "Multi-Threading"     => "api/multithreading.md",
                          "Cosmology"           => "api/cosmology.md",
                          "Movies"              => "api/movies.md",
                          "Configuration"       => "api/configuration.md",
                          "Notifications"       => "api/notifications.md",
                          "Complete API"        => "api.md"]
                    ]
)

# The title of a box (`!!! note "title"`) is plain text for Documenter, code marks in it stay visible.
for (dir, _, files) in walkdir(joinpath(@__DIR__, "build")), file in filter(endswith(".html"), files)
    path = joinpath(dir, file)
    html = read(path, String)
    title = r"(?<=<header class=\"admonition-header\">)[^<]*`[^<]*"
    occursin(title, html) && write(path, replace(html, title => t -> replace(t, r"`([^`]+)`" => s"<code>\1</code>")))
end

include("check_links.jl")
LinkCheck.check_links(joinpath(@__DIR__, "build"))

# multicode only: the other codes in the AI grounding. llms.txt is shared with master, so the part
# about the other readers lives in llms_multicode.txt and is appended here; a merge from master
# never touches it. multicode.md joins the conceptual pages of llms-full.txt the same way.
let build = joinpath(@__DIR__, "build"), src = joinpath(@__DIR__, "src")
    open(io -> write(io, read(joinpath(src, "llms_multicode.txt"), String)), joinpath(build, "llms.txt"), "a")
    rm(joinpath(build, "llms_multicode.txt"); force=true)
    open(joinpath(build, "llms-full.txt"), "a") do io
        println(io, "\n\n<!-- ===== multicode.md ===== -->\n")
        write(io, read(joinpath(src, "multicode.md"), String))
    end
    @info "added the other codes to llms.txt and llms-full.txt"
end

# Every page names its address under stable/ as the one that search engines should list. The pages
# that exist only here have no such address, they name the one under multicode/.
for page in _ONLY_MULTICODE
    name = splitext(page)[1]
    file = joinpath(@__DIR__, "build", name, "index.html")
    isfile(file) || (@warn "no page built, address for search engines not set" page; continue)
    write(file, replace(read(file, String), "Mera.jl/stable/$name/\"" => "Mera.jl/multicode/$name/\""))
end

# The release line is published from `master`, the multi-code line from `multicode`, each
# into its own folder on the docs site. Without this, the frontend pages exist only as raw
# markdown on a branch, which is not something you can send a collaborator.
# Branch-aware rather than branch-specific on purpose: the file stays identical on both
# branches, so a merge never has to resolve it.
const _REF = get(ENV, "GITHUB_REF_NAME", "")
deploydocs(repo      = "github.com/ManuelBehrendt/Mera.jl.git",
           devbranch = _REF == "multicode" ? "multicode" : "master",
           devurl    = _REF == "multicode" ? "multicode" : "dev",
           versions  = ["stable" => "v^", "v#.#", "dev" => "dev", "multicode" => "multicode"])
