# ====================================================================================
# exportdata: hand a Mera result to other tools
#
#   exportdata(result, "fig3.h5")          the format follows from the extension
#
# A result is reduced to named arrays plus their description (an _ExportSet), and every format
# writes that same set. Each file gets a sidecar <file>.meta.json (see sidecar.jl).
# ====================================================================================

# A result as named arrays plus what describes them.
struct _ExportSet
    kind::String
    arrays::OrderedDict{String,AbstractArray}
    units::OrderedDict{String,String}
    attrs::OrderedDict{String,Any}
    coords::Vector{String}                          # arrays kept by any `vars` selection
    grid::Union{Nothing,Tuple{Vector{Float64},Vector{Float64}}}   # pixel centres of a map
    grid_unit::String
    info::Any                                       # an InfoType, or nothing
end

const _EXPORT_EXTENSIONS = Dict(
    ".jld2" => :jld2, ".h5" => :hdf5, ".hdf5" => :hdf5, ".csv" => :csv, ".npy" => :npy,
    ".npz" => :npz, ".json" => :json, ".fits" => :fits, ".fit" => :fits, ".fts" => :fits)
const _EXPORT_FORMATS = (:jld2, :hdf5, :csv, :npy, :npz, :json, :fits)

# JSON is for small results; a big map belongs in .h5 or .npz.
const _JSON_MAX_VALUES = 1_000_000

# Text and FITS files are compressed as a whole, by gzip, and carry it in their name.
const _GZIP_FORMATS = (:csv, :json, :fits)
_isgz(file) = endswith(lowercase(file), ".gz")

# The file to write and whether to compress it. A name ending in .gz asks for it by itself.
function _export_compression(file::AbstractString, fmt::Symbol, compress::Bool)
    gz = _isgz(file)
    gz && !(fmt in _GZIP_FORMATS) && throw(ArgumentError(
        "\"$(basename(file))\": a $fmt file is compressed inside, not as .gz. Use the name without .gz and compress=true"))
    fmt === :npy && compress && throw(ArgumentError(
        "a .npy file cannot be compressed; write a .npz with compress=true, which numpy reads as well"))
    (compress && !gz && fmt in _GZIP_FORMATS) && return file * ".gz", true
    return String(file), compress || gz
end

function _export_format(file::AbstractString, format::Symbol)
    _isgz(file) && (file = file[1:prevind(file, end, 3)])
    if format !== :auto
        format in _EXPORT_FORMATS ||
            throw(ArgumentError("format must be :auto or one of $(join(_EXPORT_FORMATS, ", ")) (got :$format)"))
        return format
    end
    ext = lowercase(splitext(file)[2])
    haskey(_EXPORT_EXTENSIONS, ext) ||
        throw(ArgumentError("cannot tell the format from \"$(basename(file))\". Use one of the " *
                            "extensions $(join(sort(collect(keys(_EXPORT_EXTENSIONS))), " ")) or pass `format`."))
    return _EXPORT_EXTENSIONS[ext]
end

# ---- turning results into an export set ---------------------------------------------

function _exportset(m::DataMapsType; length_unit::Symbol=:standard)
    names = collect(keys(m.maps))
    isempty(names) && throw(ArgumentError("the projection holds no maps"))
    f, length_unit = getunit(m.info, :length, length_unit; uname=true)
    arrays = OrderedDict{String,AbstractArray}(string(k) => m.maps[k] for k in names)
    units = OrderedDict{String,String}(string(k) => string(m.maps_unit[k])
                                       for k in names if haskey(m.maps_unit, k))
    nx, ny = size(m.maps[first(names)])
    e = m.extent .* f
    xc = [e[1] + (i - 0.5) * (e[2] - e[1]) / nx for i in 1:nx]
    yc = [e[3] + (j - 0.5) * (e[4] - e[3]) / ny for j in 1:ny]
    attrs = OrderedDict{String,Any}(
        "type"           => string(nameof(typeof(m))),
        "extent"         => e,
        "cextent"        => m.cextent .* f,
        "pixsize"        => m.pixsize * f,
        "length_unit"    => string(length_unit),
        "ranges"         => m.ranges,
        "boxlen"         => m.boxlen,
        "lmin"           => m.lmin,
        "lmax"           => m.lmax,
        "lmax_projected" => m.lmax_projected,
        "effres"         => m.effres,
        "modes"          => OrderedDict(string(k) => v for (k, v) in m.maps_mode),
        "center"         => m.center,
        "los"            => m.los,
        "up"             => m.up,
        "cam_right"      => m.cam_right)
    hasproperty(m, :maps_weight) &&
        (attrs["weights"] = OrderedDict(string(k) => v for (k, v) in m.maps_weight))
    hasproperty(m, :ref_time) && (attrs["ref_time"] = m.ref_time)
    return _ExportSet("projection", arrays, units, attrs, String[], (xc, yc), string(length_unit), m.info)
end

# the statistics of a profile that carry the unit of `yvar`
const _PROFILE_STATS = ("mean", "std", "sem", "min", "max", "median", "quantiles",
                        "mean_ci", "median_ci", "median_se", "mean_err", "custom")

function _exportset(nt::NamedTuple; kwargs...)
    arrays = OrderedDict{String,AbstractArray}()
    attrs = OrderedDict{String,Any}()
    _flatten_export!(arrays, attrs, nt, "")
    has(k) = haskey(nt, k)
    units = OrderedDict{String,String}()
    unit_of(k) = has(k) && getfield(nt, k) isa Symbol ? string(getfield(nt, k)) : nothing
    summed_in = unit_of(:weight_unit)
    summed_in in ("count", "unknown") && (summed_in = nothing)
    if has(:H) && has(:xedges) && has(:yedges)
        kind, coords = "phase", ["xedges", "yedges"]
        (u = unit_of(:xunit)) === nothing || (units["xedges"] = u)
        (u = unit_of(:yunit)) === nothing || (units["yedges"] = u)
        (u = unit_of(:cunit)) === nothing || haskey(arrays, "mean") && (units["mean"] = u)
        summed_in === nothing || (units["H"] = summed_in)
    elseif has(:x) && has(:edges) && has(:count)
        kind, coords = "profile", ["x", "edges"]
        if (u = unit_of(:xunit)) !== nothing
            units["x"] = u; units["edges"] = u
        end
        for k in ("sum", "cumsum")
            summed_in === nothing || !haskey(arrays, k) || (units[k] = summed_in)
        end
        if has(:unit) && get(nt, :yvar, nothing) !== nothing
            for k in keys(arrays)
                parts = split(k, '.')                        # "mean", or "fields.rho.mean" for several fields
                last(parts) in _PROFILE_STATS || continue
                # several fields have one unit for all, or one for each
                units[k] = string(nt.unit isa Symbol ? nt.unit : nt.unit[findfirst(==(Symbol(parts[2])), nt.yvar)])
            end
        end
        # the quantile levels describe the `quantiles` columns; they are not per-bin data
        for k in collect(keys(arrays))
            last(split(k, '.')) == "qlevels" && (attrs[k] = pop!(arrays, k))
        end
    elseif has(:centers) && has(:edges) && has(:pdf)
        kind, coords = "pdf", ["centers", "edges"]
        if (u = unit_of(:unit)) !== nothing
            units["centers"] = u; units["edges"] = u
        end
    else
        kind, coords = "namedtuple", String[]
    end
    info = has(:info) && nt.info isa InfoType ? nt.info : nothing
    return _ExportSet(kind, arrays, units, attrs, coords, nothing, "", info)
end

# Numbers that Julia holds with a wider element type, as `Any` or with `missing` among them: the same
# numbers in a type that files know, NaN for `missing`. `nothing` for an array of anything else.
function _plain_numbers(A::AbstractArray)
    eltype(A) <: Real && isconcretetype(eltype(A)) && return A
    all(v -> v isa Union{Real,Missing}, A) || return nothing
    isempty(A) && return similar(A, Float64)
    numbers = coalesce.(A, NaN)
    return convert(Array{mapreduce(typeof, promote_type, numbers)}, numbers)
end
_plain_numbers(x) = nothing

function _flatten_export!(arrays, attrs, nt::NamedTuple, prefix::String)
    for (k, v) in pairs(nt)
        name = prefix * string(k)
        if v isa InfoType
            continue                                   # recorded as the source, in the sidecar
        elseif (numbers = _plain_numbers(v)) !== nothing
            arrays[name] = numbers
        elseif v isa NamedTuple
            _flatten_export!(arrays, attrs, v, name * ".")
        elseif v isa Union{Real,Symbol,AbstractString,Nothing,Missing} ||
               v isa AbstractArray{<:Union{Symbol,AbstractString}}
            attrs[name] = v
        elseif v isa Tuple{Real,Vararg{Real}}
            attrs[name] = _plain_numbers(collect(v))    # a setting such as `parts`, not per-bin data
        else
            attrs[name] = string("<", nameof(typeof(v)), ">")   # e.g. a function: named, not stored
        end
    end
    return arrays
end

function _exportset(t::IndexedTables.IndexedTable; kwargs...)
    arrays = OrderedDict{String,AbstractArray}()
    attrs = OrderedDict{String,Any}()
    skipped = String[]
    for (k, v) in pairs(IndexedTables.columns(t))
        numbers = _plain_numbers(v)
        numbers === nothing ? push!(skipped, string(k)) : (arrays[string(k)] = collect(numbers))
    end
    isempty(skipped) || (attrs["skipped_columns"] = skipped)
    coords = [c for c in ("output", "time") if haskey(arrays, c)]
    return _ExportSet("table", arrays, OrderedDict{String,String}(), attrs, coords, nothing, "", nothing)
end

function _exportset(mv::MeraMovie; kwargs...)
    isempty(mv.frames) && throw(ArgumentError("the movie has no frames"))
    arrays = OrderedDict{String,AbstractArray}(
        "frames" => cat(mv.frames...; dims=3), "outputs" => mv.outputs, "times" => mv.times)
    units = OrderedDict{String,String}("frames" => string(mv.unit), "times" => string(mv.time_unit))
    attrs = OrderedDict{String,Any}("quantity" => mv.quantity, "extent" => mv.extent)
    return _ExportSet("movie", arrays, units, attrs, ["outputs", "times"], nothing, "", nothing)
end

function _exportset(A::AbstractArray; kwargs...)
    numbers = _plain_numbers(A)
    numbers === nothing && _cannot_export(A)
    return _ExportSet("array", OrderedDict{String,AbstractArray}("data" => numbers), OrderedDict{String,String}(),
                      OrderedDict{String,Any}(), String[], nothing, "", nothing)
end

_exportset(x::Real; kwargs...) =
    _ExportSet("value", OrderedDict{String,AbstractArray}("value" => [x]), OrderedDict{String,String}(),
               OrderedDict{String,Any}(), String[], nothing, "", nothing)

_exportset(::DataSetType; kwargs...) = throw(ArgumentError(
    "name the quantities to write per cell or particle, e.g. " *
    "`exportdata(gas, \"cells.h5\"; vars=[:x, :y, :z, :rho], units=[:kpc, :kpc, :kpc, :nH])`. " *
    "To keep the whole data object for Mera, use `savedata`."))

# Quantities per cell or particle, each in its unit, computed by getvar.
function _exportset_rows(data::DataSetType, vars, units)
    names = Symbol.(vars isa Union{Symbol,AbstractString} ? [vars] : collect(vars))
    allunique(names) || throw(ArgumentError("vars names a quantity twice: $(join(names, ", "))"))
    u = _export_unit_names(names, units)
    arrays = OrderedDict{String,AbstractArray}()
    for (v, unit) in zip(names, u)
        a = getvar(data, v, unit)
        a isa AbstractVector{<:Real} || throw(ArgumentError(":$v is not one number per row"))
        arrays[string(v)] = a
    end
    attrs = OrderedDict{String,Any}("type" => string(nameof(typeof(data))), "rows" => length(data.data))
    for k in (:lmin, :lmax, :boxlen, :ranges)
        hasproperty(data, k) && (attrs[string(k)] = getproperty(data, k))
    end
    return _ExportSet(data isa PartDataType ? "particles" : "cells", arrays,
                      OrderedDict{String,String}(string(v) => string(x) for (v, x) in zip(names, u)),
                      attrs, String[], nothing, "", data.info)
end

# The unit of each name, in the order of `names`. `units` is one for all, a list, or a unit by name; what is
# not given is in code units.
function _export_unit_names(names, units)
    if units isa Union{NamedTuple,AbstractDict}
        given = Dict(Symbol(k) => Symbol(v) for (k, v) in pairs(units))
        odd = setdiff(keys(given), names)
        isempty(odd) || throw(ArgumentError("units names $(join(odd, ", ")), which is not written; written are $(join(names, ", "))"))
        units = [get(given, n, :standard) for n in names]
    elseif units isa Union{Nothing,Symbol,AbstractString}
        units = fill(Symbol(something(units, :standard)), length(names))
    end
    (units isa AbstractVector || units isa Tuple) && length(units) == length(names) ||
        throw(ArgumentError("give one unit for each of $(join(names, ", "))"))
    return Symbol[_unit_name(n, Symbol(u)) for (n, u) in zip(names, units)]
end

# `units` for arrays that do not know theirs: a label, nothing is converted
function _label_units(s::_ExportSet, vars, units)
    units === nothing && return s
    named = units isa Union{NamedTuple,AbstractDict}
    named || vars !== nothing || length(s.arrays) == 1 ||
        throw(ArgumentError("say which array each unit belongs to, e.g. units=(rho=:nH, T=:K)"))
    names = named ? collect(string.(keys(units))) :
            vars === nothing ? collect(keys(s.arrays)) : string.(vars isa Union{Symbol,AbstractString} ? [vars] : collect(vars))
    given = named ? string.(collect(values(units))) : string.(units isa Union{Symbol,AbstractString} ? [units] : collect(units))
    length(given) == length(names) || throw(ArgumentError("give one unit for each of $(join(names, ", "))"))
    for (n, u) in zip(names, given)
        haskey(s.arrays, n) || throw(ArgumentError("no array named $n; this result has $(join(keys(s.arrays), ", "))"))
        get(s.units, n, u) == u || throw(ArgumentError(
            "$n is in $(s.units[n]); units does not convert it. Compute the result in the unit you want"))
        s.units[n] = u
    end
    return s
end

_exportset(x; kwargs...) = _cannot_export(x)
_cannot_export(x) = throw(ArgumentError(
    "exportdata cannot export a $(typeof(x)). It takes a projection, a profile, phase or pdf, " *
    "a timeseries table, a movie, an array, a number, a NamedTuple of arrays, or a data object with `vars`."))

# Keep only the arrays named in `vars` (and the coordinates that describe them).
function _select_export(s::_ExportSet, vars)
    vars === nothing && return s
    want = string.(vars isa Union{Symbol,AbstractString} ? [vars] : collect(vars))
    matches(n, w) = n == w || startswith(n, w * ".")
    unknown = filter(w -> !any(n -> matches(n, w), keys(s.arrays)), want)
    isempty(unknown) || throw(ArgumentError(
        "no array named $(join(unknown, ", ")); this result has $(join(keys(s.arrays), ", "))"))
    keep(n) = n in s.coords || any(w -> matches(n, w), want)
    arrays = OrderedDict{String,AbstractArray}(k => v for (k, v) in s.arrays if keep(k))
    units = OrderedDict{String,String}(k => v for (k, v) in s.units if haskey(arrays, k))
    return _ExportSet(s.kind, arrays, units, s.attrs, s.coords, s.grid, s.grid_unit, s.info)
end

# The arrays as written to a file holding named arrays: a map's pixel centres come first.
function _export_arrays(s::_ExportSet)
    s.grid === nothing && return s.arrays
    out = OrderedDict{String,AbstractArray}()
    out[haskey(s.arrays, "x") ? "pixel_x" : "x"] = s.grid[1]
    out[haskey(s.arrays, "y") ? "pixel_y" : "y"] = s.grid[2]
    return merge!(out, s.arrays)
end

function _export_units(s::_ExportSet)
    s.grid === nothing && return s.units
    out = OrderedDict{String,String}()
    xs = collect(keys(_export_arrays(s)))
    out[xs[1]] = s.grid_unit
    out[xs[2]] = s.grid_unit
    return merge!(out, s.units)
end

function _export_meta(s::_ExportSet)
    units = _export_units(s)
    return OrderedDict{String,Any}(
        "kind"       => s.kind,
        "arrays"     => OrderedDict{String,Any}(
            k => OrderedDict{String,Any}("shape" => collect(size(A)), "eltype" => string(eltype(A)),
                                         "unit" => get(units, k, nothing))
            for (k, A) in _export_arrays(s)),
        "attributes" => s.attrs)
end

const _EXPORT_LAYOUT = Dict(
    :jld2 => "one dataset per array, readable with h5py. Arrays are column-major: " *
             "h5py shows the axes reversed (a Julia nx × ny map has shape (ny, nx)). " *
             "This record is also stored in the dataset `mera_metadata`.",
    :hdf5 => "one dataset per array with a `unit` attribute. Arrays are column-major: h5py " *
             "shows the axes reversed (a Julia nx × ny map has shape (ny, nx)). " *
             "This record is also stored in the root attribute `mera_metadata`.",
    :csv  => "maps: one row per pixel, x running fastest. Tables: one row per entry; an edge " *
             "vector one longer than the table is split into `_lo` and `_hi` columns, and a " *
             "matrix with one row per entry into columns `_1`, `_2`, ...",
    :npy  => "fortran_order: in numpy a[i, j] is A[i+1, j+1] in Julia, the axes are not swapped.",
    :npz  => "one .npy per array, fortran_order: in numpy a[i, j] is A[i+1, j+1] in Julia.",
    :json => "a matrix is a list of rows: data[name][i][j] is A[i+1, j+1] in Julia. " *
             "NaN and Inf are written as null.",
    :fits => "one image HDU per array; FITS axis 1 is the first Julia index (x). Map HDUs carry " *
             "a linear WCS (CRVAL, CDELT) in the length unit. FITS names are ASCII: Greek letters are " *
             "spelled out, σ is sigma and vϕ is vphi.")

# ---- writers ------------------------------------------------------------------------

# Deflate with byte shuffling: every HDF5 reader has it, h5py without a plugin.
const _DEFLATE_LEVEL = 4
const _COMPRESSION = Dict(
    :jld2 => "deflate (level $_DEFLATE_LEVEL) with byte shuffling, inside the file",
    :hdf5 => "deflate (level $_DEFLATE_LEVEL) with byte shuffling, inside the file",
    :npz => "deflate, inside the archive", :csv => "gzip", :json => "gzip", :fits => "gzip")

function _export_jld2(file, s::_ExportSet, compress::Bool=false)
    filters = compress ? [JLD2.Shuffle(), JLD2.Deflate(; level=_DEFLATE_LEVEL)] : false
    entries = OrderedDict{String,Any}(string(k) => collect(A) for (k, A) in _export_arrays(s))
    entries["mera_metadata"] = JSON3.write(_jsonsafe(_export_meta(s)))
    return _write_jld2(file, entries; compress=filters)
end

function _export_hdf5(file, s::_ExportSet, compress::Bool=false)
    units = _export_units(s)
    _need_room(file, sum(sizeof, values(_export_arrays(s)); init=2^20))
    HDF5.h5open(file, "w") do f
        for (k, A) in _export_arrays(s)
            B = collect(A)
            eltype(B) === Bool && (B = UInt8.(B))
            if compress && !isempty(B)
                f[k, chunk=HDF5.heuristic_chunk(B), shuffle=true, deflate=_DEFLATE_LEVEL] = B
            else
                f[k] = B
            end
            haskey(units, k) && (HDF5.attributes(f[k])["unit"] = units[k])
        end
        HDF5.attributes(f)["mera_metadata"] = JSON3.write(_jsonsafe(_export_meta(s)))
    end
    return file
end

function _export_npy(file, s::_ExportSet)
    data = [k for k in keys(s.arrays) if !(k in s.coords)]
    length(data) == 1 || throw(ArgumentError(
        "a .npy file holds one array and this result has $(length(data)): $(join(data, ", ")). " *
        "Pick one with `vars`, or write them all to .npz."))
    return _write_npy(file, s.arrays[only(data)])
end

_export_npz(file, s::_ExportSet, compress::Bool=false) = _write_npz(file, _export_arrays(s); compress=compress)

# Write with `f(path)` and gzip the result to `file`, piece by piece, so size does not matter.
function _export_gzip(f, file)
    tmp = file[1:prevind(file, end, 3)]            # the name without .gz, so its extension stays
    tmp = joinpath(mktempdir(dirname(abspath(file))), basename(tmp))
    try
        f(tmp)
        open(tmp) do io
            _write_file(file) do out
                gz = GzipCompressorStream(out)
                write(gz, io)
                write(gz, TranscodingStreams.TOKEN_END)
                flush(gz)
            end
        end
    finally
        rm(dirname(tmp); recursive=true, force=true)
    end
    return file
end

function _export_json(file, s::_ExportSet)
    arrays = _export_arrays(s)
    n = sum(length, values(arrays); init=0)
    n <= _JSON_MAX_VALUES || throw(ArgumentError(
        "this result has $n values; JSON export is meant for small results (at most " *
        "$(_JSON_MAX_VALUES)). Use .h5, .npz or .csv."))
    d = OrderedDict{String,Any}(
        "format"     => "mera-json/1",
        "kind"       => s.kind,
        "layout"     => _EXPORT_LAYOUT[:json],
        "units"      => _export_units(s),
        "attributes" => s.attrs,
        "data"       => arrays)
    return _write_json(file, d)
end

# Defined by the FITSIO extension (ext/MeraFITSIOExt.jl).
function _export_fits end

_need_fitsio() = isempty(methods(_export_fits)) && throw(ArgumentError(
    "FITS export needs the FITSIO package: run `using FITSIO` (install it once with " *
    "`pkg> add FITSIO`), then call exportdata again."))

# ---- CSV ----------------------------------------------------------------------------

_csvcell(x) = string(x)
_csvname(s::AbstractString) = occursin(r"[,\"\n]", s) ? "\"" * replace(s, "\"" => "\"\"") * "\"" : s

function _csv_write(file, names::Vector{String}, cols::Vector, nrows::Int)
    _write_file(file) do io
        println(io, join(_csvname.(names), ','))
        for r in 1:nrows
            for (c, col) in enumerate(cols)
                c > 1 && print(io, ',')
                print(io, _csvcell(col(r)))
            end
            print(io, '\n')
        end
    end
    return file
end

function _export_csv(file, s::_ExportSet)
    data = OrderedDict(k => A for (k, A) in s.arrays if !(k in s.coords))
    isempty(data) && throw(ArgumentError("nothing to write: the selection holds only coordinates"))
    gridded = s.grid !== nothing || s.kind == "phase" ||
              (all(A -> ndims(A) == 2, values(data)) && s.kind in ("array", "namedtuple"))
    return gridded ? _export_csv_grid(file, s, data) : _export_csv_table(file, s)
end

# One row per pixel or bin of a 2-D result, x running fastest.
function _export_csv_grid(file, s::_ExportSet, data)
    sizes = unique(size(A) for A in values(data))
    (length(sizes) == 1 && length(only(sizes)) == 2) || throw(ArgumentError(
        "a gridded CSV needs 2-D arrays of one size; $(join(keys(data), ", ")) do not fit. " *
        "Pick some with `vars`, or use .h5 / .npz."))
    nx, ny = only(sizes)
    names = String[]
    cols = Any[]
    ij(r) = ((r - 1) % nx + 1, (r - 1) ÷ nx + 1)
    if s.grid !== nothing
        xc, yc = s.grid
        append!(names, ["x", "y"])
        push!(cols, r -> xc[ij(r)[1]], r -> yc[ij(r)[2]])
    elseif haskey(s.arrays, "xedges") && haskey(s.arrays, "yedges")
        xe, ye = s.arrays["xedges"], s.arrays["yedges"]
        (length(xe) == nx + 1 && length(ye) == ny + 1) ||
            throw(ArgumentError("the bin edges do not match the $nx × $ny grid"))
        append!(names, ["x_lo", "x_hi", "y_lo", "y_hi"])
        push!(cols, r -> xe[ij(r)[1]], r -> xe[ij(r)[1]+1], r -> ye[ij(r)[2]], r -> ye[ij(r)[2]+1])
    else
        append!(names, ["i", "j"])
        push!(cols, r -> ij(r)[1], r -> ij(r)[2])
    end
    for (k, A) in data
        push!(names, k)
        push!(cols, r -> A[ij(r)...])
    end
    return _csv_write(file, names, cols, nx * ny)
end

# One row per entry of a 1-D result (profile bins, timeseries outputs, ...).
function _export_csv_table(file, s::_ExportSet)
    lens = [length(A) for A in values(s.arrays) if ndims(A) == 1]
    isempty(lens) && throw(ArgumentError("a table CSV needs at least one 1-D array; use .h5 / .npz"))
    counts = Dict(l => count(==(l), lens) for l in lens)
    best = maximum(values(counts))
    L = maximum(l for (l, c) in counts if c == best)
    names = String[]
    cols = Any[]
    skipped = String[]
    for (k, A) in s.arrays
        if ndims(A) == 1 && length(A) == L
            push!(names, k); push!(cols, r -> A[r])
        elseif ndims(A) == 1 && length(A) == L + 1
            push!(names, k * "_lo", k * "_hi"); push!(cols, r -> A[r], r -> A[r+1])
        elseif ndims(A) == 2 && size(A, 1) == L
            for c in 1:size(A, 2)
                push!(names, "$(k)_$c"); push!(cols, r -> A[r, c])
            end
        else
            push!(skipped, k)
        end
    end
    isempty(skipped) || throw(ArgumentError(
        "$(join(skipped, ", ")) do not fit a table with $L rows. Leave them out with `vars`, " *
        "or use .h5 / .npz."))
    return _csv_write(file, names, cols, L)
end

# ---- public ------------------------------------------------------------------------

"""
    exportdata(result, file; compress=false, format=:auto, vars=nothing, units=nothing,
               source=nothing, length_unit=:standard, sidecar=true, anonymize=false, note="",
               include_script=false, verbose=true) -> String
    exportdata(data, file; vars, units, compress=false, …) -> String

Write a Mera result to a file that other tools read, and a sidecar `<file>.meta.json` that
records what it holds and where it came from.

Use it to publish the data behind a figure, or to continue in Python, IDL or a spreadsheet. The
file holds plain arrays; the sidecar holds the provenance, the units and the environment that ran
(the Reproducibility page explains it). To keep a result for Mera itself, use
[`savemap`](@ref) or [`savedata`](@ref) instead: they round-trip the full object.

# Arguments
- `result`: what to write.
  - a projection from [`projection`](@ref): every map, plus the pixel centres `x` and `y`;
  - a [`profile`](@ref), [`phase`](@ref) or [`pdf`](@ref) result;
  - a [`timeseries`](@ref) table;
  - a movie from [`getmovie`](@ref): the frames as a cube, plus `outputs` and `times`;
  - an array, a number, or a NamedTuple of arrays, e.g. `getvar` columns. Pass `source` so the
    sidecar knows which snapshot they came from;
  - loaded data (gas, particles, gravity, …): one row per cell or particle, with the quantities
    named in `vars`, anything [`getvar`](@ref) computes. A quantity that needs a centre, such
    as `:r_sphere`, comes from `getvar` with its `center`, in a NamedTuple.
- `file::String`: the file to write. Its extension selects the format.

| extension | format | holds |
|:--|:--|:--|
| `.jld2` | JLD2 (HDF5 container) | all arrays, readable with h5py |
| `.h5`, `.hdf5` | HDF5 | all arrays, each with a `unit` attribute |
| `.csv` | CSV | a table: one row per pixel of a map or phase diagram, or per bin of a profile |
| `.npy` | NumPy | exactly one array |
| `.npz` | NumPy archive | all arrays |
| `.json` | JSON | all arrays, for small results (at most 10⁶ values) |
| `.fits` | FITS | one image per array, maps with a linear WCS; needs `using FITSIO` |

`.csv.gz`, `.json.gz` and `.fits.gz` write the same file compressed.

# Keywords
- `compress::Bool = false`: compress without loss. HDF5, JLD2 and NumPy archives are compressed
  inside and keep their name; h5py and numpy read them as before. CSV, JSON and FITS are gzipped
  and get `.gz` added to their name, which pandas and astropy open directly. A `.npy` file cannot
  be compressed. Smooth maps shrink a lot, noisy ones little, and writing takes longer.
- `format::Symbol = :auto`: the format, `:jld2`, `:hdf5`, `:csv`, `:npy`, `:npz`, `:json` or
  `:fits`; `:auto` takes it from the extension.
- `vars = nothing`: write only these arrays, e.g. `vars=:sd` or `vars=[:mean, :median]`. The
  coordinates (pixel centres, bin edges) are always kept. For loaded data: the quantities to write.
- `units = nothing`: for loaded data, the units of `vars`: one for all, such as `:SI`, a list in the
  same order, or by name, `units=(x=:kpc, rho=:nH)`; what is not named is in code units. For arrays
  and NamedTuples, which do not know their units, the label to write; nothing is converted.
- `source = nothing`: the data object or `InfoType` the result was computed from. Needed for
  arrays, numbers and timeseries tables, which do not carry it; a map, profile, phase or pdf
  carries it already.
- `length_unit::Symbol = :standard`: the unit of a map's pixel centres, extent and pixel size,
  e.g. `:kpc`. `:standard` keeps code units. Maps only.
- `sidecar::Bool = true`: write `<file>.meta.json`. The global switch [`sidecar`](@ref) overrides it.
- `anonymize::Bool = false`: in the sidecar, keep only the last two parts of the simulation path.
  The host name is never recorded.
- `note::String = ""`: a free text stored in the sidecar, e.g. which figure this is.
- `include_script::Bool = false`: also store the full text of the running script (or the code
  cells of the notebook) in the sidecar. Its name and SHA-256 are always recorded, when Julia
  knows the script.
- `verbose::Bool = true`: print what was written.

Python and other C-order readers see the axes of an HDF5 or JLD2 array reversed (a Julia
`nx × ny` map has shape `(ny, nx)` in h5py). NumPy files are written in Fortran order, so there
`a[i, j]` is `A[i+1, j+1]`. The sidecar states the layout of each file.

# Returns
The path of the data file, as a `String`; with `.gz` if that was added.

# Examples
```julia
p = projection(gas, [:sd, :T], [:Msol_pc2, :K])
exportdata(p, "fig3.h5"; length_unit=:kpc)          # + fig3.h5.meta.json
exportdata(p, "fig3_sd.npy"; vars=:sd)              # one map for numpy
exportdata(p, "fig3.csv"; length_unit=:kpc)         # x, y, sd, T per pixel

prof = profile(gas, :r_cylinder, :rho; xunit=:kpc, unit=:nH)
exportdata(prof, "fig4.csv"; note="Figure 4, radial density")

exportdata(gas, "cells.h5"; vars=[:x, :y, :z, :rho], units=[:kpc, :kpc, :kpc, :nH], compress=true)
exportdata((rho=getvar(gas, :rho, :nH), T=getvar(gas, :T, :K)), "cells.npz"; source=gas,
           units=(rho=:nH, T=:K))

using FITSIO
exportdata(p, "fig3.fits"; length_unit=:kpc)
```

See also [`savemap`](@ref), [`savedata`](@ref), [`provenance`](@ref), [`export_vtk`](@ref).
"""
function exportdata(result, file::AbstractString; compress::Bool=false, format::Symbol=:auto,
                    vars=nothing, units=nothing, source=nothing,
                    length_unit::Symbol=:standard, sidecar::Bool=true,
                    anonymize::Bool=false, note::AbstractString="", include_script::Bool=false,
                    verbose::Bool=true)
    verbose = checkverbose(verbose)
    fmt = _export_format(file, format)
    file, compress = _export_compression(file, fmt, compress)
    fmt === :fits && _need_fitsio()                          # before anything is computed
    s = result isa DataSetType && vars !== nothing ? _exportset_rows(result, vars, units) :
        _label_units(_select_export(_exportset(result; length_unit=length_unit), vars), vars, units)
    isempty(s.arrays) && throw(ArgumentError("nothing to export"))
    dir = dirname(file)
    isempty(dir) || mkpath(dir)
    whole(f) = compress ? _export_gzip(f, file) : f(file)
    fmt === :jld2 ? _export_jld2(file, s, compress) :
    fmt === :hdf5 ? _export_hdf5(file, s, compress) :
    fmt === :npy  ? _export_npy(file, s) :
    fmt === :npz  ? _export_npz(file, s, compress) :
    fmt === :csv  ? whole(path -> _export_csv(path, s)) :
    fmt === :json ? whole(path -> _export_json(path, s)) :
                    whole(path -> Base.invokelatest(_export_fits, s, path))
    sc = nothing
    if checksidecar(sidecar)
        desc = OrderedDict{String,Any}("format" => string(fmt), "layout" => _EXPORT_LAYOUT[fmt])
        compress && (desc["compression"] = _COMPRESSION[fmt])
        merge!(desc, _export_meta(s))
        sc = _write_sidecar(file, desc, source === nothing ? s.info : source;
                            anonymize=anonymize, note=note, include_script=include_script)
    end
    verbose && println("exportdata: ", join(keys(s.arrays), ", "), " → ", file,
                       sc === nothing ? "" : "  (+ $(basename(sc)))")
    return String(file)
end
