# ====================================================================================
# Chombo / PLUTO-AMR reader (HDF5)
#
# Reads the box-structured AMR format of Chombo (PLUTO-AMR, ORION2, …) into Mera's AMR
# HydroDataType: the LEAF cells of all levels with the columns (:level, :cx, :cy, :cz, <vars…>) in
# the RAMSES cell convention, so the analysis layer (getvar, projection, …) runs unchanged.
#
# A file holds one group `level_N` per level: the domain on that level as an index box, the cell
# size, the boxes, and the cell values of box after box. AMReX has the same layout, so the leaf
# rule and the window of its reader (reader_amrex.jl) serve here too: a cell is a leaf when no box
# of the next finer level covers it.
#
# Level 0 gets the smallest cube of 2^L cells per side that holds its domain (`_enclosing_cube`)
# and is Mera's level L; a finer level adds log2 of its refinement ratio. Positions are measured
# from the lower corner of the domain.
# ====================================================================================

# component name → (Mera's symbol, what is stored): the quantity itself (:direct), the momentum
# density (:mom, divided by the density) or the total energy density (:energy, turned into pressure).
# A component that is not listed keeps its own name.
const _CHOMBO_MAP = Dict(
    "rho"=>(:rho,:direct), "density"=>(:rho,:direct),
    "vx1"=>(:vx,:direct), "vx2"=>(:vy,:direct), "vx3"=>(:vz,:direct),
    "X-momentum"=>(:vx,:mom), "Y-momentum"=>(:vy,:mom), "Z-momentum"=>(:vz,:mom),
    "prs"=>(:p,:direct), "energy-density"=>(:p,:energy),
    "bx1"=>(:bx,:direct), "bx2"=>(:by,:direct), "bx3"=>(:bz,:direct),  # older versions of PLUTO
    "Bx1"=>(:bx,:direct), "Bx2"=>(:by,:direct), "Bx3"=>(:bz,:direct),  # newer ones
    # ORION2 MHD: B in units where the magnetic energy density is B²/2 (Gauss = √(4π)·B), as
    # in RAMSES; checked on the TurbBoxLowRes sample, whose isothermal gas has a constant
    # thermal energy per mass only once B²/2 is taken off the total energy (test 52)
    "X-magnfield"=>(:bx,:direct), "Y-magnfield"=>(:by,:direct), "Z-magnfield"=>(:bz,:direct),
    "gravitational-potential"=>(:gpot,:direct),       # self-gravity potential → :gpot (code-blind)
)

# The snapshot files of a folder. The codes write plot files (`data.NNNN…`) and checkpoint files
# (`chk.NNNN…`), which count on their own: output 5 of the one is not output 5 of the other. The
# checkpoint files are used only when there is nothing else.
function _chombo_files(path::String)
    files = sort(filter(f -> endswith(lowercase(f), ".hdf5"), readdir(path)))
    plots = filter(f -> !startswith(lowercase(f), "chk"), files)
    return isempty(plots) ? files : plots
end

# The output number in a file name: `data.0005.3d.hdf5`, `data.0004.hdf5`, `plt000123.3d.hdf5`.
function _chombo_number(file::AbstractString)
    m = match(r"(\d+)(?:\.[123]d)?\.hdf5$"i, file)
    return m === nothing ? nothing : parse(Int, m.captures[1])
end

# The file of one output: a file given by its path, or the one with that number in a folder.
function _chombo_file(output::Int, path::String)
    isdir(path) || return path
    return joinpath(path, first(_files_of_output("Chombo", output, path, _chombo_files(path), _chombo_number)))
end

# The output numbers in a folder of Chombo files.
function _chombo_output_numbers(path::String)
    isdir(path) || return Int[]
    return sort(unique(Int[n for n in map(_chombo_number, _chombo_files(path)) if n !== nothing]))
end

_chombo_components(f) = [String(read(attributes(f)["component_$i"]))
                         for i in 0:Int(read(attributes(f)["num_components"]))-1]

# The columns a file gives: Mera's symbol, the component behind it (1-based) and what that holds.
function _chombo_columns(f)
    columns = @NamedTuple{sym::Symbol, comp::Int, kind::Symbol}[]
    for (i, name) in enumerate(_chombo_components(f))
        sym, kind = get(_CHOMBO_MAP, name, (_amrex_sanitize(name), :direct))
        any(c -> c.sym === sym, columns) || push!(columns, (sym=sym, comp=i, kind=kind))
    end
    return columns
end

# One level: its place in Mera's levels, the domain and the boxes as index boxes, and the values.
# `offsets[b]` values stand before the first one of box `b`; a box holds its `ncomp` components one
# after the other, i fastest, with `ghost` extra cells on either side.
struct _ChomboLevel
    mera_level::Int
    domain::AMReXBox
    boxes::Vector{AMReXBox}
    offsets::Vector{Int}
    ghost::NTuple{3,Int}
    ncomp::Int
    data::HDF5.Dataset
end

# A box of the file. A 2-D file has no k bounds; Mera is three-dimensional throughout, so say that
# instead of failing on a missing field.
function _chombo_box(b, fn::AbstractString)
    hasproperty(b, :lo_k) || error("[Mera]: $(basename(fn)) is a 2-D Chombo file (its boxes carry " *
        "only i and j bounds). Mera analyses three-dimensional data, so it cannot read it. " *
        "The yt KelvinHelmholtz sample is 2-D; IsothermalSphere is 3-D.")
    return AMReXBox((Int(b.lo_i), Int(b.lo_j), Int(b.lo_k)), (Int(b.hi_i), Int(b.hi_j), Int(b.hi_k)))
end

# PLUTO-AMR notes the geometry and the stretching of its grid on every level (older versions do
# not). Mera's cells are cubes, so anything but a plain Cartesian grid stops here.
function _chombo_check_grid(a, fn::AbstractString)
    value(name, default) = haskey(a, name) ? first(read(a[name])) : default
    geometry = value("geometry", 1)
    names = ("Cartesian", "cylindrical", "polar", "spherical")
    geometry == 1 || error("[Mera]: $(basename(fn)) has a $(get(names, Int(geometry), "non-Cartesian")) " *
                           "grid; Mera reads Cartesian grids only.")
    (value("logr", 0) == 0 && value("g_x2stretch", 1) == 1 && value("g_x3stretch", 1) == 1) ||
        error("[Mera]: the cells of $(basename(fn)) are stretched along an axis; Mera needs cells " *
              "that are cubes.")
    return nothing
end

# All levels of a file, coarsest first, and the side of Mera's box. The refinement ratio is read off
# the cell sizes and need not be the same for all levels.
function _chombo_levels(f, fn::AbstractString)
    levels = _ChomboLevel[]
    ncomp = length(_chombo_components(f))
    level = 0; boxlen = 0.0; coarser = 0.0
    for L in 0:Int(read(attributes(f)["num_levels"]))-1
        g = f["level_$L"]; a = attributes(g)
        domain = _chombo_box(read(a["prob_domain"]), fn)
        dx = Float64(read(a["dx"]))
        if L == 0
            _chombo_check_grid(a, fn)
            level, boxlen = _enclosing_cube(_boxdims(domain), dx)
        else
            finer = round(Int, log2(coarser / dx))
            isapprox(coarser, 2.0^finer * dx; rtol=1e-3) && finer >= 1 || error("Chombo reader: " *
                "level $L of $(basename(fn)) refines by $(coarser / dx); Mera needs a power of two.")
            level += finer
        end
        coarser = dx
        boxes = [_chombo_box(b, fn) for b in g["boxes"][]]
        offsets = Int.(g["data:offsets=0"][])
        ghost = (0, 0, 0)
        if haskey(g, "data_attributes") && haskey(attributes(g["data_attributes"]), "outputGhost")
            ghost = Tuple(Int.(values(read(attributes(g["data_attributes"])["outputGhost"]))))
        end
        data = g["data:datatype=0"]
        stored = sum(b -> prod(_boxdims(b) .+ 2 .* ghost), boxes; init=0) * ncomp
        length(data) == stored || error("Chombo reader: level $L of $(basename(fn)) holds " *
            "$(length(data)) values; its boxes need $stored.")
        push!(levels, _ChomboLevel(level, domain, boxes, offsets, ghost, ncomp, data))
    end
    return levels, boxlen
end

"""
    getinfo_chombo(output, path; gamma=nothing, verbose=true)

Read the metadata of a Chombo HDF5 output: component names, level count and grid layout,
returned as an `InfoType`.

`path` is the folder of the run or one file. In a folder the plot files (`data.0005.3d.hdf5`) are
used, by the number in their name; checkpoint files (`chk.…`) count on their own and are used only
when there is nothing else.

The adiabatic index, which ORION2 files need to turn their energy density into pressure, is not
in the file: Mera takes the `gamma` keyword, else a `gamma` entry in `pluto.ini` or `orion2.ini`
beside the output, else a number assigned in the problem's `init.c`/`init.cpp`, else 5/3.

The Chombo-specific entry point behind [`getinfo`](@ref), which dispatches here when it
detects a Chombo file. Prefer `getinfo`, which keeps your script code-agnostic.
"""
function getinfo_chombo(output::Int, path::String; gamma=nothing, verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = _chombo_file(output, path)
    h5open(fn, "r") do f
        levels, boxlen = _chombo_levels(f, fn)
        columns = _chombo_columns(f)

        info = InfoType(); info.descriptor = _external_descriptor()
        info.output = output; info.path = abspath(path); info.simcode = "CHOMBO"
        info.Narraysize = 0; info.ndim = 3
        info.levelmin = first(levels).mera_level; info.levelmax = last(levels).mera_level
        info.boxlen = boxlen                         # code length = cm
        info.time = Float64(read(attributes(f)["time"])); info.gamma = _pluto_gamma(path, gamma, verbose)
        info.aexp = 1.0; info.H0 = 1.0; info.omega_m = 1.0; info.omega_l = 0.0; info.omega_k = 0.0; info.omega_b = 0.0
        info.unit_l = 1.0; info.unit_d = 1.0; info.unit_t = 1.0; info.unit_v = 1.0; info.unit_m = 1.0
        info.hydro = true; info.gravity = false; info.particles = false
        info.rt = false; info.clumps = false; info.sinks = false
        info.variable_list = [c.sym for c in columns]; info.nvarh = length(columns)
        info.gravity_variable_list = Symbol[]; info.particles_variable_list = Symbol[]
        info.rt_variable_list = Symbol[]; info.clumps_variable_list = Symbol[]; info.sinks_variable_list = Symbol[]
        info.ncpu = 1
        info.mtime = Dates.unix2datetime(round(Int, mtime(fn))); info.ctime = info.mtime
        createconstants!(info); createscales!(info)
        _fill_undefined!(info)
        if verbose
            a = attributes(f["level_0"])
            corner = [haskey(a, "domBeg$d") ? Float64(read(a["domBeg$d"])) : 0.0 for d in 1:3]
            println("Code: CHOMBO  (PLUTO-AMR / Orion format)")
            println("output: ", output, "  time: ", round(info.time, sigdigits=5), " [code units]")
            println("AMR levels ", info.levelmin, "–", info.levelmax, "  boxlen = ", info.boxlen)
            _domain_notice(_boxdims(first(levels).domain), info.levelmin, corner)
            println("components: (", join(_chombo_components(f), ", "), ")")
            println("variables: (", join(string.(info.variable_list), ", "), ")")
            println("-------------------------------------------------------")
        end
        return info
    end
end

"""
    gethydro_chombo(info; xrange, yrange, zrange, center, range_unit=:standard, verbose=true)

Read cell data from a Chombo HDF5 output into a `HydroDataType`, optionally restricted to a
spatial range: only the boxes that meet the range are read.

Momentum densities are turned into velocities and a total energy density into the gas pressure
(ORION2); a component Mera does not know keeps its own name.

The Chombo-specific entry point behind [`gethydro`](@ref), which dispatches here for Chombo
data. Prefer `gethydro`, which keeps your script code-agnostic.
"""
function gethydro_chombo(info::InfoType;
                         xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                         center=[0., 0., 0.], range_unit::Symbol=:standard, verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = _chombo_file(round(Int, info.output), info.path)
    ranges, fullbox = _external_ranges(info, xrange, yrange, zrange, center, range_unit)
    h5open(fn, "r") do f
        levels, _ = _chombo_levels(f, fn)
        columns = _chombo_columns(f)

        # the boxes with leaf cells in the window, and which of their cells these are
        chunks = Tuple{Int,Int,BitArray{3}}[]
        for (l, lv) in enumerate(levels), (b, box) in enumerate(lv.boxes)
            fullbox || _amrex_box_in_window(box, lv.domain, lv.mera_level, ranges) || continue
            leaf = trues(_boxdims(box))
            if l < length(levels)
                ratio = 2^(levels[l+1].mera_level - lv.mera_level)
                leaf .= .!_amrex_covered_mask(box, levels[l+1].boxes, ratio)
            end
            fullbox || _amrex_apply_range!(leaf, box, lv.domain, lv.mera_level, ranges)
            any(leaf) && push!(chunks, (l, b, leaf))
        end
        ncell = sum(c -> count(c[3]), chunks; init=0)
        fullbox || !verbose || println("[Mera]: load-time range selection → ", ncell,
                                       " leaf cells in ", length(chunks), "/",
                                       sum(lv -> length(lv.boxes), levels), " boxes")

        index = [Vector{Int32}(undef, ncell) for _ in 1:4]       # level, cx, cy, cz
        cols = Dict(c.sym => Vector{Float64}(undef, ncell) for c in columns)
        done = 0
        for (l, b, leaf) in chunks
            done = _chombo_fill_box!(index, cols, done, levels[l], b, leaf, columns)
        end
        _chombo_primitives!(cols, columns, info.gamma, fn)

        data = sorted_table(index..., (cols[c.sym] for c in columns)...;
                            names=[:level, :cx, :cy, :cz, (c.sym for c in columns)...],
                            pkey=[:level, :cx, :cy, :cz])
        h = HydroDataType(); h.data = data; h.info = info
        h.lmin = info.levelmin; h.lmax = info.levelmax; h.boxlen = info.boxlen
        h.ranges = ranges
        h.selected_hydrovars = collect(1:length(columns))
        h.used_descriptors = Dict{Any,Any}(); h.smallr = 0.; h.smallc = 0.; h.scale = info.scale
        verbose && println("[Mera]: CHOMBO AMR → ", ncell, " leaf cells, levels ",
                           info.levelmin, "–", info.levelmax, ", vars ", join(string.(info.variable_list), ", "))
        return h
    end
end

# Read box `b` of a level and put its `leaf` cells behind the first `done` rows of the columns.
# Returns the number of rows that are filled now.
function _chombo_fill_box!(index, cols, done::Int, lv::_ChomboLevel, b::Int, leaf::BitArray{3}, columns)
    box = lv.boxes[b]
    stored = _boxdims(box) .+ 2 .* lv.ghost
    from = lv.offsets[b]
    values = Float64.(lv.data[from+1 : from+prod(stored)*lv.ncomp])::Vector{Float64}
    grid = reshape(values, stored..., lv.ncomp)

    cells = findall(leaf)
    rows = done+1 : done+length(cells)
    index[1][rows] .= lv.mera_level
    for d in 1:3
        index[d+1][rows] .= (box.lo[d] - lv.domain.lo[d]) .+ getindex.(cells, d)
    end
    inner = CartesianIndex(lv.ghost)
    for c in columns
        cols[c.sym][rows] .= view(grid, :, :, :, c.comp)[cells .+ inner]
    end
    return last(rows)
end

# Velocities from momentum densities, and the gas pressure from the total energy density E:
# p = (γ-1)(E - ½ρv² - ½B²). ORION2's total energy holds no gravitational term.
function _chombo_primitives!(cols, columns, gamma::Real, fn::AbstractString)
    kind = Dict(c.sym => c.kind for c in columns)
    all(==(:direct), values(kind)) && return nothing
    haskey(cols, :rho) || error("Chombo reader: $(basename(fn)) stores momentum or energy densities " *
                                "but no density to turn them into velocities and a pressure.")
    rho = cols[:rho]
    for s in (:vx, :vy, :vz)
        get(kind, s, :direct) === :mom && (cols[s] ./= rho)
    end
    if get(kind, :p, :direct) === :energy
        square(names) = sum(cols[s] .^ 2 for s in names if haskey(cols, s); init=zeros(length(rho)))
        cols[:p] .= (gamma - 1) .* (cols[:p] .- 0.5 .* rho .* square((:vx, :vy, :vz)) .-
                                    0.5 .* square((:bx, :by, :bz)))
    end
    return nothing
end
