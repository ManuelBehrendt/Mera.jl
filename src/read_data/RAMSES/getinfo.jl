"""
    getinfo([output::Real]; path::String="", namelist::String="", verbose::Bool=true)

Return simulation overview metadata (an `InfoType`) for a RAMSES output. It inspects
info, descriptor and header files (hydro / gravity / particles / RT / clumps), parses
the namelist when available, gathers compile + build information, and collects basic
cosmological units & scaling factors.

Call patterns:

```julia
info = getinfo(42)                       # current directory, output 42
info = getinfo(42, "/sim")               # output 42 in the folder /sim
info = getinfo(output=42, path="/sim")   # the same with keywords
info = getinfo("/sim"; output=42)        # path first
info = getinfo("/sim")                   # output 1, or the only one in the folder
```

[`checkoutputs`](@ref) lists the output numbers in a folder.

Set `verbose=false` to suppress the textual summary. The returned object exposes
fields like `descriptor`, `grid_info`, `part_info`, `scale`, and helper accessors
(`namelist(info)`, `makefile(info)`, `timerfile(info)`, etc.).

This is the starting point of almost every workflow, because `gethydro`, `getparticles`,
`getgravity` and the rest all take the `InfoType` it returns. It reads headers only and
never touches cell or particle data.

For a first impression of an unfamiliar output rather than an object to work with, see
[`quicklook`](@ref): it reports the same header facts and then reads a budgeted sample to
add projections along all three axes, a phase diagram and a mass budget. Use `getinfo` in
a script, `quicklook` when you open a directory and want to know what is in it.

`code = :auto` detects which simulation code wrote the output; give it, e.g. `code=:ramses`, to
skip the detection.
"""
function getinfo end

function getinfo(output::Real; path::String="", namelist::String="", code::Symbol=:auto, verbose::Bool=true, kwargs...)
    return getinfo(; output=output, path=path, namelist=namelist, code=code, verbose=verbose, kwargs...)
end

function getinfo(output::Real, path::String; namelist::String="", code::Symbol=:auto, verbose::Bool=true, kwargs...)
    return getinfo(; output=output, path=path, namelist=namelist, code=code, verbose=verbose, kwargs...)
end

function getinfo(path::String; output::Union{Real,Nothing}=nothing, namelist::String="", code::Symbol=:auto,
                 verbose::Bool=true, kwargs...)
    return getinfo(; output=output, path=path, namelist=namelist, code=code, verbose=verbose, kwargs...)
end

function getinfo(; output::Union{Real,Nothing}=nothing, path::String="", namelist::String="", code::Symbol=:auto,
                 verbose::Bool=true, kwargs...)
    verbose = checkverbose(verbose)

    # Multi-code front controller: detect (or honour code=) the simulation code, then
    # delegate to the registered frontend. RAMSES is the built-in default below.
    # Extra keyword arguments (e.g. unit_length= for the GADGET/PLUTO frontends) are
    # passed through to the frontend; the native RAMSES path rejects leftovers so
    # misspelled keywords still fail loudly.
    folder = path == "" ? pwd() : path
    resolved = code === :auto ? detect_simcode(folder) : code
    output === nothing && (output = _default_output(resolved, folder))
    if resolved !== :ramses
        rdr = _reader(resolved)
        haskey(rdr.funcs, :info) || _capability_error(rdr, :info, "getinfo")
        info = rdr.funcs[:info](round(Int, output), folder; verbose=verbose, kwargs...)
        # Composition is not part of any snapshot format. Whatever the reader could not determine is
        # still at the RAMSES convention, X = 0.76 with mu = 1/X, and quantities built on it (:nH,
        # and :T in Kelvin) inherit that. Saying so once turns a silent assumption into a stated one;
        # a reader that DID find a value (FLASH reads eos_singlespeciesa) shows a different mu here.
        _composition_notice(info, verbose)
        return info
    end
    isempty(kwargs) || error("[Mera]: getinfo: unsupported keyword argument(s) for RAMSES data: " *
                             join(keys(kwargs), ", ") * ".")

    printtime("",verbose)

    info = InfoType()   # predeclare InfoType
    info.descriptor = DescriptorType()
    info.files_content = FilesContentType()

    info.output     = output
    info.path       = joinpath(pwd(), path) # store full path
    info.simcode    = "RAMSES"
    info.Narraysize = 0

    createpath!(info, namelist=namelist)    # create path to the files
    readinfofile!(info)     # infofile overview
    createconstants!(info)  # predefined constants (create before scales)
    createscales!(info)     # get predefined scales and the corresponding cgs units

    readnamelistfile!(info) # read namelist, check for ASCII file

    readamrfile1!(info)     # amr overview
    readhydrofile1!(info)   # hydro overview
    isgravityfile1!(info)   # gravity overview
    readparticlesfile1!(info)   # particles overview
    readrtfile1!(info)      # rt overview
    _rt_composition!(info)  # an RT run states its composition: use it for :nH and the constant μ
    readclumpfile1!(info)   # clumps overview

    readsinkfile1!(info)    # sinks overview



    readtimerfile!(info)      # check for timer-file
    readcompilationfile!(info)  # compilation overview
    readmakefile!(info)       # check for makefile
    readpatchfile!(info)      # check for patchfile

    printsimoverview(info, verbose) # print overview on screen
    return info
end



# ============================================
# 'getinfo' related functions
# ============================================

# The output that `getinfo` reads when it is not told one: 1, or the only one of a folder with a single
# output.
function _default_output(code::Symbol, folder::String)
    code === :ramses && (!isdir(folder) || isfile(createpath(1, folder).info)) && return 1
    list = get(_reader(code).funcs, :outputs, nothing)
    numbers = list === nothing ? Int[] : list(folder)
    return length(numbers) == 1 ? only(numbers) : 1
end

# What a folder holds, to end the message about an output that is not there.
function _outputs_there(folder::String)
    isdir(folder) || return ""
    numbers = checkoutputs(folder; verbose=false).outputs
    isempty(numbers) || return " The folder holds " * (length(numbers) > 12 ?
        "$(length(numbers)) outputs, $(first(numbers)) to $(last(numbers))." : "output(s) $(join(numbers, ", ")).")
    parts = splitpath(abspath(folder))                       # with or without a slash at the end
    m = match(r"^output_(\d+)$", last(parts))
    return m === nothing ? " The folder holds no complete RAMSES output." :
           " This is the folder of one output; the path is that of the folder around it: " *
           "getinfo($(parse(Int, m[1])), $(repr(joinpath(parts[1:end-1]...))))."
end

function readinfofile!(dataobject::InfoType)
    isfile(dataobject.fnames.info) || error("[Mera]: File or folder does not exist: " *
                                            "$(dataobject.fnames.info) !" * _outputs_there(dataobject.path))
    mtime = Dates.unix2datetime(stat(dataobject.fnames.info).mtime)
    ctime = Dates.unix2datetime(stat(dataobject.fnames.info).ctime)

    f = open(dataobject.fnames.info)
    lines = readlines(f)

    # the header is parsed by fixed line index (lines[1..20]); guard against a truncated/malformed
    # info file with a clear message instead of an opaque BoundsError deep in the parse.
    length(lines) >= 20 || error("[Mera]: malformed or truncated info file $(dataobject.fnames.info): expected at least 20 header lines, found $(length(lines)).")

    ncpu      = parse(Int32, rsplit(lines[1],"=")[2] )
    ndim      = parse(Int32, rsplit(lines[2],"=")[2] )
    levelmin  = parse(Int32, rsplit(lines[3],"=")[2] )
    levelmax  = parse(Int32, rsplit(lines[4],"=")[2] )

    dataobject.grid_info = GridInfoType() #0,0,0,0,0,0,0,0,zeros(Float64, ncpu+1) ,falses(ncpu) )
    dataobject.grid_info.bound_key = zeros(Float64, ncpu+1)
    dataobject.grid_info.cpu_read = falses(ncpu)
    dataobject.grid_info.ngridmax  = parse(Int32, rsplit(lines[5],"=")[2] )
    dataobject.grid_info.nstep_coarse = parse(Int32, rsplit(lines[6],"=")[2] )

    boxlen    = parse(Float64, rsplit(lines[8],"=")[2] )
    time      = parse(Float64, rsplit(lines[9],"=")[2] )
    aexp      = parse(Float64, rsplit(lines[10],"=")[2] )
    H0        = parse(Float64, rsplit(lines[11],"=")[2] )
    omega_m   = parse(Float64, rsplit(lines[12],"=")[2] )
    omega_l   = parse(Float64, rsplit(lines[13],"=")[2] )
    omega_k   = parse(Float64, rsplit(lines[14],"=")[2] )
    omega_b   = parse(Float64, rsplit(lines[15],"=")[2] )

    unit_l    = parse(Float64, strip(rsplit(lines[16],"=")[2]) )
    unit_d    = parse(Float64, strip(rsplit(lines[17],"=")[2]) )
    unit_t    = parse(Float64, strip(rsplit(lines[18],"=")[2]) )
    unit_v    = unit_l / unit_t
    unit_m    = unit_d * unit_l^3

    ordering = _ramses_ordering(lines[20])

    if  ndim != 3
      error("[Mera]: Program only works with 3D data!")
    end

    if ordering === :bisection
      # ordering='bisection': the file lists each rank's box instead of Hilbert walls. NaN walls
      # tell the readers to read every file (they select files by Hilbert keys otherwise).
      fill!(dataobject.grid_info.bound_key, NaN)
    else
      dataobject.grid_info.bound_key[1]   = parse( Float64, split(lines[22])[2] )
      for i = 1:ncpu
        dataobject.grid_info.bound_key[i+1] = parse( Float64, split(lines[21+i])[3] )
      end
    end
    close(f)

    dataobject.ndim       = ndim
    #dataobject.grid_info  = grid_info
    dataobject.mtime      = mtime
    dataobject.ctime      = ctime
    dataobject.ncpu       = ncpu
    dataobject.levelmin   = levelmin
    dataobject.levelmax   = levelmax

    dataobject.boxlen     = boxlen
    dataobject.time       = time
    dataobject.aexp       = aexp
    dataobject.H0         = H0
    dataobject.omega_m    = omega_m
    dataobject.omega_l    = omega_l
    dataobject.omega_k    = omega_k
    dataobject.omega_b    = omega_b
    dataobject.unit_l     = unit_l
    dataobject.unit_d     = unit_d
    dataobject.unit_m     = unit_m
    dataobject.unit_v     = unit_v
    dataobject.unit_t     = unit_t

    return dataobject
end


function readamrfile1!(dataobject::InfoType)
    dataobject.amr = true

    if  !isfile(dataobject.fnames.amr * "out00001")
      dataobject.amr = false
      #println()
      #error("""[Mera]:  File or folder does not exist: $(dataobject.fnames.amr * "out00001")!""")
    else

        f = FortranFile(dataobject.fnames.amr * "out00001")
        #read(f) # ncpu    = read(f, Int32)
        #read(f) # ndim    = read(f, Int32)
        skiplines(f, 2)
        dataobject.grid_info.nx, dataobject.grid_info.ny, dataobject.grid_info.nz = read(f, Int32,Int32,Int32 )
        dataobject.grid_info.nlevelmax = read(f, Int32)
        dataobject.grid_info.ngridmax  = read(f, Int32)
        dataobject.grid_info.nboundary = read(f, Int32)
        dataobject.grid_info.ngrid_current = read(f, Int32)
        dataobject.grid_info.amr_header = read_amr_header_rest(f, dataobject.grid_info.nlevelmax)
        close(f)
    end
    return dataobject

end

"""
    read_amr_header_rest(f, nlevelmax) -> Dict{Symbol,Any}

The rest of the header of `amr_XXXXX.out00001` after `ngrid_current`, in the record order of
RAMSES's `backup_amr` (`amr/output_amr.f90`): time and time steps, step counters, energy
bookkeeping, cosmology. Kept under the RAMSES variable names so a restartable output can be
written from Mera data. Returns an empty Dict (with a warning) if the header does not have
the expected layout, so `getinfo` never fails because of it.
"""
function read_amr_header_rest(f, nlevelmax::Integer)
    h = Dict{Symbol,Any}()
    try
        h[:boxlen] = read(f, Float64)
        noutput, h[:iout], h[:ifout] = read(f, Int32, Int32, Int32)
        h[:noutput] = noutput
        h[:tout] = read(f, (Float64, noutput))
        h[:aout] = read(f, (Float64, noutput))
        h[:t] = read(f, Float64)
        h[:dtold] = read(f, (Float64, nlevelmax))
        h[:dtnew] = read(f, (Float64, nlevelmax))
        h[:nstep], h[:nstep_coarse] = read(f, Int32, Int32)
        h[:einit], h[:mass_tot_0], h[:rho_tot] = read(f, Float64, Float64, Float64)
        h[:omega_m], h[:omega_l], h[:omega_k], h[:omega_b], h[:h0], h[:aexp_ini], h[:boxlen_ini] =
            read(f, Float64, Float64, Float64, Float64, Float64, Float64, Float64)
        h[:aexp], h[:hexp], h[:aexp_old], h[:epot_tot_int], h[:epot_tot_old] =
            read(f, Float64, Float64, Float64, Float64, Float64)
        h[:mass_sph] = read(f, Float64)
    catch err
        @warn "[Mera]: amr header has an unexpected layout; restart fields not stored" exception = err
        empty!(h)
    end
    return h
end

# Map a RAMSES hydro_file_descriptor variable name to Mera's canonical symbol.
# Works for both descriptor versions (v0 "variable # i: name", v1 "ivar, name, type")
# since both are parsed to the same name symbols. Recognised:
#   density→:rho, velocity_{x,y,z}→:v{x,y,z}, (thermal_)pressure→:p,
#   B_{x,y,z}_{left,right}→:b{x,y,z}_{left,right}.
# Anything else is passed through lower-cased (e.g. :scalar_00, :metallicity).
function _canonical_hydro_name(raw)
    s = lowercase(strip(String(raw)))
    s == "density"                                && return :rho
    s == "velocity_x"                             && return :vx
    s == "velocity_y"                             && return :vy
    s == "velocity_z"                             && return :vz
    (s == "pressure" || s == "thermal_pressure")  && return :p
    m = match(r"^b_([xyz])_(left|right)$", s)
    m !== nothing && return Symbol("b", m.captures[1], "_", m.captures[2])
    return Symbol(s)
end

# A run is MHD (constrained transport) iff its hydro descriptor carries the
# face-centred magnetic field components B_{x,y,z}_{left,right}.
_is_mhd_descriptor(names) =
    any(n -> occursin(r"^b_[xyz]_(left|right)$", lowercase(strip(String(n)))), names)

# Canonical hydro variable_list for an OLD (no-descriptor) 3D RAMSES MHD output. The MHD
# solver adds 6 constrained-transport faces and shifts thermal pressure to index 11 (the
# "+3" being B_right). Matches yt's no-descriptor heuristic (nvar ≥ 11, 3D ⇒ MHD); any
# variables beyond pressure are kept as positional :var12, :var13, …
function _mhd_nodescriptor_varlist(nvarh::Integer)
    vl = [:rho, :vx, :vy, :vz, :bx_left, :by_left, :bz_left, :bx_right, :by_right, :bz_right, :p]
    for i in 12:nvarh
        push!(vl, Symbol("var$i"))
    end
    return vl
end

# Number of Float64 fields after the birth time in a LEGACY particle file (no descriptor): RAMSES
# wrote x, y, z, vx, vy, vz, mass, id, level, then with stars the birth time and, with metals, the
# metallicity. Counted from the record structure of the first file; 0 when unsure.
function _legacy_particle_extras(path::AbstractString)
    isfile(path) || return 0
    lens = Int[]; nstar = 0; npart = 0
    open(path) do io
        while !eof(io)
            n = Int(read(io, Int32))
            length(lens) == 2 && (npart = Int(read(io, Int32)); skip(io, n - 4); read(io, Int32); push!(lens, n); continue)
            length(lens) == 4 && (nstar = Int(read(io, Int32)); skip(io, n - 4); read(io, Int32); push!(lens, n); continue)
            skip(io, n); read(io, Int32); push!(lens, n)
        end
    end
    nextra = length(lens) - 18                 # 8 header records, 9 fixed fields, the birth time
    (nstar > 0 && nextra > 0 && all(==(8npart), lens[19:end])) || return 0
    return nextra
end

# The domain ordering named in the info file. Mera reads 'hilbert' (RAMSES's default) and
# 'bisection' outputs. 'planar' and 'angular' store their domain walls in other units, and Mera's
# readers would pick the wrong files, so they are refused with a clear message instead.
function _ramses_ordering(line::AbstractString)
    m = match(r"ordering type\s*=\s*(\w+)", line)
    m === nothing && return :hilbert                     # very old info files name no ordering
    o = Symbol(lowercase(m.captures[1]))
    o in (:hilbert, :bisection) ||
        error("[Mera]: this output was written with ordering='$o'. Mera reads outputs written " *
              "with ordering='hilbert' (RAMSES's default) or 'bisection'.")
    return o
end

function readhydrofile1!(dataobject::InfoType)


    # read descriptor file
    descriptor_file = false
    variable_descriptor_list = Symbol[]
    variable_types = String[]
    version = 0
    if  isfile(dataobject.fnames.hydro_descriptor)
        descriptor_file = true
        f = open(dataobject.fnames.hydro_descriptor)
        lines = readlines(f)

        # check for descriptor version
        if occursin("nvar", String(lines[1]))   # =< stable_17_09
            version = 0
        elseif occursin("version", String(lines[1])) # > stable_17_09
            version = parse(Int, rsplit(lines[1], ":" )[2])
        end

        # read descriptor variables
        if version == 0
            dnvar = parse(Int, rsplit(lines[1],"=")[2] )
            for i = 1:dnvar
                ivar = String(rsplit(lines[i+1], ":" )[2])
                ivar = strip(ivar)
                append!(variable_descriptor_list, [Symbol(ivar)])
            end
        elseif version == 1
            dnvar = length(lines)
            for i = 3:dnvar
                ivar = String(rsplit(lines[i], "," )[2])
                itype = String(rsplit(lines[i], "," )[3])

                ivar = strip(ivar)
                itype = strip(itype)
                append!(variable_descriptor_list, [Symbol(ivar)])
                append!(variable_types, [itype])
            end
        else
        # version not supported,
        # descriptor variables not read
        end
        close(f)
    end



    #read header from first cpu file
    hydro_files = false
    nvarh = 0
    variable_list = Symbol[]
    if  isfile(dataobject.fnames.hydro * "out00001")
        f_hydro = FortranFile(dataobject.fnames.hydro * "out00001")
        skiplines(f_hydro, 1)
        nvarh = read(f_hydro, Int32)
        skiplines(f_hydro, 3)
        ###skiplines(f_hydro, 3)
        dataobject.gamma = read(f_hydro, Float64)
        close(f_hydro)

        variable_list = [:rho,:vx,:vy,:vz,:p]
        if nvarh > 5
            for ivar=6:nvarh
                append!(variable_list, [Symbol("var$ivar")])
            end
        end
       hydro_files = true
    end

    if !isfile(dataobject.fnames.hydro_descriptor)
        variable_descriptor_list = variable_list
    end

    # When a hydro descriptor is present, take ALL variable names canonically from it
    # (density→:rho, velocity_*→:v*, (thermal_)pressure→:p, B_*_{left,right}→:b*_{left,right},
    # and passive scalars by their descriptor name, e.g. :metallicity, :scalar_00). This both
    # fixes the MHD layout (index 5 is B_x_left, pressure shifted) and gives passive scalars
    # their real names instead of the positional :var6…. Layouts WITHOUT a descriptor keep the
    # positional [:rho,:vx,:vy,:vz,:p,:var6…] names (with the no-descriptor MHD heuristic below).
    if descriptor_file && length(variable_descriptor_list) == nvarh
        variable_list = [_canonical_hydro_name(n) for n in variable_descriptor_list]
    elseif !descriptor_file && dataobject.ndim == 3 && nvarh >= 11
        # No hydro descriptor (older RAMSES MHD): match yt's heuristic, a 3D run with
        # nvar ≥ 11 is MHD (the CT module silently adds 3 to nvar). B faces at 5–10,
        # thermal pressure at 11. (Regression-safe: non-MHD test runs all have nvarh ≤ 8.)
        @info "Mera: no hydro descriptor and nvarh=$nvarh (≥11) on a 3D run, assuming a RAMSES " *
              "MHD layout (B faces at 5–10, pressure at 11). If this is hydro with ≥6 passive " *
              "scalars instead, the names are positional (:var6…)."
        variable_list = _mhd_nodescriptor_varlist(nvarh)
    end

    dataobject.hydro            = hydro_files
    dataobject.nvarh            = nvarh
    dataobject.variable_list    = variable_list

    # descriptor
    dataobject.descriptor.hversion      = version
    dataobject.descriptor.hydro         = variable_descriptor_list
    dataobject.descriptor.htypes        = variable_types
    dataobject.descriptor.usehydro      = false
    dataobject.descriptor.hydrofile     = descriptor_file
    return dataobject
end

# in work
# RAMSES-RT writes the hydrogen and helium mass fractions into info_rt_NNNNN.txt. Nothing else in
# the output records the composition, so the unit scales start from X = 0.76; an RT run that
# states another X (a pure-hydrogen Strömgren test has X = 1) gets its own value instead.
function _rt_composition!(info::InfoType)
    info.rt && isdefined(info.descriptor, :rt) || return info
    X = get(info.descriptor.rt, :X_fraction, nothing)
    (X isa Real && 0 < X <= 1 && X != 0.76) || return info
    return setcomposition!(info; X_frac=X, mu=1/X)
end

function readrtfile1!(dataobject::InfoType)

    # read descriptor file
    descriptor_file = false
    rtPhotonGroups = Dict()
    descriptor_list= Dict()
    version = 0

    # The RT *parameters* (nRTvar, nIons, nGroups, iIons, group properties) live in
    # info_rt_NNNNN.txt (rt_descriptor_v0). rt_file_descriptor.txt (rt_descriptor)
    # only lists the photon-flux variable names; it has no parameter keys. Parse
    # the parameter file, preferring info_rt.
    param_file = ""
    if isfile(dataobject.fnames.rt_descriptor_v0)
        descriptor_file = true
        param_file = dataobject.fnames.rt_descriptor_v0
        version = isfile(dataobject.fnames.rt_descriptor) ? 1 : 0
    elseif isfile(dataobject.fnames.rt_descriptor)
        descriptor_file = true
        param_file = dataobject.fnames.rt_descriptor
        version = 1
    end

    if descriptor_file
        f = open(param_file)
        lines = readlines(f)

        if length(lines) != 0 # check for empty file

            # Read the RT descriptor robustly. The historical parser used fixed
            # line indices and `rsplit(line,"=")[2]`, which threw a BoundsError on
            # ramses-2025.05 RT outputs that reorder/change these lines (issue #61).
            # We instead build a `label => value` map from every `key = value`
            # line (works regardless of ordering/blank lines), fall back to the
            # historical line index, and skip anything unparseable instead of
            # crashing.
            kv = Dict{String,String}()
            for ln in lines
                p = split(ln, "=", limit=2)
                length(p) == 2 && (kv[strip(p[1])] = strip(p[2]))
            end
            function _rtset(name::String, idx::Int, ::Type{T}) where {T}
                s = get(kv, name, nothing)
                if s === nothing && 1 <= idx <= length(lines)
                    parts = rsplit(lines[idx], "=")
                    length(parts) >= 2 && (s = strip(parts[2]))
                end
                s === nothing && return
                # some keys (e.g. rt_c_frac) list several whitespace-separated values;
                # take the first so tryparse on the whole string does not fail.
                toks = split(strip(s))
                isempty(toks) && return
                v = tryparse(T, String(toks[1]))
                v !== nothing && (descriptor_list[Symbol(name)] = v)
            end

            _rtset("nRTvar",     1,  Int)
            _rtset("nIons",      2,  Int)
            _rtset("nGroups",    3,  Int)
            _rtset("iIons",      4,  Int)
            _rtset("X_fraction", 6,  Float64)
            _rtset("Y_fraction", 7,  Float64)
            _rtset("unit_np",    9,  Float64)
            _rtset("unit_pf",    10, Float64)
            _rtset("rt_c_frac",  11, Float64)
            # RAMSES writes one light-speed fraction per level, levelmin to nlevelmax
            # (they differ with a variable speed of light); keep them all.
            let s = get(kv, "rt_c_frac", nothing)
                if s !== nothing
                    v = [x for x in (tryparse(Float64, t) for t in split(s)) if x !== nothing]
                    isempty(v) || (descriptor_list[:rt_c_frac_levels] = v)
                end
            end
            _rtset("n_star",     13, Float64)
            _rtset("T2_star",    14, Float64)
            _rtset("g_star",     15, Float64)

            # Photon group properties section (per group g: mean photon energy
            # egy [eV], photoionization cross-sections csn/cse [cm^2] per ion;
            # plus the per-group energy bounds groupL0/groupL1 [eV] and the
            # species→group map). Parsed key-by-key so it survives reordering.
            # The mean photon energies are also exposed flat as :group_egy [eV]
            # for getvar (radiation energy density = Np · unit_np · egy).
            _rtnums(line) = Float64[v for v in
                                    (tryparse(Float64, t) for t in split(split(line, "=", limit=2)[end]))
                                    if v !== nothing]
            group_egy = Float64[]
            cur = 0
            for ln in lines
                s = strip(ln)
                if startswith(s, "groupL0")
                    rtPhotonGroups[:L0_eV] = _rtnums(ln)
                elseif startswith(s, "groupL1")
                    rtPhotonGroups[:L1_eV] = _rtnums(ln)
                elseif startswith(s, "spec2group")
                    rtPhotonGroups[:spec2group] = Int.(round.(_rtnums(ln)))
                elseif (mg = match(r"---Group\s+(\d+)", s)) !== nothing
                    cur = parse(Int, mg.captures[1])
                    haskey(rtPhotonGroups, cur) || (rtPhotonGroups[cur] = Dict{Symbol,Any}())
                elseif cur > 0 && startswith(s, "egy")
                    v = _rtnums(ln)
                    if !isempty(v)
                        rtPhotonGroups[cur][:egy_eV] = v[1]
                        push!(group_egy, v[1])
                    end
                elseif cur > 0 && startswith(s, "csn")
                    rtPhotonGroups[cur][:csn_cm2] = _rtnums(ln)
                elseif cur > 0 && startswith(s, "cse")
                    rtPhotonGroups[cur][:cse_cm2] = _rtnums(ln)
                end
            end
            isempty(group_egy) || (descriptor_list[:group_egy] = group_egy)

        else # if file is empty
            descriptor_file = false

        end


    end


    #read header from first cpu file
    rt_files = false
    nvarrt = 0
    if  isfile(dataobject.fnames.rt * "out00001")
        rt_files = true
        f_rt = FortranFile(dataobject.fnames.rt * "out00001")
        skiplines(f_rt, 1)
        nvarrt = read(f_rt, Int32)
        skiplines(f_rt, 3)
        #println(read(f_rt, Float64)) # gamma

        close(f_rt)
    end

    dataobject.rt                   = rt_files
    dataobject.nvarrt               = nvarrt
    # RT variables: per photon group g -> Np_g (photon number density) + flux Fx_g/Fy_g/Fz_g
    rtvars = Symbol[]
    if nvarrt > 0 && nvarrt % 4 == 0
        for g in 1:(nvarrt ÷ 4)
            append!(rtvars, [Symbol("Np$g"), Symbol("Fx$g"), Symbol("Fy$g"), Symbol("Fz$g")])
        end
    else
        rtvars = [Symbol("rtvar$i") for i in 1:nvarrt]
    end
    dataobject.rt_variable_list     = rtvars

    # descriptor
    dataobject.descriptor.rtversion     = version
    dataobject.descriptor.rt            = descriptor_list
    dataobject.descriptor.rtPhotonGroups  = rtPhotonGroups
    dataobject.descriptor.usert         = false
    dataobject.descriptor.rtfile        = descriptor_file

    return dataobject
end

# Fields per cell in a grav file: after the 4 header records come, per level and list, a level
# record, a grid-count record n and, if n > 0, 2^ndim × nvar records of n values. Count the value
# records of the first non-empty block (they end where the next 4-byte level record starts).
function _grav_fields_per_cell(path::AbstractString)
    open(path) do io
        lens = Int[]
        for _ in 1:4
            n = read(io, Int32); skip(io, n + 4)
        end
        while !eof(io)
            n = read(io, Int32); skip(io, 4 + 4)                       # level record
            m = read(io, Int32); ngrid = read(io, Int32); skip(io, 4)  # grid-count record
            (n == 4 && m == 4) || return nothing
            ngrid == 0 && continue
            nrec = 0
            while !eof(io)
                len = read(io, Int32)
                len == 4 && break                                # the next level record (values are 8n bytes)
                skip(io, len + 4); nrec += 1
            end
            return nrec ÷ 8                                      # 3-D: 8 cells per grid
        end
        return nothing
    end
end

function isgravityfile1!(dataobject::InfoType)
    grav_files = false
    # grav file of first cpu
    if  isfile(dataobject.fnames.gravity * "out00001")
        grav_files = true
    end

    # potential and forces, or in older RAMSES versions the forces only; the header's field count
    # is not reliable (some versions write ndim and still store the potential), so count them
    gvars = [:epot, :ax, :ay, :az]
    if grav_files
        nvar = _grav_fields_per_cell(dataobject.fnames.gravity * "out00001")
        nvar == dataobject.ndim && (gvars = [:ax, :ay, :az][1:nvar])
    end
    dataobject.gravity                  = grav_files
    dataobject.gravity_variable_list    = gvars

    # descriptor
    dataobject.descriptor.gravity       = copy(gvars)
    dataobject.descriptor.usegravity    = false
    dataobject.descriptor.gravityfile   = false

    return dataobject
end

# todo: introduce new RAMSES version
# Map a RAMSES particle Family-header "Particle fields" line (e.g.
# "pos vel mass iord level family tag tform metal") to the descriptor-style variable list, so a
# new-format output WITHOUT a part_file_descriptor.txt can still be read with the correct layout
# (including metals → the right nvarp), rather than being misparsed as the legacy 5-var layout.
function _particle_header_varlist(tokens)
    vl = Symbol[]
    for t in tokens
        tl = lowercase(String(t))
        if tl == "pos"
            append!(vl, [:position_x, :position_y, :position_z])
        elseif tl == "vel"
            append!(vl, [:velocity_x, :velocity_y, :velocity_z])
        elseif tl == "mass"
            push!(vl, :mass)
        elseif tl in ("iord", "id", "identity")
            push!(vl, :identity)
        elseif tl in ("level", "levelp")
            push!(vl, :levelp)
        elseif tl == "family"
            push!(vl, :family)
        elseif tl == "tag"
            push!(vl, :tag)
        elseif tl in ("tform", "birth", "birth_time")
            push!(vl, :birth_time)
        elseif tl in ("metal", "metals", "metallicity")
            push!(vl, :metallicity)
        else
            push!(vl, Symbol(t))           # unknown extra field: keep its name
        end
    end
    return vl
end

# The number of particles of all kinds that header_XXXXX.txt lists; 0 without that file.
function _particles_listed(info)
    p = info.part_info
    p.Npart > 0 && return p.Npart
    return sum(f -> getfield(p, f), (:Ndm, :Nstars, :Ncloud, :Ndebris, :Nother, :Nundefined, :other_tracer1,
                                     :debris_tracer, :cloud_tracer, :star_tracer, :other_tracer2, :gas_tracer))
end

function readparticlesfile1!(dataobject::InfoType)
    Npart = 0
    Ndm = 0
    Nstars = 0
    Nsinks = 0
    other_tracer1   = 0
    debris_tracer   = 0
    cloud_tracer    = 0
    star_tracer     = 0
    other_tracer2   = 0
    gas_tracer      = 0

    Ncloud  = 0
    Ndebris = 0
    Nother  = 0
    Nundefined = 0

    part_files = false
    part_header = false
    version=0
    header_pfields = SubString{String}[]      # "Particle fields" tokens from the Family header (if listed)
    if  isfile(dataobject.fnames.particles * "out00001")
        part_files = true
        if isfile(dataobject.fnames.header)
            part_header = true
            f = open(dataobject.fnames.header)
            line = readline(f)

            # check for header version
            # Boundary verified by building both releases and reading the headers they emit:
            # stable_17_09 writes "Total number of particles" (version 0); stable_18_09 ALREADY
            # writes the Family header (version 1). The changeover is AT 18_09, not after it.
            if occursin("Total", String(line))   # < stable_18_09
                version = 0
            elseif occursin("Family", String(line)) # >= stable_18_09
                version = 1
            else
                version =-1
            end

            if version == 0
                Npart = parse(Int, readline(f) )
                line = readline(f)
                Ndm = parse(Int, readline(f) )
                line = readline(f)
                Nstars = parse(Int, readline(f) )
                line = readline(f)
                Nsinks = parse(Int, readline(f) )

            elseif version == 1
                other_tracer1 = parse(Int, rsplit(readline(f))[2] )
                debris_tracer = parse(Int, rsplit(readline(f))[2]  )
                cloud_tracer = parse(Int, rsplit(readline(f))[2]  )
                star_tracer = parse(Int, rsplit(readline(f))[2] )
                other_tracer2 = parse(Int, rsplit(readline(f))[2]  )
                gas_tracer = parse(Int, rsplit(readline(f))[2]  )

                Ndm     = parse(Int, rsplit(readline(f))[2]  )
                Nstars  = parse(Int, rsplit(readline(f))[2]  )
                Ncloud  = parse(Int, rsplit(readline(f))[2]  )
                Ndebris = parse(Int, rsplit(readline(f))[2]  )
                Nother  = parse(Int, rsplit(readline(f))[2]  )
                Nundefined = parse(Int, rsplit(readline(f))[2]  )

                # capture the "Particle fields" line (if present) so the layout can be reconstructed
                # when part_file_descriptor.txt is absent
                while !eof(f)
                    fl = strip(readline(f))
                    isempty(fl) && continue
                    if occursin("ield", fl)            # the " Particle fields" label line
                        eof(f) || (header_pfields = split(strip(readline(f))))
                    else
                        header_pfields = split(fl)     # some builds list the fields directly
                    end
                    break
                end
            end
            close(f)

            #if Npart != 0
            #    part_files = true
            #end
        end
    end
    header_version = version          # Family-header signature (1 = new format, 0 = legacy, -1 = unknown)



    # the supernova settings of the run, with RAMSES's own defaults; `age_sn` in code units
    setting(name, default) = something(_namelist_float(dataobject.namelist_content, name), default)
    dataobject.part_info = PartInfoType()
    dataobject.part_info.eta_sn = setting("eta_sn", 0.0)
    dataobject.part_info.age_sn = setting("t_sne", 10.0) / dataobject.scale.Myr
    dataobject.part_info.f_w    = setting("f_w", 0.0)


    # read descriptor file
    descriptor_file = false
    variable_descriptor_list = Symbol[]
    variable_types = String[]
    dnvar = 0
    version = 0
    if  isfile(dataobject.fnames.part_descriptor)
        descriptor_file = true
        f = open(dataobject.fnames.part_descriptor)
        lines = readlines(f)

        # read descriptor version # > stable_18_09
        version = parse(Int, rsplit(lines[1], ":" )[2])

        # read descriptor variables
        if version == 1
            dnvar = length(lines)
            for i = 3:dnvar
                ivar = String(rsplit(lines[i], "," )[2])
                itype = String(rsplit(lines[i], "," )[3])

                ivar = strip(ivar)
                itype = strip(itype)
                append!(variable_descriptor_list, [Symbol(ivar)])
                append!(variable_types, [itype])
            end
        else
        # version not supported,
        # descriptor variables not read
        end
        close(f)
    else
        # No particle descriptor file: reconstruct the layout from the Family-header so a NEW-format
        # output that simply lacks part_file_descriptor.txt is NOT misread as the legacy 5-var layout
        # (:vx,:vy,:vz,:mass,:birth); reading a longer record against a 5-var layout crashes
        # (FortranFilesError: read beyond record end). If the header listed its "Particle fields", use
        # them (gives the exact nvarp incl. metals); otherwise fall back to the new-format signature.
        version = header_version == 1 ? 1 : 0
        if version == 1 && !isempty(header_pfields)
            variable_descriptor_list = _particle_header_varlist(header_pfields)
        end
    end




    dataobject.nvarp = 5
    if version <= 0
        dataobject.particles_variable_list=[:vx, :vy, :vz, :mass, :birth]
        # legacy files write the metallicity (and any further field) after the birth time
        nextra = part_files ? _legacy_particle_extras(dataobject.fnames.particles * "out00001") : 0
        for k in 1:nextra
            push!(dataobject.particles_variable_list, k == 1 ? :metals : Symbol("var$(5 + k)"))
        end
        dataobject.nvarp = length(dataobject.particles_variable_list)
    else
        # :family and :tag keep their places (:var5 and :var6), the fields that depend on how RAMSES
        # was compiled come last, e.g. :potential or :partp
        fields = [_partcol(string(name)) for name in variable_descriptor_list]
        list = [:vx, :vy, :vz, :mass, :family, :tag, :birth]
        :metals in fields && push!(list, :metals)
        dataobject.particles_variable_list = union(list, setdiff(fields, (:x, :y, :z, :id, :level)))
        dataobject.nvarp = length(dataobject.particles_variable_list)

        # todo: automatic detection of more variables
        #if (dnvar-3) > dataobject.nvarp + 7  # variables + (id,x,y,z,level,family,tag)
        #    for invar = (dataobject.nvarp+7):(dnvar-3)
        #        icount = invar - 3
        #        append!(dataobject.particles_variable_list, [Symbol("var$icount")])
        #        dataobject.nvarp = dataobject.nvarp + 1
        #    end
        #end
    end


    dataobject.part_info.Npart      = Npart
    dataobject.part_info.Ndm        = Ndm
    dataobject.part_info.Nstars     = Nstars
    dataobject.part_info.Nsinks     = Nsinks
    dataobject.part_info.Ncloud     = Ncloud
    dataobject.part_info.Ndebris    = Ndebris
    dataobject.part_info.Nother     = Nother
    dataobject.part_info.Nundefined = Nundefined

    dataobject.part_info.other_tracer1  = other_tracer1
    dataobject.part_info.debris_tracer  = debris_tracer
    dataobject.part_info.cloud_tracer   = cloud_tracer
    dataobject.part_info.star_tracer    = star_tracer
    dataobject.part_info.other_tracer2  = other_tracer2
    dataobject.part_info.gas_tracer     = gas_tracer


    dataobject.particles  = part_files
    dataobject.headerfile = part_header

    dataobject.descriptor.pversion = version
    if version == 0
        dataobject.descriptor.particles = dataobject.particles_variable_list
        dataobject.descriptor.ptypes = String[]
    elseif version > 0
        dataobject.descriptor.particles = variable_descriptor_list
        dataobject.descriptor.ptypes = variable_types
    end

    dataobject.descriptor.useparticles=false
    dataobject.descriptor.particlesfile=descriptor_file
    return dataobject
end




"""
    _namelist_float(v) -> Union{Float64,Nothing}

Internal. Parse one RAMSES namelist value. A value routinely carries a trailing Fortran comment
(`eta_sn=.0    ! Efficiency of the feedback`) which `parse` rejects, and may use a Fortran
`d` exponent (`1d2`). Returns `nothing` when the value is not a number, so a malformed entry is
skipped rather than making the whole output unreadable.
"""
function _namelist_float(v)
    t = strip(first(split(String(v), '!')))
    x = tryparse(Float64, t)
    return x === nothing ? tryparse(Float64, replace(t, r"[dD]" => "e")) : x
end

# The number `name` (in lower case) is set to, in whichever group; the groups were renamed over the years.
function _namelist_float(groups::AbstractDict, name::AbstractString)
    for group in values(groups)
        group isa AbstractDict || continue
        for (key, value) in group
            lowercase(string(key)) == name && return _namelist_float(string(value))
        end
    end
    return nothing
end

"""
    _namelist_groups(lines) -> Dict

Internal. The groups of a RAMSES namelist, as `"&GROUP" => Dict("key" => "value")`.

As in Fortran, a group starts at a line that begins with `&` and ends at a line `/`, its name may be
written in lower case, and of a group that appears twice only the first one counts. Names are stored
in upper case, without a comment behind them. A `&` inside a comment (`!&SF_PARAMS`,
`! mpirun ... 2>&1`) starts nothing. Values are kept as written, with their comments.
"""
function _namelist_groups(lines)
    groups = Dict()
    group = nothing
    for line in lines
        code = strip(first(split(line, '!')))          # the line without its comment
        header = isvalid(code) ? match(r"^&\s*(\w+)\s*(.*)$", code) : nothing
        if header !== nothing
            name = "&" * uppercase(header[1])
            group = haskey(groups, name) ? Dict() : (groups[name] = Dict())
            line = header[2]                           # `&RUN_PARAMS hydro=.true.` on one line
        elseif code == "/"
            group = nothing
        end
        if group !== nothing && occursin("=", line)
            key, value = split(line, "=")
            group[String(strip(key))] = String(strip(value))
        end
    end
    return groups
end

function readnamelistfile!(dataobject::InfoType)
    file = dataobject.fnames.namelist
    groups = isfile(file) ? _namelist_groups(eachline(file)) : Dict()
    # some RAMSES versions leave an empty or broken copy: without &RUN_PARAMS it is no namelist
    dataobject.namelist = haskey(groups, "&RUN_PARAMS")
    dataobject.namelist_content = dataobject.namelist ? groups : Dict()
    dataobject.boundaries = infer_boundaries(dataobject.namelist_content)
    return dataobject
end

"""
    periodic_axes(namelist_content::Dict) -> NamedTuple

Which axes wrap, as `(x=Bool, y=Bool, z=Bool)`.

RAMSES applies periodic boundaries to every face unless `&BOUNDARY_PARAMS`
defines a region on that face, so a run can be periodic in some directions and
not others: `rad_beams.nml` bounds x and y and leaves z periodic. A region lies
on a face of an axis when its `min` and `max` index for that axis are equal and
non-zero (`-1` low face, `+1` high face); a region spanning `-1..+1` merely
covers the axis, it does not close it.

With no `&BOUNDARY_PARAMS` block, all three are `true`.
"""
function periodic_axes(namelist_content::Dict)
    block = nothing
    for (k, v) in namelist_content
        if uppercase(strip(string(k))) == "&BOUNDARY_PARAMS" && v isa Dict
            block = v
            break
        end
    end
    block === nothing && return (x=true, y=true, z=true)

    # Fortran list syntax: entries may repeat as `n*value` (`nsubcycle=10*1` in
    # RAMSES's own namelists). Expanding it matters: an unparsed `2*-1` would read
    # as "no face here" and report a closed axis as periodic.
    function ints(name)
        haskey(block, name) || return Union{Int,Nothing}[]
        out = Union{Int,Nothing}[]
        for t in split(string(block[name]), ",")
            t = strip(t)
            if occursin('*', t)
                n, v = split(t, '*', limit=2)
                rep, val = tryparse(Int, strip(n)), tryparse(Int, strip(v))
                if rep !== nothing && val !== nothing && rep > 0
                    append!(out, fill(val, rep))
                    continue
                end
            end
            push!(out, tryparse(Int, t))
        end
        return out
    end

    closed = map(((lo, hi),) -> begin
        a, b = ints(lo), ints(hi)
        any(i -> a[i] !== nothing && b[i] !== nothing && a[i] == b[i] && a[i] != 0,
            1:min(length(a), length(b)))
    end, (("ibound_min", "ibound_max"),
          ("jbound_min", "jbound_max"),
          ("kbound_min", "kbound_max")))

    return (x = !closed[1], y = !closed[2], z = !closed[3])
end

"""
    infer_boundaries(namelist_content::Dict) -> Symbol

Summarise the boundary conditions as `:periodic`, `:mixed`, `:nonperiodic` or
`:unknown`.

`info_*.txt` does not record boundary conditions, so this reads the namelist
instead: RAMSES is periodic on every face unless `&BOUNDARY_PARAMS` says
otherwise. `:mixed` means some axes wrap and others do not, which is common;
[`periodic_axes`](@ref) says which. Without a namelist the answer is `:unknown`.

The result is reported, never acted on. Nothing in Mera wraps coordinates on
its own, because doing that to a run with outflow or reflecting boundaries
would produce wrong physics with no warning.
"""
function infer_boundaries(namelist_content::Dict)
    isempty(namelist_content) && return :unknown
    has_block = any(uppercase(strip(string(k))) == "&BOUNDARY_PARAMS"
                    for k in keys(namelist_content))
    has_block || return :periodic
    p = periodic_axes(namelist_content)
    n = count((p.x, p.y, p.z))
    return n == 3 ? :periodic : n == 0 ? :nonperiodic : :mixed
end


function readclumpfile1!(dataobject::InfoType)
    # clump file of first cpu
    clump_files = false
    header= Symbol[]
    if  isfile(dataobject.fnames.clumps * "txt00001")
        clump_files = true
        header = Symbol.(split(readline(dataobject.fnames.clumps * "txt00001")))
    end

    dataobject.clumps     = clump_files
    dataobject.clumps_variable_list = header

    # descriptor
    dataobject.descriptor.clumps = header
    dataobject.descriptor.useclumps = false
    dataobject.descriptor.clumpsfile = false



    return dataobject
end


# Sinks are written as ONE csv per output (sink_NNNNN.csv), not one file per cpu like the AMR
# data. The first header line carries the column names, the second the dimensional formula of each
# column (m / l / t), which is kept so the meaning of every column survives into getsinks.
function readsinkfile1!(dataobject::InfoType)
    sink_files = false
    header = Symbol[]
    if isfile(dataobject.fnames.sinks)
        sink_files = true
        for l in readlines(dataobject.fnames.sinks)
            st = strip(l)
            if startswith(st, "#")
                header = Symbol.(strip.(split(strip(replace(st, r"^#" => "")), ",")))
                break
            end
        end
    end

    dataobject.sinks                = sink_files
    dataobject.sinks_variable_list  = header

    # descriptor
    dataobject.descriptor.sinks     = header
    dataobject.descriptor.usesinks  = false
    dataobject.descriptor.sinksfile = sink_files

    return dataobject
end


function readtimerfile!(dataobject::InfoType)
    timer_file = false
    dataobject.files_content.timerfile = [""]
    if isfile(dataobject.fnames.timer )
        timer_file = true
        f = open(dataobject.fnames.timer);
        dataobject.files_content.timerfile = readlines(f)
    end
    dataobject.timerfile = timer_file

    return dataobject
end


function readcompilationfile!(dataobject::InfoType)
    compilation_file = false
    compile_date = ""
    patch_dir = ""
    remote_repo = ""
    local_branch= ""
    last_commit= ""
    if  isfile(dataobject.fnames.compilation )
        compilation_file = true
        f = open(dataobject.fnames.compilation )

        lines = readlines(f)
        if !occursin("\0", String(rsplit(lines[1], "=" )[2])) # skip embedded NULs
            compile_date = String(rsplit(lines[1], "=" )[2])
            patch_dir  =  String(rsplit(lines[2], "=" )[2])
            remote_repo =  String(rsplit(lines[3], "=" )[2])
            local_branch =  String(rsplit(lines[4], "=" )[2])
            last_commit =  String(rsplit(lines[5], "=" )[2])
        end
        close(f)
    end

    dataobject.compilation = CompilationInfoType() #"", "" ,"" , "", "" )
    dataobject.compilation.compile_date = compile_date
    dataobject.compilation.patch_dir = patch_dir
    dataobject.compilation.remote_repo = remote_repo
    dataobject.compilation.local_branch= local_branch
    dataobject.compilation.last_commit= last_commit

    dataobject.compilationfile = compilation_file
    return dataobject
end


function readmakefile!(dataobject::InfoType)
    make_file = false
    dataobject.files_content.makefile = [""]
    if  isfile(dataobject.fnames.makefile)
        make_file = true
        f = open(dataobject.fnames.makefile);
        dataobject.files_content.makefile = readlines(f)
    end

    dataobject.makefile = make_file
    return dataobject
end

function readpatchfile!(dataobject::InfoType)
    patch_file = false
    dataobject.files_content.patchfile = [""]
    if  isfile(dataobject.fnames.patchfile)
        patch_file = true
        f = open(dataobject.fnames.patchfile);
        dataobject.files_content.patchfile = readlines(f)
    end
    dataobject.patchfile = patch_file
    return dataobject
end

function printsimoverview(info::InfoType, verbose::Bool)
    if verbose
        println("Code: ", info.simcode)
        println("output [$(info.output)] summary:")
        println("mtime: ", info.mtime)
        println("ctime: ", info.ctime)
        printstyled("=======================================================\n", bold=true, color=:normal)

        # In cosmological runs info.time is conformal time (negative); the
        # meaningful clock is the age of the universe at this snapshot.
        is_cosmological = iscosmological(info)
        cosmo_state = is_cosmological ? cosmology(info) : nothing
        if is_cosmological
            println("simulation time: ", round(cosmo_state.age_Gyr, digits=3), " [Gyr] (age of universe)")
        else
            time_val, time_unit  = humanize(info.time, info.scale, 2, "time")
            time_val == 0 && (time_unit = "s")         # initial conditions: a zero has no unit of its own
            println("simulation time: ",   time_val, " [$time_unit]")
        end

        boxlen_val, boxlen_unit  = humanize(info.boxlen, info.scale, 2, "length")
        println("boxlen: ",   boxlen_val, " [$boxlen_unit]")

        println("ncpu: ",     info.ncpu)
        println("ndim: ",     info.ndim)

        # Cosmology section, like the other optional sections, prefixed with a
        # separator line only when it applies (i.e. for a cosmological run).
        if is_cosmological
            println("-------------------------------------------------------")
            println("cosmological:  true")
            @printf("redshift z:    %.4f   (aexp = %.4f)\n", cosmo_state.redshift, cosmo_state.aexp)
            @printf("H0: %.2f km/s/Mpc   Ωm: %.3f   ΩΛ: %.3f   Ωk: %.3f   Ωb: %.3f\n",
                    cosmo_state.H0, cosmo_state.omega_m, cosmo_state.omega_l, cosmo_state.omega_k, cosmo_state.omega_b)
            @printf("age: %.3f Gyr   lookback: %.3f Gyr   Hubble time: %.3f Gyr\n",
                    cosmo_state.age_Gyr, cosmo_state.lookback_Gyr, cosmo_state.hubble_time_Gyr)
        else
            println("cosmological:  false")
        end

        println("-------------------------------------------------------")
        min_cellsize, min_unit  = humanize(info.boxlen / 2^info.levelmin, info.scale, 2, "length")
        max_cellsize, max_unit  = humanize(info.boxlen / 2^info.levelmax, info.scale, 2, "length")
        println("amr:           ",     info.amr)
        if info.levelmin != info.levelmax # if AMR
            println("level(s): ", info.levelmin, " - ", info.levelmax, " --> cellsize(s): ", min_cellsize ," [$min_unit]", " - ", max_cellsize," [$max_unit]")
        else
            println("level of uniform grid: ", info.levelmax, " --> cellsize(s): ", max_cellsize," [$max_unit]")
        end

        if info.hydro
            println("-------------------------------------------------------")
        else
            println()
        end
        println("hydro:         ",     info.hydro)

        if info.hydro
            println("hydro-variables:  ",     info.nvarh, "  --> ", tuple(info.variable_list...) )
            if info.descriptor.hydrofile
                println("hydro-descriptor: ", tuple(info.descriptor.hydro...) )
            end
            if any(v -> occursin(r"^b[xyz]_(left|right)$", string(v)), info.variable_list)
                println("magnetic field:   true (MHD, constrained transport) --> cell-centred :bx, :by, :bz = ½(left+right)")
            end
            println("γ: ", info.gamma)

        end

        if info.gravity
            println("-------------------------------------------------------")
        end

        println("gravity:       ",     info.gravity)
        if info.gravity
            println("gravity-variables: ", tuple(info.gravity_variable_list...))
        end

        if info.particles
            println("-------------------------------------------------------")
        end
        print("particles:     ",     info.particles)
        if info.particles
            if info.headerfile == false
                print("  (no particle header file) \n")
            else
                print("\n")

                if info.part_info.other_tracer1  != 0 @printf "- other_tracer1:    %e \n" info.part_info.other_tracer1 end
                if info.part_info.debris_tracer  != 0 @printf "- debris_tracer:    %e \n" info.part_info.debris_tracer end
                if info.part_info.cloud_tracer   != 0 @printf "- cloud_tracer:    %e \n" info.part_info.cloud_tracer end
                if info.part_info.star_tracer    != 0 @printf "- star_tracer:    %e \n" info.part_info.star_tracer end
                if info.part_info.other_tracer2  != 0 @printf "- other_tracer2:    %e \n" info.part_info.other_tracer2 end
                if info.part_info.gas_tracer     != 0 @printf "- gas_tracer:    %e \n" info.part_info.gas_tracer end

                if info.part_info.Npart != 0 @printf "- Npart:    %e \n" info.part_info.Npart end
                if info.part_info.Nstars != 0 @printf "- Nstars:   %e \n" info.part_info.Nstars end
                if info.part_info.Ndm != 0 @printf "- Ndm:      %e \n" info.part_info.Ndm end
                if info.part_info.Nsinks != 0 @printf "- Nsinks:   %e \n" info.part_info.Nsinks end
                if info.part_info.Ncloud != 0 @printf "- Ncloud:   %e \n" info.part_info.Ncloud end
                if info.part_info.Ndebris != 0 @printf "- Ndebris:   %e \n" info.part_info.Ndebris end
                if info.part_info.Nother != 0 @printf "- Nother:   %e \n" info.part_info.Nother end
                if info.part_info.Nundefined != 0 @printf "- Nundefined:   %e \n" info.part_info.Nundefined end
            end
        else
            print("\n")
        end

        if info.particles

            println("particle-variables: ", info.nvarp, "  --> ", tuple(info.particles_variable_list...) )
            if info.descriptor.particlesfile
                println("particle-descriptor: ", tuple(info.descriptor.particles...) )
            end
            if !info.rt
                println("-------------------------------------------------------")
            end
        end


        if info.rt
            println("-------------------------------------------------------")
        end
        println("rt:            ",     info.rt)
        if info.rt
            println("rt-variables: ", info.nvarrt)
            if info.descriptor.rtfile
                # robust access: RT descriptor keys may be absent for some RAMSES
                # versions; nGroups falls back to nvarrt/4 (Np + 3 flux per group).
                println("nIons: ",   get(info.descriptor.rt, :nIons,   "?") )
                println("nGroups: ", get(info.descriptor.rt, :nGroups, info.nvarrt ÷ 4) )
                println("iIons: ",   get(info.descriptor.rt, :iIons,   "?") )
                if haskey(info.descriptor.rt, :group_egy)
                    println("photon group energies [eV]: ", info.descriptor.rt[:group_egy])
                end
            end
            if !info.clumps
                println("-------------------------------------------------------")
            end
        end



        if info.clumps
            println("-------------------------------------------------------")
        end
        println("clumps:           ", info.clumps)
        if info.clumps
            println("clump-variables: ", tuple(info.clumps_variable_list...) )
            println("-------------------------------------------------------")
        end

        if info.namelist
            if !info.clumps
                println("-------------------------------------------------------")
            end
            println("namelist-file: ", tuple(sort!(collect(keys(info.namelist_content)))...) )
            println("-------------------------------------------------------")
        else
            println("namelist-file:    ", info.namelist)
        end

        # info_*.txt does not record boundary conditions; the namelist does, indirectly.
        # Reported only: nothing in Mera wraps coordinates on its own.
        if isdefined(info, :boundaries)
            if info.boundaries === :unknown
                println("boundaries:       unknown (no namelist; not recorded in info_*.txt)")
            elseif info.boundaries === :periodic
                println("boundaries:       periodic in x, y, z")
            else
                p = periodic_axes(info.namelist_content)
                wrap = join([ax for (ax, on) in zip(("x","y","z"), (p.x,p.y,p.z)) if on], ", ")
                shut = join([ax for (ax, on) in zip(("x","y","z"), (p.x,p.y,p.z)) if !on], ", ")
                if info.boundaries === :nonperiodic
                    println("boundaries:       not periodic (&BOUNDARY_PARAMS closes x, y, z)")
                else
                    println("boundaries:       periodic in $wrap only ($shut closed by &BOUNDARY_PARAMS)")
                end
            end
        end



        println("timer-file:       ", info.timerfile)
        println("compilation-file: ", info.compilationfile)
        println("makefile:         ", info.makefile)
        println("patchfile:        ", info.patchfile)
        #println("nx, ny, nz: ", overview.nx, ", ", overview.ny,  ", ",overview.nz)
        #println("infofile creation-time: ", DateTime(ctime) ) #todo: format
        #println("infofile modification-time: ", DateTime(mtime) )  #todo: format
        printstyled("=======================================================\n", bold=true, color=:normal)
        println()
    end
end
