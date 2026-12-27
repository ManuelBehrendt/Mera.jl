# ====================================================================================
# GADGET reader: the particles of GADGET-format snapshots
#
# GADGET (EAGLE and OWLS among its users), AREPO (IllustrisTNG) and GIZMO share one layout: a `Header`
# group of attributes plus one group per particle type, `PartType0` (gas), `PartType1` (halo/DM),
# `PartType2` (disk), `PartType3` (bulge), `PartType4` (stars), `PartType5` (boundary/BH), each with
# `Coordinates` and `Velocities` (3×N), `ParticleIDs`, and `Masses` or one mass per type in
# `Header/MassTable`.
#
# There is no grid, so everything is read into a `PartDataType`: the columns `(:x,:y,:z, :vx,:vy,:vz,
# :mass, :id, :family)`, where `:family` is the PartType, and those of the tables below as far as the
# file stores them. getvar, projection, msum and the other particle functions work on it unchanged.
# Lengths, masses and times come out physical: the factors a and h sit in the units of `info`, or are
# applied to the columns here.
#
#   files_gadget.jl    which files belong to a snapshot
#   header_gadget.jl   what the files say about the run: code, counts, units, cosmology, box
#   binary_gadget.jl   GADGET-2's binary snapshots, presented like the HDF5 ones
# ====================================================================================

const _GADGET_FAMILY = Dict(0=>"gas", 1=>"halo/DM", 2=>"disk", 3=>"bulge", 4=>"stars", 5=>"bndry/BH")

# --- fields -------------------------------------------------------------------------------
# The datasets behind the base columns. EAGLE and OWLS write two of them in the singular.
const _GADGET_BASE = (velocity=("Velocities", "Velocity"), mass=("Masses", "Mass"), id=("ParticleIDs",))

# the one of `names` that is among the datasets `stored`, or nothing
_first_stored(names, stored) = (i = findfirst(in(stored), names); i === nothing ? nothing : names[i])

# HDF5 dataset => column. Only the ones a snapshot stores are read. Where two names stand for the same
# column, codes differ in the name, and the first one listed wins in a file with both.

# gas (PartType0)
const _GADGET_GAS_FIELDS = (("Density", :rho), ("InternalEnergy", :u), ("ElectronAbundance", :ne),
                            ("StarFormationRate", :sfr),
                            # the SPH smoothing length of the run, the radius at which its kernel
                            # reaches zero; `weighting=:sph` prefers it over an estimate from the
                            # volume. GIZMO calls it KernelMaxRadius, moving-mesh AREPO has none.
                            ("SmoothingLength", :hsml), ("KernelMaxRadius", :hsml),
                            ("NeutralHydrogenAbundance", :nh),
                            # the temperature in K as the run itself computed it (EAGLE, OWLS, some
                            # GIZMO runs); :T is derived from :u for every code
                            ("Temperature", :temp),
                            ("Machnumber", :mach), ("MachNumber", :mach),
                            # how much of a cell's mass came from the high-resolution region of a
                            # zoom: the gas counterpart of the check in `contamination`
                            ("HighResGasMass", :highresgasmass),
                            # net cooling rate Λ_net/n_H² [erg cm³ s⁻¹] as written, the input of
                            # :t_cool and :l_cool (see getvar_particles.jl)
                            ("GFM_CoolingRate", :coolrate))

# stars (PartType4)
const _GADGET_STAR_FIELDS = (# The SCALE FACTOR at which the star formed, not a time, hence a name of
                             # its own beside the RAMSES :birth; see getvar(:age), (:zform) and
                             # `age_from_aform`. TNG marks WIND particles with a negative value,
                             # which is kept as stored.
                             ("GFM_StellarFormationTime", :aform),
                             # the mass a star particle was born with, which `sfr` and
                             # `sfr_snapshot` prefer over the present :mass
                             ("GFM_InitialMass", :minit),
                             # the same two in GADGET-3, GIZMO and AGORA's AREPO run. In a run
                             # without cosmology StellarFormationTime is a time, and is not read.
                             ("StellarFormationTime", :aform),
                             ("InitialStellarMass", :minit), ("InitialMass", :minit))

# every particle type
const _GADGET_ANY_FIELDS = (("Potential", :gpot),
                            # the metal mass fraction of gas and stars. GIZMO stores (11, N) values
                            # when it follows species; the first row is the total.
                            ("GFM_Metallicity", :metallicity), ("Metallicity", :metallicity),
                            # What SUBFIND writes back into the snapshot for every particle: the
                            # local velocity dispersion, total and dark matter density, and the
                            # length used for them. The attributes of a TNG-style snapshot give
                            # SubfindDensity the units of Density and SubfindHsml those of
                            # Coordinates. SubfindVelDisp has a_scaling = 0: it is a physical
                            # velocity already and, unlike Velocities, gets no factor √a.
                            ("SubfindVelDisp",   :subfind_veldisp),
                            ("SubfindDensity",   :subfind_density),
                            ("SubfindDMDensity", :subfind_dmdensity),
                            ("SubfindHsml",      :subfind_hsml))

# the components of the MagneticField of the gas
const _GADGET_FIELD_COLUMNS = (:bx, :by, :bz)

# the tables in the order of the columns, with the particle types each is read for
const _GADGET_FIELDS = ((_GADGET_GAS_FIELDS, 0:0), (_GADGET_STAR_FIELDS, 4:4), (_GADGET_ANY_FIELDS, 0:5))

# The columns that the types `want` fill from the datasets they store: the names in the order of the
# tables, and where each comes from, (type, column) => dataset.
function _gadget_columns(datasets, want, cosmological::Bool; tables=_GADGET_FIELDS)
    names = Symbol[]; source = Dict{Tuple{Int,Symbol},String}()
    for (table, types) in tables, (dataset, column) in table
        dataset == "StellarFormationTime" && !cosmological && continue
        for t in intersect(types, want)
            dataset in get(datasets, t, String[]) || continue
            column in names || push!(names, column)
            get!(source, (t, column), dataset)
        end
    end
    return names, source
end

_gadget_stores(datasets, t, dataset) = dataset in get(datasets, t, String[])

# What `info` offers, with the derived columns behind the fields they come from.
function _gadget_variables(datasets, cosmological::Bool)
    columns(table) = first(_gadget_columns(datasets, 0:5, cosmological; tables=(table,)))
    gas, stars, any_type = columns.(_GADGET_FIELDS)
    _gadget_stores(datasets, 0, "MagneticField")  && append!(gas, _GADGET_FIELD_COLUMNS)
    _gadget_stores(datasets, 0, "Density")        && push!(gas, :volume)
    _gadget_stores(datasets, 0, "InternalEnergy") && push!(gas, :T)
    :aform in stars && append!(stars, (:age, :zform))
    return unique!(vcat([:vx, :vy, :vz, :mass, :id, :family], gas, stars, any_type))
end

# --- what the particle types are ----------------------------------------------------------

# Monte Carlo tracers of AREPO (PartType3 in IllustrisTNG) store no positions, only the cell or
# particle they belong to. They have no mass and cannot be loaded.
_gadget_is_tracer(datasets, t) = haskey(datasets, t) && !("Coordinates" in datasets[t])

# In a cosmological run PartType5 is not always black holes: AGORA's GADGET-3 run keeps its outermost
# low-resolution dark matter there. Black holes have fields of their own (BH_Mass, in GIZMO also
# Sink_Mass; the block BHMA in a binary file that names its blocks).
_gadget_type5_is_dm(datasets, cosmological::Bool) = cosmological && haskey(datasets, 5) &&
    !any(k -> startswith(k, "BH") || startswith(k, "Sink"), datasets[5])

# The codes number their particles by PartType: 0 gas, 1 dark matter, 4 stars, 5 black holes. Types 2
# and 3 depend on the run: the low-resolution dark matter of a cosmological zoom, or the disk and bulge
# stars of an isolated galaxy (GADGET-2's convention). Type 5 is dark matter when getinfo has counted
# no black holes. quicklook and the census read this.
function _gadget_family_codes(info)
    iscosmological(info) || return (stars=[2, 3, 4], dm=[1])
    census = isdefined(info, :part_info) ? info.part_info : nothing
    type5_is_dm = census !== nothing && census.Npart > 0 && census.Nsinks == 0
    return (stars=[4], dm=type5_is_dm ? [1, 2, 3, 5] : [1, 2, 3])
end
for code in _GADGET_KNOWN_SUBCODES                     # GADGET, AREPO, SWIFT, GIZMO
    _FAMILY_CODES[code] = _gadget_family_codes
end

# The particles of the snapshot by kind. Tracers count apart: they are no matter.
function _gadget_census(npart, datasets, info)
    n = [_gadget_is_tracer(datasets, t) ? 0 : npart[t+1] for t in 0:5]
    census = _blankval(PartInfoType)
    census.Npart = sum(n)
    census.gas_tracer = sum(npart) - sum(n)
    census.Nsinks = _gadget_type5_is_dm(datasets, iscosmological(info)) ? 0 : n[6]
    info.part_info = census                            # _gadget_family_codes reads the first two
    codes = _gadget_family_codes(info)
    census.Ndm = sum(n[t+1] for t in codes.dm)
    census.Nstars = sum(n[t+1] for t in codes.stars)
    return census
end

# What the printed lines call a type. A PartType0 of AREPO is a cell of its Voronoi mesh.
function _gadget_type_name(t, info, datasets)
    t == 0 && info.simcode == "AREPO" && return "gas cells (Voronoi)"
    _gadget_is_tracer(datasets, t) && return "tracers without positions ($t)"
    lowres = iscosmological(info) && t in (2, 3, 5) && t in _gadget_family_codes(info).dm
    return lowres ? "low-res DM ($t)" : _GADGET_FAMILY[t]
end

# --- getinfo ------------------------------------------------------------------------------

"""
    getinfo_gadget(output::Int, path::String; unit_length=1.0, unit_density=1.0,
                   unit_velocity=1.0, gamma=nothing, verbose=true) -> InfoType

Read what a GADGET-format snapshot says about itself (the `Header` group) into a Mera `InfoType`.
`path` may be the folder with the `snap…_NNN.hdf5` file or its chunks `snap…_NNN.K.hdf5`, the folder
above a chunk folder `snapdir_NNN/`, or a snapshot file itself. An output that is not there is an
error which names those that are. `simcode` names the code that wrote the file as far as it tells
(`"GADGET"`, `"AREPO"` or `"GIZMO"`). Feed the result to [`getparticles`](@ref).

Everything is particle data: `particles = true`, and hydro/gravity/RT/clumps are all `false`
even for AREPO, whose gas cells arrive as `PartType0` rather than as an AMR grid. The advertised
`particles_variable_list` is built from the fields that the snapshot stores, so one without magnetic
fields does not offer `:bx`/`:by`/`:bz`. `:volume` and `:T` appear as derived fields when `Density`
and `InternalEnergy` are stored. `info.part_info` counts the particles by kind; Monte Carlo tracers
(PartType3 of IllustrisTNG), which have no positions, only count as `gas_tracer`.

**Units.** Read from the header (`UnitLength_in_cm`, `UnitMass_in_g`, `UnitVelocity_in_cm_per_s`;
GIZMO's `UnitLength_In_CGS`, …), or from a `Units` or `Parameters` group when the header has none
(GADGET-3 as run by AGORA writes them to `Units`), or from the run's parameter file next to the
snapshot (`parameters-usedvalues`, else a single `param.txt` or `*.param` that sets the units; the
only source for a binary snapshot), and corrected for `h` and the scale factor `a`, so a standard
cosmological snapshot is dimensionally correct without any keyword. The `unit_length`,
`unit_density` and `unit_velocity` keywords (in **CGS**) override the header, for the runs that
do not record it:

```julia
info = getinfo_gadget(99, path)              # header units, h- and a-corrected
gas  = getparticles(info)
getvar(gas, :mass, :Msol)
```

**Adiabatic index.** AREPO, GADGET-4 and newer versions of GIZMO list the options they were compiled
with, and `info.gamma` follows from them (1 for an isothermal run). Other files do not record it: Mera
takes 5/3, the default of these codes, and `gamma=` gives another value.

**The box.** Mera's box is the cube `[0, boxlen]³`, which is the box of the run where it has one. An
isolated run without a box (`BoxSize = 0`, or particles around 0) is put into a cube around its
origin that holds all particles: positions count from the lower corner of that cube, and `[:bc]`, the
middle of the box, is the origin of the run.

A multi-chunk snapshot is read as a whole; if the header's `NumFilesPerSnapshot` disagrees with
the number of files found, Mera warns and reads what is present rather than failing.
"""
function getinfo_gadget(output::Int, path::String; unit_length::Real=1.0, unit_density::Real=1.0,
                        unit_velocity::Real=1.0, gamma::Union{Real,Nothing}=nothing, verbose::Bool=true)
    verbose = checkverbose(verbose)
    snapshots = _gadget_snapshots(output, path)
    _several_files_notice("GADGET", output, basename.(first.(snapshots)), verbose)
    fns = first(snapshots)
    datasets = _gadget_datasets(fns)
    info = InfoType(); info.descriptor = _external_descriptor()
    info.output = output; info.path = abspath(path); info.Narraysize = 0
    header = _gadget_open(first(fns)) do f
        _refuse_swift(f, first(fns))
        h = attributes(f["Header"])
        chunks = Int(_gadget_attr(h, "NumFilesPerSnapshot", 1))
        chunks > 1 && length(fns) != chunks && @warn "GADGET: the header expects $chunks snapshot " *
            "chunks but $(length(fns)) file(s) were found; reading what is present."
        info.simcode = _gadget_subcode(f)
        units = _gadget_units(f, h, path)
        units.file !== nothing && verbose && println("[Mera]: units from the parameter file ", basename(units.file))
        _gadget_header_cosmology!(info, h; units=units, params=_gadget_params(f), verbose=verbose,
                                  unit_length=unit_length, unit_density=unit_density,
                                  unit_velocity=unit_velocity)
        options = _gadget_options(f)
        γ, recorded = _gadget_gamma(options)
        info.gamma = gamma === nothing ? γ : Float64(gamma)
        npart = _gadget_npart_total(h)
        verbose && gamma === nothing && !recorded && npart[1] > 0 && !iscosmological(info) &&
            println("[Mera]: the snapshot does not record the adiabatic index of its gas; assuming ",
                    "gamma = 5/3. Pass gamma= to getinfo if the run used another value.")
        (npart=npart, boxsize=_gadget_box_size(h), options=options, binary=f isa _GBinFile,
         redshift=_gadget_value((h,), "Redshift"))
    end
    info.boxlen, around_origin = _gadget_box(fns, header.boxsize, header.options)
    info.part_info = _gadget_census(header.npart, datasets, info)
    info.hydro = false; info.gravity = false; info.particles = true
    info.rt = false; info.clumps = false; info.sinks = false
    info.variable_list = Symbol[]; info.nvarh = 0
    info.gravity_variable_list = Symbol[]
    info.particles_variable_list = _gadget_variables(datasets, iscosmological(info))
    info.rt_variable_list = Symbol[]; info.clumps_variable_list = Symbol[]; info.sinks_variable_list = Symbol[]
    info.ncpu = 1
    info.mtime = Dates.unix2datetime(round(Int, mtime(first(fns)))); info.ctime = info.mtime
    verbose && _print_gadget_info(info, fns, datasets, header, around_origin)

    _fill_undefined!(info); createconstants!(info); createscales!(info)
    # The gas of these codes is primordial hydrogen and helium (X = 0.76). Where a snapshot has no
    # ElectronAbundance, :T falls back to the composition the object carries, so set it to neutral
    # primordial gas, mu = 4/(1+3X) ≈ 1.22, instead of the RAMSES default mu = 1/X. The user can
    # still change it with setcomposition!.
    setcomposition!(info; X_frac=0.76, mu=4 / (1 + 3 * 0.76))
    # The run's parameters, for the same `namelist(info)` viewer RAMSES uses: those in the snapshot,
    # else those in parameters-usedvalues beside it. Many runs have neither.
    parameters, file = _read_gadget_hdf5_parameters(first(fns)), first(fns)
    parameters === nothing && ((file, parameters) = _read_gadget_paramfile(path))
    if parameters !== nothing
        info.namelist_content = parameters
        info.namelist = true
        info.fnames.namelist = file
    end
    return info
end

# The summary that getinfo prints. `header` holds what was read from the first file.
function _print_gadget_info(info, fns, datasets, header, around_origin::Bool)
    printtime("", true)
    println("Code: ", info.simcode, header.binary ? "  (binary snapshot, SnapFormat 1/2)" : "")
    println("output: ", info.output, "  time: ", round(info.time, sigdigits=5),
            header.redshift === nothing ? "" : "  redshift: $(round(header.redshift, sigdigits=4))")
    println("boxlen = ", info.boxlen)
    around_origin && println("the run has ", header.boxsize > 0 ? "its particles around 0" : "no box of its own",
        ": Mera's box is a cube around the origin of the run, so [:bc] is that origin and positions ",
        "count from ", -info.boxlen / 2, " in the run's own coordinates")
    around_origin || info.boxlen == header.boxsize ||
        println("the run reaches beyond its BoxSize of ", header.boxsize, " along at least one axis")
    length(fns) > 1 && println("snapshot chunks: ", length(fns))
    isarepo = info.simcode == "AREPO"
    println(isarepo ? "cells/particles: " : "particles: ",
            join(["$n $(_gadget_type_name(t, info, datasets))" for (t, n) in zip(0:5, header.npart) if n > 0], ", "),
            "  (total ", sum(header.npart), ")")
    isarepo && println("gas is PartType0 → load with getparticles(info, families=[0]); " *
                       "there is no separate hydro block")
    # A group catalogue and the run-time logs beside the snapshot are easy to miss.
    path = String(info.path)
    try
        files = _groupcat_files(round(Int, info.output), path)
        n = h5open(f -> _gadget_attr(attributes(f["Header"]), "Ngroups_Total", nothing), first(files), "r")
        println("group catalogue: ", length(files), " file(s)", n === nothing ? "" : ", $(Int(n)) FoF groups",
                "  → getgroups(info)")
    catch
        println("group catalogue: none found  (halo membership via halo= unavailable)")
    end
    logs = [String(name) for (name, file, _) in _log_entries() if _find_log(path, file) !== nothing]
    _find_log(path, _GADGET_INFO_LOG[2]) === nothing || push!(logs, "info")
    isempty(logs) || println("run-time logs: ", length(logs), " file(s) (", join(first(logs, 4), ", "),
                             length(logs) > 4 ? ", …" : "", ")  → getlogs(info), loglist(info)")
    println("-------------------------------------------------------")
    return nothing
end

# --- getparticles -------------------------------------------------------------------------

# The columns under construction: the nine base ones, and `extra` for the fields the snapshot stores.
struct _GadgetColumns
    position::NTuple{3,Vector{Float64}}
    velocity::NTuple{3,Vector{Float64}}
    mass::Vector{Float64}
    id::Vector{Int64}
    family::Vector{Int32}
    extra::Dict{Symbol,Vector{Float64}}
end
_GadgetColumns(names) = _GadgetColumns(ntuple(_ -> Float64[], 3), ntuple(_ -> Float64[], 3), Float64[], Int64[],
                                       Int32[], Dict(s => Float64[] for s in names))
_every_column(c::_GadgetColumns) = (c.position..., c.velocity..., c.mass, c.id, c.family, values(c.extra)...)

# Read the rows `rows` of particle type `t` from its group `g` in one chunk, and append those that the
# window keeps. A column that the type does not store holds NaN. `source` tells which dataset fills
# which column (see _gadget_columns), `tablemass` is the type's entry in the header's MassTable.
function _gadget_append!(cols::_GadgetColumns, g, t::Int, rows, window, source, tablemass::Float64)
    stored = keys(g)
    values_of(dataset) = _gadget_rows(g[dataset], rows)
    coords = values_of("Coordinates")
    keep = window(coords)
    n = length(keep)
    n == 0 && return nothing
    off = length(cols.mass)
    foreach(c -> resize!(c, off + n), _every_column(cols))
    components!(dest, v) = foreach(r -> _fill_row!(dest[r], off, v, r, keep), 1:3)
    fill_nan!(dest) = foreach(c -> _fill_const!(c, off, NaN, n), dest)

    components!(cols.position, coords)
    velocity, mass, id = map(names -> _first_stored(names, stored), values(_GADGET_BASE))
    velocity === nothing ? fill_nan!(cols.velocity) : components!(cols.velocity, values_of(velocity))
    if mass === nothing                                                    # one mass for the whole type
        _fill_const!(cols.mass, off, tablemass > 0 ? tablemass : NaN, n)
    else
        _fill_col!(cols.mass, off, values_of(mass), keep)
    end
    id === nothing ? _fill_const!(cols.id, off, 0, n) : _fill_ids!(cols.id, off, values_of(id), keep)
    _fill_const!(cols.family, off, t, n)
    for (name, column) in cols.extra
        name in _GADGET_FIELD_COLUMNS && continue
        dataset = get(source, (t, name), "")
        if dataset in stored
            _fill_col!(column, off, _gadget_first_row(values_of(dataset)), keep)
        else
            _fill_const!(column, off, NaN, n)
        end
    end
    if haskey(cols.extra, :bx)
        field = map(name -> cols.extra[name], _GADGET_FIELD_COLUMNS)
        t == 0 && "MagneticField" in stored ? components!(field, values_of("MagneticField")) : fill_nan!(field)
    end
    return nothing
end

# The values of some particles of a dataset. A (k, N) array for one value per particle (GIZMO's metal
# species) gives its first row, the total.
_gadget_rows(d, rows) = length(rows) == last(size(d)) ? read(d) : ndims(d) == 2 ? d[:, rows] : d[rows]
_gadget_first_row(v) = v isa AbstractMatrix ? v[1, :] : v

# Writers for one chunk, straight into its slice of a column. They take the array that was read as an
# argument, so that the loop is compiled for its type (`read` itself returns Any).
@inline function _fill_row!(dest::Vector{Float64}, off::Int, src::AbstractArray{<:Real,2}, r::Int, keep)
    @inbounds for (i, k) in enumerate(keep); dest[off + i] = Float64(src[r, k]); end
end
@inline function _fill_col!(dest::Vector{Float64}, off::Int, src::AbstractVector{<:Real}, keep)
    @inbounds for (i, k) in enumerate(keep); dest[off + i] = Float64(src[k]); end
end
@inline function _fill_const!(dest::Vector{T}, off::Int, v, n::Int) where {T}
    val = convert(T, v)
    @inbounds for i in 1:n; dest[off + i] = val; end
end
# ids are only compared, so a 64-bit one with the highest bit set may turn negative
@inline function _fill_ids!(dest::Vector{Int64}, off::Int, src::AbstractVector{<:Integer}, keep)
    @inbounds for (i, k) in enumerate(keep); dest[off + i] = src[k] % Int64; end
end

# The particles of every type in one chunk, as far as they have positions.
_gadget_counts(fn) = _gadget_open(fn) do f
    [haskey(f, "PartType$t") && haskey(f["PartType$t"], "Coordinates") ?
     Int(size(f["PartType$t"]["Coordinates"], 2)) : 0 for t in 0:5]
end

# The rows to read from every chunk, for the types 0 to 5: all of them, or those of a group, which
# `group` gives as (offset, length) per type, counted through the chunks.
function _gadget_rows_per_chunk(counts, group)
    group === nothing && return [[1:n for n in count] for count in counts]
    passed = zeros(Int, 6)
    return map(counts) do count
        rows = map(1:6) do i
            first_row = group[i][1] - passed[i] + 1
            max(first_row, 1):min(first_row + group[i][2] - 1, count[i])
        end
        passed .+= count
        rows
    end
end

# The particles inside the window `ranges`, given as fractions of the box with this lower corner.
function _gadget_keep(coords::AbstractArray{<:Real,2}, corner::Float64, boxlen::Float64, ranges)
    inside(c, lo, hi) = lo <= (c - corner) / boxlen <= hi
    keep = Int[]
    @inbounds for j in axes(coords, 2)
        inside(coords[1, j], ranges[1], ranges[2]) && inside(coords[2, j], ranges[3], ranges[4]) &&
            inside(coords[3, j], ranges[5], ranges[6]) && push!(keep, j)
    end
    return keep
end

# The particle types to load.
function _gadget_wanted_types(families, datasets, verbose::Bool)
    want = families === :all ? collect(0:5) : Int[families...]
    all(in(0:5), want) || throw(ArgumentError("getparticles: families = $families; the particle types " *
                                              "of a GADGET-format snapshot are 0 to 5."))
    tracers = filter(t -> _gadget_is_tracer(datasets, t), want)
    families === :all || isempty(tracers) || !verbose ||
        println("[Mera]: PartType", join(tracers, ", "), " holds tracers without positions, which cannot be loaded.")
    return setdiff(want, tracers)
end

# The columns to read beyond the base ones, as names and sources (see _gadget_columns), and whether
# the magnetic field is wanted, too. `vars` is :all or the list of the wanted ones.
function _gadget_wanted_columns(vars, want, datasets, info)
    names, source = _gadget_columns(datasets, want, iscosmological(info))
    field = 0 in want && _gadget_stores(datasets, 0, "MagneticField")
    vars === :all && return names, source, field
    requested = Set{Symbol}(vars)
    known = Set{Symbol}(column for (table, _) in _GADGET_FIELDS for (_, column) in table)
    union!(known, _GADGET_FIELD_COLUMNS, (:volume,))
    unknown = setdiff(requested, known)
    isempty(unknown) || throw(ArgumentError(
        "getparticles_gadget: unknown vars $(sort!(collect(unknown))). Selectable columns are " *
        "$(sort!(collect(known))); the base columns (:x,:y,:z,:vx,:vy,:vz,:mass,:id,:family) " *
        "always load. Derived quantities need their inputs: :T, :p and :cs need :u (and :ne for μ)."))
    :volume in requested && push!(requested, :rho)               # derived as mass/ρ
    filter!(in(requested), names)
    field = field && any(in(requested), _GADGET_FIELD_COLUMNS)
    here = vcat(names, field ? collect(_GADGET_FIELD_COLUMNS) : Symbol[], :rho in names ? [:volume] : Symbol[])
    absent = sort!(setdiff(collect(Symbol, vars), here))
    isempty(absent) || @warn "getparticles: " * join(":" .* string.(absent), ", ") *
        " requested, but snapshot $(info.output) does not store it for families $(want). Not loaded."
    return names, source, field
end

# Which rows of the snapshot a FoF group has: (offset, length) for the types 0 to 5. The snapshot stores
# its particles group after group, so the catalogue's GroupLenType tells, see groupcat_gadget.jl.
function _gadget_halo_rows(info, halo, fns, verbose::Bool)
    info.simcode == "GIZMO" && error("getparticles: GIZMO does not store its particles group by group, so " *
        "halo= cannot find them. Load the region around the centre of the group (GroupPos in " *
        "getgroups(info)) instead.")
    length(fns) == 1 || _gadget_chunknum.(fns) == 0:length(fns)-1 || error("getparticles: halo= counts " *
        "through all chunks of the snapshot, and at least one of them is missing in $(dirname(first(fns))).")
    catalogue = getgroups_gadget(info; fields=["GroupLenType"], verbose=false)
    haskey(catalogue, :GroupLenType) || error("getparticles: the group catalogue holds no GroupLenType, " *
        "which halo= needs to find the particles of a group.")
    lengths = catalogue.GroupLenType
    group = Int(halo) + 1                                        # numbered from 0 in the catalogue
    1 <= group <= catalogue.n || throw(ArgumentError(
        "getparticles: halo=$(halo) is out of range, the catalogue has $(catalogue.n) FoF groups (0…$(catalogue.n-1))."))
    verbose && println("[Mera]: FoF group $(halo): lenType = ", Int.(lengths[group, :]))
    offsets = _group_offsets(lengths)
    row(t) = t < size(lengths, 2) ? (Int(offsets[group, t+1]), Int(lengths[group, t+1])) : (0, 0)
    return row.(0:5)
end

# Say which base columns the wanted types do not store: they are filled with NaN, and ids with 0.
function _gadget_incomplete_notice(want, datasets, masstable)
    for t in want
        haskey(datasets, t) || continue
        absent = [first(names) for names in _GADGET_BASE if _first_stored(names, datasets[t]) === nothing &&
                  !("Masses" in names && masstable[t+1] > 0)]
        isempty(absent) || println("[Mera]: PartType$t of this snapshot has no ", join(absent, ", "),
                                   "; the columns hold ", absent == ["ParticleIDs"] ? "0." : "NaN (ids: 0).")
    end
end

"""
    getparticles_gadget(info::InfoType; families=:all, vars=:all, halo=nothing, xrange, yrange, zrange,
                        center, range_unit, verbose=true, show_progress=true) -> PartDataType

Read the particles of a GADGET-format snapshot described by `info` (from [`getinfo_gadget`](@ref))
into a `PartDataType` with columns `(:x,:y,:z, :vx,:vy,:vz, :mass, :id, :family)`. `:family` is the
GADGET particle type (0 gas, 1 halo/DM, 2 disk, 3 bulge, 4 stars, 5 boundary/BH). Restrict to a
subset with `families` (e.g. `families=[4]` for stars, `[1,4]` for DM+stars).

`xrange`/`yrange`/`zrange` (+ `center`, `range_unit`) select a spatial window at load time. The
particles outside it are dropped **chunk by chunk as they are read**, so a sub-region of a large
snapshot never needs the memory of the whole (as in [`getparticles`](@ref) for RAMSES).

`halo=i` loads the particles of FoF group `i` instead (numbered from 0 as in the group catalogue, which
must be beside the snapshot). It works for AREPO and GADGET-4, which store their particles group by
group, and reads only the rows of the group.

`vars` limits which **stored fields** are read, usually the largest part of the memory that a big
snapshot needs. The nine base columns above always load. `vars` selects among the fields that
`info.particles_variable_list` names (`:rho, :u, :ne, :sfr, :metallicity, :gpot, :bx`, …) and
`:volume`, which is the mass over `:rho` and brings that along. On a CAMELS snapshot of 16 chunks, 21
columns take 120 MB, `vars=[:rho]` 61 MB and `vars=Symbol[]` 51 MB. Derived quantities need their
inputs: `getvar(:T)`, `:p` and `:cs` come from `:u`, and say so if it was not loaded. An unknown symbol
is an error.

Snapshots of several files (`snap_NNN.0.hdf5 … snap_NNN.K.hdf5`, also inside a folder `snapdir_NNN/`,
the layout of IllustrisTNG) are read file by file. A particle type may be **absent from file 0**, so
its fields are taken from the first file that holds it. What a snapshot leaves out (velocities, say)
is filled with `NaN`, which a line on the screen says.
"""
function getparticles_gadget(info::InfoType; families=:all, vars=:all, halo=nothing,
                             xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                             center=[0., 0., 0.], range_unit::Symbol=:standard, verbose::Bool=true,
                             show_progress::Bool=true)
    verbose = checkverbose(verbose)
    show_progress = checkprogress(show_progress)
    fns = _gadget_files(round(Int, info.output), info.path)
    datasets = _gadget_datasets(fns)
    want = _gadget_wanted_types(families, datasets, verbose)
    # Reading every gas field of a large snapshot is the dominant memory cost: 17.8 M CAMELS cells with
    # 21 columns take 2.8 GB, with positions and masses alone 0.5 GB. Hence `vars`.
    names, source, field = _gadget_wanted_columns(vars, want, datasets, info)
    group = halo === nothing ? nothing : _gadget_halo_rows(info, halo, fns, verbose)
    ranges, fullbox = _external_ranges(info, xrange, yrange, zrange, center, range_unit)
    boxlen, corner = info.boxlen, _gadget_corner(fns, info)
    masstable = _gadget_open(f -> _gadget_pertype(attributes(f["Header"]), "MassTable", Float64), first(fns))
    verbose && _gadget_incomplete_notice(want, datasets, masstable)
    rows = _gadget_rows_per_chunk(_gadget_counts.(fns), group)
    nrows = [sum(r -> length(r[t+1]), rows) for t in 0:5]
    group === nothing || all(t -> nrows[t+1] == group[t+1][2], want) || error("getparticles: the snapshot " *
        "holds only $(sum(nrows[want .+ 1])) particles of FoF group $halo, the catalogue lists " *
        "$(sum(t -> group[t+1][2], want)). Chunks are missing, or the catalogue belongs to another snapshot.")

    field && append!(names, _GADGET_FIELD_COLUMNS)
    cols = _GadgetColumns(names)
    # Without a window the length is known, and one reservation saves all the copying that growing
    # columns need (7.8 GB allocated for a table of 1.7 GB). With a window it is only an upper limit.
    fullbox && foreach(c -> sizehint!(c, sum(nrows[want .+ 1])), _every_column(cols))
    window(coords) = fullbox ? axes(coords, 2) : _gadget_keep(coords, corner, boxlen, ranges)
    # one chunk is in memory at a time, so a window of a large snapshot never holds all of it
    chunks = filter(k -> any(t -> !isempty(rows[k][t+1]), want), eachindex(fns))
    bar = show_progress && length(chunks) > 1 ?
          Progress(length(chunks); desc="Reading chunks: ", dt=0.2, showspeed=true, barlen=50) : nothing
    for k in chunks
        _gadget_open(fns[k]) do f
            for t in want
                isempty(rows[k][t+1]) || _gadget_append!(cols, f["PartType$t"], t, rows[k][t+1], window, source, masstable[t+1])
            end
        end
        bar === nothing || ProgressMeter.next!(bar)
    end
    bar === nothing || ProgressMeter.finish!(bar)

    _gadget_to_physical!(cols, info, fns, datasets)
    corner == 0 || foreach(c -> c .-= corner, cols.position)
    verbose && fullbox && _gadget_outside_notice(cols.position, boxlen)
    if :rho in names
        cols.extra[:volume] = _gadget_volume(cols.mass, cols.extra[:rho])
        push!(names, :volume)
    end
    allnames = (:x, :y, :z, :vx, :vy, :vz, :mass, :id, :family, names...)
    p = PartDataType()
    p.data = table(cols.position..., cols.velocity..., cols.mass, cols.id, cols.family,
                   (cols.extra[s] for s in names)...; names=allnames, presorted=false, copy=false)
    p.info = info; p.lmin = info.levelmin; p.lmax = info.levelmax; p.boxlen = info.boxlen
    p.ranges = ranges
    p.selected_partvars = collect(allnames)
    p.used_descriptors = Dict{Any,Any}(); p.scale = info.scale
    if verbose
        # the gas of AREPO is made of cells with a volume, not of points, so the line says so
        fams = sort(unique(cols.family))
        kind = !(info.simcode == "AREPO" && 0 in fams) ? "particles" :
               fams == Int32[0] ? "gas cells" : "rows (gas cells + particles)"
        println("[Mera]: ", info.simcode, " ", kind, " = ", length(cols.mass), ", families ",
                join(fams, ","), "  (", join(allnames, ","), ")")
    end
    return p
end

# The factors from the stored values to Mera's columns that are not part of the units of `info`:
#   velocities   the codes store v/√a, with v the peculiar velocity
#   potential    stored as a·Φ
#   field        see _gadget_field_factor
#   :u           see _gadget_energy_factor; the square of the sound speed in an isothermal run of AREPO
function _gadget_to_physical!(cols::_GadgetColumns, info, fns, datasets)
    a = info.aexp
    if a != 1.0
        foreach(v -> v .*= sqrt(a), cols.velocity)
        haskey(cols.extra, :gpot) && (cols.extra[:gpot] .*= 1.0 / a)
    end
    if haskey(cols.extra, :bx)
        factor = _gadget_open(f -> _gadget_field_factor(f, info, datasets[0]), first(fns))
        foreach(s -> cols.extra[s] .*= factor, _GADGET_FIELD_COLUMNS)
    end
    if haskey(cols.extra, :u)
        factor = _gadget_open(f -> _gadget_energy_factor(f, a), first(fns))
        factor == 1.0 || (cols.extra[:u] .*= factor)
        u = _gadget_open(_gadget_isothermal_u, first(fns))
        u === nothing || (cols.extra[:u][cols.family .== 0] .= u)
    end
    return nothing
end

# the volume of every cell, m/ρ; NaN for the other types and for empty cells
_gadget_volume(mass, rho) = [r > 0 ? m / r : NaN for (m, r) in zip(mass, rho)]

# Runs without periodic gravity can lose a few particles from their box.
function _gadget_outside_notice((x, y, z), boxlen)
    n = count(i -> !(0 <= x[i] <= boxlen && 0 <= y[i] <= boxlen && 0 <= z[i] <= boxlen), eachindex(x))
    n > 0 && println("[Mera]: $n of $(length(x)) particles lie outside the box [0, $boxlen]³ of the run; ",
                     "maps and regions leave them out.")
    return nothing
end
