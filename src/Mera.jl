module Mera

# ==================================================================
# Read/Save and process large AMR/particle data sets
# of hydrodynamic simulations with Julia!
#
# Manuel Behrendt, 
# 2025-now: Racah Institute of Physics, Hebrew University, Jerusalem
# 2017-2025:
# Max-Planck-Institute for extraterrestrial Physics, Garching
# Ludwig-Maximillians-University, Munich
#
# https://github.com/ManuelBehrendt/Mera.jl
#
# Credits:
# The RAMSES-files reader are strongly influenced
# by Romain Teyssier's amr2map.f90 and part2mapf.90
# ==================================================================


# Julia standard libraries
using Printf
using Dates
using Statistics
using Random
using Downloads
using Tar
using TOML
using PrecompileTools
using Pkg
using Base.Threads
using Base: Semaphore, acquire, release
using LinearAlgebra
import NearestNeighbors: KDTree, nn, knn   # Voronoi projection; neighbour-based smoothing lengths

# External libraries
using FortranFiles
using DataStructures
using ProgressMeter
using StatsBase
using ImageTransformations   # imresize, for thumbnails and for pictures in messages
using Colors           # the colours of movies and volume renderings
using ColorSchemes     # colormaps by name
using FileIO
using HDF5             # exportdata, and the readers of other codes on the branch multicode
using JSON3
import SHA            # SHA-256 of saved files and run inputs, in the sidecars
using JLD2, CodecZlib, CodecBzip2, CodecLz4
using JLD2Lz4   # provides Lz4Filter: registers JLD2's LZ4 filter so loaddata can READ and savedata can WRITE LZ4 on JLD2 0.6
using TranscodingStreams
using WAV
using WriteVTK

include("threads.jl")  # how work is shared among threads
include("table.jl")    # the table behind `gas.data`
using .IndexedTables

"""
Global switch controlling whether Mera functions print their status output.

`nothing` (the default) leaves each function on its own `verbose` keyword; setting `true` or
`false` overrides them all. Prefer [`verbose`](@ref) to change it, which also reports the
new state.

```julia
verbose(false)     # silence every function
verbose(nothing)   # hand control back to the per-call keywords
```
"""
global verbose_mode = nothing

"""
Global switch controlling whether Mera functions show progress bars.

`nothing` (the default) leaves each function on its own `show_progress` keyword; setting
`true` or `false` overrides them all. Prefer [`showprogress`](@ref) to change it, which also
reports the new state.

```julia
showprogress(false)     # hide every progress bar
showprogress(nothing)   # hand control back to the per-call keywords
```
"""
global showprogress_mode = nothing

"""
Global switch controlling whether saves and exports write a sidecar `<file>.meta.json`.

`nothing` (the default) leaves each function on its own `sidecar` keyword, which is `true`,
unless the environment variable `MERA_SIDECAR` says otherwise; setting `true` or `false`
overrides them all. Prefer [`sidecar`](@ref) to change it.

```julia
sidecar(false)     # no sidecar files from any save, export or writesidecar
sidecar(nothing)   # hand control back to the per-call keywords
```
"""
global sidecar_mode = nothing

export
    verbose_mode,
    verbose,
    showprogress_mode,
    showprogress,
    sidecar_mode,
    sidecar,
    output_mode,
# data reader
    getunit,
    getinfo,
    getinfo_pluto,
    gethydro_pluto,
    getparticles_pluto,
    getinfo_chombo,
    gethydro_chombo,
    getinfo_athena,
    gethydro_athena,
    getinfo_flash,
    gethydro_flash,
    getinfo_amrex,
    gethydro_amrex,
    getparticles_amrex,
    getinfo_quokka,
    gethydro_quokka,
    getparticles_quokka,
    amrex_meta,
    amrex_foreach_box,
    amrex_box_origin,
    amrex_project,
    amrex_domain,
    amrex_extent,
    amrex_extrema,
    amrex_provenance,
    amrex_plotfile,
    amrex_output_numbers,
    amrex_particle_types,
    amrex_field_spec,
    quokka_varmap,
    quokka_particle_units,
    read_amrex_header,
    read_quokka_metadata,
    getinfo_gadget,
    getparticles_gadget,
    getgroups_gadget,
    getgroups,
    getlogs,
    getlogs_gadget,
    loglist,
    configflags,
    groupfields,
    sf_threshold,
    createpath,
    gethydro,
    getgravity,
    getrt,
    getparticles,
    getclumps,
    getsinks,
    supports,
    capabilities,
    register_reader!,      # public extension point: add a reader for another simulation code

# mera files
    savedata,
    loaddata,
    viewdata,
    infodata,
    convertdata,
    batch_convert_mera,
    interactive_mera_converter,

# data_overview
    printtime,
    usedmemory,
    viewfields,
    namelist,
    makefile,
    timerfile,
    patchfile,
    viewallfields,
    storageoverview,
    amroverview,
    amrplot,
    dataoverview,
    checkoutputs,
    checksimulations,
    gettime,
    timeseries,
    getmovie,
    savemovie,
    loadmovie,
    moviefromframes,
    MeraMovie,
    center_of,
    face_on,
    edge_on,
    angmom,
    GalaxyFrame,
    gridoverlay,
    gridoverlay!,
    pdf,
    provenance,
    provenance_string,
    mera_build,
    mera_install,
    exportdata,
    readsidecar,
    writesidecar,
    sidecaroverview,
    SidecarRecord,
    simulationrecord,
    writesimulationrecord,
    datacite,
    citation,
    bundle,
    meraproject,
    SimulationRecord,
    makethumb,
    Provenance,

# basic calcs
    msum,
    center_of_mass,
    com,
    bulk_velocity,
    rotation_frame,
    restframe,
    average_velocity,
    average_mweighted,
    getvar,
    getvar_requirements,
    getvar_optional,
    add_field,
    delete_field,
    list_fields,
    field_info,
    field_dependencies,
    field_tree,
    add_unit,
    delete_unit,
    list_units,
    getmass,
    getpositions,
    getvelocities,
    getextent,
    wstat,

# cosmology
    iscosmological,
    redshift,
    cosmology,
    stellar_age,
    age_from_aform,
    formation_redshift,
    formation_time,
    mean_matter_density,
    mean_baryon_density,
    critical_density,
    comoving_to_proper_length,
    proper_to_comoving_length,
    comoving_to_proper_density,
    proper_to_comoving_density,

#
    projection,
    SPHKernel, CubicKernel, QuinticKernel, WendlandC2Kernel, WendlandC4Kernel,
    WendlandC6Kernel, kernel_shape,
    volumerender,
    volumelook,
    volumeorbit,
    volumepath,
    VolumeLook,
    VolumeRenderType,
    project,
    offaxis_slice,
    matchframe,
    profile,
    phase,
    profile3d,
    velocitydispersion,
    contamination,
    clumping,
    cosmic_time,
    lookback_time,
    age_of_universe,
    groupinfo,
    localdispersion,
    profiletimeseries,
    quicklook,
    quicklookplot,
    QuickLookResult,
    covering_grid,
    covering_grid_memory,
    slice,
    CoveringGridResult,

    # composable reports and previews
    report,
    preview,
    render,
    loadreport,
    ReportPlan,
    ReportCard,
    ProjectionCard,
    PhaseCard,
    ProfileCard,
    ScalarCard,
    SFRCard,
    CombinedCard,
    baryon_fraction,
    clump_mass_fraction,
    QuickReport,
    ReportResultCard,
    sfr,
    sfr_snapshot,
    depletion_time,
    clumpfind,
    AbstractValidator,
    MinMembers,
    Bound,
    VirialBelow,
    MassAbove,
    Custom,
    download_testdata,
    periodic_recenter,
    synthetic_clumps,
    save_synthetic_clumps,
    load_synthetic_clumps,
    AbstractFinder,
    ThresholdFoF,
    DensityWatershed,
    Dendrogram,
    GraphSegFinder,
    HDBSCANFinder,
    PhaseSpaceFoF,
    PersistenceFinder,
    AbstractNeighborIndex,
    CellLinkedList,
    HashGrid,
    MortonGrid,
    StructureTree,
    StructureNode,
    ClumpCatalog,
    clump_massfunction,
    clump_recovery,
    clumptable,
    clumpplot,
    overviewplot,
    massfunctionplot,
    save_clumps,
    load_clumps,
    ClumpCard,
    estimate,
    calibrate!,
    downsample,
    CostModel,
    getparticlemask,
    rotation_sequence,
    savemap,
    loadmap,
    benchmark_projection_hydro,
    show_threading_info,
    subregion,
    filterdata,
    getmask,
    FilterCondition,
    Above,
    Below,
    InRange,
    Equals,
    IsFinite,
    AbovePercentile,
    BelowPercentile,
    Satisfies,
    shellregion,
    AbstractRegion,
    @region,
# Region constructors are lowercase because Makie exports `Sphere` and `Cylinder` too, and a name
# exported by two loaded packages binds to neither. The types keep their capitalized names and
# are reachable as `Mera.Sphere` and so on; see region_algebra.jl.
    sphere,
    cylinder,
    cuboid,
    sphericalshell,
    cylindricalshell,

# miscellaneous
    viewmodule,
    construct_datatype,
    createscales,
    createconstants,
    createconstants!,
    createscales!,
    setcomposition!,
    humanize,
    bell,
    notifyme,
    mera_config,
    mera_config_path,
    mera_config_example,
    send_results,
    timed_notify,
    create_progress_tracker,
    update_progress!,
    complete_progress!,
    safe_execute,
    optimize_image_for_zulip,
# I/O settings without effect, deprecated since 1.13, to be removed in Mera 2
    get_simulation_characteristics,
    configure_adaptive_io,
    benchmark_buffer_sizes,
    smart_io_setup,
    optimize_mera_io,
    configure_mera_io,
    show_mera_config,
    reset_mera_io,
    benchmark_mera_io,
    mera_io_status,
    ensure_optimal_io!,
    reset_auto_optimization!,
    show_auto_optimization_status,
    show_mera_cache_stats,
    clear_mera_cache!,
    # export to ParaView
    export_vtk,
    # writing RAMSES outputs: any number of CPUs, from RAMSES files or from Mera data
    repartition,
    compareramses,
    writeramses,
    restart_completeness,
    upgrade_merafile,

# selections in a chain
    @filter, @apply, @where,

# types
    ScalesType001,
    ScalesType002,
    ScalesType003,
    ArgumentsType,
    PhysicalUnitsType001,
    PhysicalUnitsType002,
    GridInfoType,
    PartInfoType,

    FileNamesType,
    CompilationInfoType,
    InfoType,
    DescriptorType,

    DataSetType,
    ContainMassDataSetType,
    HydroPartType,
    HydroDataType,
    GravDataType,
    RtDataType,
    PartDataType,
    ClumpDataType,

    DataMapsType,
    AMRMapsType,
    HydroMapsType,   # deprecated alias of AMRMapsType (kept for backward compatibility)
    PartMapsType,

    Histogram2DMapType,

    MaskType,
    MaskArrayType,
    MaskArrayAbstractType,

# benchmarks
    run_benchmark,
    IOBenchmark,
    plot_results,
    run_reading_benchmark,
    reading_sweep,
    run_merafile_benchmark,
    benchmark_conversion,
    loadall,
    @loadall,
    withargs,
    @project,
    benchmark_report,
    benchmark_levels,
    collect_levels,
    levelsplot,
    BenchmarkReport,
    benchmarkplot,
    filesystem_info,
    allocated_cpus,
    clumpfind_benchmarks

include("types.jl")

include("functions/miscellaneous.jl")
include("functions/progress_bars.jl")
include("functions/config.jl")
include("functions/notifications.jl")
include("functions/io/enhanced_io.jl")
include("functions/io/adaptive_io.jl")
include("functions/io/mera_io_config.jl")
include("functions/io/auto_io_optimization.jl")


include("functions/overview.jl")
include("functions/overview_amr.jl")
include("functions/basic_calc.jl")
include("functions/cosmology.jl")

# Get variables/quantities
include("functions/getvar/fields.jl")   # derived-field dependency registry (used by getvar.jl)
include("functions/getvar/getvar_parts.jl")   # long tables in parts, on all threads
include("functions/getvar/getvar.jl")
include("functions/getvar/getvar_hydro.jl")
include("functions/getvar/getvar_gravity.jl")
include("functions/getvar/getvar_rt.jl")
include("functions/getvar/getvar_particles.jl")
include("functions/getvar/getvar_clumps.jl")
include("functions/getvar/getvar_sinks.jl")
# ============================================

include("read_data/reader_interface.jl")     # multi-code reader registry (routing + capabilities)
include("read_data/RAMSES/filepaths.jl")
include("read_data/RAMSES/getinfo.jl")
include("functions/viewfields.jl")
include("functions/checks.jl")
include("functions/prepranges.jl")

include("read_data/RAMSES/prepvariablelist.jl")
include("read_data/RAMSES/reader_files.jl")      # which files hold the data of a region


# Data reader
include("read_data/RAMSES/sorted_table.jl")      # the sorted table all RAMSES readers return
include("read_data/RAMSES/reader_cells.jl")      # the cells the hydro, gravity and rt readers keep, as columns
include("read_data/RAMSES/reader_blocks.jl")     # how the hydro, gravity and rt readers find their blocks
include("read_data/RAMSES/reader_amr.jl")        # the reader behind gethydro, getgravity and getrt
include("read_data/RAMSES/gethydro.jl")
include("read_data/external_readers.jl")      # shared by the frontends of the other codes
include("read_data/AMReX/reader_amrex.jl")   # AMReX/BoxLib plotfile container (Header + FABs)
include("read_data/PLUTO/reader_pluto.jl")   # PLUTO frontend (static uniform Cartesian grid)
include("read_data/PLUTO/reader_chombo.jl")  # Chombo / PLUTO-AMR frontend (HDF5; the boxes of AMReX)
include("read_data/Athena/reader_athena.jl") # Athena++ frontend (HDF5 .athdf MeshBlocks)
include("read_data/FLASH/reader_flash.jl")   # FLASH frontend (HDF5 PARAMESH leaf blocks)
include("read_data/AMReX/reader_quokka.jl")  # Quokka layer on top of the AMReX container
include("read_data/GADGET/binary_gadget.jl")   # GADGET frontend: binary snapshots (SnapFormat 1/2)
include("read_data/GADGET/files_gadget.jl")    # which files belong to a snapshot
include("read_data/GADGET/header_gadget.jl")   # code, units, cosmology and box of a run
include("read_data/GADGET/reader_gadget.jl")   # getinfo and getparticles (GADGET, AREPO, GIZMO)
include("read_data/GADGET/groupcat_gadget.jl") # FoF/SUBFIND group catalogues
include("read_data/GADGET/logs_gadget.jl")     # run-time ASCII logs (sfr.txt, …)

include("read_data/RAMSES/getgravity.jl")
include("read_data/RAMSES/getrt.jl")

include("read_data/RAMSES/getparticles.jl")
include("read_data/RAMSES/reader_particles.jl")

include("read_data/RAMSES/getclumps.jl")
include("read_data/RAMSES/getsinks.jl")

include("read_data/register_readers.jl")     # register all built-in frontends (after all entry points)
# ============================================


# Mera files
# new: JLD2 format
include("functions/data/write_files.jl")
include("functions/data/data_save.jl")
include("functions/data/data_load.jl")
include("functions/data/data_view.jl")
include("functions/data/data_info.jl")
include("functions/data/data_convert.jl")
include("functions/data/mera_convert.jl")
# ============================================


# projection, slice
include("functions/projection/projection.jl")
include("functions/projection/projection_hydro.jl")
include("functions/projection/sph_kernels.jl")
include("functions/projection/projection_particles.jl")
include("functions/project.jl")

# ============================================


# Subregion
include("functions/regions/subregion.jl")
include("functions/regions/subregion_cells.jl")        # gas, gravity and radiation
include("functions/regions/subregion_points.jl")       # particles, clumps and sinks
# ============================================

# Shellregion
include("functions/regions/shellregion.jl")
include("functions/regions/shellregion_cells.jl")      # gas, gravity and radiation
include("functions/regions/shellregion_points.jl")     # particles, clumps and sinks
include("functions/regions/region_algebra.jl")
include("functions/filterdata.jl")
include("functions/projection/volumerender.jl")   # volume rendering (needs the off-axis helpers)
include("functions/restframe.jl")
include("functions/contamination.jl")
include("functions/clumping.jl")
include("functions/profile.jl")
include("functions/quicklook.jl")
include("functions/covering_grid.jl")
include("functions/sfr.jl")
include("functions/report/report.jl")
include("functions/report/report_render.jl")
include("functions/report/report_cost.jl")
include("functions/clumpfind.jl")
include("functions/synthetic_clumps.jl")
include("functions/download_testdata.jl")
include("functions/periodic_recenter.jl")
include("functions/timeseries.jl")
include("functions/galaxy_frame.jl")
include("functions/gridoverlay.jl")
include("functions/statistics.jl")
include("functions/provenance.jl")
include("functions/thumbnail.jl")
include("functions/movie.jl")
# sidecars and export to other tools (after movie.jl: they dispatch on MeraMovie)
include("functions/export/sidecar.jl")
include("functions/export/sidecar_read.jl")
include("functions/export/simulation_record.jl")
include("functions/export/citation.jl")
include("functions/export/codes_shared.jl")     # shared by the FAIR records of the other codes
include("functions/export/codes_gadget.jl")     # the GADGET family: papers, input files, physics
include("functions/export/citation_codes.jl")   # multicode: the other codes' papers
include("functions/export/input_files_codes.jl")   # multicode: the other codes' input files
include("functions/export/physics_codes.jl")       # multicode: the other codes' physics
include("functions/export/bundle.jl")
include("functions/export/npy.jl")
include("functions/export/exportdata.jl")
# ============================================


# Volume Rendering
include("functions/data/export_hydro_to_vtk.jl")
include("functions/data/export_particles_to_vtk.jl")

# writing RAMSES outputs (repartition, writeramses): the format machinery is its own module
include("functions/ramses_writer/RamsesWriter.jl")
include("functions/ramses_writer/ramses_api.jl")
include("functions/ramses_writer/writeramses.jl")

# the macros @filter, @where and @apply
include("macros/filter_data.jl")

# Benchmarks
include("functions/pipeline/loadall.jl")
include("benchmarks/IO/IOperformance.jl")
include("benchmarks/RAMSES_reading/ramses_reading_stats.jl")
include("benchmarks/RAMSES_reading/reading_sweep.jl")
include("benchmarks/JLD2_reading/merafile_reading_stats.jl")
include("benchmarks/Conversion/conversion_benchmark.jl")
include("benchmarks/Report/benchmark_report.jl")
include("benchmarks/Report/benchmark_levels.jl")
include("benchmarks/Report/collect_levels.jl")
include("benchmarks/Projections/projection_benchmarks.jl")
include("benchmarks/Clumpfind/clumpfind_benchmarks.jl")

# Functions under development (private, git-ignored; absent in the public package)
devfile = joinpath(@__DIR__, "dev/dev.jl")
if isfile(devfile)
    include(devfile)
end
# ============================================

# Precompile the hot numerical kernels (off-axis deposit, binning, weighted reductions, camera basis)
# on small SYNTHETIC arrays. These take plain vectors, so no simulation files are needed at build time.
# This caches the native code for the math users hit first in projection / profile / phase. Guarded so a
# workload hiccup can never break precompilation.

# The first steps of a session, run on a tiny RAMSES output that ships with Mera (512 cells and 64
# particles, written by RAMSES for this purpose): read, map, select, measure. Run by the workload below and again by
# the Makie extension, because loading Makie invalidates much of this code and the extension's
# image then holds a copy that is valid with Makie loaded.
const _MINI_RAMSES = joinpath(@__DIR__, "..", "assets", "mini_ramses")
function _first_steps_workload()
    isdir(_MINI_RAMSES) || return nothing
    q = (verbose=false, show_progress=false)
    info = getinfo(2, _MINI_RAMSES; verbose=false)
    gas = gethydro(info; q...)
    gethydro(info; max_threads=2, q...)   # the build runs on one thread: compile the threaded reader too
    gethydro(info, [:rho]; q...)
    gethydro(info; lmax=3, xrange=[-0.2, 0.2], yrange=[-0.2, 0.2], zrange=[-0.2, 0.2], center=[:bc], q...)
    getvar(gas, :T, :K); getvar(gas, :x, :kpc); getvar(gas, [:rho, :vx]); msum(gas, :Msol)
    projection(gas, :sd; q...)
    projection(gas, :sd, :Msol_pc2; q...)
    projection(gas, :sd; pxsize=[0.1, :kpc], q...)
    projection(gas, :T, :K; direction=:x, res=16, q...)
    projection(gas, [:sd, :vx], [:Msol_pc2, :km_s]; center=[:bc], pxsize=[0.1, :standard], q...)
    sub = subregion(gas, sphere(0.2; center=[:bc], range_unit=:standard); verbose=false)
    msum(sub, :Msol)
    subregion(gas, :sphere; radius=0.2, center=[:bc], verbose=false)
    # particles: 64 dark-matter particles at rest on a 4³ lattice in the same output
    part = getparticles(info; q...)
    getparticles(info; max_threads=2, q...)
    getparticles(info, [:mass]; q...)
    getparticles(info; xrange=[-0.2, 0.2], yrange=[-0.2, 0.2], zrange=[-0.2, 0.2], center=[:bc], q...)
    projection(part, :sd, :Msol_pc2; q...)
    projection(part, :mass; mode=:sum, q...)
    getvar(part, :mass, :Msol); getvar(part, :vx, :km_s)
    msum(subregion(part, sphere(0.2; center=[:bc], range_unit=:standard); verbose=false), :Msol)
    # `getvar` computes a long table in parts, with a task for each thread: here two tasks and short parts
    task_local_storage(:mera_threads, 2) do
        for (data, vars) in ((gas, [:rho]), (gas, [:rho, :T]), (part, [:mass]), (part, [:mass, :vx])), mask in ([false], trues(length(data.data)))
            _get_quantities(data, vars, fill(:standard, length(vars)), :z, [0.5, 0.5, 0.5], mask, info.time; part_size=20)
        end
    end
    return nothing
end

@setup_workload begin
    # A synthetic hydro object, built from numbers rather than files, so the table-level
    # paths (getvar and the projection wrapper around it) can be precompiled too. Measured:
    # a first projection costs ~10 s cold, and ~7 s of that is the getvar machinery rather
    # than the deposit kernels, which is why precompiling the kernels alone bought nothing.
    _pc_gas = try
        _i = InfoType()
        _i.boxlen = 1.0; _i.levelmin = 4; _i.levelmax = 6
        _i.unit_l = 3.086e21; _i.unit_d = 1.0e-24; _i.unit_t = 3.156e13; _i.unit_m = 1.989e33
        _i.constants = createconstants()
        _i.scale = createscales(_i.unit_l, _i.unit_d, _i.unit_t, _i.unit_m, _i.constants)
        _n = 64
        _o = ones(_n)
        _t = IndexedTables.table(fill(6, _n), collect(1:_n), fill(1, _n), fill(1, _n),
                                 _o, _o, _o, _o, _o;
                                 names = [:level,:cx,:cy,:cz,:rho,:vx,:vy,:vz,:p],
                                 pkey  = [:level,:cx,:cy,:cz])
        _g = HydroDataType()
        _g.data = _t; _g.info = _i
        _g.lmin = 4; _g.lmax = 6; _g.boxlen = 1.0
        _g.ranges = [0.,1.,0.,1.,0.,1.]
        _g.selected_hydrovars = [1,2,3,4,5]
        _g.used_descriptors = Dict{Any,Any}()
        _g.smallr = 0.0; _g.smallc = 0.0; _g.scale = _i.scale
        _g
    catch
        nothing
    end

    @compile_workload begin
        try
            r, u, w = build_camera_basis([0.3, 0.2, 1.0])
            resolve_los(direction=:z); resolve_los(los=[1.0, 1.0, 1.0])
            x = collect(range(0.1, 1.0, length=200)); wt = ones(200); y = x .^ 2
            _bin_edges(x, nothing, :linear, 16)
            _bin_edges(x, (0.1, 1.0), :log, 16)
            _bin_edges(x, nothing, :equal, 16)
            _wquantile(y, wt, 0.5)
            _profile1d(x, wt, y, 16, (0.0, 1.0), :linear, [0.16, 0.5, 0.84])
            _phase2d(x, y, wt, y, 16, 16, nothing, nothing, :linear, :linear)
            nx = ny = 32; xc = collect(range(-1.5, 1.5, length=60)); yc = reverse(xc)
            cs = fill(0.1, 60); vv = ones(60); ww = ones(60); ext = (-2.0, 2.0, -2.0, 2.0)
            deposit_rotated_cells_overlap!(zeros(nx,ny), zeros(nx,ny), xc, yc, cs, vv, ww, r, u, ext, (nx,ny); nmax=8, max_threads=1)
            deposit_rotated_cells_exact!(  zeros(nx,ny), zeros(nx,ny), xc, yc, cs, vv, ww, r, u, w, ext, (nx,ny); max_threads=1)

            # Table-level paths: this is where the first-call cost actually sits.
            if _pc_gas !== nothing
                getvar(_pc_gas, :rho)
                getvar(_pc_gas, :mass)
                getvar(_pc_gas, :cellsize)
                getvar(_pc_gas, :vx)
                projection(_pc_gas, :sd, verbose=false, show_progress=false)
            end
        catch
        end
        try
            _first_steps_workload()
        catch
        end
        # A once-per-session hint records itself in a const Set, which would otherwise be
        # serialised into the image and silence the hint for every user. Clear it so the
        # build leaves no trace in observable behaviour.
        try
            empty!(_HINT_SHOWN)
        catch
        end
    end
end


"""
    __init__()

Announce Mera on load. In an interactive session (REPL / Jupyter) print the ASCII banner with the
version; otherwise emit a single greppable `@info "Mera vX.Y.Z"` line (stderr, silenceable, doesn't
pollute stdout) so scripts / tests / CI get a clean one-line marker instead of the art. The version
comes from `pkgversion`, so it always tracks `Project.toml`. (Top-level `println`s would only run
during precompilation, so this lives in `__init__` instead.)
"""
function __init__()
    v = pkgversion(@__MODULE__)
    vstr = v === nothing ? "" : " v$v"
    # `:Zsun` is a CONVENTION (see MERA_ZSUN_GFM), registered as a normal user unit so it can
    # be re-registered with a different convention via add_unit(:Zsun, 1/0.0134). Registered
    # before the quiet switch below: a quiet session needs the unit as much as any other.
    haskey(USER_UNITS, :Zsun) || add_unit(:Zsun, 1 / MERA_ZSUN_GFM)
    # no load message while Julia only compiles a package or an extension that uses Mera
    ccall(:jl_generating_output, Cint, ()) == 1 && return nothing
    # MERA_QUIET=1 silences the load message entirely, for scripts, pipelines, and anyone who
    # has Mera as a dependency and does not want another package's banner in their session.
    lowercase(get(ENV, "MERA_QUIET", "false")) in ("1", "true", "yes") && return nothing
    if isinteractive()
        println()
        println( "*__   __ _______ ______   _______ ")
        println( "|  |_|  |       |    _ | |   _   |")
        println( "|       |    ___|   | || |  |_|  |")
        println( "|       |   |___|   |_||_|       |")
        println( "|       |    ___|    __  |       |")
        println( "| ||_|| |   |___|   |  | |   _   |")
        println( "|_|   |_|_______|___|  |_|__| |__|")
        # Thread count is the one piece of state that is invisible, has to be chosen before Julia
        # starts, and is the usual reason a run is slower than expected, worth one line at the
        # REPL. Deliberately NOT added to the non-interactive branch below: that line ends up in
        # scripts, CI logs and the sessions of anyone who has Mera as a dependency, where a
        # script author already knows their own thread count.
        nt = Threads.nthreads()
        println( "Mera$vstr | Julia $VERSION | $nt thread", nt == 1 ? "" : "s")
        nt == 1 && println( "start with `julia -t 8` (or JULIA_NUM_THREADS=8) to use more, help: show_threading_info()")
        println()
    else
        # looks like `@info`, but the first log message of a session compiles the logging system,
        # which costs ~0.4 s after Mera's dependencies are loaded
        printstyled(stderr, "[ Info: "; bold=true, color=Base.info_color())
        println(stderr, "Mera$vstr")
    end
    return nothing
end

end # module
