"""
    printtime(text::String="", verbose::Bool=true)

Print a Mera timestamp with optional text message to the screen when verbose mode is enabled.

# Arguments
- `text::String=""`: Optional text message to display before the timestamp
- `verbose::Bool=true`: print or not; left out, the global setting of [`verbose`](@ref) counts

# Examples
```julia
# Print timestamp with default message
printtime()

# Print timestamp with custom message
printtime("Starting calculation")

# Print it also after verbose(false)
printtime("Debug info", true)
```

Returns `nothing`.
"""
function printtime(text::String="", verbose::Bool=checkverbose(true))
    if verbose
        printstyled( "[Mera]: $text",now(), "\n", bold=true, color=:normal)
        println()
    end
end


"""
    printtablememory(data, verbose::Bool)

Print memory usage information for a data table when verbose mode is enabled.

# Arguments
- `data`: Data object whose memory usage should be displayed
- `verbose::Bool`: Whether to display the memory information

# Examples
```julia
# Display memory usage for a data table
printtablememory(hydro_data, true)
```
"""
function printtablememory(data, verbose::Bool)
    if verbose
        arg_value, arg_unit = usedmemory(data, false)
        println("Memory used for data table :", arg_value, " ", arg_unit)
        println("-------------------------------------------------------")
        println()
    end
end

function usedmemory(object, verbose::Bool=true)
    obj_value = Base.summarysize(object)

    return usedmemory(obj_value, verbose)
end


"""
    usedmemory(object, verbose::Bool=true)
    usedmemory(obj_value::Real, verbose::Bool=true)

Calculate and display memory usage of an object or raw byte value in human-readable units.

# Arguments
- `object`: Any Julia object whose memory usage should be calculated
- `obj_value::Real`: Raw memory size in bytes
- `verbose::Bool=true`: Whether to print the result to console

# Returns
- `value::Float64`: Memory usage value in the appropriate unit
- `unit::String`: Unit string ("Bytes", "KB", "MB", "GB", or "TB")

# Examples
```julia
# Check memory usage of a data object
data = rand(1000, 1000)
value, unit = usedmemory(data)  # Prints: "Memory used: 7.629 MB"

# Silent calculation
value, unit = usedmemory(data, false)  # Returns (7.629, "MB") without printing

# Direct byte value
value, unit = usedmemory(1048576, false)  # Returns (1.0, "MB")
``` 
"""
function usedmemory(obj_value::Real, verbose::Bool=true)

    value_buffer = obj_value
    value_unit = "Bytes"
    if obj_value > 1000.
        value_buffer = obj_value / 1024.
        value_unit = "KB"
        if value_buffer > 1000.
            value_buffer = value_buffer / 1024.
            value_unit = "MB"
            if value_buffer > 1000.
                value_buffer = value_buffer / 1024.
                value_unit = "GB"
                if value_buffer > 1000.
                    value_buffer = value_buffer / 1024.
                    value_unit = "TB"
                end
            end
        end
    end


    if verbose == true
        println("Memory used: ", round(value_buffer, digits=3), " ", value_unit)
    end

    return value_buffer, value_unit
end


# all files of an output folder, also those in the folders of its IO groups (group_00001, ...)
function _output_files(folder::AbstractString)
    folders = [folder; filter(d -> isdir(d) && startswith(basename(d), "group_"), readdir(folder; join=true))]
    return filter(isfile, reduce(vcat, readdir.(folders; join=true)))
end

"""
    storageoverview(info::InfoType; verbose::Bool=true) -> Dict

Show how much disc space an output takes, per kind of file, before anything is loaded.

# Arguments
- `info::InfoType`: the output, from [`getinfo`](@ref).
- `verbose::Bool = true`: print the overview.

# Returns
A `Dict` with the sizes in bytes. For **RAMSES** the keys are `:folder` (all files of the output),
`:amr`, `:hydro`, `:gravity`, `:particle`, `:clump`, `:rt` and `:sink`, with 0 for a kind that the output
does not have. The files of an output written in IO groups (`group_00001`, ...) are counted as well.
**Other codes** pack every quantity into one file or folder, so there is only `:snapshot`, the size of
that file or folder.

# Examples
```julia
julia> storageoverview(info);                          # prints the overview

julia> sizes = storageoverview(info, verbose=false);

julia> sizes[:hydro] / 1024^3                          # hydro files in GB
```

See also [`usedmemory`](@ref) for the memory of loaded data.
"""
function storageoverview(dataobject::InfoType; verbose::Bool=true)
    verbose = checkverbose(verbose)
    if verbose
        printstyled("Overview of the used disc space for output: [$(dataobject.output)]\n", bold=true, color=:normal)
        printstyled("------------------------------------------------------\n", bold=true, color=:normal)
    end
    fnames = dataobject.fnames

    # External (non-RAMSES) snapshots have no per-datatype RAMSES output directory: those codes pack
    # every quantity into one file (HDF5) or folder. Report the snapshot's disc footprint instead of
    # nothing: the file size for a single-file snapshot (GADGET/AREPO/…), else the folder total.
    if !isdefined(fnames, :output) || isempty(fnames.output) || !isdir(fnames.output)
        p = dataobject.path
        sz, isfolder = isfile(p) ? (filesize(p), false) :
                       isdir(p)  ? (sum(filesize(f) for f in joinpath.(p, readdir(p)) if isfile(f); init=0), true) :
                                   (0, false)
        v, u = usedmemory(sz, false)
        if verbose
            println("Snapshot ($(dataobject.simcode)): ", round(v, digits=2), " ", u,
                    isfolder ? "  (folder total; the per-datatype breakdown is RAMSES-specific)" : "")
            println(); println("mtime: ", dataobject.mtime); println("ctime: ", dataobject.ctime)
        end
        return Dict{Any,Any}(:snapshot => sz)
    end

    files = _output_files(fnames.output)
    sizes(prefix) = [filesize(f) for f in files if startswith(basename(f), prefix)]
    function show_sizes(label, bytes)
        total, unit    = usedmemory(sum(bytes), false)
        each, eachunit = usedmemory(sum(bytes) / length(bytes), false)
        println(rpad(label, 16), round(total, digits=2), " ", unit, " \t<", round(each, digits=2), " ", eachunit, ">/file")
    end

    result = Dict{Any,Any}(:folder => sum(sizes("")))
    verbose && show_sizes("Folder:", sizes(""))
    for (key, label, prefix, there) in ((:amr, "AMR", "amr_", true), (:hydro, "Hydro", "hydro_", dataobject.hydro),
            (:gravity, "Gravity", "grav_", dataobject.gravity), (:particle, "Particle", "part_", dataobject.particles),
            (:clump, "Clump", "clump_", dataobject.clumps), (:rt, "RT", "rt_", dataobject.rt),
            (:sink, "Sink", "sink_", dataobject.sinks))
        bytes = there ? sizes(prefix) : Int[]
        result[key] = isempty(bytes) ? 0. : sum(bytes)
        verbose && !isempty(bytes) && show_sizes("$label-Files:", bytes)
    end

    if verbose
        println()
        println()
        println("mtime: ", dataobject.mtime)
        println("ctime: ", dataobject.ctime)
    end
    return result
end



function amroverview(dataobject::HydroDataType, verbose::Bool)
    amroverview(dataobject, verbose=verbose)
end

"""
    amroverview(dataobject::HydroDataType; verbose::Bool=true)
    amroverview(dataobject::GravDataType; verbose::Bool=true) 
    amroverview(dataobject::PartDataType; verbose::Bool=true)

Generate an overview table showing the distribution of cells/particles across AMR levels.

# Arguments
- `dataobject`: AMR data object (HydroDataType, GravDataType, or PartDataType)
- `verbose::Bool=true`: Display progress information during calculation

# Returns
- `IndexedTable`: Table with columns:
  - `:level`: AMR refinement level
  - `:cells`/`:particles`: Number of cells or particles at each level
  - `:cellsize`: Physical size of cells at each level (Hydro/Grav only)
  - `:cpus`: Number of CPU domains at each level (if CPU info available)

# Examples
```julia
# Basic AMR overview for hydro data
gas = gethydro(info, verbose=false)
table = amroverview(gas)

# Silent processing
table = amroverview(gas, verbose=false)
```
"""
function amroverview(dataobject::HydroDataType; verbose::Bool=true)

    checkforAMR(dataobject)
    verbose = checkverbose(verbose)
    # check if cpu column exists
    fn = propertynames(dataobject.data.columns)
    cpu_col = false
    Ncols = 2
    if  in(Symbol("cpu"), fn)
        cpu_col = true
        Ncols = 3
    end
    cells = zeros(Int, dataobject.lmax - dataobject.lmin + 1, Ncols)
    cellsize = zeros(Float64, dataobject.lmax - dataobject.lmin + 1,1)

    if verbose println("Counting...") end
    n, cpus = _level_counts(dataobject.data, dataobject.lmin, dataobject.lmax, cpu_col)
    for ilevel=dataobject.lmin:dataobject.lmax
        i = Int(ilevel-dataobject.lmin+1)
        cells[i,1] = ilevel
        cells[i,2] = n[i]
        cpu_col && (cells[i,3] = cpus[i])
        cellsize[i] = dataobject.boxlen / 2^ilevel
    end

    if cpu_col
        amr_hydro_table = table(cells[:,1], cells[:,2], cellsize[:], cells[:,3], names=[:level, :cells, :cellsize, :cpus])
    else
        amr_hydro_table = table(cells[:,1], cells[:,2], cellsize[:], names=[:level, :cells, :cellsize])
    end

    return amr_hydro_table

end


function amroverview(dataobject::GravDataType, verbose::Bool)
    amroverview(dataobject, verbose=verbose)
end

"""
    amroverview(dataobject::GravDataType; verbose::Bool=true)

Get the number of cells and CPUs per AMR level for gravity data.
Returns an IndexedTable with columns level, cells, cellsize, and optionally cpus.
"""
function amroverview(dataobject::GravDataType; verbose::Bool=true)

    checkforAMR(dataobject)
    verbose = checkverbose(verbose)
    # check if cpu column exists
    fn = propertynames(dataobject.data.columns)
    cpu_col = false
    Ncols = 2
    if  in(Symbol("cpu"), fn)
        cpu_col = true
        Ncols = 3
    end
    cells = zeros(Int, dataobject.lmax - dataobject.lmin + 1, Ncols)
    cellsize = zeros(Float64, dataobject.lmax - dataobject.lmin + 1,1)

    if verbose println("Counting...") end
    n, cpus = _level_counts(dataobject.data, dataobject.lmin, dataobject.lmax, cpu_col)
    for ilevel=dataobject.lmin:dataobject.lmax
        i = Int(ilevel-dataobject.lmin+1)
        cells[i,1] = ilevel
        cells[i,2] = n[i]
        cpu_col && (cells[i,3] = cpus[i])
        cellsize[i] = dataobject.boxlen / 2^ilevel
    end

    if cpu_col
        amr_grav_table = table(cells[:,1], cells[:,2], cellsize[:], cells[:,3], names=[:level, :cells, :cellsize, :cpus])
    else
        amr_grav_table = table(cells[:,1], cells[:,2], cellsize[:], names=[:level, :cells, :cellsize])
    end

    return amr_grav_table

end







function amroverview(dataobject::PartDataType, verbose::Bool)
    amroverview(dataobject, verbose=verbose)
end

"""
    amroverview(dataobject::PartDataType; verbose::Bool=true)

Get the number of particles and CPUs per AMR level for particle data.
Returns an IndexedTable with columns level, particles, and optionally cpus.
"""
function amroverview(dataobject::PartDataType; verbose::Bool=true)

    checkforAMR(dataobject)
    verbose = checkverbose(verbose)

    # check if cpu column exists
    fn = propertynames(dataobject.data.columns)
    cpu_col = false
    Ncols = 2
    if  in(Symbol("cpu"), fn)
        cpu_col = true
        Ncols = 3
    end

    parts = zeros(Int, dataobject.lmax - dataobject.lmin + 1, Ncols)

    part_tot = 0
    part_masstot = 0
    if verbose println("Counting...") end
    n, cpus = _level_counts(dataobject.data, dataobject.lmin, dataobject.lmax, cpu_col)
    for ilevel=dataobject.lmin:dataobject.lmax
        i = Int(ilevel-dataobject.lmin+1)
        parts[i,1] = ilevel
        parts[i,2] = n[i]
        cpu_col && (parts[i,3] = cpus[i])
    end

    if cpu_col
        amr_part_table = table(parts[:,1], parts[:,2], parts[:,3], names=[:level, :particles, :cpus])
    else
        amr_part_table = table(parts[:,1], parts[:,2], names=[:level, :particles])
    end

    return amr_part_table

end





# Entries and distinct cpus per level, in one pass over the table. Levels are counted from
# `lmin`; the cpu numbers index a bit matrix, so no per-level filtering of the whole table.
function _level_counts(data, lmin::Integer, lmax::Integer, cpu_col::Bool)
    nlev = Int(lmax - lmin + 1)
    lv = select(data, :level)
    n = zeros(Int, nlev)
    if !cpu_col
        for l in lv
            n[Int(l - lmin + 1)] += 1
        end
        return n, Int[]
    end
    cp = select(data, :cpu)
    seen = falses(nlev, isempty(cp) ? 0 : Int(maximum(cp)))
    for (l, c) in zip(lv, cp)
        i = Int(l - lmin + 1)
        n[i] += 1
        seen[i, Int(c)] = true
    end
    return n, vec(sum(seen, dims=2))
end


function checkforAMR(dataobject::DataSetType)
    if dataobject.lmax == dataobject.lmin
        error("[Mera]: Works only with AMR data!")
    end
end


function dataoverview(dataobject::HydroDataType, verbose::Bool)
    return dataoverview(dataobject, verbose=verbose)
end

"""
    dataoverview(dataobject::HydroDataType; verbose::Bool=true)

Provide a comprehensive overview of hydro simulation data including variable statistics.

# Arguments
- `dataobject::HydroDataType`: Hydro simulation data object
- `verbose::Bool=true`: Control level of output detail

# Returns
- `IndexedTable`: Mass and min/max values for each variable per refinement level

# Description
Analyzes hydro data and provides statistics across AMR levels.
"""
function dataoverview(dataobject::HydroDataType; verbose::Bool=true)

    verbose = checkverbose(verbose)
    nvarh = dataobject.info.nvarh
    lmin = dataobject.lmin
    lmax = dataobject.lmax
    isamr = checkuniformgrid(dataobject, lmax)

    cells_tot = 0
    cells_masstot = 0
    density_var = :rho
    skip_vars = [:cpu, :level, :cx, :cy, :cz]

    if dataobject.info.descriptor.usehydro == true
        if haskey(dataobject.used_descriptors, 1)
            density_var = dataobject.used_descriptors[1]
        end
    end
    names_constr = [Symbol("level")]
    fn = propertynames(dataobject.data.columns)
    for i in fn
        if !in(i, skip_vars)
            if i == density_var
                append!(names_constr, [Symbol("mass")] )
            end
            append!(names_constr, [Symbol("$(i)_min")] )
            append!(names_constr, [Symbol("$(i)_max")] )

        end
    end



    cells = Array{Any,2}(undef, (dataobject.lmax - dataobject.lmin + 1,length(names_constr) ) )
    if verbose println("Calculating...") end
    @showprogress 1 "" for ilevel=lmin:lmax
        cell_iterator = 1

        if isamr
            filtered_level = _subset_table(dataobject.data,
                                     _mask_rows(dataobject.data, (c, i) ->c.level[i]==ilevel))
        else # if uniform grid
            filtered_level = dataobject.data
        end

        cells[Int(ilevel-lmin+1),cell_iterator] = ilevel
        cell_iterator= cell_iterator + 1

        for ifn in fn
            if !in(ifn, skip_vars)
                if ifn == density_var
                    cells_msum = sum(select(filtered_level , density_var)) * (dataobject.boxlen / 2^ilevel)^3
                    #todo: introduce humanize for mass
                    #cells_masstot = cells_masstot + cells_msum
                    cells[Int(ilevel-lmin+1),cell_iterator] = cells_msum
                    cell_iterator= cell_iterator + 1
                    if length(select(filtered_level, density_var)) != 0
                        rho_minmax = reduce((min = min, max = max), filtered_level, select=density_var)
                        rhomin= rho_minmax.min
                        rhomax= rho_minmax.max
                    else
                        rhomin= 0.
                        rhomax= 0.
                    end
                    cells[Int(ilevel-lmin+1),cell_iterator] = rhomin
                    cell_iterator= cell_iterator + 1
                    cells[Int(ilevel-lmin+1),cell_iterator] = rhomax
                    cell_iterator= cell_iterator + 1

                else
                    if length(select(filtered_level, ifn)) != 0
                        value_minmax = reduce((min = min, max = max), filtered_level, select=ifn)
                        valuemin = value_minmax.min
                        valuemax = value_minmax.max
                    else
                        valuemin = 0.
                        valuemax = 0.
                    end
                    cells[Int(ilevel-lmin+1),cell_iterator] = valuemin
                    cell_iterator= cell_iterator + 1
                    cells[Int(ilevel-lmin+1),cell_iterator] = valuemax
                    cell_iterator= cell_iterator + 1
                end
            end
        end

    end


    hydro_overview_table = table( [cells[:, i ] for i = 1:length(names_constr)]..., names=[names_constr...] )
    return hydro_overview_table
end


function dataoverview(dataobject::GravDataType, verbose::Bool)
    return dataoverview(dataobject, verbose=verbose)
end

"""
    dataoverview(dataobject::GravDataType; verbose::Bool=true)

Get total epot and min/max values of each gravity variable per level.
Returns an IndexedTable summarizing epot and other variables.
"""
function dataoverview(dataobject::GravDataType; verbose::Bool=true)

    verbose = checkverbose(verbose)
    nvarh = length(dataobject.info.gravity_variable_list)
    lmin = dataobject.lmin
    lmax = dataobject.lmax
    isamr = checkuniformgrid(dataobject, lmax)

    cells_tot = 0
    cells_masstot = 0
    epot_var = :epot
    skip_vars = [:cpu, :level, :cx, :cy, :cz]

    if dataobject.info.descriptor.usegravity == true
        if haskey(dataobject.used_descriptors, 1)
            density_var = dataobject.used_descriptors[1]
        end
    end
    names_constr = [Symbol("level")]
    fn = propertynames(dataobject.data.columns)
    for i in fn
        if !in(i, skip_vars)
            if i == epot_var
                append!(names_constr, [Symbol("epot_tot")] )
            end
            append!(names_constr, [Symbol("$(i)_min")] )
            append!(names_constr, [Symbol("$(i)_max")] )

        end
    end



    cells = Array{Any,2}(undef, (dataobject.lmax - dataobject.lmin + 1,length(names_constr) ) )
    if verbose println("Calculating...") end
    @showprogress 1 "" for ilevel=lmin:lmax
        cell_iterator = 1

        if isamr
            filtered_level = _subset_table(dataobject.data,
                                     _mask_rows(dataobject.data, (c, i) ->c.level[i]==ilevel))
        else # if uniform grid
            filtered_level = dataobject.data
        end

        cells[Int(ilevel-lmin+1),cell_iterator] = ilevel
        cell_iterator= cell_iterator + 1

        for ifn in fn
            if !in(ifn, skip_vars)
                if ifn == epot_var
                    # the stored potential is short by boxlen, see `potential` in getvar_gravity.jl
                    cells_msum = sum(select(filtered_level , epot_var)) * dataobject.boxlen
                    #todo: introduce humanize for mass
                    #cells_masstot = cells_masstot + cells_msum
                    cells[Int(ilevel-lmin+1),cell_iterator] = cells_msum
                    cell_iterator= cell_iterator + 1
                    if length(select(filtered_level, epot_var)) != 0
                        epot_minmax = reduce((min = min, max = max), filtered_level, select=epot_var)
                        epotmin= epot_minmax.min * dataobject.boxlen
                        epotmax= epot_minmax.max * dataobject.boxlen
                    else
                        epotmin= 0.
                        epotmax= 0.
                    end
                    cells[Int(ilevel-lmin+1),cell_iterator] = epotmin
                    cell_iterator= cell_iterator + 1
                    cells[Int(ilevel-lmin+1),cell_iterator] = epotmax
                    cell_iterator= cell_iterator + 1
                else
                    if length(select(filtered_level, ifn)) != 0
                        value_minmax = reduce((min = min, max = max), filtered_level, select=ifn)
                        valuemin = value_minmax.min
                        valuemax = value_minmax.max
                    else
                        valuemin = 0.
                        valuemax = 0.
                    end
                    cells[Int(ilevel-lmin+1),cell_iterator] = valuemin
                    cell_iterator= cell_iterator + 1
                    cells[Int(ilevel-lmin+1),cell_iterator] = valuemax
                    cell_iterator= cell_iterator + 1
                end
            end
        end

    end


    grav_overview_table = table( [cells[:, i ] for i = 1:length(names_constr)]..., names=[names_constr...] )
    return grav_overview_table
end



"""
    dataoverview(dataobject::ClumpDataType)

Get the extrema (min/max) of each variable in the clump database.
Returns an IndexedTable with extrema per variable.
"""
function dataoverview(dataobject::ClumpDataType)
    fn = propertynames(dataobject.data.columns)
    Ncolumns = length(fn)
    values = Array{Any}(undef, Ncolumns+1, 2)
    values[1,1] = "min"
    values[1,2] = "max"
    for i = 1:Ncolumns
        col = select(dataobject.data, fn[i])
        # an empty table gives (Inf, -Inf), as the running extrema did before
        lo, hi = isempty(col) ? (Inf, -Inf) : extrema(col)
        values[i+1, 1] = lo
        values[i+1, 2] = hi
    end
    column_names = [Symbol("extrema")]
    append!(column_names, fn )

    clump_overview_table = table( [values[k, : ] for k = 1:(Ncolumns+1) ]...,names=collect(column_names) )
    return clump_overview_table
end




function dataoverview(dataobject::PartDataType, verbose::Bool)
    return dataoverview(dataobject, verbose=verbose)
end

"""
    dataoverview(dataobject::PartDataType; verbose::Bool=true)

Get the min/max value of each particle variable per AMR level.
Returns an IndexedTable summarizing min/max per level.
"""
function dataoverview(dataobject::PartDataType; verbose::Bool=true)

    verbose = checkverbose(verbose)
    lmin = dataobject.lmin
    lmax = dataobject.lmax
    isamr = checkuniformgrid(dataobject, lmax)

    parts_tot = 0
    parts_masstot = 0
    skip_vars = [:cpu, :level]
    fn = propertynames(dataobject.data.columns)
    #fn = convert(Array{String,1}, fn) #todo delte
    names_constr = [Symbol("level")]
    if verbose println("Calculating...") end
    for i in fn
        if !in(i, skip_vars)
            append!(names_constr, [Symbol("$(i)_min")] )
            append!(names_constr, [Symbol("$(i)_max")] )

        end
    end


    parts = Array{Any,2}(undef, (dataobject.lmax - dataobject.lmin + 1,length(names_constr) ) )
    #@showprogress 1 "Searching..."
    for ilevel=lmin:lmax
        part_iterator = 1

        if isamr
            filtered_level = _subset_table(dataobject.data,
                                     _mask_rows(dataobject.data, (c, i) ->c.level[i]==ilevel))
        else # if uniform grid
            filtered_level = dataobject.data
        end

        parts[Int(ilevel-lmin+1),part_iterator] = ilevel
        part_iterator= part_iterator + 1

        for ifn in fn
            if !in(ifn, skip_vars)
                if length(select(filtered_level, ifn)) != 0
                    value_minmax = reduce((min = min, max = max), filtered_level, select=ifn)
                    valuemin = value_minmax.min
                    valuemax = value_minmax.max
                else
                    valuemin = 0.
                    valuemax = 0.
                end
            parts[Int(ilevel-lmin+1),part_iterator] = valuemin
            part_iterator= part_iterator + 1
            parts[Int(ilevel-lmin+1),part_iterator] = valuemax
            part_iterator= part_iterator + 1
            end
        end

    end

    particle_overview_table = table( [parts[:, i ] for i = 1:length(names_constr)]..., names=[names_constr...] )
    return particle_overview_table
end





"""
    checkoutputs(path="./"; verbose=true) -> CheckOutputNumberType

List the outputs of the simulation in the folder `path`: every folder named `output_` and a number.

Returns an object with the fields
- `outputs`: the numbers of the outputs that hold an info file, so Mera can read them,
- `miss`: the numbers of the folders without an info file, left by a run that stopped while writing,
- `path`: the folder that was searched.

`verbose=false` returns the lists without printing the summary.

```julia
N = checkoutputs("/path/to/simulation");
N.outputs           # e.g. [1, 2, 3]
N.miss
```

See also [`checksimulations`](@ref), [`getinfo`](@ref).
"""
function checkoutputs(path::String="./"; verbose::Bool=true)
    verbose = checkverbose(verbose)
    strip(path) == "" && (path = "./")

    found = CheckOutputNumberType(Int[], Int[], path)
    for folder in readdir(path)
        m = match(r"^output_(\d+)$", folder)
        (m === nothing || !isdir(joinpath(path, folder))) && continue
        number = parse(Int, m[1])
        push!(isfile(createpath(number, path).info) ? found.outputs : found.miss, number)
    end
    sort!(found.outputs); sort!(found.miss)

    verbose && println(_outputs_summary(found), "\n")
    return found
end

function _outputs_summary(N::CheckOutputNumberType)
    isempty(N.outputs) && isempty(N.miss) && return "Outputs - 0"
    between = isempty(N.outputs) ? "" : " betw. $(minimum(N.outputs)):$(maximum(N.outputs))"
    return "Outputs - existing: $(length(N.outputs))$between - missing: $(length(N.miss))"
end

"""
    checksimulations(path="./"; verbose=true, filternames=String[]) -> Dict

List every simulation in the folder `path` with the outputs it holds.

[`checkoutputs`](@ref) looks at one simulation, this function at a folder of them: the view you
want when a project folder holds many runs and you need to know what is on the disk before loading
anything. Subfolders without outputs are left out, and so are those named in `filternames`.

Returns a dictionary that counts the simulations from 1, like the printed list. Each entry has the
name of the folder, `name`, and the result of `checkoutputs`, `N`. `verbose=false` returns it
without printing the list.

```julia
sims = checksimulations("/data/simulations");            # every run in this folder
sims[1].name, sims[1].N.outputs
checksimulations("/data", filternames=["old_tests"]);    # without this subfolder
```

See also [`checkoutputs`](@ref), [`storageoverview`](@ref).
"""
function checksimulations(path::String="./"; verbose::Bool=true, filternames=String[])
    verbose = checkverbose(verbose)

    sims = Dict()
    for folder in readdir(path)
        (startswith(folder, ".") || folder in filternames || !isdir(joinpath(path, folder))) && continue
        N = try
            checkoutputs(joinpath(path, folder); verbose=false)
        catch e
            e isa Base.IOError || rethrow()              # a folder that this user may not read
            continue
        end
        isempty(N.outputs) && isempty(N.miss) || (sims[length(sims) + 1] = (name=folder, N=N))
    end

    if verbose
        isempty(sims) && println("no simulation data found")
        width = maximum(length(sim.name) for sim in values(sims); init=0)
        for i in 1:length(sims)
            println("Sim $i \t", rpad(sims[i].name, width), "\t - ", _outputs_summary(sims[i].N))
        end
        println()
    end
    return sims
end








# Physical simulation time, cosmology-aware.
# Non-cosmological run: info.time is proper code time → scale as before.
# Cosmological run:      info.time is conformal time (and negative); the only
#                        meaningful clock is the age of the universe at aexp, so
#                        we return that age converted to `unit`. `:standard` maps
#                        to seconds (CGS) since code-unit time is not meaningful
#                        for a cosmological snapshot.
function _gettime(info::InfoType, unit::Symbol)
    unit = _unit_name(:time, unit)
    if iscosmological(info)
        age_gyr = cosmology(info).age_Gyr
        unit === :Gyr && return age_gyr
        unit === :Myr && return age_gyr * 1.0e3
        unit === :yr  && return age_gyr * 1.0e9
        (unit === :s || unit === :standard) && return age_gyr * 1.0e9 * info.constants.yr
        error("gettime: unit :$unit not supported for cosmological runs (use :Gyr, :Myr, :yr, :s, :SI, :cgs).")
    else
        return info.time * getunit(info, unit)
    end
end

"""
    gettime(output::Real, path::String="./", unit::Symbol=:standard) -> Float64
    gettime(data, unit::Symbol=:standard) -> Float64

Return the time of a snapshot, in any time unit.

For a run without cosmology this is the simulation time. For a cosmological run (see
[`iscosmological`](@ref)) RAMSES stores a conformal time, so `gettime` returns the age of the
universe at the snapshot's scale factor instead, from [`cosmology`](@ref).

# Arguments
- `output`: an output number, read from `path` (a keyword or the second argument, default `"./"`).
- `data`: an `InfoType` from [`getinfo`](@ref), or any Mera data object.
- `unit::Symbol = :standard`: the unit of the result, e.g. `:Myr`, or `:SI` for seconds; also a
  keyword. `:standard` means code units, and seconds for a cosmological run, which supports only
  `:Gyr`, `:Myr`, `:yr` and seconds.

# Examples
```julia
julia> gettime(info, :Myr)

julia> gettime(gas, :Gyr)

julia> gettime(300, "path/to/simulation", :Myr)    # without loading anything first
```

See also [`getinfo`](@ref), [`cosmology`](@ref).
"""
function gettime(output::Real; path::String="./", unit::Symbol=:standard)
    info = getinfo(output, path, verbose=false)
    return _gettime(info, unit)
end

function gettime(dataobject::DataSetType; unit::Symbol=:standard)
    return _gettime(dataobject.info, unit)
end

function gettime(dataobject::InfoType; unit::Symbol=:standard)
    return _gettime(dataobject, unit)
end

# Positional convenience wrappers
gettime(output::Real, path::String, unit::Symbol) = gettime(output; path=path, unit=unit)
gettime(dataobject::DataSetType, unit::Symbol) = gettime(dataobject; unit=unit)
gettime(dataobject::InfoType, unit::Symbol) = gettime(dataobject; unit=unit)

# ---- overviewplot: a one-figure visual statistics summary of a loaded object -------------
# Companion to the textual `amroverview`/`dataoverview`. Computes everything in a single
# vectorized pass (no per-level table filter), then renders via the Makie extension.
"""
    overviewplot(dataobject; size=nothing) -> Makie figure

Visual statistics overview of a **loaded** object (needs a Makie backend: `using CairoMakie`).

- **Hydro / AMR:** cells per level, mass per level, the mass-weighted density PDF, and the ρ–T phase
  diagram (when a temperature is available).
- **Gravity / AMR:** cells per level, the acceleration |a| and potential distributions, and the
  |a|–potential relation.
- **Particles:** the per-family census, the mass distribution, the projected x–y density, and the
  speed distribution.

All panels use [`getvar`](@ref) (physical units, derived fields) and are computed in one pass over the
cells/particles, the visual companion to [`amroverview`](@ref) / [`dataoverview`](@ref).
"""
overviewplot(dataobject::DataSetType; kwargs...) = _plot_overview(dataobject; kwargs...)
_plot_overview(dataobject; kwargs...) =
    error("overviewplot needs a Makie backend. Load one first: `using CairoMakie` (or GLMakie).")
