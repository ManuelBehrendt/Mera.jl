getparticles(dataobject::InfoType, var::Symbol; kwargs...) = getparticles(dataobject; vars=[var], kwargs...)
getparticles(dataobject::InfoType, vars::Array{Symbol,1}; kwargs...) = getparticles(dataobject; vars=vars, kwargs...)

"""
    getparticles(info::InfoType; vars=[:all], kwargs...) -> PartDataType
    getparticles(info::InfoType, var::Symbol; kwargs...) -> PartDataType
    getparticles(info::InfoType, vars::Vector{Symbol}; kwargs...) -> PartDataType

Load the particles of a RAMSES output (dark matter, stars, sinks, tracers) into a table in memory.

Each row is one particle: its position, its identity and one column per particle variable, in
code units. The output files are read in parallel. Particles outside the box, which runs without
periodic boundaries can hold close to its edges, are not loaded; a message gives their number.

# Arguments
- `info::InfoType`: the output to read, from [`getinfo`](@ref).
- `var`, `vars`: the variables to load, in any order. `:all` (the default) loads every particle
  variable of the output, listed in `info.particles_variable_list`: `:vx`, `:vy`, `:vz`, `:mass`,
  `:birth`, and what else the run wrote, e.g. `:metals`, `:potential` or, with Monte-Carlo
  tracers, `:partp` (for a star tracer the `:id` of its star). `:cpu` adds the number of the file
  each particle came from. A name that the output does not have gives a warning, or an error if
  there is no other.

# Keywords
Selection:
- `xrange`, `yrange`, `zrange`: `[min, max]` of the region to read, in `range_unit` and relative
  to `center`. `missing` (the default) means the full extent.
- `center = [0, 0, 0]`: the origin of the ranges, in `range_unit`. `[:bc]` is the box centre;
  single components can be `:bc`, e.g. `[:bc, :bc, 12.0]`.
- `range_unit::Symbol = :standard`: the unit of the ranges and the centre. `:standard` means
  fractions of the box (0 to 1); any length unit in `info.scale` works, e.g. `:kpc` or `:pc`.
- `stars::Bool = true`: `false` drops the star particles. They are found by `:family == 2` in
  current RAMSES outputs and by `:birth != 0` in older ones, so that column must be loaded.
- `subsample::Real = 1.0`: read only every n-th output file, with n = 1/`subsample`. Each file
  holds one part of the box, so the result is a patchy subset, not a random sample: use it for
  quick looks at very large runs.
- `lmax`: has no effect, every particle is read; a warning says so if it is set. The `lmax` of
  `myargs` is meant for the cells and gives no warning.

Output and performance:
- `max_threads::Int = Threads.nthreads()`: the most threads to use for reading.
- `presorted::Bool = true`: sort the table by position and identity, which makes later
  selections faster.
- `verbose::Bool = true`: print a summary of what is read.
- `show_progress::Bool = true`: show a progress bar.
- `print_filenames::Bool = false`: print each file name as it is read.
- `myargs::ArgumentsType`: set the ranges, `center`, `range_unit`, `verbose` and
  `show_progress` in one object. A keyword given directly takes precedence.

# Returns
A `PartDataType` with
- `data`: the table, with the columns `:level`, `:x`, `:y`, `:z`, `:id` (in current outputs
  also `:family` and `:tag`) and then the variables;
- `info`, `scale`: the simulation information and its unit scales;
- `lmin`, `lmax`, `boxlen`, `ranges`: the levels and the region that were read;
- `selected_partvars`, `used_descriptors`: the options used.

Derived quantities, ages and units come from [`getvar`](@ref), not from the table.

# Examples
```julia
julia> info = getinfo(300, "path/to/simulation");

julia> part = getparticles(info);                       # every variable, the whole box

julia> part = getparticles(info, [:mass, :birth]);      # two variables

julia> propertynames(part.data.columns)
(:level, :x, :y, :z, :id, :family, :tag, :mass, :birth)

julia> dm = getparticles(info; stars=false, xrange=[-10, 10], yrange=[-10, 10],
                         zrange=[-2, 2], center=[:bc], range_unit=:kpc);   # no stars, a slab

julia> getvar(part, :age, :Myr)                         # stellar ages
```

See also [`getinfo`](@ref), [`getvar`](@ref), [`subregion`](@ref), [`projection`](@ref),
[`gethydro`](@ref).
"""
function getparticles( dataobject::InfoType;
                    lmax::Real=dataobject.levelmax,
                    vars::Array{Symbol,1}=[:all],            # Default: read all available variables
                    stars::Bool=true,
                    xrange::Array{<:Any,1}=[missing, missing],
                    yrange::Array{<:Any,1}=[missing, missing],
                    zrange::Array{<:Any,1}=[missing, missing],
                    center::CenterType=[0., 0., 0.],
                    range_unit::Symbol=:standard,
                    presorted::Bool=true,
                    print_filenames::Bool=false,
                    verbose::Bool=true,
                    show_progress::Bool=true,
                    max_threads::Int=Threads.nthreads(),
                    subsample::Real=1.0,                     # read only ~this fraction of CPU files (1.0 = all); for very large runs
                    myargs::ArgumentsType=ArgumentsType(),
                    kwargs... )

    # Multi-code: a non-RAMSES info delegates to its registered particle frontend.
    # Extra keyword arguments (e.g. families= for the GADGET family) are passed through;
    # the native RAMSES path rejects leftovers so misspelled keywords still fail loudly.
    rdr = _reader_by_simcode(dataobject.simcode)
    if rdr !== nothing && rdr.code !== :ramses
        haskey(rdr.funcs, :particles) || _capability_error(rdr, :particles, "getparticles")
        # `myargs` must be applied BEFORE delegating: the block that folds it into the plain
        # keywords sits further down, on the RAMSES-only path (as in gethydro).
        if !(myargs.xrange === missing) && isequal(xrange, [missing, missing]) xrange = myargs.xrange end
        if !(myargs.yrange === missing) && isequal(yrange, [missing, missing]) yrange = myargs.yrange end
        if !(myargs.zrange === missing) && isequal(zrange, [missing, missing]) zrange = myargs.zrange end
        if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
        if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
        if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end
        if !(myargs.show_progress === missing) && isequal(show_progress, true) show_progress = myargs.show_progress end
        if !(myargs.lmax === missing) && isequal(lmax, dataobject.levelmax) lmax = myargs.lmax end
        verbose = checkverbose(verbose)
        show_progress = checkprogress(show_progress)

        # The other named keywords never reach `kwargs...` either. Hand on the ones the reader
        # declares; refuse a value the caller set that the reader cannot honour, instead of
        # dropping it in silence (`stars=false` used to return the stars). A progress bar is
        # cosmetic, so it is only skipped where the reader has none.
        f = rdr.funcs[:particles]
        named = Dict{Symbol,Any}()
        _accepts_kw(f, :show_progress) && (named[:show_progress] = show_progress)
        for (k, v, default) in ((:stars, stars, true), (:lmax, lmax, dataobject.levelmax),
                                (:presorted, presorted, true), (:print_filenames, print_filenames, false),
                                (:max_threads, max_threads, Threads.nthreads()), (:subsample, subsample, 1.0))
            if _accepts_kw(f, k)
                named[k] = v
            elseif v != default
                throw(ArgumentError("getparticles: `$k=$v` is not supported by the $(rdr.name) " *
                                    "reader. Drop it" * (k === :stars ? ", and select particle " *
                                    "types with the reader's own keyword." : ".")))
            end
        end
        # `vars` is a NAMED parameter here, so it never reaches `kwargs...` — forwarding only
        # `kwargs` would silently drop it and hand back every column. Translate the RAMSES spelling
        # (`[:all]`, a vector) to the frontend's (`:all`, a symbol) on the way through.
        return f(dataobject; xrange=xrange, yrange=yrange, zrange=zrange,
                 center=center, range_unit=range_unit, verbose=verbose,
                 vars=(vars == [:all] ? :all : vars), named..., kwargs...)
    end
    isempty(kwargs) || error("[Mera]: getparticles: unsupported keyword argument(s) for RAMSES data: " *
                             join(keys(kwargs), ", ") * ".")

    # ===== ARGUMENT OVERRIDE SECTION =====
    # Allow myargs struct to override individual function arguments
    # This provides a convenient way to pass multiple arguments at once
    # (myargs.lmax is meant for cells; particles have no coarser level to be read at)
    if !(myargs.xrange === missing) && isequal(xrange, [missing, missing]) xrange = myargs.xrange end
    if !(myargs.yrange === missing) && isequal(yrange, [missing, missing]) yrange = myargs.yrange end
    if !(myargs.zrange === missing) && isequal(zrange, [missing, missing]) zrange = myargs.zrange end
    if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
    if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end
    if !(myargs.show_progress === missing) && isequal(show_progress, true) show_progress = myargs.show_progress end

    # ===== INITIALIZATION AND VALIDATION =====
    verbose = checkverbose(verbose)                    # Validate and normalize verbose setting
    show_progress = checkprogress(show_progress)
    printtime("Get particle data: ", verbose)         # Print timestamp if verbose mode
    checkfortype(dataobject, :particles)              # Verify dataobject contains particle data

    # ===== PARALLEL PROCESSING NOTIFICATION =====
    if max_threads > 1
        if verbose
            println("Using threaded processing with $max_threads threads")
        end
    end

    # ===== SIMULATION PARAMETERS SETUP =====
    # NOTE: an `lmax` level cap is not yet implemented for particles (unlike gethydro/getgravity).
    # Warn rather than silently ignore a user-supplied value, then load the full level range.
    if lmax != dataobject.levelmax
        @warn "getparticles: the `lmax` level cap is not yet supported for particles; loading the full level range (lmax=$(dataobject.levelmax)). The `lmax` argument is currently ignored."
    end
    lmax = dataobject.levelmax
    isamr = checkuniformgrid(dataobject, lmax)         # Check if data is AMR or uniform grid
    #time = dataobject.time

    # ===== WHAT TO READ =====
    keycols = [:level, :x, :y, :z, :id, :family, :tag]   # in every table, which is sorted by them
    isamr || filter!(!=(:level), keycols)
    dataobject.descriptor.pversion > 0 || filter!(!in((:family, :tag)), keycols)
    varcols, read_cpu = _particle_variables(dataobject, vars, keycols, verbose)
    cols = [keycols; read_cpu ? [:cpu] : Symbol[]; varcols]
    ranges = prepranges(dataobject, range_unit, verbose, xrange, yrange, zrange, center)
    files = _subsample_files(_files_in_region(dataobject, ranges; drift=1), subsample)

    # ===== READING =====
    ensure_optimal_io!(dataobject, verbose=false)        # I/O settings that suit this simulation
    if verbose && max_threads > 1
        println("Processing $(length(files)) CPU files using $max_threads threads")
    end
    found = getparticledata(dataobject, cols, files, ranges; max_threads, show_progress, print_filenames)
    if verbose
        nfound, nlisted = length(first(found)), _particles_listed(dataobject)
        @printf "Found %e particles\n" nfound
        if ranges == [0., 1., 0., 1., 0., 1.] && subsample >= 1 && nlisted > nfound
            println("$(nlisted - nfound) more lie outside the box and are not loaded")
        end
    end

    data = presorted ? sorted_table(found...; names=cols, pkey=keycols, max_threads=max_threads) :
                       table(found...; names=cols, presorted=false, copy=false)

    # ===== APPLY stars=false FILTER (if requested) =====
    # The `stars` kwarg was historically plumbed through the reader stack
    # but never actually applied -- it was a no-op flag.  This block makes
    # it functional:
    #   - New format (pversion > 0): drop rows with family == 2 (RAMSES
    #     star family code).
    #   - Legacy format (pversion == 0, no :family column): drop rows with
    #     birth != 0 (legacy convention: DM has birth == 0, stars have a
    #     non-zero formation time, a negative one in cosmological runs).
    # If neither column is present in the loaded variable subset (e.g. a
    # legacy output read with vars=[:vx]) the filter is skipped --
    # without family/birth there is no way to identify stars at this
    # stage.  Memory cost: stars are read and then discarded; acceptable
    # for the simple-correctness fix.  A future optimisation could push
    # the filter into _read_particle_file for true read-time skipping.
    if !stars && length(data) > 0
        col_names = propertynames(data.columns)
        if :family in col_names
            data = _subset_table(data,
                           _mask_rows(data, (c, i) -> c.family[i] != 2))
        elseif :birth in col_names
            data = _subset_table(data,
                           _mask_rows(data, (c, i) -> c.birth[i] == 0.0))
        else
            @warn "getparticles(stars=false): cannot identify stars without a :family or :birth column in the loaded vars — the star filter was skipped (all particles returned). Add :family (or :birth) to `vars` to enable it."
        end
    end

    # ===== MEMORY USAGE REPORT =====
    printtablememory(data, verbose)

    # ===== RESULT PACKAGING =====
    partdata = PartDataType()
    partdata.data = data
    partdata.info = dataobject
    partdata.lmin = dataobject.levelmin
    partdata.lmax = lmax
    partdata.boxlen = dataobject.boxlen
    partdata.ranges = ranges
    partdata.selected_partvars = cols
    partdata.used_descriptors = Dict()
    partdata.scale = dataobject.scale
    return partdata
end

"""
    _particle_variables(info, vars, keycols, verbose) -> (varcols, read_cpu)

Internal. The variables that `vars` asks for, as column names in the order of the files, and whether
it asks for the file numbers (`:cpu`). `:varN` is the N-th name of `info.particles_variable_list`.
The key columns are read in any case and need no name here.
"""
function _particle_variables(info, vars, keycols, verbose)
    list = info.particles_variable_list
    function column(name)
        name === :metallicity && return :metals
        number = match(r"^var(\d+)$", string(name))
        return number === nothing || name in list ? name : get(list, parse(Int, number[1]), name)
    end
    everything = :all in vars
    read_cpu   = :cpu in vars || :varn1 in vars
    varcols    = [v for v in list if !(v in keycols) && (everything || v in column.(vars))]

    known   = (:all, :cpu, :varn1, :level, :x, :y, :z, :id, :family, :tag, list...)
    unknown = filter(name -> !(column(name) in known), vars)
    if !isempty(unknown)
        text = "[Mera]: this output has no particle variable $(join(repr.(unknown), ", ")). " *
               "Available: $(join(repr.(setdiff(list, keycols)), ", "))."
        length(unknown) == length(vars) ? error(text) : @warn text
    end

    if verbose
        index = [findfirst(==(v), list) for v in varcols]
        println("Key vars=", Tuple(keycols))
        println("Using var(s)=", Tuple([read_cpu ? [-1] : Int[]; index]), " = ",
                Tuple([read_cpu ? [:cpu] : Symbol[]; varcols]), " ")
        println()
    end
    return varcols, read_cpu
end
