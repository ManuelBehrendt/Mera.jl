getclumps(dataobject::InfoType, var::Symbol; kwargs...) = getclumps(dataobject; vars=[var], kwargs...)
getclumps(dataobject::InfoType, vars::Array{Symbol,1}; kwargs...) = getclumps(dataobject; vars=vars, kwargs...)

"""
    getclumps(info::InfoType; vars=[:all], kwargs...) -> ClumpDataType
    getclumps(info::InfoType, var::Symbol; kwargs...) -> ClumpDataType
    getclumps(info::InfoType, vars::Vector{Symbol}; kwargs...) -> ClumpDataType

Load the clump catalogue that the RAMSES clump finder (PHEW) wrote with an output.

Each row is one clump, with one column per entry of the clump files, parsed as `Float64`. For
clumps found by Mera itself on any data, use [`clumpfind`](@ref) instead.

# Arguments
- `info::InfoType`: the output to read, from [`getinfo`](@ref).
- `var`, `vars`: the columns to read, by their names in the file header and in any order. `:all`
  (the default) reads every column of the header, e.g. `:index`, `:lev`, `:parent`, `:ncell`,
  `:peak_x`, `:peak_y`, `:peak_z`, `:rho_av`, `:mass_cl`. Names with a dash are written
  `Symbol("rho-")`. Some runs write more columns than their header names, such as the velocity: to
  read them, give all names of the header in their order and then your own names for the rest.

# Keywords
Selection:
- `xrange`, `yrange`, `zrange`: `[min, max]` of the region, in `range_unit` and relative to
  `center`. A clump is kept when its peak (`:peak_x`, `:peak_y`, `:peak_z`) lies inside; the
  extent of the clump is not tested.
- `center = [0, 0, 0]`: the origin of the ranges, in `range_unit`. `[:bc]` is the box centre;
  single components can be `:bc`, e.g. `[:bc, :bc, 12.0]`.
- `range_unit::Symbol = :standard`: the unit of the ranges and the centre. `:standard` means
  fractions of the box (0 to 1); any length unit in `info.scale` works, e.g. `:kpc` or `:pc`.

Output:
- `verbose::Bool = true`: print a summary of what is read.
- `print_filenames::Bool = false`: print each file name as it is read.
- `myargs::ArgumentsType`: set the ranges, `center`, `range_unit` and `verbose` in one object.
  A keyword given directly takes precedence.

# Returns
A `ClumpDataType` with
- `data`: the table, one row per clump, with the columns read;
- `info`, `scale`: the simulation information and its unit scales;
- `boxlen`, `ranges`: the region that was read;
- `selected_clumpvars`, `used_descriptors`: the options used.

# Examples
```julia
julia> info = getinfo(300, "path/to/simulation");

julia> clumps = getclumps(info);                    # all columns, the whole box

julia> propertynames(clumps.data.columns)
(:index, :halo, :lev, :parent, :ncell, :peak_x, :peak_y, :peak_z, Symbol("rho-"),
 Symbol("rho+"), :rho_av, :mass_cl, :relevance)

julia> clumps = getclumps(info, [:index, :mass_cl, :peak_x, :peak_y, :peak_z]);

julia> clumps = getclumps(info; xrange=[-10, 10], yrange=[-10, 10], zrange=[-2, 2],
                          center=[:bc], range_unit=:kpc);   # clumps peaking in a slab

julia> getvar(clumps, :mass_cl, :Msol)              # clump masses in solar masses
```

See also [`getinfo`](@ref), [`getvar`](@ref), [`clumpfind`](@ref).
"""
function getclumps(dataobject::InfoType;
                    vars::Array{Symbol,1}=[:all],
                    xrange::Array{<:Any,1}=[missing, missing],
                    yrange::Array{<:Any,1}=[missing, missing],
                    zrange::Array{<:Any,1}=[missing, missing],
                    center::CenterType=[0., 0., 0.],
                    range_unit::Symbol=:standard,
                    print_filenames::Bool=false,
                    verbose::Bool=true,
                    myargs::ArgumentsType=ArgumentsType() )

    # Multi-code: fail fast when the data comes from a reader without a clumps frontend.
    _require_capability(dataobject, :clumps, "getclumps")

    # take values from myargs if given
    if !(myargs.xrange === missing) && isequal(xrange, [missing, missing]) xrange = myargs.xrange end
    if !(myargs.yrange === missing) && isequal(yrange, [missing, missing]) yrange = myargs.yrange end
    if !(myargs.zrange === missing) && isequal(zrange, [missing, missing]) zrange = myargs.zrange end
    if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
    if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end

    verbose = checkverbose(verbose)
    printtime("Get clump data: ", verbose)
    checkfortype(dataobject, :clumps)

    # convert given ranges and print overview on screen
    ranges = prepranges(dataobject, range_unit, verbose, xrange, yrange, zrange, center)

    header = dataobject.clumps_variable_list
    numbers, names = clump_columns(header, vars)
    if verbose
        println("Read $(length(names)) columns: ")
        println(names)
    end

    # a clump lies in the region if its peak does
    peak = indexin([:peak_x, :peak_y, :peak_z], header)
    whole_box = ranges == [0., 1., 0., 1., 0., 1.]
    whole_box || !any(isnothing, peak) ||
        error("[Mera]: these clump files have no :peak_x, :peak_y and :peak_z, so no region can be selected.")
    limits = ranges .* dataobject.boxlen
    inside(value) = whole_box || all(k -> limits[2k-1] <= value(peak[k]) <= limits[2k], 1:3)

    path = createpath(dataobject.output, dataobject.path).clumps
    data = table(read_clump_files(path, dataobject.ncpu, numbers, inside, print_filenames)...; names)
    printtablememory(data, verbose)

    clumpdata = ClumpDataType()
    clumpdata.data = data
    clumpdata.info = dataobject
    clumpdata.boxlen = dataobject.boxlen
    clumpdata.ranges = ranges
    clumpdata.selected_clumpvars = names
    clumpdata.used_descriptors = Dict()
    clumpdata.scale = dataobject.scale
    return clumpdata
end

# The columns of the clump files that `vars` asks for, as numbers in the order of the file, and their
# names. A list that begins with the whole header and goes on names the columns after it.
function clump_columns(header::Vector{Symbol}, vars::Vector{Symbol})
    :all in vars && return collect(eachindex(header)), copy(header)
    length(vars) > length(header) && vars[eachindex(header)] == header && return collect(eachindex(vars)), copy(vars)
    unknown = setdiff(vars, header)
    if isempty(vars) || !isempty(unknown)
        problem = isempty(vars) ? "name at least one clump variable" :
                  "this output has no clump variable $(join(repr.(unknown), ", "))"
        error("[Mera]: $problem. Available: $(join(repr.(header), ", ")).")
    end
    numbers = findall(in(vars), header)
    return numbers, header[numbers]
end

# The columns `numbers` of all clump files, one row per clump that is `inside`. The files of one output
# hold the clumps of one part of the box each; the first line of every file is the header.
function read_clump_files(path, ncpu, numbers, inside, print_filenames)
    _require_files(path, 1:ncpu; text=true)
    columns = [Float64[] for _ in numbers]
    for cpu in 1:ncpu
        file = getproc2string(path, true, cpu)
        print_filenames && println(file)
        for line in Iterators.drop(eachline(file), 1)
            words = split(line)
            isempty(words) && continue
            length(words) >= maximum(numbers) ||
                error("[Mera]: `vars` names $(maximum(numbers)) columns, but $file has only $(length(words)).")
            value(i) = parse(Float64, words[i])
            inside(value) || continue
            foreach((column, i) -> push!(column, value(i)), columns, numbers)
        end
    end
    return columns
end
