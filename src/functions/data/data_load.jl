
function loaddata(output::Int, datatype::Symbol;
                    path::String="./",
                    fname = "output_",
                    vars::Array{Symbol,1}=[:all],
                    xrange::Array{<:Any,1}=[missing, missing],
                    yrange::Array{<:Any,1}=[missing, missing],
                    zrange::Array{<:Any,1}=[missing, missing],
                    center::CenterType=[0., 0., 0.],
                    range_unit::Symbol=:standard,
                    regenerate_scales::Bool=true,
                    verbose::Bool=true,
                    myargs::ArgumentsType=ArgumentsType() )

        return loaddata(output, path=path,
                            fname=fname,
                            datatype=datatype,
                            vars=vars,
                            xrange=xrange,
                            yrange=yrange,
                            zrange=zrange,
                            center=center,
                            range_unit=range_unit,
                            regenerate_scales=regenerate_scales,
                            verbose=verbose,
                            myargs=myargs )
end

function loaddata(output::Int, path::String, datatype::Symbol;
                    fname = "output_",
                    vars::Array{Symbol,1}=[:all],
                    xrange::Array{<:Any,1}=[missing, missing],
                    yrange::Array{<:Any,1}=[missing, missing],
                    zrange::Array{<:Any,1}=[missing, missing],
                    center::CenterType=[0., 0., 0.],
                    range_unit::Symbol=:standard,
                    regenerate_scales::Bool=true,
                    verbose::Bool=true,
                    myargs::ArgumentsType=ArgumentsType() )

        return loaddata(output, path=path,
                            fname=fname,
                            datatype=datatype,
                            vars=vars,
                            xrange=xrange,
                            yrange=yrange,
                            zrange=zrange,
                            center=center,
                            range_unit=range_unit,
                            regenerate_scales=regenerate_scales,
                            verbose=verbose,
                            myargs=myargs )
end


function loaddata(output::Int, path::String;
                    fname = "output_",
                    datatype::Symbol,
                    vars::Array{Symbol,1}=[:all],
                    xrange::Array{<:Any,1}=[missing, missing],
                    yrange::Array{<:Any,1}=[missing, missing],
                    zrange::Array{<:Any,1}=[missing, missing],
                    center::CenterType=[0., 0., 0.],
                    range_unit::Symbol=:standard,
                    regenerate_scales::Bool=true,
                    verbose::Bool=true,
                    myargs::ArgumentsType=ArgumentsType() )

        return loaddata(output, path=path,
                            fname=fname,
                            datatype=datatype,
                            vars=vars,
                            xrange=xrange,
                            yrange=yrange,
                            zrange=zrange,
                            center=center,
                            range_unit=range_unit,
                            regenerate_scales=regenerate_scales,
                            verbose=verbose,
                            myargs=myargs )
end


"""
    loaddata(output::Int, datatype::Symbol; path="./", kwargs...)
    loaddata(output::Int, path::String, datatype::Symbol; kwargs...)
    loaddata(output::Int; datatype, path="./", kwargs...)
    loaddata(output::Int, path::String; datatype, kwargs...)

Load one data type from a Mera file written by [`savedata`](@ref).

With `vars` only the named quantities are read from the file, which takes less time and memory. A
region given by the ranges is cut out afterwards. Files written by any earlier Mera version can be
read, also in parts.

# Arguments
- `output::Int`: the output number in the file name, e.g. `300` for `output_00300.jld2`.
- `datatype::Symbol`: the data type to load: `:hydro`, `:particles`, `:gravity`, `:clumps`,
  `:rt` or `:sinks`. It is required, as a positional argument or as a keyword.
- `path::String = "./"`: the folder of the file.

# Keywords
Selection:
- `vars::Vector{Symbol} = [:all]`: the quantities to load, by the names of their columns, e.g.
  `[:rho, :p]`. The result is the one that [`gethydro`](@ref), [`getparticles`](@ref) and the
  other readers give with the same `vars`: the positions come along, for particles also `:id`,
  `:family` and `:tag`. A quantity that [`getvar`](@ref) derives needs what it is made of, `:T` for
  example `:rho` and `:p`. A name that is not in the file is an error, which lists those that are.
- `xrange`, `yrange`, `zrange`: `[min, max]` of the region to keep, in `range_unit` and relative
  to `center`. `missing` (the default) means the full extent.
- `center = [0, 0, 0]`: the origin of the ranges, in `range_unit`. `[:bc]` is the box centre.
- `range_unit::Symbol = :standard`: the unit of the ranges and the centre. `:standard` means
  fractions of the box (0 to 1); any length unit works, e.g. `:kpc`, or `:SI` for metres.

File:
- `fname = "output_"`: the start of the file name, as given to [`savedata`](@ref).
- `regenerate_scales::Bool = true`: recompute the physical constants and unit scales with the
  current Mera version, for the composition of the gas that was saved (see
  [`setcomposition!`](@ref)). `false` keeps exactly what was stored.

Output:
- `verbose::Bool = true`: print what is read.
- `myargs::ArgumentsType`: set the ranges, `center`, `range_unit` and `verbose` in one object.
  A keyword given directly takes precedence.

# Returns
The stored object, e.g. a `HydroDataType` for `:hydro`, the same as the function that first
read it returned.

# Examples
```julia
julia> gas = loaddata(300, :hydro; path="mera_files/");

julia> gas = loaddata(300, :hydro; path="mera_files/", vars=[:rho, :p]);   # two quantities only

julia> propertynames(gas.data.columns)
(:level, :cx, :cy, :cz, :rho, :p)

julia> part = loaddata(300, "mera_files/", :particles; xrange=[-10, 10], yrange=[-10, 10],
                       zrange=[-2, 2], center=[:bc], range_unit=:kpc);
```

See also [`savedata`](@ref), [`viewdata`](@ref), [`infodata`](@ref).
"""
function loaddata(output::Int; path::String="./",
                    fname = "output_",
                    datatype::Symbol,
                    vars::Array{Symbol,1}=[:all],
                    xrange::Array{<:Any,1}=[missing, missing],
                    yrange::Array{<:Any,1}=[missing, missing],
                    zrange::Array{<:Any,1}=[missing, missing],
                    center::CenterType=[0., 0., 0.],
                    range_unit::Symbol=:standard,
                    regenerate_scales::Bool=true,
                    verbose::Bool=true,
                    myargs::ArgumentsType=ArgumentsType() )

    # take values from myargs if given
    if !(myargs.xrange === missing) && isequal(xrange, [missing, missing]) xrange = myargs.xrange end
    if !(myargs.yrange === missing) && isequal(yrange, [missing, missing]) yrange = myargs.yrange end
    if !(myargs.zrange === missing) && isequal(zrange, [missing, missing]) zrange = myargs.zrange end
    if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
    if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end
    verbose = checkverbose(verbose)


    printtime("",verbose)

    filename = outputname(fname, output) * ".jld2"
    fpath    = checkpath(path, filename)

    if verbose
        println("Open Mera-file $filename:")
        println()
    end

    info = infodata(output, path=path,
                        fname = fname,
                        datatype=datatype,
                        verbose=false)
    #------------------
    # convert given ranges and print overview on screen
    ranges = prepranges(info, range_unit, verbose, xrange, yrange, zrange, center)
    #------------------

    dlink = string(datatype) * "/data"
    if :all in vars
        # the structs of an older file are upgraded to the current ones
        dataobject = _read_merafile(f -> JLD2.load(f, dlink; typemap=_file_typemap), fpath)
    else
        variables = _datatype_varlist(info, datatype)
        dataobject, names = _load_columns(fpath, datatype, vars, variables)
        if verbose
            println("Columns: ", join(names, ", "))
            println()
        end
    end

    # By default refresh constants/scale from the CURRENT Mera version (so an old file picks up the
    # current physical constants). This is the one part of load that is intentionally NOT byte-for-byte
    # with the saved file; pass regenerate_scales=false to keep exactly the stored constants/scale.
    if regenerate_scales
        _renew_scales!(dataobject.info)
        dataobject.scale = dataobject.info.scale
    end

    # filter selected data region
    dataobject = subregion(dataobject, :cuboid,
                     xrange=xrange,
                     yrange=yrange,
                     zrange=zrange,
                     center=center,
                     range_unit=range_unit,
                     verbose=false)

    :all in vars || _keep_columns!(dataobject, names, variables)

    printtablememory(dataobject, verbose)

    return dataobject
end

# ---- some columns only ----------------------------------------------------------------------------------------

# the columns that the readers of cells and of particles always load
const _POSITION_COLUMNS = (:level, :cx, :cy, :cz, :x, :y, :z, :id, :family, :tag)

# Which of the `stored` columns of a table `vars` asks for, by the rules of the readers: a name, or `:varN` for the N-th
# of the `variables` of the simulation; cells and particles keep their positions. And the names that fit no column.
function _asked_columns(vars, stored, datatype, variables)
    always = datatype in (:clumps, :sinks) ? () : _POSITION_COLUMNS
    function column(name)
        name in stored && return name
        name === :varn1 && return :cpu
        name === :metallicity && return :metals
        number = variable_number(name, variables)
        return number === nothing ? name : variables[number]
    end
    asked = (always..., map(column, vars)...)
    return filter(in(asked), stored), filter(name -> !(name in always || column(name) in stored), vars)
end

# Read one data type from a Mera file, of its table only the columns that `vars` asks for. Returns the object and the
# names of these columns.
#
# In the file every column is stored on its own, and JLD2 reads the fields that the type of an object has. The columns
# of a table are a named tuple of vectors. Here it gets a type with fewer fields, so JLD2 does not touch the others.
function _load_columns(file, datatype, vars, variables)
    stored = Symbol[]                                       # all columns; known when JLD2 comes to their type
    function typemap(f, name, params)
        T = _file_typemap(f, name, params)
        _is_columns(T) || return T
        stored = collect(fieldnames(T))
        datatype in (:clumps, :sinks) && return T           # they are few, and a region needs their positions
        names = Tuple(first(_asked_columns(vars, stored, datatype, variables)))
        return NamedTuple{names,Tuple{(fieldtype(T, name) for name in names)...}}
    end
    object = _read_merafile(file) do f
        # JLD2 warns about the fields that it leaves out
        Base.CoreLogging.with_logger(() -> JLD2.load(f, "$datatype/data"; typemap), Base.CoreLogging.NullLogger())
    end

    # The key of the stored table counts all columns; the rows stay sorted by those before the first that is missing.
    t = object.data
    isempty(stored) && (stored = collect(colnames(t)))
    key = Iterators.takewhile(in(colnames(t)), stored[t.pkey])
    object.data = table(columns(t); pkey=collect(key), presorted=true, copy=false)

    names, unknown = _asked_columns(vars, stored, datatype, variables)
    if isempty(names) || !isempty(unknown)
        problem = isempty(unknown) ? "name at least one column of the $datatype data" :
                  "this file has no $datatype column $(join(repr.(unknown), ", "))"
        error("[Mera]: $problem. Available: $(join(repr.(stored), ", ")).")
    end
    return object, names
end

# Is `T` the type of the columns of a stored table? These are vectors of numbers, the positions among them.
_is_columns(T) = T isa DataType && T <: NamedTuple{<:Any,<:Tuple{Vararg{Vector{<:Real}}}} &&
                 any(in(fieldnames(T)), (:cx, :x, :peak_x))

# Keep only the columns `names` of a loaded object, and note in it which variables it has, as the readers do: points by
# the names of the columns, cells by the numbers of the variables, with -1 for `:cpu`.
function _keep_columns!(object, names, variables)
    collect(colnames(object.data)) == names || (object.data = select(object.data, Tuple(names)))
    selected = only(filter(field -> startswith(string(field), "selected_"), fieldnames(typeof(object))))
    if fieldtype(typeof(object), selected) == Vector{Symbol}
        setfield!(object, selected, names)
    else
        numbers = [name === :cpu ? -1 : variable_number(name, variables) for name in setdiff(names, _POSITION_COLUMNS)]
        setfield!(object, selected, Int[number for number in numbers if number !== nothing])
        filter!(((key, _),) -> !(key isa Integer) || key in numbers, object.used_descriptors)
    end
    return object
end
