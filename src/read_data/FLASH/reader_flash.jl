# ====================================================================================
# FLASH reader (HDF5 plot/checkpoint files)
#
# A frontend for the FLASH code (Fryxell et al. 2000). FLASH writes a single HDF5 file
# (`<base>hdf5_plt_cnt_NNNN` / `hdf5_chk_NNNN`, usually extensionless) holding a PARAMESH
# block-structured AMR octree: a fixed `nxb×nyb×nzb` cell block per node, with a per-block
# `refine level` (1-based), physical `bounding box`, and a `node type` (== 1 marks a LEAF).
# Only the leaf blocks carry real data; they are read into the SAME Mera structs the RAMSES
# reader produces — a `HydroDataType` whose cells follow Mera's `(:level,:cx,:cy,:cz,<vars…>)`
# convention — so the whole analysis layer runs unchanged. A run on a uniform grid has one block
# per process, all leaves of level 1.
#
# Coordinate translation: the root cells (refine level 1) lie on level `base` of Mera's box, the
# smallest cube of 2^base cells per side that holds the domain, so a cell at FLASH refine level `L`
# maps to Mera level  base + (L-1). A leaf block's lower corner gives its global cell offset on that
# level lattice; cx = offset + a (a = 1…nxb, 1-based) — the same convention the RAMSES/PLUTO/Athena++
# readers use.
#
# Scope (v1): 3-D Cartesian, hydro and cell-centred MHD fields. FLASH data are typically CGS;
# the run's units default to 1 (code = CGS) and can be overridden (see getinfo_flash).
# ====================================================================================

# FLASH variable name (from "unknown names") → Mera canonical symbol; others pass through by name
const _FLASH_VARMAP = Dict(
    "dens"=>:rho, "pres"=>:p, "velx"=>:vx, "vely"=>:vy, "velz"=>:vz,
    "magx"=>:bx, "magy"=>:by, "magz"=>:bz,
    "temp"=>:temp, "gpot"=>:gpot, "ener"=>:Etot, "eint"=>:eint)

# --- the file of an output ------------------------------------------------------------------

# The snapshot files of a folder that Mera finds by their number. FLASH counts plot files, checkpoints
# and forced outputs (`…forced_hdf5_…`) each on their own, so number 3 of one kind is another time than
# number 3 of the next: the plot files are read, checkpoints only where there are no plot files, and
# forced outputs where there is nothing else.
function _flash_files(path::AbstractString)
    kinds = [String[] for _ in 1:4]
    for file in sort(readdir(path))
        m = match(r"(forced_)?hdf5_(plt_cnt|chk)_\d+$", file)
        m === nothing && continue
        push!(kinds[(m[1] === nothing ? 0 : 2) + (m[2] == "plt_cnt" ? 1 : 2)], file)
    end
    first_kind = findfirst(!isempty, kinds)
    first_kind === nothing && return String[], false
    return kinds[first_kind], any(!isempty, kinds[first_kind+1:end])
end

_flash_number(file::AbstractString) = (m = match(r"_(\d+)$", file); m === nothing ? nothing : parse(Int, m[1]))

# Output numbers present in a directory of FLASH snapshots.
function _flash_output_numbers(path::String)
    isdir(path) || return Int[]
    return sort(unique(Int[_flash_number(f) for f in _flash_files(path)[1]]))
end

const _FLASH_KINDS = "FLASH counts plot files, checkpoints and forced outputs each on their own; give " *
                     "the path of a file to read one of another kind."

# The files with the number of one output in a folder: one, unless two runs share the folder.
function _flash_files_of(output::Int, path::String)
    files, more = _flash_files(path)
    return _files_of_output("FLASH", output, path, files, _flash_number; hint = more ? _FLASH_KINDS : "")
end

# The snapshot file: a file given by its path, or that of the output in a folder.
function _flash_file(output::Int, path::String)
    isfile(path) && return path
    isdir(path) || error("FLASH: $path is neither a file nor a directory.")
    return joinpath(path, first(_flash_files_of(output, path)))
end

# does this HDF5 file look like FLASH? (distinguishes from Chombo, which has level_N groups)
function _is_flash_h5(fn::String)
    try
        return h5open(fn, "r") do f; haskey(f, "unknown names") && haskey(f, "node type"); end
    catch; return false; end
end

# --- the header -----------------------------------------------------------------------------

# coerce a FLASH HDF5 string (read as String, FixedString, or a byte-tuple compound) to a String
function _flash_str(x)
    x isa AbstractString && return String(strip(x))
    if hasproperty(x, :data)                       # HDF5.jl may return a fixed string as a byte tuple
        b = UInt8[v for v in values(getproperty(x, :data))]
        return String(strip(String(b[b .!= 0x00])))
    end
    return String(strip(String(x)))
end

# read a FLASH "name/value" compound parameter dataset into a Dict (names trimmed of padding)
function _flash_params(f, dname::String)
    d = Dict{String,Any}()
    haskey(f, dname) || return d
    for e in read(f[dname]); d[_flash_str(e.name)] = e.value; end
    return d
end

# The variables of a file: Mera's symbol, FLASH's name and the dataset. FLASH pads names to four
# characters, also those of the datasets: `h2` is stored as `"h2  "`.
function _flash_variables(f)
    datasets = Dict(rstrip(k) => k for k in keys(f))
    return [(sym=get(_FLASH_VARMAP, name, Symbol(name)), name=name, dataset=datasets[name])
            for name in (_flash_str(s) for s in vec(read(f["unknown names"])))]
end

# The grid of a snapshot, and where every block sits on it.
struct _FlashGrid
    nb::NTuple{3,Int}           # cells of a block per axis
    n::NTuple{3,Int}            # cells of the root grid per axis
    corner::NTuple{3,Float64}   # lower corner of the domain in the run's own coordinates
    base::Int                   # Mera level of the root cells
    boxlen::Float64             # side of Mera's box
    level::Vector{Int}          # per block: Mera level of its cells,
    before::Matrix{Int}         # (3, blocks): cells of that level in front of it,
    leaf::BitVector             # and whether it is a leaf
end

# The edges of the blocks give the size of a root cell. (The parameters nblockx, … would too, but only
# with AMR: a run on a uniform grid ignores them, they are 1 there.)
function _flash_grid(f)
    isc = _flash_params(f, "integer scalars"); ip = _flash_params(f, "integer runtime parameters")
    rp  = _flash_params(f, "real runtime parameters")
    haskey(isc, "nxb") || error("FLASH reader: this file has no list \"integer scalars\" with the block " *
                                "size (nxb), as FLASH 3 and later write it.")
    Int(get(ip, "outputsplitnum", 1)) > 1 && error("FLASH reader: this run splits every output into " *
        "$(ip["outputsplitnum"]) files (outputSplitNum), which Mera does not put together.")
    refine = Int.(vec(read(f["refine level"]))); bbox = Float64.(read(f["bounding box"]))   # (lo/hi, axis, block)

    nb = (Int(isc["nxb"]), Int(isc["nyb"]), Int(isc["nzb"]))
    stored = size(f[first(_flash_variables(f)).dataset])[1:3]
    stored == nb || error("FLASH reader: the blocks of this file hold $(join(stored, "×")) values, not one for " *
        "each of their $(join(nb, "×")) cells. It was written with guard cells or with values at the cell corners.")

    lo = (Float64(rp["xmin"]), Float64(rp["ymin"]), Float64(rp["zmin"]))
    side = (Float64(rp["xmax"]), Float64(rp["ymax"]), Float64(rp["zmax"])) .- lo
    m = argmin(refine)
    n = ntuple(d -> round(Int, side[d] * nb[d] / ((bbox[2, d, m] - bbox[1, d, m]) * 2.0^(refine[m] - 1))), 3)
    dx = _cubic_cell("FLASH", side ./ n)
    base, boxlen = _enclosing_cube(n, dx)

    level = base .+ refine .- 1
    before = [nb[d] * round(Int, (bbox[1, d, m] - lo[d]) / (nb[d] * boxlen / 2.0^level[m])) for d in 1:3, m in eachindex(level)]
    return _FlashGrid(nb, n, lo, base, boxlen, level, before, Int.(vec(read(f["node type"]))) .== 1)
end

_flash_iscosmological(f) = get(_flash_params(f, "logical runtime parameters"), "usecosmology", 0) != 0

# Cosmological runs compute in comoving coordinates x = r/a with v = dx/dt, the density a³ρ, the pressure
# a·p and the temperature T/a² (r, ρ, p, T proper). Returns the scale factor, 1 without cosmology.
function _flash_scalefactor(f)
    _flash_iscosmological(f) || return 1.0
    rsc = _flash_params(f, "real scalars")
    haskey(rsc, "scalefactor") && return Float64(rsc["scalefactor"])
    return 1 / (1 + Float64(get(rsc, "redshift", 0.0)))
end

# What a stored variable is multiplied with. Mera's field B has the energy density B²/2 in code units, as
# FLASH has it for UnitSystem = "none", its default. With "CGS" and "SI" the file holds Gauss and Tesla.
function _flash_factor(name::AbstractString, unitsystem::AbstractString, a::Real)
    name == "temp" && return a^2
    name in ("magx", "magy", "magz") || return 1.0
    return unitsystem == "cgs" ? 1 / sqrt(4pi) : unitsystem == "si" ? 1 / sqrt(4pi * 1e-7) : 1.0
end

# some versions store the value with its quotes
_flash_unitsystem(sp) = lowercase(strip(_flash_str(get(sp, "unitsystem", "none")), ['\'', '"', ' ']))

"""
    getinfo_flash(output::Int, path::String; unit_length=1.0, unit_density=1.0,
                  unit_velocity=1.0, verbose=true) -> InfoType

Read FLASH HDF5 snapshot metadata for `output` in `path` (a directory holding the
`…hdf5_plt_cnt_NNNN` / `…hdf5_chk_NNNN` file, or the file itself) into a Mera `InfoType`
(`simcode = "FLASH"`). The PARAMESH refinement range maps to `levelmin`/`levelmax`. Feed the
result to [`gethydro`](@ref).

FLASH counts plot files, checkpoints and forced outputs each on their own. In a folder the number
means a plot file, or a checkpoint where there are no plot files; give the path of a file to read
any other.

**Units.** FLASH usually writes **CGS**, so the defaults (`unit_* = 1`) treat code units as CGS
and `:kpc`/`:Msol`/… conversions are already physical. Override `unit_length`/`unit_density`/
`unit_velocity` for a run in scaled units (same convention as [`getinfo_athena`](@ref)). The comoving
quantities of a cosmological run are converted to proper ones with its scale factor.
"""
function getinfo_flash(output::Int, path::String; unit_length::Real=1.0, unit_density::Real=1.0,
                       unit_velocity::Real=1.0, verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = _flash_file(output, path)
    info = InfoType(); info.descriptor = _external_descriptor()
    _flash_mu = nothing            # set from the file below, used after the block closes
    h5open(fn, "r") do f
        rp = _flash_params(f, "real runtime parameters")
        ip = _flash_params(f, "integer runtime parameters")
        isc = _flash_params(f, "integer scalars")
        rsc = _flash_params(f, "real scalars")
        sp  = _flash_params(f, "string runtime parameters")
        # Mean molecular weight. FLASH records it as a runtime parameter, so it does not have to be
        # guessed or measured: `eos_singlespeciesa` is the average atomic mass for a gamma-law run
        # without species. yt reads the same parameter. Without it Mera would fall back to the
        # RAMSES value of 1.32 and every temperature would be wrong by that ratio.
        _flash_mu = let v = get(rp, "eos_singlespeciesa", nothing)
            (v !== nothing && isfinite(Float64(v)) && Float64(v) > 0) ? Float64(v) : nothing
        end

        geom = lowercase(_flash_str(get(sp, "geometry", "cartesian")))
        geom == "cartesian" || error("FLASH reader (v1): cartesian geometry only; got $geom.")
        ndim = Int(get(isc, "dimensionality", 3))
        ndim == 3 || error("FLASH reader (v1): 3-D only; got dimensionality $ndim.")

        grid = _flash_grid(f)
        lmin = Int(get(ip, "lrefine_min", 1)); lmax = Int(get(ip, "lrefine_max", 1))
        a = _flash_scalefactor(f)
        info.output = output; info.path = abspath(path); info.simcode = "FLASH"
        info.Narraysize = 0; info.ndim = 3
        info.levelmin = grid.base + lmin - 1; info.levelmax = grid.base + lmax - 1
        info.boxlen = grid.boxlen
        info.time = Float64(get(rsc, "time", 0.0)); info.gamma = Float64(get(rp, "gamma", 5/3))
        info.aexp = a; info.H0 = 1.0; info.omega_m = 1.0; info.omega_l = 0.0
        info.omega_k = 0.0; info.omega_b = 0.0
        if _flash_iscosmological(f)
            info.H0 = Float64(get(rp, "hubbleconstant", 0.0)) * createconstants().Mpc / 1e5   # 1/s → km/s/Mpc
            info.omega_m = Float64(get(rp, "omegamatter", 1.0))
            info.omega_l = Float64(get(rp, "cosmologicalconstant", 0.0))
            info.omega_b = Float64(get(rp, "omegabaryon", 0.0))
            info.omega_k = 1 - info.omega_m - info.omega_l
        end
        info.unit_l = Float64(unit_length) * a; info.unit_d = Float64(unit_density) / a^3
        info.unit_v = Float64(unit_velocity) * a; info.unit_t = info.unit_l / info.unit_v
        info.unit_m = info.unit_d * info.unit_l^3
        info.hydro = true; info.gravity = false; info.particles = false
        info.rt = false; info.clumps = false; info.sinks = false
        info.variable_list = [v.sym for v in _flash_variables(f)]
        info.nvarh = length(info.variable_list)
        info.gravity_variable_list = Symbol[]; info.particles_variable_list = Symbol[]
        info.rt_variable_list = Symbol[]; info.clumps_variable_list = Symbol[]; info.sinks_variable_list = Symbol[]
        info.ncpu = length(grid.level)
        info.mtime = Dates.unix2datetime(round(Int, mtime(fn))); info.ctime = info.mtime
        if verbose
            printtime("", verbose)
            println("Code: ", info.simcode)
            println("output: ", output, "  time: ", round(info.time, sigdigits=5), " [code units]",
                    a == 1 ? "" : "  redshift: $(round(redshift(info), sigdigits=4))")
            println("root grid: ", join(grid.n, "×"), " (level ", grid.base, "), FLASH lrefine ", lmin, ":",
                    lmax, " ⇒ levels ", info.levelmin, ":", info.levelmax, ", boxlen = ", info.boxlen)
            _domain_notice(grid.n, grid.base, grid.corner)
            println("blocks: ", info.ncpu, " (", join(grid.nb, "×"), " cells each)   variables: (",
                    join(string.(info.variable_list), ", "), ")")
            isdir(path) && _several_files_notice("FLASH", output, _flash_files_of(output, path), verbose)
            println("-------------------------------------------------------")
            _flash_unitsystem(sp) == "si" && all(==(1), (unit_length, unit_density, unit_velocity)) &&
                println("[Mera]: this run uses UnitSystem = SI. Pass unit_length=100, unit_density=1e-3 and " *
                        "unit_velocity=100 (CGS) for physical units.")
        end
    end
    createconstants!(info)
    # Apply the run's own mean molecular weight, so getvar(:T) matches the simulation rather than
    # the RAMSES default. An explicit setcomposition! afterwards still overrides it.
    if _flash_mu === nothing
        createscales!(info)
    else
        setcomposition!(info; mu=_flash_mu)
        verbose && println("[Mera]: FLASH eos_singlespeciesa = $(round(_flash_mu, digits=4)) " *
                           "used as the mean molecular weight.")
    end
    _fill_undefined!(info)
    return info
end

# --- the cells ------------------------------------------------------------------------------

# The leaf blocks with a cell centre in the window (all of them for the full box).
function _flash_select_blocks(grid::_FlashGrid, ranges)
    function inside(m, d)
        size = 2.0^-grid.level[m]                                       # of a cell, as a fraction of the box
        return (grid.before[d, m] + grid.nb[d] - 0.5) * size >= ranges[2d-1] &&
               (grid.before[d, m] + 0.5) * size <= ranges[2d]
    end
    return [m for m in findall(grid.leaf) if inside(m, 1) && inside(m, 2) && inside(m, 3)]
end

# How to read these blocks: ranges of block numbers read in one go, each with the wanted blocks in it. A
# range goes across gaps of a few blocks, because one long read is faster than many short ones.
function _block_reads(blocks::Vector{Int}; gap::Int=8)
    reads = Tuple{UnitRange{Int},Vector{Int}}[]
    for m in blocks
        if isempty(reads) || m - last(reads[end][1]) > gap + 1
            push!(reads, (m:m, [m]))
        else
            range, wanted = reads[end]
            reads[end] = (first(range):m, push!(wanted, m))
        end
    end
    return reads
end

# --- type-stable cell fills (function barriers; HDF5 reads are otherwise boxed as `Any`) -----

function _flash_fill_idx!(lvl, cx, cy, cz, grid::_FlashGrid, blocks)
    k = 0
    @inbounds for m in blocks, c in 1:grid.nb[3], b in 1:grid.nb[2], a in 1:grid.nb[1]
        k += 1
        lvl[k] = grid.level[m]
        cx[k] = grid.before[1, m] + a; cy[k] = grid.before[2, m] + b; cz[k] = grid.before[3, m] + c
    end
    return nothing
end

# Copy the wanted blocks out of `slab`, which holds the blocks from number `start` on.
function _flash_fill_col!(col::Vector{Float64}, k::Int, slab::AbstractArray{<:Real,4}, start::Int, blocks, factor::Float64)
    @inbounds for m in blocks, v in view(slab, :, :, :, m - start + 1)
        k += 1
        col[k] = v * factor
    end
    return k
end

"""
    gethydro_flash(info::InfoType; xrange, yrange, zrange, center, range_unit, verbose=true) -> HydroDataType

Read a FLASH HDF5 snapshot described by `info` (from [`getinfo_flash`](@ref)) into a
`HydroDataType` with columns `(:level, :cx, :cy, :cz, <vars…>)` in Mera's AMR convention. Only
**leaf** blocks (`node type == 1`) are loaded. The magnetic field is stored as in the other codes,
with the energy density B²/2 in code units, whatever `UnitSystem` the run used. `xrange`/`yrange`/
`zrange` (+ `center`, `range_unit`) select a spatial window at load time, reading only the
intersecting leaf blocks, exactly as for the RAMSES [`gethydro`](@ref).
"""
function gethydro_flash(info::InfoType;
                        xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                        center=[0., 0., 0.], range_unit::Symbol=:standard, verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = _flash_file(round(Int, info.output), info.path)
    data = nothing; ncell = 0; vsyms = info.variable_list; ranges = [0., 1., 0., 1., 0., 1.]
    h5open(fn, "r") do f
        grid = _flash_grid(f); a = _flash_scalefactor(f)
        unitsystem = _flash_unitsystem(_flash_params(f, "string runtime parameters"))
        ranges, fullbox = _external_ranges(info, xrange, yrange, zrange, center, range_unit)
        blocks = fullbox ? findall(grid.leaf) : _flash_select_blocks(grid, ranges)
        ncell = length(blocks) * prod(grid.nb)

        lvl = Vector{Int32}(undef, ncell); cx = similar(lvl); cy = similar(lvl); cz = similar(lvl)
        _flash_fill_idx!(lvl, cx, cy, cz, grid, blocks)
        cols = Any[lvl, cx, cy, cz]
        reads = _block_reads(blocks)
        for v in _flash_variables(f)
            col = Vector{Float64}(undef, ncell); done = 0
            factor = _flash_factor(v.name, unitsystem, a)
            for (range, wanted) in reads
                done = _flash_fill_col!(col, done, f[v.dataset][:, :, :, range], first(range), wanted, factor)
            end
            push!(cols, col)
        end
        if !fullbox
            keep = _external_keep(ranges, lvl, cx, cy, cz)
            verbose && println("[Mera]: load-time range selection → ", count(keep), "/", ncell,
                               " leaf cells in ", length(blocks), "/", count(grid.leaf), " leaf blocks")
            all(keep) || (cols = _select_cols(cols, keep))
        end
        ncell = length(cols[1])
        data = sorted_table(cols...; names=[:level, :cx, :cy, :cz, vsyms...], pkey=[:level, :cx, :cy, :cz])
    end
    h = HydroDataType()
    h.data = data; h.info = info; h.lmin = info.levelmin; h.lmax = info.levelmax; h.boxlen = info.boxlen
    h.ranges = ranges; h.selected_hydrovars = collect(1:length(vsyms))
    h.used_descriptors = Dict{Any,Any}(); h.smallr = 0.; h.smallc = 0.; h.scale = info.scale
    verbose && println("[Mera]: FLASH hydro $(ncell) cells, vars ", join(string.(vsyms), ", "))

    return h
end
