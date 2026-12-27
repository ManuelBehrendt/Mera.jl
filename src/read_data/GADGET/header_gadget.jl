# ====================================================================================
# What a GADGET-format file says about its run: which code wrote it, the particle counts, the units,
# the cosmology, the options the code was compiled with, and the box
#
# The codes that share the layout keep these in different places and under different names:
#
#              units                          cosmology             compile options
#   GADGET-2   the parameter file only        Header                not in the file
#   GADGET-3   `Units` group (AGORA)          Header                not in the file
#   EAGLE      `Units` group                  Header                numbered lines in `Config`
#   GADGET-4   `Parameters` group             `Parameters` group    attributes of `Config`
#   AREPO      Header, `Parameters`           Header                attributes of `Config`
#   GIZMO      Header, h divided out          Header, other names   a text in the Header
# ====================================================================================

_gadget_attr(h, k, default) = haskey(h, k) ? read(h[k]) : default

# the attributes of a group, or nothing: no such group, or a binary snapshot, which has none
_gadget_group(f, name) = !(f isa _GBinFile) && haskey(f, name) ? attributes(f[name]) : nothing
_gadget_params(f) = _gadget_group(f, "Parameters")

# The number under the first of `names` that one of the attribute sets has; `nothing` without any.
function _gadget_value(sets, names...)
    for attrs in sets, name in names
        attrs !== nothing && haskey(attrs, name) && return Float64(only(read(attrs[name])))
    end
    return nothing
end

# --- particle counts ------------------------------------------------------------------------

# A per-type Header array, always six long. GADGET-2/3 and AREPO write six entries; GADGET-4
# writes NTYPES of them (two in a dark-matter-only run), and may leave out the high words.
function _gadget_pertype(h, key, ::Type{T}) where {T}
    v = T.(vec(_gadget_attr(h, key, T[])))
    return length(v) >= 6 ? v[1:6] : vcat(v, zeros(T, 6 - length(v)))
end

# The particles of every type in the whole snapshot, in 64 bits: GADGET stores the counts in two
# 32-bit halves. A cutout of the Illustris/TNG web service only counts those in the file.
function _gadget_npart_total(h)
    haskey(h, "NumPart_Total") || return _gadget_pertype(h, "NumPart_ThisFile", Int64)
    return _gadget_pertype(h, "NumPart_Total", Int64) .+
           _gadget_pertype(h, "NumPart_Total_HighWord", Int64) .* Int64(2)^32
end

# The datasets of every particle type, taken from the first chunk that holds the type: chunk 0 of a
# zoom may have neither stars nor black holes.
function _gadget_datasets(fns)
    datasets = Dict{Int,Vector{String}}()
    for fn in fns
        total = _gadget_open(fn) do f
            for t in 0:5
                haskey(datasets, t) || !haskey(f, "PartType$t") || (datasets[t] = _gadget_dataset_names(f, t))
            end
            _gadget_npart_total(attributes(f["Header"]))
        end
        all(t -> total[t+1] == 0 || haskey(datasets, t), 0:5) && break
    end
    return datasets
end

_gadget_dataset_names(f, t) = collect(String, keys(f["PartType$t"]))
# a binary file that names its blocks also tells of black hole fields that Mera does not read: BHMA, ...
_gadget_dataset_names(f::_GBinFile, t) =
    append!(keys(f["PartType$t"]), t == 5 ? filter(l -> startswith(l, "BH"), f.labels) : String[])

# --- the code ---------------------------------------------------------------------------------

# AREPO writes its compile-time options into a group. Both spellings occur: `Config` in the files of
# the code, `Configuration` in the IllustrisTNG snapshot specification.
const _AREPO_CONFIG_GROUPS = ("Config", "Configuration")

# Codes that may name themselves in `Header/Code` AND are registered simcodes for this frontend. Any
# other name would be a simcode without a reader, so such a file counts as plain GADGET.
const _GADGET_KNOWN_SUBCODES = ("GADGET", "AREPO", "SWIFT", "GIZMO")

# Which of the codes that share the layout wrote this file; "GADGET" when nothing tells.
function _gadget_subcode(f)
    h = attributes(f["Header"])
    if haskey(h, "Code")
        code = uppercase(strip(string(read(h["Code"]))))
        return code in _GADGET_KNOWN_SUBCODES ? code : "GADGET"
    end
    _is_gizmo(f, h) && return "GIZMO"
    config = findfirst(g -> haskey(f, g), _AREPO_CONFIG_GROUPS)
    if config === nothing                   # cutouts of the Illustris/TNG web service name the run, L75n455FP
        return occursin(r"^L\d+n\d+(TNG|FP|DM|NR)", string(_gadget_attr(h, "SimulationName", ""))) ? "AREPO" : "GADGET"
    end
    # GADGET-4 writes a Config group too. It always sets NSOFTCLASSES, which AREPO does not
    # know, and it keeps the cosmology in Parameters rather than in the Header. EAGLE, a GADGET-3,
    # numbers the lines of its Config.
    names = keys(attributes(f[_AREPO_CONFIG_GROUPS[config]]))
    any(k -> k == "NSOFTCLASSES" || startswith(k, _EAGLE_OPTION), names) && return "GADGET"
    params = _gadget_params(f)
    !haskey(h, "Omega0") && params !== nothing && haskey(params, "Omega0") && return "GADGET"
    return "AREPO"
end

# GIZMO does not name itself. Its Header has names of its own since November 2020; older files are
# known by two datasets that only GIZMO writes.
function _is_gizmo(f, h)
    any(k -> haskey(h, k), ("GIZMO_version", "UnitLength_In_CGS", "Omega_Matter")) && return true
    return any(0:5) do t
        haskey(f, "PartType$t") && (haskey(f["PartType$t"], "ParticleIDGenerationNumber") ||
                                    haskey(f["PartType$t"], "ParticleChildIDsNumber"))
    end
end

# SWIFT writes a layout of its own that only looks like GADGET's: three box sizes, units and
# cosmology in groups with other names, other names for most datasets.
function _refuse_swift(f, fn::AbstractString)
    h = attributes(f["Header"]); units = _gadget_group(f, "Units")
    (length(_gadget_attr(h, "BoxSize", 0.0)) > 1 || (units !== nothing && haskey(units, "Unit length in cgs (U_L)"))) &&
        error("[Mera]: $(basename(fn)) is a SWIFT snapshot. Mera reads the files of GADGET, AREPO and " *
              "GIZMO; SWIFT keeps its units, cosmology and fields under other names.")
    return nothing
end

# --- compile options --------------------------------------------------------------------------

# The options the code was compiled with, by name; `nothing` when the file does not list them.
function _gadget_options(f)
    for g in _AREPO_CONFIG_GROUPS                                         # AREPO, GADGET-4, EAGLE
        attrs = _gadget_group(f, g)
        attrs === nothing && continue
        options = Dict{String,Any}(String(k) => read(attrs[k]) for k in keys(attrs))
        lines = [options[k] for k in keys(options) if startswith(k, _EAGLE_OPTION)]
        return isempty(lines) ? options : _gadget_option_lines(lines)
    end
    h = attributes(f["Header"])
    for text in ("Compile_Effective_Options", "Compile_Config_Options")   # GIZMO
        haskey(h, text) && return _gadget_option_lines(split(string(read(h[text])), '\n'))
    end
    return nothing
end

# EAGLE: `Config_option_001` holds the line "PMGRID 512"
const _EAGLE_OPTION = "Config_option_"

# options as lines of text: `NAME`, `NAME=value` or `NAME value`, with comments behind a #
function _gadget_option_lines(lines)
    options = Dict{String,Any}()
    for line in lines
        m = match(r"^\s*([A-Za-z]\w*)[\s=]*([^#]*)", line)
        m === nothing || (options[m[1]] = String(strip(m[2])))
    end
    return options
end

# The value of an option: a number, or C code for one such as `(5.0/3.0)`; `nothing` without one.
function _gadget_option(options, name::AbstractString)
    value = options === nothing ? nothing : get(options, name, nothing)
    value isa Real && return Float64(value)
    value isa AbstractString || return nothing
    parts = tryparse.(Float64, split(replace(value, r"[()\s]" => ""), '/'))
    (any(isnothing, parts) || length(parts) > 2) && return nothing
    return length(parts) == 1 ? parts[1] : parts[1] / parts[2]
end

# The adiabatic index, and whether the file tells it. The codes take 5/3 unless they are compiled with
# another value, so a file that lists its options tells it either way. Isothermal gas has the index 1.
function _gadget_gamma(options)
    options === nothing && return 5/3, false
    haskey(options, "ISOTHERM_EQS") && return 1.0, true
    return something(_gadget_option(options, "GAMMA"), _gadget_option(options, "EOS_GAMMA"), 5/3), true
end

# Isothermal AREPO runs leave the stored InternalEnergy alone and take their pressure from the parameter
# IsoSoundSpeed. The square of it is what :u has to hold, see _gas_particle_eos.
function _gadget_isothermal_u(f)
    options = _gadget_options(f)
    (options !== nothing && haskey(options, "ISOTHERM_EQS") && _gadget_subcode(f) == "AREPO") || return nothing
    c = _gadget_value((_gadget_params(f),), "IsoSoundSpeed")
    return c === nothing ? nothing : c^2
end

# --- units ----------------------------------------------------------------------------------------

# The code units of a run in CGS as its parameter file states them, with lengths and masses per h; 0
# for one that is not known. A binary snapshot records no units at all, so for those the parameter
# file is the only source; `file` names it when it was used.
const _GADGET_UNITS = ("UnitLength_in_cm", "UnitMass_in_g", "UnitVelocity_in_cm_per_s")
const _GIZMO_UNITS  = ("UnitLength_In_CGS", "UnitMass_In_CGS", "UnitVelocity_In_CGS")
function _gadget_units(f, h, path::String)
    for attrs in (h, _gadget_group(f, "Units"), _gadget_params(f))
        attrs === nothing && continue
        number(name) = something(_gadget_value((attrs,), name), 0.0)
        if haskey(attrs, first(_GADGET_UNITS))
            l, m, v = number.(_GADGET_UNITS)
            return (length=l, mass=m, velocity=v, file=nothing)
        elseif haskey(attrs, first(_GIZMO_UNITS))
            # GIZMO writes the length and the mass with h divided out already, whatever its guide
            # says (UNIT_LENGTH_IN_CGS in its source)
            l, m, v = number.(_GIZMO_UNITS)
            hub = something(_gadget_value((h,), "HubbleParam"), 1.0)
            return (length=l * hub, mass=m * hub, velocity=v, file=nothing)
        end
    end
    file, params = _gadget_unit_paramfile(path)
    file === nothing && return (length=0.0, mass=0.0, velocity=0.0, file=nothing)
    l, m, v = map(name -> something(_paramfile_number(params, name), 0.0), _GADGET_UNITS)
    return (length=l, mass=m, velocity=v, file=file)
end

# a number from a parameter file, where a comment may follow it: `3.085678e24   ;  Mpc / h`
_paramfile_number(params, k) = haskey(params, k) ? tryparse(Float64, first(split(params[k]))) : nothing

# The parameter file that sets the units: `parameters-usedvalues`, which GADGET and AREPO write
# into the output folder, else the one `param.txt` or `*.param` beside the snapshot that sets
# UnitLength_in_cm (GADGET-2 runs name their parameter file freely). With several, none is
# taken: guessing between two runs' files would be worse than the warning about defaults.
function _gadget_unit_paramfile(path::String)
    p, pd = _read_gadget_paramfile(path)
    pd !== nothing && haskey(pd, "UnitLength_in_cm") && return p, pd
    dir = isfile(path) ? dirname(abspath(path)) : path
    isdir(dir) || return nothing, nothing
    found = Tuple{String,Dict{Any,Any}}[]
    for fn in filter(f -> f == "param.txt" || endswith(f, ".param"), readdir(dir))
        d = _parse_gadget_paramfile(joinpath(dir, fn))
        d !== nothing && haskey(d, "UnitLength_in_cm") && push!(found, (joinpath(dir, fn), d))
    end
    return length(found) == 1 ? only(found) : (nothing, nothing)
end

# What turns the stored MagneticField into Mera's columns, code units in which B²/2 is an energy
# density and B = column·scale.Gauss. AREPO stores the comoving field in √(UnitPressure)·h/a². GIZMO,
# and the MHD version of GADGET-3, store the physical field in Gauss, or in the unit that their
# parameter UnitMagneticField_in_gauss sets.
function _gadget_field_factor(f, info::InfoType, gas_datasets)
    gauss = info.simcode == "GIZMO" ||
            any(in(gas_datasets), ("DivBcleaningFunctionPhi", "DivergenceOfMagneticField"))
    gauss || return 1.0 / sqrt(4π * info.aexp)
    unit = _gadget_value((attributes(f["Header"]),), "UnitMagneticField_In_Gauss")
    if unit === nothing
        file, params = _gadget_unit_paramfile(info.path)
        unit = file === nothing ? nothing : _paramfile_number(params, "UnitMagneticField_in_gauss")
    end
    return something(unit, 1.0) / info.scale.Gauss
end

# The factor from the stored InternalEnergy to a physical one: 1, but in the OWLS runs, which store it
# with a power of the scale factor `a` and say so in an attribute of the dataset.
function _gadget_energy_factor(f, a::Float64)
    (f isa _GBinFile || !haskey(f, "PartType0/InternalEnergy")) && return 1.0
    power = _gadget_value((attributes(f["PartType0/InternalEnergy"]),), "aexp-scale-exponent")
    return power === nothing ? 1.0 : a^power
end

# --- cosmology --------------------------------------------------------------------------------------

# Whether `Time` is the scale factor of a cosmological run. Where the run says so itself (GIZMO in
# the Header, GADGET-4 and AREPO in Parameters), that decides. Other files only have density
# parameters, which the parameter file of an isolated run may hold as well: there the redshift must
# fit, z = 1/Time - 1. Files without a redshift count as cosmological with a cosmological constant.
function _gadget_is_cosmological(h, attrs, time, om, ol)
    comoving = _gadget_value(attrs, "ComovingIntegrationOn")
    comoving === nothing || return comoving != 0
    (om > 0 || ol > 0) || return false
    haskey(h, "Redshift") || return ol > 0
    z = Float64(read(h["Redshift"]))
    (ol > 0 || z > 0) || return false                           # Ω alone: a matter-only universe has z > 0
    return time > 0 && isapprox(time, 1 / (1 + z); rtol=1e-3)
end

# Time, cosmology and unit scales from the Header of a snapshot or of a GROUP CATALOGUE, which
# carries the same fields: that is what lets `getgroups(path, snap)` work without a snapshot.
# `units` come from _gadget_units, and `params` are the attributes of the Parameters group.
function _gadget_header_cosmology!(info::InfoType, h; units, params=nothing, unit_length::Real=1.0,
                                   unit_density::Real=1.0, unit_velocity::Real=1.0,
                                   verbose::Bool=true)
    attrs = (h, params)
    value(default, names...) = something(_gadget_value(attrs, names...), default)
    hub = value(1.0, "HubbleParam"); hub > 0 || (hub = 1.0)
    om = value(0.0, "Omega0", "Omega_Matter"); ol = value(0.0, "OmegaLambda", "Omega_Lambda")
    info.time = something(_gadget_value((h,), "Time", "ExpansionFactor"), 0.0)       # OWLS has only the latter
    cosmological = _gadget_is_cosmological(h, attrs, info.time, om, ol)
    info.ndim = 3
    info.levelmin = 1; info.levelmax = 1               # particle code: no grid levels
    a = cosmological && info.time != 0 ? info.time : 1.0
    info.aexp = a
    info.H0 = value(1.0, "HubbleParam") * 100
    if cosmological
        info.omega_m = om; info.omega_l = ol; info.omega_b = value(0.0, "OmegaBaryon", "Omega_Baryon")
        curvature = 1 - om - ol - value(0.0, "Omega_Radiation")
        info.omega_k = abs(curvature) < 1e-5 ? 0.0 : curvature
    else
        info.omega_m = info.omega_l = info.omega_b = info.omega_k = 0.0
        verbose && ol > 0 && println("[Mera]: the density parameters in the header (OmegaLambda = $ol) are " *
            "not used: its time $(info.time) is no scale factor, so this run is read as one without cosmology.")
    end
    # The base units in CGS (a keyword other than 1.0 overrides the file), then the factors from
    # comoving to physical, so that getvar returns *physical* quantities:
    #   length ∝ a/h,  density ∝ h²/a³,  mass = ρ·l³ ∝ 1/h.
    # The velocity factor √a is applied to the velocity columns when they are read instead:
    # InternalEnergy is also a velocity² but is stored a-free, so it must not get an a from unit_v.
    #
    # Many snapshots leave out the units. GADGET's own documented defaults are used then: 1 kpc/h,
    # 1e10 Msol/h, 1 km/s, which is what the code assumes when the parameter file does not say more.
    # (A code unit of one centimetre made a disk galaxy weigh 1e-27 solar masses.)
    GADGET_UL, GADGET_UM, GADGET_UV = 3.085678e21, 1.989e43, 1.0e5
    ul0 = unit_length != 1.0 ? Float64(unit_length) : units.length > 0 ? units.length : GADGET_UL
    uv0 = unit_velocity != 1.0 ? Float64(unit_velocity) : units.velocity > 0 ? units.velocity : GADGET_UV
    ud0 = unit_density != 1.0 ? Float64(unit_density) :
          units.mass > 0 && units.length > 0 ? units.mass / units.length^3 : GADGET_UM / GADGET_UL^3
    verbose && unit_length == 1.0 && units.length <= 0 &&
        println("[Mera]: neither this snapshot nor a parameter file beside it records " *
                "units; using GADGET's defaults (1 kpc/h, 1e10 Msol/h, 1 km/s). Override with " *
                "unit_length=, unit_density= or unit_velocity= if your run used others.")
    info.unit_l = ul0 * a / hub
    info.unit_v = uv0
    info.unit_d = ud0 * hub^2 / a^3
    info.unit_m = info.unit_d * info.unit_l^3
    info.unit_t = info.unit_l / info.unit_v
    return a
end

# --- the box -----------------------------------------------------------------------------------------

# Mera's box is the cube [0, boxlen]³. That is the box of the run where it has one: [0, BoxSize], longer
# along an axis that LONG_X, LONG_Y, LONG_Z (GIZMO: BOX_LONG_X, ...) stretch. An isolated run may have
# none, or a BoxSize that it does not use, with its particles around the origin. Such a run gets a cube
# around its origin that holds all of them, and a run that reaches far beyond its BoxSize a larger cube.

# A look at a thousand positions of the most frequent type tells the cases apart: which part of them
# has a negative coordinate, and which part one beyond `boxsize`. A few may lie outside a proper box
# (AREPO does not wrap particles without periodic gravity), so 10 % decide.
function _gadget_where(fns, boxsize::Float64)
    for fn in fns
        sample = _gadget_open(fn) do f
            sets = [f["PartType$t"]["Coordinates"] for t in 0:5
                    if haskey(f, "PartType$t") && haskey(f["PartType$t"], "Coordinates")]
            isempty(sets) ? nothing : _gadget_sample(argmax(d -> size(d, 2), sets))
        end
        (sample === nothing || isempty(sample)) && continue
        part(outside) = count(p -> any(outside, p), eachcol(sample)) / size(sample, 2)
        part(<(0)) > 0.1 && return :around_origin
        part(>(boxsize)) > 0.1 && return :beyond
        return :inside
    end
    return :inside
end

# A thousand columns of a (3, n) dataset, in short pieces spread over all of it.
function _gadget_sample(x)
    n, pieces, len = size(x, 2), 16, 64
    n <= pieces * len && return read(x)
    source = _gadget_in_one_chunk(x) ? read(x) : x
    return reduce(hcat, [source[:, i:i+len-1] for i in round.(Int, range(1, n - len + 1; length=pieces))])
end

# AREPO compresses a dataset as one single HDF5 chunk. HDF5 would unpack it again for every piece that
# is read from it, so it is better read at once.
_gadget_in_one_chunk(x) =
    x isa HDF5.Dataset && !HDF5.iscontiguous(x) && last(HDF5.get_chunk(x)) >= last(size(x))

# The largest coordinate of all particles, without its sign, read in pieces.
function _gadget_reach(fns)
    reach = 0.0
    for fn in fns
        _gadget_open(fn) do f
            for t in 0:5
                (haskey(f, "PartType$t") && haskey(f["PartType$t"], "Coordinates")) || continue
                x = f["PartType$t"]["Coordinates"]; n = size(x, 2)
                step = _gadget_in_one_chunk(x) ? max(n, 1) : 1_000_000
                for i in 1:step:n
                    reach = max(reach, Float64(maximum(abs, x[:, i:min(i + step - 1, n)])))
                end
            end
        end
    end
    return reach
end

# The side of Mera's box for a run, and whether it is a cube around the run's origin.
function _gadget_box(fns, boxsize::Float64, options)
    stretch = maximum(k -> something(_gadget_option(options, k), 1.0),
                      ("LONG_X", "LONG_Y", "LONG_Z", "BOX_LONG_X", "BOX_LONG_Y", "BOX_LONG_Z"))
    side = boxsize * max(stretch, 1.0)
    place = side > 0 ? _gadget_where(fns, side) : :around_origin
    place === :inside && return side, false
    half = place === :around_origin
    reach = _gadget_reach(fns)
    side > 0 || (side = 1.0)
    while (half ? side / 2 : side) <= reach; side *= 2; end
    return side, half
end

# The lower corner of Mera's box in the coordinates of the run: 0, or -boxlen/2 for a cube around its
# origin. The same look as in _gadget_box, which chose the side.
function _gadget_corner(fns, info::InfoType)
    boxsize = _gadget_open(f -> _gadget_box_size(attributes(f["Header"])), first(fns))
    around = boxsize <= 0 || _gadget_where(fns, info.boxlen) === :around_origin
    return around ? -info.boxlen / 2 : 0.0
end

# BoxSize as a number; 0, no box, where the Header has none
_gadget_box_size(h) = Float64(only(_gadget_attr(h, "BoxSize", 0.0)))
