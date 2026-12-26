getsinks(dataobject::InfoType, var::Symbol; kwargs...) = getsinks(dataobject; vars=[var], kwargs...)
getsinks(dataobject::InfoType, vars::Array{Symbol,1}; kwargs...) = getsinks(dataobject; vars=vars, kwargs...)

"""
    getsinks(info::InfoType; vars=[:all], kwargs...) -> SinkDataType
    getsinks(info::InfoType, var::Symbol; kwargs...) -> SinkDataType
    getsinks(info::InfoType, vars::Vector{Symbol}; kwargs...) -> SinkDataType

Load the catalogue of sink particles: the accreting point masses of RAMSES, such as black holes,
protostars or star clusters.

RAMSES writes them to one small text file per output, `sink_NNNNN.csv`. Its two header lines give the
name of each column and its dimension in terms of mass, length and time (`m`, `l`, `l t**-1`, ...).
Sinks form during a run, so an early output can have none; the table is then empty.

# Arguments
- `info::InfoType`: the output to read, from [`getinfo`](@ref).
- `var`, `vars`: the columns to read, by their names in the file. `:all` (the default) reads every
  column. RAMSES writes some names that are no Julia names, e.g. `Symbol("cs**2")`.

# Keywords
- `xrange`, `yrange`, `zrange`: `[min, max]` of the region, in `range_unit` and relative to
  `center`. A sink is kept when its position lies inside.
- `center = [0, 0, 0]`: the origin of the ranges, in `range_unit`. `[:bc]` is the box centre;
  single components can be `:bc`, e.g. `[:bc, :bc, 12.0]`.
- `range_unit::Symbol = :standard`: the unit of the ranges and the centre. `:standard` means
  fractions of the box (0 to 1); any length unit in `info.scale` works, e.g. `:kpc` or `:pc`.
- `verbose::Bool = true`: print a summary of what is read.
- `myargs::ArgumentsType`: set the ranges, `center`, `range_unit` and `verbose` in one object.
  A keyword given directly takes precedence.

# Returns
A `SinkDataType` with
- `data`: the table, one row per sink, every column as `Float64` (also `:id` and `:level`);
- `info`, `scale`: the simulation information and its unit scales;
- `boxlen`, `ranges`: the region that was read;
- `selected_sinkvars`: the columns, and `used_descriptors[:units]` their dimensions from the file.

# Examples
```julia
julia> info = getinfo(2, "path/to/simulation");

julia> sinks = getsinks(info);

julia> getvar(sinks, :msink, :Msol)                  # masses in solar masses

julia> sinks.used_descriptors[:units][:msink]        # the dimension that RAMSES recorded
"m"
```

See also [`getparticles`](@ref), [`getvar`](@ref).
"""
function getsinks(dataobject::InfoType;
                  vars::Array{Symbol,1}=[:all],
                  xrange::Array{<:Any,1}=[missing, missing],
                  yrange::Array{<:Any,1}=[missing, missing],
                  zrange::Array{<:Any,1}=[missing, missing],
                  center::CenterType=[0., 0., 0.],
                  range_unit::Symbol=:standard,
                  verbose::Bool=true,
                  myargs::ArgumentsType=ArgumentsType())

    # take values from myargs if given
    if !(myargs.xrange === missing) && isequal(xrange, [missing, missing]) xrange = myargs.xrange end
    if !(myargs.yrange === missing) && isequal(yrange, [missing, missing]) yrange = myargs.yrange end
    if !(myargs.zrange === missing) && isequal(zrange, [missing, missing]) zrange = myargs.zrange end
    if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
    if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end

    verbose = Mera.checkverbose(verbose)
    printtime("Get sink data: ", verbose)

    isfile(dataobject.fnames.sinks) ||
        error("[Mera]: no sink catalogue for this output: $(dataobject.fnames.sinks)")

    names_all, units_all, rows = _read_sink_csv(dataobject.fnames.sinks)

    # column selection
    keep = :all in vars ? names_all : vars
    for v in keep
        v in names_all || error("[Mera]: :$v is not a column of the sink file. Available: $(names_all)")
    end
    idx = [findfirst(==(v), names_all) for v in keep]

    # spatial selection on the sink positions, also when `vars` does not ask for them
    ranges = Mera.prepranges(dataobject, range_unit, verbose, xrange, yrange, zrange, center)
    if ranges != [0., 1., 0., 1., 0., 1.]
        place = indexin([:x, :y, :z], names_all)
        any(isnothing, place) &&
            error("[Mera]: the sink file has no :x, :y and :z, so no region can be selected.")
        filter!(row -> all(k -> ranges[2k-1] <= row[place[k]] / dataobject.boxlen <= ranges[2k], 1:3), rows)
    end

    cols = [Float64[r[i] for r in rows] for i in idx]

    data = IndexedTables.table(cols...; names = keep)

    sinks = SinkDataType()
    sinks.data              = data
    sinks.info              = dataobject
    sinks.boxlen            = dataobject.boxlen
    sinks.ranges            = ranges
    sinks.selected_sinkvars = keep
    sinks.used_descriptors  = Dict(:units => Dict(names_all[i] => units_all[i]
                                                  for i in eachindex(names_all)))
    sinks.scale             = dataobject.scale

    if verbose
        println("Number of sinks: ", length(data))
        println("Columns: ", keep)
        println()
    end
    return sinks
end

# Parse `sink_NNNNN.csv`: line 1 the column names, line 2 the dimensional formula of each column
# (in m / l / t), then one row per sink. Both header lines start with '#'. A catalogue with no
# sinks has the two headers and no rows, which is legitimate rather than an error.
function _read_sink_csv(file::AbstractString)
    lines = readlines(file)
    hdr   = filter(l -> startswith(strip(l), "#"), lines)
    length(hdr) >= 2 || error("[Mera]: sink file $file has no name/unit header pair")

    strip_hash(l) = strip(replace(strip(l), r"^#" => ""))
    names_all = Symbol.(strip.(split(strip_hash(hdr[1]), ",")))
    units_all = String.(strip.(split(strip_hash(hdr[2]), ",")))
    length(units_all) == length(names_all) ||
        error("[Mera]: sink file $file has $(length(names_all)) names but $(length(units_all)) unit entries")

    rows = Vector{Float64}[]
    for l in lines
        s = strip(l)
        (isempty(s) || startswith(s, "#")) && continue
        vals = parse.(Float64, strip.(split(s, ",")))
        length(vals) == length(names_all) ||
            error("[Mera]: sink file $file row has $(length(vals)) values, expected $(length(names_all))")
        push!(rows, vals)
    end
    return names_all, units_all, rows
end
