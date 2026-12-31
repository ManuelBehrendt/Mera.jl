# Mera.jl Test Suite
# ==================
#
# Two modes of operation:
#
#   1. Full local run (laptop with simulation data mounted):
#        julia --project -e 'using Pkg; Pkg.test("Mera")'
#
#   2. Smoke-only mode (CI runners, no simulation data):
#        MERA_SMOKE_ONLY=1 julia --project -e 'using Pkg; Pkg.test("Mera")'
#      Runs only the always-run block: Aqua, units, types, analytic oracles, the reader
#      registry, the IO layer, and the public-fixture oracles when RAMSES-PUBLIC is present.
#
#   Public test simulations: after `using Mera; download_testdata()` a plain Pkg.test("Mera")
#   finds them in ~/.julia/mera_testdata and runs their tests, no variables needed. The tests
#   that need the maintainer's private simulations (RAMSES/) skip themselves.
#
#   3. Full run + coverage (laptop, for Codecov upload):
#        ./scripts/run_local_coverage.sh
#      (or manually: julia --project -e 'using Pkg; Pkg.test("Mera"; coverage=true)')
#
# Data location can be overridden with ENV["MERA_TEST_DATA"].

using Test
using Mera
using Statistics

# Load configuration and utilities
# Progress logging. A 20 minute suite that prints nothing until the end cannot be diagnosed: a
# coverage run once sat silent for two hours and we could not tell which file it was in, or
# whether it was working at all. @testset prints only when it CLOSES, and everything here lives
# inside one outer testset, so nothing structured appears until the end.
#
# `tinclude` announces each file with the elapsed time and flushes immediately, so the line
# survives redirection to a log. (It cannot be called `include`: that name is already bound in
# Main and Julia refuses to redefine it.) Set MERA_QUIET_PROGRESS=1 to silence it.
const _SUITE_T0 = time()
const _SUITE_QUIET = get(ENV, "MERA_QUIET_PROGRESS", "0") == "1"
const _SUITE_N = Ref(0)
function tinclude(f::AbstractString)
    if !_SUITE_QUIET
        _SUITE_N[] += 1
        el = round(Int, time() - _SUITE_T0)
        printstyled("\n[suite +", lpad(el ÷ 60, 3), "m", lpad(el % 60, 2, '0'), "s] (",
                    lpad(_SUITE_N[], 2), ") ", f, "\n"; color = :cyan, bold = true)
        flush(stdout)
    end
    Base.include(Main, joinpath(@__DIR__, f))
end

include("test_config.jl")
include("test_utilities.jl")
include("report_run.jl")

# Focused mode: only run the files listed in MERA_FOCUS (comma-separated
# basenames). Used for spot-checking individual files via Pkg.test without
# editing this file. Example:
#   MERA_FOCUS=07_regions.jl,21_untested_surfaces_tests.jl julia ...
const _focus = get(ENV, "MERA_FOCUS", "")
if !isempty(_focus)
    @info "MERA_FOCUS=$_focus: running ONLY the listed files (isolation mode)."
    @testset verbose=true "Mera.jl (focused)" begin
        report_at_end(Test.get_testset())
        for f in split(_focus, ',')
            f = strip(f)
            if isfile(joinpath(@__DIR__, f))
                @testset verbose=true "$f" begin tinclude(f) end
            else
                @warn "MERA_FOCUS: file not found, skipping" file=f
            end
        end
    end
end

# Full suite runs only when MERA_FOCUS is not set. (A bare `return` at file
# scope is a no-op, so the focused branch above cannot simply `return` to
# skip this: the guard is required for MERA_FOCUS to truly isolate.)
if isempty(_focus)
@testset "Mera.jl" begin
    report_at_end(Test.get_testset())          # one message to Zulip with MERA_TEST_NOTIFICATIONS=true

    # ========================================================================
    # Quality & Fundamentals (data-independent, always runs)
    # ========================================================================
    @testset "Quality & Fundamentals" begin
        try
            tinclude("01_aqua_quality.jl")
        catch e
            if occursin("Aqua", string(e))
                @warn "Skipping Aqua tests (not available outside Pkg.test)"
            else
                rethrow()
            end
        end
        tinclude("02_unit_system.jl")
        tinclude("22_types_tests.jl")  # data-free type system unit tests
        tinclude("30_doc_codeblocks.jl")  # data-free: the ```julia blocks in docs/src: syntax, functions, keywords, `using` lines
        tinclude("111_shown_text_tests.jl")  # data-free: names, formulas and tables in pages and help texts are shown as written
        tinclude("31_cosmology_tests.jl")  # data-free core + optional real-cosmo block; runs on 1.10/1.11/1.12
        tinclude("32_rt_tests.jl")  # data-free RT API surface + optional rt_stromgren block; runs on 1.10/1.11/1.12
        tinclude("33_offaxis_kinematics_tests.jl")  # data-free off-axis camera kinematics (Phase A1)
        tinclude("42_kernel_oracle_tests.jl")  # data-free conservation + weighted-stats oracle (deposit/profile/phase kernels)
        tinclude("46_data_awareness_tests.jl")  # data-free descriptor/MHD detection + optional capability/descriptor/quantity-awareness blocks
        tinclude("47_benchmark_tests.jl")  # data-free I/O benchmark (run_benchmark/plot_results) on a temp folder
        tinclude("54_clumpfind_synthetic_tests.jl")  # data-free: all 7 finders + features scored vs synthetic ground truth
        tinclude("84_volumerender_tests.jl")  # data-free: volume rendering (opacity per length, order, look reuse, orbit)
        tinclude("55_region_algebra_tests.jl")  # data-free: composable regions + cell splitting vs analytic volumes
        tinclude("56_filterdata_tests.jl")  # data-free: value-space filtering on derived quantities (filterdata/getmask)
        tinclude("78_download_testdata_tests.jl")  # data-free: fixture catalogue, layout, already-present short-circuit
        tinclude("79_boundaries_tests.jl")  # data-free: boundary-condition inference from the namelist
        tinclude("80_getvar_overview_tests.jl")  # data-free: the getvar() list must match the code
        tinclude("81_projection_overview_tests.jl")  # data-free: the projection() list must too
        tinclude("81_type_hierarchy_tests.jl")  # data-free: the type diagram must match subtypes()
        tinclude("82_loadall_tests.jl")         # loadall must agree with getinfo + the getters
        tinclude("85_gravity_units_tests.jl")   # the potential and the acceleration must agree: a = -grad(phi)
        tinclude("86_ramses_writer_tests.jl")   # repartition / writeramses: RAMSES files reproduced, values bit-identical
        tinclude("88_docstring_keywords_tests.jl")  # data-free: every keyword is named in its docstring
        tinclude("89_export_sidecar_tests.jl")     # exportdata formats read back by independent readers; sidecars
        tinclude("90_thread_reproducibility_tests.jl")  # what the thread count may and may not change
        tinclude("91_simulation_record_tests.jl")  # simulationrecord and datacite
        tinclude("92_bundle_tests.jl")             # bundle (RO-Crate) and meraproject
        tinclude("93_citation_codes_tests.jl")     # multicode: the papers of the other codes
        tinclude("94_sorted_table_tests.jl")       # data-free: the readers' table equals IndexedTables.table bit for bit
        tinclude("95_projection_depth_tests.jl")   # data-free: a depth range selects the cells that reach into it, no more
        tinclude("96_projection_pixel_grid_tests.jl")   # data-free: a picture of a range is that piece of the whole-box map
        tinclude("97_reader_blocks_tests.jl")      # the readers jump to their own block: same bits as record by record
        tinclude("98_reader_cells_tests.jl")       # the readers keep cells in chunked columns: same bits with tiny chunks
        tinclude("99_amroverview_tests.jl")        # the AMR structure from the amr file headers equals what the readers load
        tinclude("100_projection_checks_tests.jl")  # projection/profile/phase: wrong units, empty data, log axes
        tinclude("101_column_deposit_tests.jl")     # data-free: adding up columns of cells first changes no map
        tinclude("102_old_mera_files_tests.jl")     # data-free: every reader takes a file written by Mera 1.7
        tinclude("103_defaults_tests.jl")           # data-free: the defaults that docs/src/llms.txt lists
        tinclude("104_documented_defaults_tests.jl")  # data-free: the defaults in the docstrings match the code
        tinclude("105_reader_particles_tests.jl")   # data-free: particle files of every kind of run, written by hand
        tinclude("106_files_of_a_region_tests.jl")  # a region reads every file that holds some of its data
        tinclude("107_clump_files_tests.jl")        # data-free: clump files written by hand, columns by their names
        tinclude("108_map_values_tests.jl")         # data-free: map pixels against sums over particles and cells
        tinclude("109_complete_files_tests.jl")     # data-free: a file that does not fit on the disk is an error, none is left
        tinclude("110_si_cgs_units_tests.jl")       # data-free: :SI and :cgs give what the names of their units give, in every function
        tinclude("112_table_tests.jl")              # data-free: the table behind `gas.data` gives what the package IndexedTables gave
        tinclude("113_loaddata_vars_tests.jl")      # data-free: loaddata(...; vars) gives what the readers give, and reads no other column
        tinclude("114_binning_tests.jl")            # data-free: profile, phase and profile3d bin in parallel, with the numbers of the plain way
        tinclude("115_getvar_threads_tests.jl")     # data-free, more with the public fixtures: getvar in parts gives what whole columns give
        tinclude("116_error_from_parts_tests.jl")   # data-free, one row with a public fixture: profile(...; parts) finds the true error of a mean
        tinclude("117_max_threads_tests.jl")        # data-free: max_threads holds in getvar, getmask, filterdata, the regions, profile and phase
        tinclude("62_reader_registry_tests.jl")  # data-free: multi-code reader registry (routing, capabilities, fail-fast guards)
        tinclude("64_datautils_coverage_tests.jl")  # data-free: viewdata/infodata/miscellaneous/mera_convert branches (the small output in assets + stdin-driven batch flows)
        tinclude("65_io_coverage_tests.jl")  # data-free: adaptive/enhanced/auto IO layer (buffer heuristics, cache, config/status reports)
        tinclude("67_center_hint_tests.jl")  # data-free: the getvar `center` reminder for frame-relative quantities
        tinclude("68_offaxis_api_tests.jl")  # data-free: off-axis API surface (slice alias, view-specifier error)
        tinclude("69_config_tests.jl")  # data-free: ~/.mera.toml resolution, env precedence, legacy fallback
        tinclude("70_scales_complete_tests.jl")  # data-free: every scale field is assigned; getunit rejects impossible factors
        tinclude("74_zoom_kinematics_tests.jl")   # data-free: :cellsize, vcenter=, getmask, clumping, cosmic_time
        tinclude("75_mask_equivalence_tests.jl")     # data-free metamorphic: getvar(mask=m) == getvar()[m] on every data type
        tinclude("76_public_fixtures_tests.jl")     # analytic oracles on the reproducible public RAMSES fixtures (self-guarded)
        tinclude("77_sinks_tests.jl")            # data-free: the sink-particle reader (synthetic csv is the oracle)
        tinclude("52_pluto_reader_tests.jl")   # data-free: PLUTO format parsers; the parts with real runs are skipped without them
        tinclude("57_athena_reader_tests.jl")  # data-free: Athena++ .athdf reader contract (synthetic HDF5)
        tinclude("58_flash_reader_tests.jl")  # data-free: FLASH HDF5 PARAMESH reader contract (synthetic HDF5)
        tinclude("59_multicode_contract_tests.jl")  # data-free: cross-reader contract (PLUTO/Athena++/FLASH satisfy the same invariants)
        tinclude("60_gadget_reader_tests.jl")  # data-free: GADGET HDF5 particle reader contract (synthetic HDF5)
        tinclude("61_gadget_files_tests.jl")   # data-free: which file is read, what its header says, files that leave something out
        tinclude("66_chombo_reader_tests.jl")  # data-free: Chombo/PLUTO-AMR reader contract (synthetic 2-level HDF5; leaf extraction + Orion mapping)
        tinclude("72_gadget_logs_tests.jl")    # data-free: run-time logs of AREPO and GADGET (sfr.txt, info.txt, ...)
        tinclude("83_amrex_reader_tests.jl")          # data-free: AMReX/BoxLib container + Quokka layer (synthetic 2-level plotfile; geometry, leaves, temperature cascade, particles)
        tinclude("93_checking_claims_tests.jl")   # every block of docs/src/checking_claims.md runs and its checks are true (public data)
        tinclude("38_report_tests.jl")           # report cards, units, colormaps; the engine tests self-gate on data

        # The analytic correctness oracles. These were included in the data-dependent tier below,
        # so CI, which sets MERA_SMOKE_ONLY=1, never ran them, even though README.md and
        # paper/paper.md both claim they run "on every release". They were WRITTEN to be data-free:
        # 40 has no DATA_AVAILABLE gate at all, and 41/43 gate only their later AMR-backed blocks,
        # which skip cleanly when no data is present. Nothing about them needed changing.
        tinclude("40_clumpfind_validation_tests.jl") # analytic: Hill radius, invariance, golden master
        tinclude("41_covering_grid_tests.jl")        # analytic: paint + mass conservation
    end

    # ========================================================================
    # Data-dependent tiers, skipped in smoke mode or when data missing
    # ========================================================================
    if SMOKE_ONLY
        @info "MERA_SMOKE_ONLY=1: skipping data-dependent tiers."
    elseif !DATA_AVAILABLE
        @info "Simulation data not available: skipping data-dependent tiers."
    else

    # ------------------------------------------------------------------------
    # Core Functionality
    # ------------------------------------------------------------------------
    @testset "Core Functionality" begin
        tinclude("03_data_readers.jl")
        tinclude("04_basic_calculations.jl")
        tinclude("05_derived_variables.jl")
    end

    # ------------------------------------------------------------------------
    # Analysis Functions
    # ------------------------------------------------------------------------
    @testset "Analysis Functions" begin
        tinclude("06_projections.jl")
        tinclude("34_offaxis_invariance_tests.jl")  # off-axis conservation regression (angle × pixel size)
        tinclude("35_offaxis_accuracy_tests.jl")    # off-axis spatial fidelity: where the binnings differ
        tinclude("36_offaxis_features_tests.jl")    # LOS features: profile/phase, offaxis_slice
        tinclude("37_derived_fields_tests.jl")      # derived-field registry: getvar_requirements, add_field, project auto-read
        # 38 moved to the data-free tier above: its card, unit and colormap tests need no data,
        # and its engine tests self-gate on DATA_AVAILABLE.
        tinclude("39_clumpfind_tests.jl")           # density-threshold clumpfinder (FoF 3D + connected-components 2D)
        # 40 / 41 / 43 moved to the data-free tier above; their analytic oracles are the
        # package's correctness anchors and must run in CI; their AMR-backed blocks self-gate.
        tinclude("45_sfr_tests.jl")                  # sfr / sfr_snapshot (SFH + current SFR): data-free kernel + version-robust (neg-birth & cosmological) AMR-backed
        tinclude("46_timeseries_tests.jl")           # timeseries (multi-snapshot reducer→table): data-free discovery/assembly + 3D Sedov RAMSES & mera-file fixtures
        tinclude("47_galaxyframe_tests.jl")           # auto-frame (center_of/face_on/edge_on): vector helpers data-free + spiral_clumps angular-momentum orientation
        tinclude("49_statistics_tests.jl")            # pdf (probability distribution functions): data-free weighted-histogram kernel + spiral_clumps density PDF (mass vs volume)
        tinclude("50_provenance_tests.jl")            # provenance / provenance_string: data-free struct+string + spiral_clumps snapshot/projection extraction
        tinclude("52_thumbnail_tests.jl")            # makethumb: data-free fit/crop/pad/animation-frame
        tinclude("51_movie_tests.jl")                 # getmovie / savemovie: data-free colormaps/struct + 3D Sedov frames → single-GIF round-trip
        tinclude("53_overlay_absorption_tests.jl")    # gridoverlay (AMR cell boundaries)
        tinclude("07_regions.jl")
        tinclude("63_region_coverage_tests.jl")       # RT/gravity/particle sub- & shellregion paths (cell modes, inverse partitions, uniform-grid branch)
        tinclude("71_info_initialization_tests.jl")   # every reader fills InfoType/scale/constants: no field left holding uninitialized memory
    end

    # ------------------------------------------------------------------------
    # Scientific Validation
    # ------------------------------------------------------------------------
    @testset "Scientific Validation" begin
        tinclude("08_physics_and_contracts.jl")
        tinclude("09_determinism.jl")
    end

    # ------------------------------------------------------------------------
    # I/O and Integration
    # ------------------------------------------------------------------------
    @testset "I/O and Integration" begin
        tinclude("10_io_export.jl")
        tinclude("11_error_handling.jl")
        tinclude("12_integration_workflows.jl")
    end

    # ------------------------------------------------------------------------
    # Utilities & Notifications
    # ------------------------------------------------------------------------
    @testset "Utilities & Notifications" begin
        tinclude("13_additional_coverage.jl")
        tinclude("14_io_notifications.jl")
    end

    # ------------------------------------------------------------------------
    # Clumps
    # ------------------------------------------------------------------------
    @testset "Clumps" begin
        tinclude("20_clump_tests.jl")
    end

    # ------------------------------------------------------------------------
    # Previously-untested public API surfaces
    # ------------------------------------------------------------------------
    @testset "Untested API Surfaces" begin
        tinclude("21_untested_surfaces_tests.jl")
    end

    # ------------------------------------------------------------------------
    # VTK Export
    # ------------------------------------------------------------------------
    @testset "VTK Export" begin
        tinclude("19_vtk_export_tests.jl")
    end

    # ------------------------------------------------------------------------
    # Filter Macros
    # ------------------------------------------------------------------------
    @testset "Filter Macros" begin
        tinclude("25_filter_macro_tests.jl")
    end

    # ------------------------------------------------------------------------
    # I/O Configuration
    # ------------------------------------------------------------------------
    @testset "I/O Configuration" begin
        tinclude("26_io_config_tests.jl")
    end

    # ------------------------------------------------------------------------
    # Data Conversion
    # ------------------------------------------------------------------------
    @testset "Data Conversion" begin
        tinclude("27_data_conversion_tests.jl")
    end

    # ------------------------------------------------------------------------
    # Extended Coverage
    # ------------------------------------------------------------------------
    @testset "Extended Coverage" begin
        tinclude("28_coverage_boost_tests.jl")
    end

    # ------------------------------------------------------------------------
    # Parallel Execution (requires julia -t 4)
    # ------------------------------------------------------------------------
    @testset "Parallel Execution" begin
        tinclude("29_parallel_execution_tests.jl")
    end

    end  # if SMOKE_ONLY / DATA_AVAILABLE

    # ------------------------------------------------------------------------
    # AREPO real-data validation. Deliberately OUTSIDE the gate above: that gate is
    # DATA_AVAILABLE = isdir(SIMULATION_PATH), which tracks the RAMSES corpus
    # (MERA_TEST_DATA) and says nothing about whether the AREPO data is present.
    # Inside it, the machine that HAS the AREPO data but not the RAMSES corpus
    # silently skipped the one file that most needed to run there: it only ever
    # ran via MERA_FOCUS, which bypasses the gate.
    #
    # It is also outside SMOKE_ONLY, on purpose. The file guards itself on
    # MERA_IPM_DATA and costs a fraction of a second to skip, and including it means
    # CI actually PARSES it. Inside the gate CI never loaded it at all, so a syntax
    # error or an undeclared import could reach master unnoticed, which is exactly
    # what happened with `using Printf` (caught only by a full local run, not by CI).
    # ------------------------------------------------------------------------
    @testset "AREPO Real-Data Validation" begin
        tinclude("73_arepo_realdata_validation.jl")
    end

    # The AGORA CosmoRun release, four codes on one halo. Outside the gate for the same reason:
    # the file guards itself on MERA_AGORA_DATA and is cheap to skip.
    @testset "AGORA CosmoRun Real-Data Validation" begin
        tinclude("94_agora_realdata_validation.jl")
    end

    # Five public codes on one Sedov explosion. Outside the gate for the same reason: the file
    # guards itself on MERA_CODECOMPARE_DATA and is cheap to skip.
    @testset "Sedov Code-Comparison Real-Data Validation" begin
        tinclude("95_sedov_codecompare_realdata.jl")
        tinclude("96_sedov_function_matrix_realdata.jl")
        tinclude("97_quokka_radiation_realdata.jl")   # radiation fields on a Quokka run
    end

end
end  # if isempty(_focus)

println("\n" * "="^70)
println("Mera.jl Test Suite Complete")
println("="^70)
