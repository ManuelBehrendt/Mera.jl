# ====================================================================================
# PLUTO reader (static / uniform Cartesian grid)
#
# A frontend for the PLUTO code (Mignone et al.). Reads PLUTO's static-grid output
# (grid.out + dbl.out + data.NNNN.dbl) into the SAME Mera structs the RAMSES reader
# produces — a uniform-grid HydroDataType with columns (:cx,:cy,:cz, :rho,:vx,:vy,:vz,:p).
# The analysis layer (getvar/projection/profiles/…) then works unchanged.
#
# Scope (v1): 3-D, Cartesian, one uniform grid whose cells are cubes. The domain sits in the
# smallest cube of 2^level cells per side that holds it, from its lower corner on
# (`_enclosing_cube`), and positions are measured from that corner. PLUTO is dimensionless here
# → code units (unit_l = unit_d = unit_t = 1).
#
# Format learned from PLUTO's own reader, Tools/pyPLUTO/pyPLUTO.py, and from its writer.
# ====================================================================================

# PLUTO variable name → Mera canonical symbol
const _PLUTO_VARMAP = Dict("rho"=>:rho, "vx1"=>:vx, "vx2"=>:vy, "vx3"=>:vz, "prs"=>:p,
                           "bx1"=>:bx, "bx2"=>:by, "bx3"=>:bz,       # older versions
                           "Bx1"=>:bx, "Bx2"=>:by, "Bx3"=>:bz)

# A field on the cell faces (`Bx1s`, `Ex2s`, …, of constrained transport) has one value more along
# its axis than there are cells. Returns that axis, or `nothing` for a cell-centred variable.
function _pluto_staggered(name::AbstractString)
    m = match(r"^[be]x?([123])s$"i, name)
    return m === nothing ? nothing : parse(Int, m.captures[1])
end

# PLUTO particle field name → Mera canonical particle symbol
const _PLUTO_PARTMAP = Dict("id"=>:id, "x1"=>:x, "x2"=>:y, "x3"=>:z,
                            "vx1"=>:vx, "vx2"=>:vy, "vx3"=>:vz)

# Parse the ASCII '#' header of a PLUTO particles.NNNN.dbl file.
# Returns (field_names, field_dim, nparticles, endian, header_nbytes).
function _pluto_read_particle_header(fn::String)
    names = String[]; dims = Int[]; npart = 0; endian = "little"; hbytes = 0
    open(fn, "r") do io
        while !eof(io)
            mark(io); ln = readline(io)
            if !startswith(ln, "#")
                reset(io); break          # binary starts here
            end
            hbytes = position(io)
            s = split(ln)
            length(s) >= 2 || continue
            if s[2] == "field_names";      names = String.(s[3:end])
            elseif s[2] == "field_dim";    dims = parse.(Int, s[3:end])
            elseif s[2] == "nparticles";   npart = parse(Int, s[3])
            elseif s[2] == "endianity";    endian = s[3]
            end
        end
    end
    isempty(dims) && (dims = ones(Int, length(names)))
    return names, dims, npart, endian, hbytes
end

# The columns of a particle file. A field with several values per particle (`color` of the
# Lagrangian particles) gives one column for each of them: `color_1`, `color_2`, …
function _pluto_particle_columns(names, dims)
    columns = Symbol[]
    for (name, dim) in zip(names, dims)
        sym = get(_PLUTO_PARTMAP, name, Symbol(name))
        append!(columns, dim == 1 ? [sym] : [Symbol(sym, "_", i) for i in 1:dim])
    end
    return columns
end

# Output numbers of a PLUTO run, read from the first column of dbl.out.
function pluto_output_numbers(path::String)
    f = joinpath(path, "dbl.out"); nums = Int[]
    isfile(f) || return nums
    for ln in eachline(f)
        s = split(ln); isempty(s) && continue
        n = tryparse(Int, s[1]); n === nothing || push!(nums, n)
    end
    return sort(nums)
end

# The files of PLUTO output `n`: `data.NNNN.dbl` or one file per variable (`rho.NNNN.dbl`, …),
# and the same output in the other formats PLUTO writes (.flt, .vtk, .dbl.h5, .flt.h5).
function _pluto_output_files(info::InfoType)
    tag = "." * lpad(info.output, 4, '0') * "."
    return [joinpath(info.path, f) for f in readdir(info.path)
            if occursin(tag, f) && occursin(r"\.(dbl|flt|vtk)(\.h5)?$", f)]
end

# Detect which simulation code wrote a directory, from its signature files.
# PLUTO static-grid: grid.out + dbl.out;  Chombo AMR (PLUTO/Orion): a *.hdf5 file;
# RAMSES: output_*/info_*.txt (the default).
function detect_simcode(path::String)
    # registered detection hooks first (GADGET, Quokka, AMReX and new readers; the other
    # built-in codes are recognised by the signature-file chain below)
    for rdr in _detect_hooks()
        rdr.detect(path) && return rdr.code
    end
    # RAMSES before the other codes: a file the user saved next to the outputs (a map as .hdf5,
    # say) must not make a RAMSES run look like a Chombo or FLASH one
    _is_ramses_run(path) && return :ramses
    (isfile(path) && endswith(lowercase(path), ".athdf")) && return :athena
    (isfile(path) && _is_flash_h5(path)) && return :flash
    (isfile(joinpath(path, "grid.out")) && isfile(joinpath(path, "dbl.out"))) && return :pluto
    isdir(path) && any(f -> endswith(lowercase(f), ".athdf"), readdir(path)) && return :athena
    # FLASH: extensionless `*_hdf5_plt_cnt_*` / `*_hdf5_chk_*` — peek to confirm (vs. Chombo HDF5)
    if isdir(path)
        for c in filter(f -> occursin("_hdf5_plt_cnt_", f) || occursin("_hdf5_chk_", f), readdir(path))
            _is_flash_h5(joinpath(path, c)) && return :flash
        end
        # the first .hdf5 is FLASH or Chombo; a GADGET-format one was claimed by its hook above
        for c in filter(f -> endswith(lowercase(f), ".hdf5") && !_is_groupcat_name(f), readdir(path))
            return _is_flash_h5(joinpath(path, c)) ? :flash : :chombo
        end
    end
    return :ramses
end

# --- grid.out: geometry + per-axis cell edges --------------------------------------
# Returns (geometry, (n1,n2,n3), (xc1,xc2,xc3), edges) with cell-centre vectors and the two edges of
# the domain on every axis.
function _pluto_read_grid(gridfile::String)
    geometry = "CARTESIAN"; nmax = Int[]; xL = Float64[]; xR = Float64[]
    for ln in eachline(gridfile)
        s = split(ln)
        isempty(s) && continue
        if s[1] == "#"
            length(s) >= 3 && s[2] == "GEOMETRY:" && (geometry = uppercase(s[3]))
            continue
        end
        if length(s) == 1                          # an axis cell-count line
            push!(nmax, parse(Int, s[1]))
        elseif length(s) == 3                      # "i  xL  xR"
            push!(xL, parse(Float64, s[2])); push!(xR, parse(Float64, s[3]))
        end
    end
    length(nmax) == 3 || error("PLUTO: expected 3 axis blocks in $gridfile, got $(length(nmax)).")
    n1, n2, n3 = nmax
    off1, off2 = n1, n1 + n2
    xc1 = [0.5*(xL[i] + xR[i]) for i in 1:n1]
    xc2 = [0.5*(xL[off1+i] + xR[off1+i]) for i in 1:n2]
    xc3 = [0.5*(xL[off2+i] + xR[off2+i]) for i in 1:n3]
    edges = ((xL[1], xR[n1]), (xL[off1+1], xR[off1+n2]), (xL[off2+1], xR[off2+n3]))
    return geometry, (n1, n2, n3), (xc1, xc2, xc3), edges
end

# The grid of a run, checked for what Mera needs: plain Cartesian cells that are all cubes of one
# size. Returns the cells per axis, the size of a cell and the lower corner of the domain.
function _pluto_grid(path::AbstractString)
    geometry, n, centres, edges = _pluto_read_grid(joinpath(path, "grid.out"))
    geometry == "CARTESIAN" ||
        error("PLUTO reader (v1) supports CARTESIAN geometry only; got $geometry.")
    all(>(1), n) || error("PLUTO reader (v1): 3-D only; this run has $(join(n, "×")) cells.")
    dx = _cubic_cell("PLUTO", [(edges[d][2] - edges[d][1]) / n[d] for d in 1:3])
    for d in 1:3, i in 1:n[d]
        abs(centres[d][i] - edges[d][1] - (i - 0.5) * dx) < 1e-3 * dx || error("PLUTO reader: the " *
            "grid is stretched along x$d (grid.out); Mera needs cells of one size.")
    end
    return n, dx, first.(edges)
end

# --- dbl.out: one row per output (nout time dt nstep single/multiple endian vars…) --
# Returns the matching row for `output` as (time, filetype, endianness, vars::Vector{String}).
function _pluto_read_varfile(varfile::String, output::Int)
    for ln in eachline(varfile)
        s = split(ln); isempty(s) && continue
        parse(Int, s[1]) == output || continue
        return (parse(Float64, s[2]), s[5], s[6], String.(s[7:end]))
    end
    error("PLUTO: output $output not found in $varfile.")
end

# The adiabatic index of a PLUTO (or PLUTO-AMR / ORION2) run. The output does not record it, so
# take, in order: the `gamma` keyword; a `gamma` entry in pluto.ini or orion2.ini beside the output
# (the [Parameters] block of many setups); a plain number assigned to it in the problem's
# init.c / init.cpp (`g_gamma = 1.4;`, gPLUTO's `run_config.gamma = 1.4;`); else 5/3, with a note.
# Assuming 5/3 for a γ = 1.4 run made the thermal energy of a 3-D Sedov run 0.6 times too small.
function _pluto_gamma(path::AbstractString, gamma, verbose::Bool)
    gamma === nothing || return Float64(gamma)
    dirs = _snapshot_dirs(path)
    for ini in _files_named(dirs, ("pluto.ini", "orion2.ini"))
        secs = _ini_sections(ini)
        secs === nothing && continue
        for (_, block) in secs
            block isa AbstractDict || continue
            for (k, v) in block
                lowercase(string(k)) == "gamma" && v isa Real && return Float64(v)
            end
        end
    end
    for src in _files_named(dirs, ("init.c", "init.cpp"))
        isfile(src) || continue
        m = match(r"\b(?:g_gamma|run_config\.gamma)\s*=\s*([0-9]*\.?[0-9]+(?:[eE][-+]?[0-9]+)?)\s*;", read(src, String))
        m === nothing || return parse(Float64, m.captures[1])
    end
    verbose && println("[Mera]: the run does not say its adiabatic index; assuming gamma = 5/3. " *
                       "Pass gamma= to getinfo if it used another value.")
    return 5 / 3
end

"""
    getinfo_pluto(output::Int, path::String; unit_length=1.0, unit_density=1.0,
                  unit_velocity=1.0, gamma=nothing, verbose=true) -> InfoType

Read PLUTO static-grid metadata (`grid.out` + `dbl.out`) for snapshot `output` in `path`
into a Mera `InfoType` (`simcode = "PLUTO"`). Uniform 3-D Cartesian grid → `levelmin ==
levelmax`. Feed the result to [`gethydro`](@ref).

**Grid.** The cells must be cubes of one size. A domain that is not a cube of 2^L cells per side sits
in the smallest one that holds it, and positions are measured from the lower corner of the domain;
`getinfo` says where that is.

**Adiabatic index.** PLUTO does not write γ into its output. Mera takes the `gamma` keyword, else
a `gamma` entry in `pluto.ini`, else a number assigned in the problem's `init.c`/`init.cpp`
(`g_gamma = 1.4;`), else 5/3 with a note.

**Units.** PLUTO writes data in **code units** and does not store its `UNIT_*` constants in
the output, so by default the run is treated as dimensionless (`unit_* = 1`) — Mera's scale
system still works, but physical conversions like `:kpc`/`:Msol` are only meaningful if you
supply the run's CGS units. Pass PLUTO's `UNIT_LENGTH`, `UNIT_DENSITY`, `UNIT_VELOCITY` (the
`unit_length`/`unit_density`/`unit_velocity` keywords, in **CGS**) for a dimensional run and
every `getvar`/`projection` unit conversion becomes physical:

```julia
# a galactic PLUTO run, say UNIT_LENGTH = 1 kpc, UNIT_DENSITY = m_p, UNIT_VELOCITY = 1 km/s
info = getinfo_pluto(5, path; unit_length=3.086e21, unit_density=1.67e-24, unit_velocity=1e5)
getvar(gethydro(info), :x, :kpc)        # now physically correct
```
"""
function getinfo_pluto(output::Int, path::String; unit_length::Real=1.0,
                       unit_density::Real=1.0, unit_velocity::Real=1.0, gamma=nothing,
                       verbose::Bool=true)
    verbose = checkverbose(verbose)
    n, dx, corner = _pluto_grid(path)
    level, boxlen = _enclosing_cube(n, dx)
    time, filetype, endian, stored = _pluto_read_varfile(joinpath(path, "dbl.out"), output)
    vars = filter(v -> _pluto_staggered(v) === nothing, stored)   # the cell-centred variables

    info = InfoType()
    info.descriptor = _external_descriptor()
    info.output = output;          info.path = abspath(path); info.simcode = "PLUTO"
    info.Narraysize = 0;           info.ndim = 3
    info.levelmin = level;         info.levelmax = level;     info.boxlen = boxlen
    info.time = time;              info.gamma = _pluto_gamma(path, gamma, verbose)
    info.aexp = 1.0; info.H0 = 1.0; info.omega_m = 1.0; info.omega_l = 0.0
    info.omega_k = 0.0; info.omega_b = 0.0
    # PLUTO CGS units (UNIT_LENGTH/DENSITY/VELOCITY); unit_t = L/v, unit_m = ρ·L³. Defaults
    # are 1 (dimensionless / code units).
    info.unit_l = Float64(unit_length); info.unit_d = Float64(unit_density)
    info.unit_v = Float64(unit_velocity); info.unit_t = info.unit_l / info.unit_v
    info.unit_m = info.unit_d * info.unit_l^3
    _code_units_notice("PLUTO", unit_length, unit_density, unit_velocity; verbose=verbose)
    # PLUTO Lagrangian particles, if a particles.NNNN.dbl is present for this output
    pfile = joinpath(path, "particles.$(lpad(output, 4, '0')).dbl")
    has_particles = isfile(pfile)
    info.hydro = true; info.gravity = false; info.particles = has_particles
    info.rt = false; info.clumps = false; info.sinks = false
    info.variable_list = [get(_PLUTO_VARMAP, v, Symbol(v)) for v in vars]
    info.nvarh = length(vars)
    info.gravity_variable_list = Symbol[]
    info.particles_variable_list = has_particles ?
        _pluto_particle_columns(_pluto_read_particle_header(pfile)[1:2]...) : Symbol[]
    info.rt_variable_list = Symbol[]; info.clumps_variable_list = Symbol[]; info.sinks_variable_list = Symbol[]
    info.ncpu = 1
    info.mtime = Dates.unix2datetime(round(Int, mtime(joinpath(path, "grid.out"))))
    info.ctime = info.mtime
    createconstants!(info)
    createscales!(info)
    _fill_undefined!(info)
    if verbose
        printtime("", verbose)
        println("Code: ", info.simcode)
        println("output: ", output, "  time: ", round(time, sigdigits=5), " [code units]")
        println("grid: ", join(n, "×"), " uniform Cartesian, level ", level, ", boxlen = ", boxlen)
        _domain_notice(n, level, corner)
        println("variables: (", join(string.(info.variable_list), ", "), ")")
        length(vars) < length(stored) && println("the fields on the cell faces (",
            join(setdiff(stored, vars), ", "), ") are not read; the cell-centred ones are")
        println("-------------------------------------------------------")
    end
    return info
end

"""
    gethydro_pluto(info::InfoType; xrange, yrange, zrange, center, range_unit, verbose=true) -> HydroDataType

Read a PLUTO static-grid snapshot (`data.NNNN.dbl`, single-file double precision) described
by `info` (from [`getinfo_pluto`](@ref)) into a uniform-grid `HydroDataType` — columns
`(:cx,:cy,:cz, :rho,:vx,:vy,:vz,:p)`, the same schema the RAMSES uniform-grid reader produces,
so the whole analysis layer works on it unchanged.

`xrange`/`yrange`/`zrange` (+ `center`, `range_unit`) select a spatial window at load time,
exactly as for the RAMSES [`gethydro`](@ref); the returned object's `ranges` records it.
"""
function gethydro_pluto(info::InfoType;
                        xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                        center=[0., 0., 0.], range_unit::Symbol=:standard, verbose::Bool=true)
    verbose = checkverbose(verbose)
    path = info.path
    n, _, _ = _pluto_grid(path); ncell = prod(n)
    output = round(Int, info.output)
    vars = info.variable_list
    nv = length(vars)
    _, filetype, endian, stored = _pluto_read_varfile(joinpath(path, "dbl.out"), output)
    filetype == "single_file" ||
        error("PLUTO reader (v1) supports single_file dbl output; got $filetype.")
    swap = (endian == "big") != (ENDIAN_BOM == 0x01020304)   # file endianness vs host

    # PLUTO single_file layout: one variable after the other, x1 fastest (C order).
    cx = Vector{Int32}(undef, ncell); cy = similar(cx); cz = similar(cx)
    k = 0
    @inbounds for i3 in 1:n[3], i2 in 1:n[2], i1 in 1:n[1]
        k += 1
        cx[k] = i1; cy[k] = i2; cz[k] = i3
    end
    cols = Any[cx, cy, cz]
    names = Symbol[:cx, :cy, :cz, vars...]
    fn = joinpath(path, "data.$(lpad(output, 4, '0')).dbl")
    faces = _pluto_staggered.(stored)                        # the axis of a field on the cell faces
    lengths = [prod(ntuple(d -> n[d] + (d == ax), 3)) for ax in faces]
    filesize(fn) == 8 * sum(lengths) || error("PLUTO reader: $(basename(fn)) holds $(filesize(fn)) " *
        "bytes; the grid and the variables of dbl.out ($(join(stored, ", "))) need $(8 * sum(lengths)).")
    open(fn, "r") do io
        for (ax, len) in zip(faces, lengths)
            ax === nothing || (skip(io, 8 * len); continue)
            values = read!(io, Vector{Float64}(undef, len))
            swap && (u = reinterpret(UInt64, values); u .= bswap.(u))
            push!(cols, values)
        end
    end

    lvl = fill(Int32(info.levelmin), ncell)            # uniform grid: every cell at levelmin
    keep, ranges = _external_select(info, xrange, yrange, zrange, center, range_unit, verbose, lvl, cx, cy, cz)
    all(keep) || (cols = _select_cols(cols, keep))

    data = sorted_table(cols...; names=names, pkey=[:cx, :cy, :cz])
    h = HydroDataType()
    h.data = data; h.info = info
    h.lmin = info.levelmin; h.lmax = info.levelmax; h.boxlen = info.boxlen
    h.ranges = ranges
    h.selected_hydrovars = collect(1:nv)
    h.used_descriptors = Dict{Any,Any}()
    h.smallr = 0.; h.smallc = 0.; h.scale = info.scale
    verbose && println("[Mera]: PLUTO hydro $(length(cols[1])) cells (of $(ncell)), vars ", join(string.(vars), ", "))
    return h
end

"""
    getparticles_pluto(info::InfoType; xrange, yrange, zrange, center, range_unit, verbose=true) -> PartDataType

Read a PLUTO Lagrangian-particle snapshot (`particles.NNNN.dbl`, single binary file with an
ASCII `#` header) described by `info` into a Mera `PartDataType` — columns `:x,:y,:z, :id,
:vx,:vy,:vz` (+ any extra PLUTO particle fields by name), so the particle analysis runs
unchanged. A field with several values per particle gives one column each (`:color_1`, `:color_2`, …).
Positions are in code length and measured from the lower corner of the domain, as the gas cells are.

`xrange`/`yrange`/`zrange` with `center` and `range_unit` select a sub-box, with the same
semantics as [`gethydro_pluto`](@ref): a particle is kept when its position lies inside the
box-normalised range. `vars` is not supported — every field in the file is returned.

Cosmic-ray and dust particles carry a `:mass`, Lagrangian ones do not: for those the mass-weighted
reductions (`msum`, `center_of_mass`, default projection weighting) have no input.
"""
function getparticles_pluto(info::InfoType;
                            xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                            center=[0., 0., 0.], range_unit::Symbol=:standard,
                            vars=:all, verbose::Bool=true)
    verbose = checkverbose(verbose)
    # `vars` arrives from the generic getparticles router. Column selection is not implemented
    # for PLUTO particle files (they are small and single-file), so refuse rather than accept
    # and ignore it — silently swallowing keywords is what this reader used to do with the
    # spatial ranges, and it hid the fact that a sub-box request returned the whole domain.
    (vars === :all || vars == [:all]) || throw(ArgumentError(
        "getparticles_pluto: column selection (vars=$vars) is not supported for PLUTO particle " *
        "files; every field in the file is returned. Drop `vars` or select columns after loading."))
    output = round(Int, info.output)
    fn = joinpath(info.path, "particles.$(lpad(output, 4, '0')).dbl")
    isfile(fn) || error("getparticles_pluto: $fn not found (no PLUTO particle output).")
    names, dims, npart, endian, hbytes = _pluto_read_particle_header(fn)
    tot = sum(dims)
    swap = (endian == "big") != (ENDIAN_BOM == 0x01020304)

    raw = Vector{Float64}(undef, npart * tot)           # binary follows the ASCII header
    open(fn, "r") do io
        seek(io, hbytes); read!(io, raw)
    end
    swap && (u = reinterpret(UInt64, raw); u .= bswap.(u))
    mat = reshape(raw, tot, npart)                       # column = one particle (particle-major)

    outnames = _pluto_particle_columns(names, dims)
    cols = Any[mat[c, :] for c in 1:tot]
    _, _, corner = _pluto_grid(info.path)                # the gas is measured from there, too
    for (sym, x0) in zip((:x, :y, :z), corner)
        c = findfirst(==(sym), outnames)
        c === nothing || (cols[c] .-= x0)
    end
    # spatial selection, same semantics as gethydro_pluto: ranges are box-normalised by
    # _external_ranges, and a particle is kept when its position/boxlen falls inside. These
    # keywords used to be swallowed by the registry wrapper, so a caller asking for a sub-box
    # silently got the whole domain.
    ranges, fullbox = _external_ranges(info, xrange, yrange, zrange, center, range_unit)
    ix = findfirst(==(:x), outnames); iy = findfirst(==(:y), outnames); iz = findfirst(==(:z), outnames)
    if !fullbox && ix !== nothing && iy !== nothing && iz !== nothing
        bl = info.boxlen
        px, py, pz = cols[ix], cols[iy], cols[iz]
        keep = BitVector(undef, length(px))
        @inbounds for k in eachindex(px)
            keep[k] = (ranges[1] <= px[k]/bl <= ranges[2]) &
                      (ranges[3] <= py[k]/bl <= ranges[4]) &
                      (ranges[5] <= pz[k]/bl <= ranges[6])
        end
        verbose && println("[Mera]: load-time range selection (box-normalised) ",
            "x=", round.((ranges[1], ranges[2]), digits=4), " y=", round.((ranges[3], ranges[4]), digits=4),
            " z=", round.((ranges[5], ranges[6]), digits=4), " → ", count(keep), "/", length(px), " particles")
        cols = _select_cols(cols, keep)
    elseif !fullbox
        @warn "getparticles_pluto: a spatial range was requested but this particle file has no " *
              ":x/:y/:z columns; the full domain is returned."
    end

    data = table(cols...; names=Tuple(outnames), presorted=false, copy=false)

    p = PartDataType()
    p.data = data; p.info = info
    p.lmin = info.levelmin; p.lmax = info.levelmax; p.boxlen = info.boxlen
    p.ranges = collect(ranges)
    p.selected_partvars = outnames
    p.used_descriptors = Dict{Any,Any}(); p.scale = info.scale
    verbose && println("[Mera]: PLUTO particles = $npart, fields ", join(string.(outnames), ", "))
    return p
end
