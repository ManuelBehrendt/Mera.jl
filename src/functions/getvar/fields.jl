# =====================================================================================
#  Derived-field dependency registry
# -------------------------------------------------------------------------------------
#  A declarative dependency graph that sits ALONGSIDE the procedural `get_data`
#  if/elseif compute chains (those are left untouched). It powers two things:
#
#   1. `getvar_requirements(kind, vars)`: the transitive set of RAW stored variables a
#      derived quantity needs, so high-level readers (project / quicklook) can read only
#      what they actually use instead of the whole hydro state.
#
#   2. `add_field(name, compute; depends_on, ...)`: a user-extensible field API
#      (cf. yt's `add_field`). Registered fields flow transparently through `getvar`
#      (and therefore through `projection` / `profile`, which call `getvar`).
#
#  The compute branches are NOT driven by this table: it only records the dependency
#  edges, so it can never regress an existing calculation.
# =====================================================================================

# Map each concrete data type to a registry "kind" key.
_field_kind(::Type{<:HydroDataType}) = :hydro
_field_kind(::Type{<:GravDataType})  = :gravity
_field_kind(::Type{<:RtDataType})    = :rt
_field_kind(::Type{<:PartDataType})  = :particle
_field_kind(::Type{<:ClumpDataType}) = :clump
_field_kind(::Type{<:SinkDataType})  = :sink
_field_kind(::Type)                  = :unknown
_field_kind(obj) = _field_kind(typeof(obj))

# Symbols that are geometry / structural and are always available (or read regardless),
# so they are never part of the "physical variables to read from disk" set.
const _GEOMETRY_LEAVES = Set{Symbol}([:cx, :cy, :cz, :x, :y, :z, :level, :cpu,
                                      :cellsize, :volume, :mu])

# -------------------------------------------------------------------------------------
# Built-in DIRECT dependency edges: derived var => the vars it is computed from (raw or
# derived). Transcribed from the getvar_* compute branches. Geometry leaves (positions,
# :level) are pruned by the resolver, so listing :x/:y/:z here is harmless and explicit.
# -------------------------------------------------------------------------------------
const FIELD_DEPS = Dict{Symbol, Dict{Symbol,Vector{Symbol}}}(

  :hydro => Dict{Symbol,Vector{Symbol}}(
    :cellsize=>[:level], :volume=>[:cellsize],
    :mass=>[:rho],
    :cs=>[:p,:rho], :σ_thermal=>[:p,:rho], :sigma_thermal=>[:p,:rho], :mu=>Symbol[],
    :T=>[:p,:rho], :Temp=>[:p,:rho], :Temperature=>[:p,:rho], :T_rt=>[:p,:rho],
    :overdensity=>[:rho], :delta=>[:rho],
    :entropy_specific=>[:p,:rho], :entropy_index=>[:p,:rho],
    :entropy_density=>[:p,:rho], :entropy_per_particle=>[:p,:rho],
    :entropy_total=>[:p,:rho,:mass],
    :jeanslength=>[:cs,:rho], :jeansnumber=>[:jeanslength,:cellsize],
    :jeanslength_iso=>[:cs,:rho], :jeanslength_ad=>[:cs,:rho],
    :jeansnumber_iso=>[:jeanslength_iso,:cellsize], :jeansnumber_ad=>[:jeanslength_ad,:cellsize],
    :jeansnumber_truelove=>[:jeanslength_iso,:cellsize],
    :jeansmass=>[:jeanslength,:rho],
    :freefall_time=>[:rho],
    :virial_parameter_local=>[:cs,:mass,:cellsize],
    :vx2=>[:vx], :vy2=>[:vy], :vz2=>[:vz],
    :v=>[:vx,:vy,:vz], :v2=>[:vx,:vy,:vz],
    :x=>[:cx], :y=>[:cy], :z=>[:cz],
    :r_cylinder=>[:x,:y], :r_sphere=>[:x,:y,:z], :ϕ=>[:x,:y],
    :r_sphere_periodic=>[:x,:y,:z], :r_cylinder_periodic=>[:x,:y],
    :vr_cylinder=>[:x,:y,:vx,:vy], :vr_cylinder2=>[:x,:y,:vx,:vy],
    :vϕ_cylinder=>[:x,:y,:vx,:vy], :vϕ_cylinder2=>[:x,:y,:vx,:vy],
    :vr_sphere=>[:x,:y,:z,:vx,:vy,:vz], :vθ_sphere=>[:x,:y,:z,:vx,:vy,:vz],
    :vϕ_sphere=>[:x,:y,:vx,:vy],
    :vr_sphere2=>[:vr_sphere], :vθ_sphere2=>[:vθ_sphere], :vϕ_sphere2=>[:vϕ_sphere],
    :hx=>[:x,:y,:z,:vx,:vy,:vz], :hy=>[:x,:y,:z,:vx,:vy,:vz], :hz=>[:x,:y,:z,:vx,:vy,:vz],
    :h=>[:hx,:hy,:hz],
    :lx=>[:mass,:hx], :ly=>[:mass,:hy], :lz=>[:mass,:hz], :l=>[:mass,:h],
    :lr_cylinder=>[:mass,:x,:y,:vx,:vy], :lϕ_cylinder=>[:mass,:x,:y,:vx,:vy],
    :lr_sphere=>[:mass,:x,:y,:z,:vx,:vy,:vz], :lθ_sphere=>[:mass,:x,:y,:z,:vx,:vy,:vz],
    :lϕ_sphere=>[:mass,:x,:y,:z,:vx,:vy,:vz],
    :mach=>[:v,:cs], :machx=>[:vx,:cs], :machy=>[:vy,:cs], :machz=>[:vz,:cs],
    :mach_r_cylinder=>[:vr_cylinder,:cs], :mach_phi_cylinder=>[:vϕ_cylinder,:cs],
    :mach_r_sphere=>[:vr_sphere,:cs], :mach_theta_sphere=>[:vθ_sphere,:cs],
    :mach_phi_sphere=>[:vϕ_sphere,:cs],
    # cell-centred magnetic field = mean of the constrained-transport faces (MHD runs)
    :bx=>[:bx_left,:bx_right], :by=>[:by_left,:by_right], :bz=>[:bz_left,:bz_right],
    # magnetosonic Mach numbers (need the magnetic field components in addition to v / cs / rho)
    :mach_alfven=>[:v,:bx,:by,:bz,:rho],
    :mach_fast=>[:v,:cs,:bx,:by,:bz,:rho],
    :mach_slow=>[:v,:cs,:bx,:by,:bz,:rho],
    # derived magnetic quantities: |B|, magnetic pressure B²/2, plasma β = P_th/P_mag,
    # Alfvén speed |B|/√ρ, magnetic energy per cell (B²/2)·V
    :bmag=>[:bx,:by,:bz], :pmag=>[:bx,:by,:bz], :beta=>[:p,:bx,:by,:bz],
    :v_alfven=>[:bx,:by,:bz,:rho], :e_magnetic=>[:bx,:by,:bz,:volume],
    # the field in cylindrical and spherical components about `center`
    :br_cylinder=>[:x,:y,:bx,:by,:bz], :bϕ_cylinder=>[:x,:y,:bx,:by,:bz],
    :b_magnitude_cylinder=>[:x,:y,:bx,:by,:bz],
    :br_sphere=>[:x,:y,:z,:bx,:by,:bz], :bθ_sphere=>[:x,:y,:z,:bx,:by,:bz],
    :bϕ_sphere=>[:x,:y,:z,:bx,:by,:bz],
    :ekin=>[:mass,:v], :etherm=>[:p,:volume],
  ),

  :gravity => Dict{Symbol,Vector{Symbol}}(
    :cellsize=>[:level], :volume=>[:cellsize],
    :x=>[:cx], :y=>[:cy], :z=>[:cz],
    :a_magnitude=>[:ax,:ay,:az],
    :specific_gravitational_energy=>[:epot],
    :ar_cylinder=>[:x,:y,:ax,:ay], :aϕ_cylinder=>[:x,:y,:ax,:ay],
    :a_magnitude_cylinder=>[:x,:y,:ax,:ay],
    :ar_sphere=>[:x,:y,:z,:ax,:ay,:az], :aθ_sphere=>[:x,:y,:z,:ax,:ay,:az],
    :aϕ_sphere=>[:x,:y,:z,:ax,:ay,:az],
    :r_cylinder=>[:x,:y], :r_sphere=>[:x,:y,:z], :ϕ=>[:x,:y],
    :r_sphere_periodic=>[:x,:y,:z], :r_cylinder_periodic=>[:x,:y],
  ),

  # Particles store positions/velocities/mass directly, so :x/:y/:z/:mass are leaves.
  # AREPO/GADGET gas thermodynamics. These are computed inline in getvar_particles.jl and
  # were missing from the registry, so `list_fields(:particles)` did not mention them even
  # though `getvar` accepts them. Registered here after checking each against dispatch:
  #   :volume  = mass/ρ            (:mass is a base column, always loaded)
  #   :p       = (γ-1)·ρ·u
  #   :cs      = √(γ(γ-1)·u)       (NO μ term, so no optional dependency)
  #   :T       = (γ-1)·u·μ·m_H/k_B (μ from :ne when present, else neutral-primordial μ≈1.22)
  #   :etherm  = m·u
  # `:mach` is deliberately NOT registered: it does not exist for particles at all
  # (getvar refuses it, see `_unknown_var_error`). Only :mach_alfven/:mach_fast/:mach_slow
  # do, and those need the magnetic field, which is already recorded below.
  :particle => Dict{Symbol,Vector{Symbol}}(
    :vx2=>[:vx], :vy2=>[:vy], :vz2=>[:vz],
    :v=>[:vx,:vy,:vz], :v2=>[:vx,:vy,:vz],
    :r_cylinder=>[:x,:y], :r_sphere=>[:x,:y,:z], :ϕ=>[:x,:y],
    :r_sphere_periodic=>[:x,:y,:z], :r_cylinder_periodic=>[:x,:y],
    :vr_cylinder=>[:x,:y,:vx,:vy], :vϕ_cylinder=>[:x,:y,:vx,:vy],
    :vr_sphere=>[:x,:y,:z,:vx,:vy,:vz], :vθ_sphere=>[:x,:y,:z,:vx,:vy,:vz],
    :vϕ_sphere=>[:x,:y,:vx,:vy],
    :vr_cylinder2=>[:vr_cylinder], :vϕ_cylinder2=>[:vϕ_cylinder],
    :vr_sphere2=>[:vr_sphere], :vθ_sphere2=>[:vθ_sphere], :vϕ_sphere2=>[:vϕ_sphere],
    :hx=>[:x,:y,:z,:vx,:vy,:vz], :hy=>[:x,:y,:z,:vx,:vy,:vz], :hz=>[:x,:y,:z,:vx,:vy,:vz],
    :h=>[:hx,:hy,:hz],
    :lx=>[:mass,:hx], :ly=>[:mass,:hy], :lz=>[:mass,:hz], :l=>[:mass,:h],
    :lr_cylinder=>[:mass,:x,:y,:vx,:vy], :lϕ_cylinder=>[:mass,:x,:y,:vx,:vy],
    :lr_sphere=>[:mass,:x,:y,:z,:vx,:vy,:vz], :lθ_sphere=>[:mass,:x,:y,:z,:vx,:vy,:vz],
    :lϕ_sphere=>[:mass,:x,:y,:z,:vx,:vy,:vz],
    :ekin=>[:mass,:vx,:vy,:vz],
    :age=>[:birth], :zform=>[:birth], :formation_redshift=>[:birth], :formation_time=>[:birth],
    # AREPO/GADGET gas thermodynamics (see the note above this Dict)
    :volume=>[:rho], :cellsize=>[:volume], :p=>[:rho,:u], :cs=>[:u],
    :pressure=>[:rho,:u], :sound_speed=>[:u], :etherm=>[:u],
    # radiative cooling (AREPO/TNG GFM_CoolingRate -> :coolrate)
    :t_cool=>[:rho,:u,:coolrate], :l_cool=>[:rho,:u,:coolrate],
    :T=>[:u], :Temp=>[:u], :Temperature=>[:u],
    # gas magnetic field (AREPO/TNG): :bx/:by/:bz are stored leaves; these are the derived quantities
    :bmag=>[:bx,:by,:bz], :pmag=>[:bx,:by,:bz], :beta=>[:rho,:u,:bx,:by,:bz],
    :v_alfven=>[:bx,:by,:bz,:rho], :e_magnetic=>[:bx,:by,:bz,:volume],
    :mach_alfven=>[:vx,:vy,:vz,:bx,:by,:bz,:rho],
    :mach_fast=>[:vx,:vy,:vz,:rho,:u,:bx,:by,:bz],
    :mach_slow=>[:vx,:vy,:vz,:rho,:u,:bx,:by,:bz],
  ),

  :clump => Dict{Symbol,Vector{Symbol}}(
    :x=>[:peak_x], :y=>[:peak_y], :z=>[:peak_z],
    :mass=>[:mass_cl],
    :v=>[:vx,:vy,:vz], :ekin=>[:mass_cl,:vx,:vy,:vz],
  ),

  :sink => Dict{Symbol,Vector{Symbol}}(
    :mass=>[:msink],
    :v=>[:vx,:vy,:vz], :ekin=>[:msink,:vx,:vy,:vz], :l=>[:lx,:ly,:lz],
    :r_cylinder=>[:x,:y], :r_sphere=>[:x,:y,:z],
  ),

  :rt => Dict{Symbol,Vector{Symbol}}(
    :cellsize=>[:level], :volume=>[:cellsize],
    :x=>[:cx], :y=>[:cy], :z=>[:cz],
    :r_cylinder=>[:x,:y], :r_sphere=>[:x,:y,:z], :ϕ=>[:x,:y],
    :r_sphere_periodic=>[:x,:y,:z], :r_cylinder_periodic=>[:x,:y],
  ),
)

# -------------------------------------------------------------------------------------
# Fields that depend on the run: name => the columns it needs, for one loaded object with the columns
# `have`. The table above holds for every run and cannot name them. They are the photon groups of
# RT data, the ionization fractions in the gas of an RT run, and the radiation groups of gas that
# stores radiation energies (:Erad_0, …).
# -------------------------------------------------------------------------------------
function _run_fields(kind::Symbol, info, have)
    kind === :rt && return _photon_fields(info)
    kind === :hydro && return merge(_ion_fields(info), _radiation_energy_fields(have))
    return Dict{Symbol,Vector{Symbol}}()
end

function _photon_fields(info)
    fields = Dict{Symbol,Vector{Symbol}}()
    groups = 1:(info.nvarrt ÷ 4)
    photons(g) = Symbol(:Np, g)
    flux(g) = [Symbol(:Fx, g), Symbol(:Fy, g), Symbol(:Fz, g)]
    for g in groups
        fields[Symbol(:Fmag, g)] = flux(g)
        fields[Symbol(:reducedflux, g)] = [photons(g); flux(g)]
    end
    fields[:Np_total] = photons.(groups)
    # in physical units, for which the file info_rt_*.txt gives the numbers
    rtd = _rt_descriptor(info)
    haskey(rtd, :unit_pf) && haskey(rtd, :group_egy) || return fields
    for g in groups
        fields[Symbol(:Fmag, g, :_cgs)] = flux(g)
        for name in (Symbol(:Np, g, :_cgs), Symbol(:photon_energy_density, g), Symbol(:Gamma_HI, g),
                     Symbol(:photoheating_HI, g))
            fields[name] = [photons(g)]
        end
    end
    for name in (:rad_energy_density, :rad_temperature, :Gamma_HI, :photoheating_HI)
        fields[name] = photons.(groups)
    end
    return fields
end

function _ion_fields(info)
    fields = Dict{Symbol,Vector{Symbol}}()
    ions = _rt_ion_columns(info)
    isempty(ions) && return fields
    names = info.variable_list
    sp = _rt_species(_rt_descriptor(info), names)
    max(sp.iHI, sp.iHII, sp.iHeII, sp.iHeIII) <= length(names) || return fields
    HII = names[sp.iHII]
    HI = sp.isH2 ? names[sp.iHI] : HII              # without H2 chemistry xHI = 1 - xHII
    electrons = sp.isH2 ? filter(!=(HI), ions) : ions
    fields[:xHI] = [HI]; fields[:xHII] = [HII]
    fields[:n_HI] = [:rho, HI]; fields[:n_HII] = [:rho, HII]; fields[:n_e] = [:rho; electrons]
    fields[:em_recomb] = [:rho, HII]
    fields[:mu] = ions
    fields[:T_rt] = fields[:recomb_rate] = [:p; :rho; ions]
    if sp.isHe
        fields[:xHeII] = [names[sp.iHeII]]; fields[:xHeIII] = [names[sp.iHeIII]]
    end
    if sp.isH2
        fields[:xH2] = [HI, HII]; fields[:n_H2] = [:rho, HI, HII]
    end
    return fields
end

function _radiation_energy_fields(have)
    fields = Dict{Symbol,Vector{Symbol}}()
    stored = sort!([parse(Int, m[1]) for m in match.(r"^Erad_(\d+)$", string.(collect(have))) if m !== nothing])
    isempty(stored) && return fields
    energy(g) = Symbol(:Erad_, g)
    fields[:rad_energy_density] = fields[:rad_temperature] = energy.(stored)
    for g in stored                                 # :Erad_0 is group 1, as for RAMSES-RT
        fields[Symbol(:photon_energy_density, g + 1)] = [energy(g)]
        fields[Symbol(:reducedflux, g + 1)] = [energy(g), Symbol(:Fradx_, g), Symbol(:Frady_, g), Symbol(:Fradz_, g)]
    end
    return fields
end

# -------------------------------------------------------------------------------------
# User-registered fields. USER_FIELDS[kind][name] => (; compute, depends_on, unit, description)
# -------------------------------------------------------------------------------------
const USER_FIELDS = Dict{Symbol, Dict{Symbol,Any}}()

# The registries above are keyed in the SINGULAR (:particle, :clump) while every user-facing
# name for a data kind is plural: `getparticles`, `getclumps`, `list_fields(:particles)`.
# That mismatch silently returned an EMPTY field list for particles and clumps: the 39
# particle entries were there all along, just under a key nobody passes. Normalising at the
# boundary lets both spellings reach the same registry.
const _KIND_ALIASES = Dict(:particles => :particle, :clumps => :clump, :sinks => :sink)
_canon_kind(k::Symbol) = get(_KIND_ALIASES, k, k)

# -------------------------------------------------------------------------------------
# OPTIONAL dependencies.
#
# Some derived fields need one set of columns to work at all, and *prefer* another that
# merely improves them. AREPO gas temperature is the case that forced this: `:T` throws
# without `:u`, but takes μ from the electron abundance `:ne` when it was loaded and falls
# back to a neutral-primordial μ ≈ 1.22 otherwise. The two differ by up to ~2x for ionised
# gas, so `getvar(gas, :T)` is not a function of the snapshot alone; it is a function of the
# snapshot AND the `vars=` used at load time, and nothing used to say so.
#
# A single `depends_on` list cannot express that: listing `:ne` makes `getvar_requirements`
# demand a column that is not required (so a legitimate vars=[:rho,:u] load looks
# insufficient), while omitting it records nothing about the silent change in result.
#
# Kept in parallel dicts rather than widening FIELD_DEPS' value type, so every existing
# consumer of FIELD_DEPS keeps working unchanged.
const _T_VARIANTS = "μ from :ne when it was loaded; neutral-primordial μ≈1.22 otherwise " *
                    "(up to ~2x apart for ionised gas)"

const FIELD_OPTIONAL = Dict{Symbol, Dict{Symbol,Vector{Symbol}}}(
    :particle => Dict{Symbol,Vector{Symbol}}(
        :T => [:ne], :Temp => [:ne], :Temperature => [:ne],
    ),
)
const FIELD_VARIANTS = Dict{Symbol, Dict{Symbol,String}}(
    :particle => Dict{Symbol,String}(
        :T => _T_VARIANTS, :Temp => _T_VARIANTS, :Temperature => _T_VARIANTS,
    ),
)

_field_optional(kind::Symbol, name::Symbol) =
    get(get(FIELD_OPTIONAL, _canon_kind(kind), Dict{Symbol,Vector{Symbol}}()), name, Symbol[])
_field_variants(kind::Symbol, name::Symbol) =
    get(get(FIELD_VARIANTS, _canon_kind(kind), Dict{Symbol,String}()), name, "")

# Declare an optional dependency for a built-in field.
function _register_optional!(kind::Symbol, name::Symbol, optional::Vector{Symbol}, variants::String)
    kind = _canon_kind(kind)
    get!(FIELD_OPTIONAL, kind, Dict{Symbol,Vector{Symbol}}())[name] = optional
    isempty(variants) || (get!(FIELD_VARIANTS, kind, Dict{Symbol,String}())[name] = variants)
    return nothing
end

# -------------------------------------------------------------------------------------
# Resolver: transitive closure of a derived var down to leaf (raw) symbols.
# -------------------------------------------------------------------------------------
function _resolve_leaves!(out::Set{Symbol}, kind::Symbol, var::Symbol, seen::Set{Symbol})
    (var in seen) && return out
    push!(seen, var)
    deps = nothing
    if haskey(FIELD_DEPS, kind) && haskey(FIELD_DEPS[kind], var)
        deps = FIELD_DEPS[kind][var]
    end
    if deps === nothing
        push!(out, var)            # leaf: raw stored var or unknown symbol
    else
        for d in deps
            _resolve_leaves!(out, kind, d, seen)
        end
    end
    return out
end

"""
    required_raw_vars(kind::Symbol, var::Symbol) -> Set{Symbol}

The transitive set of leaf (raw) symbols a derived `var` is built from, for the given
data-type `kind` (`:hydro`, `:gravity`, `:rt`, `:particle`, `:clump`, `:sink`). Includes geometry
leaves; use [`getvar_requirements`](@ref) for the physical-variables-to-read set.
"""
required_raw_vars(kind::Symbol, var::Symbol) =
    _resolve_leaves!(Set{Symbol}(), _canon_kind(kind), var, Set{Symbol}())

"""
    getvar_requirements(kind::Symbol, vars) -> Vector{Symbol}

The sorted set of **physical stored variables** that must be read to compute `vars`
(a Symbol or a collection), with always-present geometry leaves (`:cx/:cy/:cz`, `:level`,
`:x/:y/:z`, `:cellsize`, `:volume`, …) removed. Unknown/custom symbols are returned as-is
(callers can detect these and fall back to reading everything).

```julia
getvar_requirements(:hydro, :ekin)        # [:rho, :vx, :vy, :vz]
getvar_requirements(:hydro, [:sd, :T])    # [:rho, :p]   (:sd is an alias of surface density → :rho)
```

With `include_optional=true` the optional columns are added too (see [`getvar_optional`](@ref)),
for a caller that would rather read a little more than get the fallback result.
"""
function getvar_requirements(kind::Symbol, vars; include_optional::Bool=false)
    kind = _canon_kind(kind)
    vlist = vars isa Symbol ? (vars,) : vars
    out = Set{Symbol}()
    for v in vlist
        # :sd / :surfacedensity are projection aliases for a mass(=:rho) map
        vv = (v === :sd || v === :surfacedensity) ? :mass : v
        union!(out, required_raw_vars(kind, vv))
        # Optional columns are NEVER part of the required set: including them would make a
        # perfectly valid load look insufficient. They are added only when asked for, e.g. by
        # a caller that would rather read a bit more than get the fallback variant.
        include_optional && union!(out, _field_optional(kind, vv))
    end
    setdiff!(out, _GEOMETRY_LEAVES)
    return sort!(collect(out))
end

"""
    getvar_optional(kind::Symbol, vars) -> Vector{Symbol}

The **optional** columns of `vars`, the ones that change the *result* when present but are not
needed for it to work. Empty for most fields.

The case this exists for is AREPO gas temperature: `getvar(gas, :T)` needs `:u`, but takes μ
from `:ne` when that was loaded and otherwise falls back to a neutral-primordial μ ≈ 1.22.
The two differ by up to a factor ~2 for ionised gas, so which variant ran depends on the
`vars=` used at load time. [`getvar_requirements`](@ref) deliberately does **not** report
these, so they never make a valid load look insufficient.

```julia
getvar_requirements(:particles, :T)   # [:u]: what it needs
getvar_optional(:particles, :T)       # [:ne]: what would improve it
```
"""
function getvar_optional(kind::Symbol, vars)
    kind = _canon_kind(kind)
    vlist = vars isa Symbol ? (vars,) : vars
    out = Set{Symbol}()
    for v in vlist
        union!(out, _field_optional(kind, v))
    end
    return sort!(collect(out))
end

# -------------------------------------------------------------------------------------
# User-extensible field API
# -------------------------------------------------------------------------------------
"""
    add_field(name::Symbol, compute::Function; depends_on=Symbol[], datatypes=:hydro,
              unit::Symbol=:standard, rowwise=false, description::String="")

Register a user-defined derived field that then behaves like any built-in `getvar`
quantity: it works in `getvar`, and therefore in `projection`, `profile`, `phase`, etc.

* `compute(dataobject, deps)`: your kernel. `deps` is a `Dict{Symbol,Vector}` holding the
  arrays of `depends_on` (already centered / masked consistently). Return the field in
  **code units**; the requested `unit` (or this field's default `unit`) is applied for you.
* `depends_on`: the variables your kernel needs (built-in or other user fields). These are
  also recorded in the dependency graph so [`getvar_requirements`](@ref) (and the
  read-only-what-you-need logic in `project`/`quicklook`) cover your field.
* `datatypes`: a kind symbol or collection of them: `:hydro`, `:gravity`, `:rt`,
  `:particle`, `:clump`, `:sink`.
* `unit`: the unit that `getvar` applies when a call names none, such as `:g_cm3`. `:standard` means
  code units, and a number is the factor itself. `:SI` and `:cgs` are an error, because Mera does not
  know what your field measures.
* `rowwise`: with `true` your field is computed on all threads, see below.

```julia
add_field(:vmag2, (o, d) -> d[:vx].^2 .+ d[:vy].^2 .+ d[:vz].^2; depends_on=[:vx,:vy,:vz], rowwise=true)
getvar(gas, :vmag2)
projection(gas, :vmag2)
```

!!! note "Your field on several threads"
    Mera computes its own quantities on all threads: it cuts a long table into parts of 131 072 rows,
    and each thread takes one part after the other. Mera cannot see whether this is right for your
    function, so by default the function gets all rows in one call, on one thread. `rowwise=true`
    is your promise that

    * each value needs the numbers of its own row only, the row of one cell or particle, and
    * the function may run on several threads at the same time.

    The function is then called once for each part, and `dataobject` and `deps` hold the rows of
    that part. Arithmetic with `.+`, `.*` or `sqrt.()` fits. A function that looks at other rows does not
    fit, such as a division by the largest value, a sorted list or a running sum, and neither does one
    that calls Python. Mera compares a thousand values and stops with an error if they change with the
    rows that are computed together.

See also [`delete_field`](@ref), [`list_fields`](@ref).

`optional` lists columns that change the result when they are loaded but are not needed, as
described for [`getvar_optional`](@ref); `variants` is a short text, shown in the field listings,
that says how the result differs with and without them.
"""
function add_field(name::Symbol, compute::Function;
                   depends_on::AbstractVector{Symbol}=Symbol[],
                   optional::AbstractVector{Symbol}=Symbol[],
                   variants::String="",
                   datatypes=:hydro, unit=:standard, rowwise::Bool=false, description::String="")
    unit isa Symbol && _is_system(unit) && throw(ArgumentError(
        "add_field: Mera does not know what :$name measures, so there is no unit for :$unit. Name the unit, for example :kg_m3."))
    kinds = datatypes isa Symbol ? (datatypes,) : datatypes
    deps = collect(Symbol, depends_on)
    opts = collect(Symbol, optional)
    isempty(intersect(deps, opts)) || throw(ArgumentError(
        "add_field: $(intersect(deps, opts)) appears in both depends_on and optional. A " *
        "column is either required or optional, not both."))
    for kind in kinds
        k = _canon_kind(kind)
        reg = get!(USER_FIELDS, k, Dict{Symbol,Any}())
        reg[name] = (compute=compute, depends_on=deps, optional=opts, variants=variants,
                     unit=unit, rowwise=rowwise, description=description)
        # record edges so the requirements resolver can see through the custom field. ONLY the
        # required deps go in: an optional column must never make a load look insufficient.
        get!(FIELD_DEPS, k, Dict{Symbol,Vector{Symbol}}())[name] = deps
        isempty(opts) && isempty(variants) || _register_optional!(k, name, opts, variants)
    end
    return nothing
end

# What Mera itself says about its quantities. A field of the user may have the name of one of them;
# `delete_field` then brings these records back.
const _BUILTIN_RECORDS = deepcopy((FIELD_DEPS, FIELD_OPTIONAL, FIELD_VARIANTS))

"""
    delete_field(name::Symbol; datatypes=:all)

Remove a previously [`add_field`](@ref)-registered field. `datatypes=:all` (default)
removes it from every kind; otherwise pass a kind symbol or collection. A quantity of Mera with the
same name is available again.

Returns `nothing`.
"""
function delete_field(name::Symbol; datatypes=:all)
    kinds = datatypes === :all ? collect(keys(USER_FIELDS)) :
            (datatypes isa Symbol ? (datatypes,) : datatypes)
    for kind in kinds
        kind = _canon_kind(kind)
        haskey(USER_FIELDS, kind) && delete!(USER_FIELDS[kind], name)
        for (records, builtin) in zip((FIELD_DEPS, FIELD_OPTIONAL, FIELD_VARIANTS), _BUILTIN_RECORDS)
            haskey(records, kind) || continue
            own = haskey(builtin, kind) ? get(builtin[kind], name, nothing) : nothing
            own === nothing ? delete!(records[kind], name) : (records[kind][name] = own)
        end
    end
    return nothing
end

"""
    list_fields(kind::Symbol=:hydro; builtin::Bool=false) -> Vector{Symbol}

The registered derived-field names for a data-type `kind` (`:hydro`, `:gravity`, `:rt`,
`:particle`, `:clump`, `:sink`), sorted.

By default only the **user-added** fields (registered with [`add_field`](@ref)) are returned:
this is the back-compatible behaviour. With `builtin=true` the result also includes the
**built-in** derived quantities known to the dependency registry (`FIELD_DEPS[kind]`), so you get
a single combined list of everything resolvable for that kind:

```julia
list_fields(:hydro)                 # only the fields you added
list_fields(:hydro; builtin=true)   # built-in registry fields ∪ your custom fields
```

Fields that depend on the run are not in this list: the photon groups of an RT run, its ionization
fractions, and what follows from them (`:Gamma_HI`, `:n_e`, …). `list_fields(data)` with a loaded
object names them as well. `getvar()` without arguments prints a catalogue of everything.
"""
function list_fields(kind::Symbol=:hydro; builtin::Bool=false)
    kind = _canon_kind(kind)
    names = haskey(USER_FIELDS, kind) ? collect(keys(USER_FIELDS[kind])) : Symbol[]
    if builtin && haskey(FIELD_DEPS, kind)
        union!(names, keys(FIELD_DEPS[kind]))
    end
    return sort!(names)
end

"""
    list_fields(data; io=stdout) -> Vector{NamedTuple}

Which derived fields are available **for this loaded object**, and, where it matters, which
*variant* of a field would actually run. Unlike `list_fields(:particles)`, which answers for a
data *kind*, this answers for the columns you actually read.

Each entry is `(name, available, missing, using_optional, note)`:

- `available`: nothing is missing, so `getvar(data, name)` will work;
- `missing`: the required columns that are absent, and `:cosmological_run` for a field that only
  such a run has (empty when `available`);
- `using_optional`: optional columns that ARE loaded and will therefore be used;
- `note`: the variant description, when the field has one.

Quantities that need a second object (`:Fg` and `:gravitational_energy` need the gas,
`:photoionizations` and `:ionization_balance` as well) are not listed.

This exists because a field's *value* can depend on what was loaded, not only on the
snapshot. `getvar(gas, :T)` takes μ from `:ne` when present and falls back to a
neutral-primordial μ ≈ 1.22 otherwise, up to a factor ~2 apart for ionised gas, so the same
call on the same snapshot gives different temperatures depending on the `vars=` used at load
time. This is the only place that says so.

```julia
[f.name for f in list_fields(gas) if f.available]             # everything getvar(gas, ...) can derive

# gas particles of an AREPO or GADGET run, loaded without :ne
for f in list_fields(gas)
    f.name === :T && println(f.note, "   using: ", f.using_optional)
end
# → "μ from :ne when it was loaded; neutral-primordial μ≈1.22 otherwise"   using: Symbol[]
```

See also [`getvar_requirements`](@ref), [`getvar_optional`](@ref), [`field_info`](@ref).
"""
function list_fields(data; io=nothing)
    kind = _field_kind(data)
    kind === :unknown && throw(ArgumentError(
        "list_fields: $(typeof(data)) is not a Mera data object. Pass a kind symbol " *
        "(e.g. list_fields(:particles)) or a loaded hydro/particle/gravity/rt/clump/sink object."))
    have = Set{Symbol}(propertynames(data.data.columns))
    of_this_run = _run_fields(kind, data.info, have)
    foreach(name -> delete!(of_this_run, name), list_fields(kind))     # your own field of that name counts
    out = NamedTuple[]
    for name in union(list_fields(kind; builtin=true), keys(of_this_run))
        opt  = _field_optional(kind, name)
        miss = haskey(of_this_run, name) ? setdiff(of_this_run[name], have) :
                                           _missing_for(kind, name, have, data.info)
        push!(out, (name=name, available=isempty(miss), missing=miss,
                    using_optional=Symbol[o for o in opt if o in have],
                    note=_field_variants(kind, name)))
    end
    sort!(out, by = e -> String(e.name))
    if io !== nothing
        for e in out
            status = e.available ? "ok " : "-- "
            optstr = join(e.using_optional, ", ")
            extra = isempty(e.note) ? "" :
                    (isempty(e.using_optional) ? "   [fallback variant: " * e.note * "]" :
                                                 "   [using " * optstr * "]")
            println(io, "  ", status, rpad(String(e.name), 22),
                    e.available ? "" : "needs " * join(e.missing, ", "), extra)
        end
    end
    return out
end

# What `getvar(data, name)` lacks: required columns that were not loaded, or a cosmological run. The
# formation scale factor (:aform, AREPO and GADGET) does what :birth does in RAMSES, in any run.
function _missing_for(kind::Symbol, name::Symbol, have, info)
    name in (:age, :zform, :formation_redshift) && :aform in have && return Symbol[]
    miss = Symbol[r for r in getvar_requirements(kind, name) if !(r in have)]
    name in (:delta, :overdensity, :zform, :formation_redshift, :formation_time) &&
        !iscosmological(info) && push!(miss, :cosmological_run)
    name in (:delta, :overdensity) && iscosmological(info) && info.omega_b <= 0 && push!(miss, :omega_b)
    return miss
end

"""
    field_info(name::Symbol; kind::Symbol=:hydro)

The registration record `(; compute, depends_on, optional, variants, unit, rowwise, description)` for a
user field, or `nothing` if it isn't registered for that `kind`.

Returns that record as a named tuple, or `nothing` for an unknown name.
"""
field_info(name::Symbol; kind::Symbol=:hydro) = _field_info(name, _canon_kind(kind))
function _field_info(name::Symbol, kind::Symbol)
    if haskey(USER_FIELDS, kind) && haskey(USER_FIELDS[kind], name)
        return USER_FIELDS[kind][name]
    end
    # built-in: synthesise the same record shape so callers do not need two code paths
    deps = get(get(FIELD_DEPS, kind, Dict{Symbol,Vector{Symbol}}()), name, nothing)
    deps === nothing && return nothing
    return (compute=nothing, depends_on=deps, optional=_field_optional(kind, name),
            variants=_field_variants(kind, name), unit=:standard, rowwise=true,
            description="built-in field (computed in getvar)")
end

# -------------------------------------------------------------------------------------
# getvar hook: split requested vars into built-in vs user-registered, compute each, merge.
# Built-in vars take the EXISTING `get_data` path unchanged (zero regression). Called by
# `_get_quantities`, for all rows of the data or for a part of them.
# -------------------------------------------------------------------------------------
# Call the existing per-type `get_data`, threading `hydro_data` only when supplied (the
# hydro/particle/clump overloads don't accept that kwarg; gravity/rt do).
function _call_get_data(obj, vars, units, center, mask, ref_time, hydro_data)
    GC.@preserve obj hydro_data begin                # see _plain_vector
        data, gas = _with_plain_vectors(obj), _with_plain_vectors(hydro_data)
        return gas === nothing ? get_data(data, vars, units, center, mask, ref_time) :
                                 get_data(data, vars, units, center, mask, ref_time; hydro_data=gas)
    end
end

# `direction=:x` or `:y`: another axis of the box in the role of z.
#
# In Cartesian output the chosen axis comes last: :x, :y, :z give z, y, x for `:x` and z, x, y for `:y`, and
# the components of velocities, accelerations, fields and angular momenta change places in the same way.
# This needs no computation, only the name of the axis that is asked for.
#
# All other quantities are computed about z from the same data with its axes renamed in cyclic order. The
# chosen axis is then the axis of the cylindrical and spherical quantities, and a rotation keeps its sense.
const _CARTESIAN_NAME = r"^(|c|v|a|F|b|h|l|mach|Frad|peak_)([xyz])(\d*|_\d+|_left|_right)$"
const _CHOSEN_AXIS_LAST = Dict(:x => (x=:z, y=:y, z=:x), :y => (x=:z, y=:x, z=:y))
const _CHOSEN_AXIS_IS_Z = Dict(:x => (x=:y, y=:z, z=:x), :y => (x=:z, y=:x, z=:y))

# :vx with `axes = (x=:z, ...)` is :vz; a name without an axis stays as it is
function _with_axis(name::Symbol, axes)
    m = match(_CARTESIAN_NAME, String(name))
    return m === nothing ? name : Symbol(m[1], axes[Symbol(m[2])], m[3])
end

# The same rows with their axes renamed. The table gets no key, which would sort the rows again.
function _turned(data, axes)
    columns = IndexedTables.columns(data.data)
    names   = filter(name -> haskey(columns, _with_axis(name, axes)), keys(columns))
    renamed = NamedTuple{names}(map(name -> columns[_with_axis(name, axes)], names))
    return construct_datatype(IndexedTables.table(renamed; copy=false), data)
end
_turned(::Nothing, axes) = nothing
_turned_center(center, axes) = center === _CORNER ? center : [center[findfirst(==(a), (:x, :y, :z))] for a in axes]

function _get_data_along(direction, dataobject, vars, units, center, mask, ref_time, hydro_data)
    haskey(_CHOSEN_AXIS_LAST, direction) || throw(ArgumentError("direction must be :x, :y or :z, not :$direction"))
    results = Dict{Symbol,Any}()
    function compute!(places, name, data, gas, origin)
        isempty(places) && return
        asked = name.(vars[places])
        found = get_data_userfields(data, asked, units[places], :z, origin, mask, ref_time; hydro_data=gas)
        for (v, a) in zip(vars[places], asked)
            results[v::Symbol] = length(asked) == 1 ? found : found[a]
        end
    end
    cartesian = [occursin(_CARTESIAN_NAME, String(v)) && _user_field(dataobject, v) === nothing for v in vars]
    swapped, turned = _CHOSEN_AXIS_LAST[direction], _CHOSEN_AXIS_IS_Z[direction]
    compute!(findall(cartesian), v -> _with_axis(v, swapped), dataobject, hydro_data, center)
    compute!(findall(.!cartesian), identity, _turned(dataobject, turned), _turned(hydro_data, turned),
             _turned_center(center, turned))
    return length(vars) == 1 ? results[vars[1]] : results
end

"""
ASCII spellings of the Greek-lettered coordinate components.

The canonical names carry the actual Greek letter (`:vθ_sphere`, `:vϕ_cylinder`) because that
is what the physics is written with, but `:vtheta_sphere` is the natural thing to type. Both
spellings work, and a `getvar` call for several quantities returns the values under both.
"""
const _VAR_ASCII = Dict{Symbol,Symbol}(
    :vtheta_sphere   => :vθ_sphere,    :vphi_sphere    => :vϕ_sphere,
    :vphi_cylinder   => :vϕ_cylinder,  :vphi_cylinder2 => :vϕ_cylinder2,
    :ltheta_sphere   => :lθ_sphere,    :lphi_sphere    => :lϕ_sphere,
    :lphi_cylinder   => :lϕ_cylinder,
    :atheta_sphere   => :aθ_sphere,    :aphi_sphere    => :aϕ_sphere,
    :aphi_cylinder   => :aϕ_cylinder,
    :Ftheta_sphere   => :Fθ_sphere,    :Fphi_sphere    => :Fϕ_sphere,
    :Fphi_cylinder   => :Fϕ_cylinder,
    :btheta_sphere   => :bθ_sphere,    :bphi_sphere    => :bϕ_sphere,
    :bphi_cylinder   => :bϕ_cylinder,
    :vtheta_sphere2  => :vθ_sphere2,   :vphi_sphere2   => :vϕ_sphere2,
    :sigma_thermal   => :σ_thermal,
    :sigmar_sphere   => :σr_sphere,    :sigmatheta_sphere => :σθ_sphere,
    :sigmaphi_sphere => :σϕ_sphere,
)
_canon_var(v::Symbol) = get(_VAR_ASCII, v, v)

# Names for a message, as ":rho, :T". Julia 1.12 cannot infer that `join` returns a String, so the type is given.
_list_names(names) = join(string.(":", names), ", ")::String

# Levenshtein distance, small and allocation-light, only ever run on the error path.
function _editdist(a::String, b::String)
    m, n = length(a), length(b)
    prev = collect(0:n); cur = similar(prev)
    for (i, ca) in enumerate(a)
        cur[1] = i
        for (j, cb) in enumerate(b)
            cur[j+1] = min(prev[j+1] + 1, cur[j] + 1, prev[j] + (ca == cb ? 0 : 1))
        end
        prev, cur = cur, prev
    end
    return prev[n+1]
end

# The names that `getvar` takes for this object: stored, computed or registered by the user, and the ASCII
# spellings of the Greek ones
function _known_quantities(dataobject)
    known = Set{Symbol}(propertynames(dataobject.data.columns)::Tuple{Vararg{Symbol}})
    for table in (FIELD_DEPS, USER_FIELDS)
        union!(known, keys(get(table, _field_kind(dataobject), Dict{Symbol,Any}())))
    end
    union!(known, keys(_VAR_ASCII))
    return sort!(collect(known))
end

# Whether this is the name of a quantity at all. One that this object lacks, because its run did not write
# the columns, is a quantity too; a misspelled name is not.
function _is_quantity(dataobject, v::Symbol)
    needed = Iterators.flatten(values(get(FIELD_DEPS, _field_kind(dataobject), Dict{Symbol,Vector{Symbol}}())))
    return v in _known_quantities(dataobject) || v in needed || haskey(_QTY_REF_UNIT, v) || v in _QTY_DIMENSIONLESS ||
           _physical_units(v) !== nothing
end

"""
    _unknown_var_error(dataobject, v)

Raised when `getvar` is asked for a name nothing can compute. Replaces a bare `KeyError`
thrown from inside `get_data`, which named the symbol and nothing else: no indication of what
was valid, and no hint that the intended name differs only by a Greek letter.
"""
function _unknown_var_error(dataobject, v::Symbol)
    stored = collect(propertynames(dataobject.data.columns))
    distance(k) = _editdist(String(v), String(k))
    near = sort!(filter(k -> distance(k) <= 3, _known_quantities(dataobject)), by=distance)
    msg = "getvar: :$v is not a column of this object and no rule computes it."
    if !isempty(near)
        msg *= "\n  Did you mean: " * _list_names(first(near, 5)) * "?"
    end
    msg *= "\n  Stored columns: " * _list_names(sort(stored))
    msg *= "\n  The coordinate components use Greek letters (:vθ_sphere, :vϕ_cylinder). " *
           "The ASCII spellings (:vtheta_sphere, :vphi_cylinder) are accepted too."
    msg *= "\n  `list_fields(obj)` reports every derived field available for this object."
    error(msg)
end

# The record of a field that the user registered under this name for this kind of data, or `nothing`
_user_field(dataobject, name::Symbol) =
    get(get(USER_FIELDS, _field_kind(dataobject), Dict{Symbol,Any}()), name, nothing)

# The factor of a quantity for which the unit alone does not give it, `nothing` for all others: a squared
# velocity takes the unit of a velocity (`:km_s` gives km²/s²) or a squared one (`:km2_s2`, the same), and some
# quantities are computed in a physical unit. A stored column and a field of the user with such a name keep the
# usual rule, except for the temperature that other codes write in K.
function _own_factor(dataobject, quantity::Symbol, unit::Symbol)
    _physical_units(quantity) !== nothing || quantity in _SQUARED_VELOCITIES || return nothing
    quantity in propertynames(dataobject.data.columns) && !_is_stored_in_kelvin(dataobject.info, quantity) && return nothing
    _user_field(dataobject, quantity) === nothing || return nothing
    return getunit(dataobject.info, quantity, unit)
end

function get_data_userfields(dataobject, vars::Array{Symbol,1}, units::Array{Symbol,1},
                             direction::Symbol, center, mask, ref_time; hydro_data=nothing)
    # Accept the ASCII spelling of any Greek-lettered component before anything else looks at
    # the names, so aliases work uniformly for every data kind and every code path.
    is_alias(v) = haskey(_VAR_ASCII, v) && _user_field(dataobject, v) === nothing
    if any(is_alias, vars)
        greek = [is_alias(v) ? _canon_var(v) : v for v in vars]
        result = get_data_userfields(dataobject, greek, units, direction, center, mask, ref_time; hydro_data=hydro_data)
        length(vars) == 1 && return result
        for (v, g) in zip(vars, greek); result[v] = result[g]; end      # under the name asked for as well
        return result
    end
    direction === :z || return _get_data_along(direction, dataobject, vars, units, center, mask, ref_time, hydro_data)
    # Reject a unit whose DIMENSION is wrong for its quantity, here rather than in `getunit`,
    # because getunit is also asked for factors that belong to no quantity (pixel sizes, ranges).
    # projection runs the same check at its start (_check_projection_units). Fails open on
    # anything untagged; see _check_unit_dimension.
    units = _one_unit_each(vars, units, "getvar")
    for (v, u) in zip(vars, units)
        u === :standard || _user_field(dataobject, v) !== nothing || _check_unit_dimension(v, u)
    end
    # Quantities whose unit alone does not give the factor are computed without a unit and converted here.
    own = [u === :standard ? nothing : _own_factor(dataobject, v, u) for (v, u) in zip(vars, units)]
    if !all(isnothing, own)
        plain  = [f === nothing ? u : :standard for (u, f) in zip(units, own)]
        result = get_data_userfields(dataobject, vars, plain, direction, center, mask, ref_time; hydro_data=hydro_data)
        length(vars) == 1 && return result .* own[1]
        for v in unique(vars)
            f = own[findfirst(==(v), vars)]
            f === nothing || (result[v] = result[v] .* f)
        end
        return result
    end
    _center_hint(vars, center)   # frame-relative quantity about the box corner? say so once
    kind = _field_kind(dataobject)
    reg  = get(USER_FIELDS, kind, nothing)

    # Fast path: nothing user-registered for this kind, or none requested → byte-for-byte
    # identical to the previous behaviour.
    if reg === nothing || isempty(reg) || !any(v -> haskey(reg, v), vars)
        return _call_get_data(dataobject, vars, units, center, mask, ref_time, hydro_data)
    end

    builtin = Symbol[]; builtin_units = Symbol[]
    user = Symbol[];    user_units = Symbol[]
    for (v, u) in zip(vars, units)
        if haskey(reg, v); push!(user, v); push!(user_units, u)
        else;              push!(builtin, v); push!(builtin_units, u); end
    end

    results = Dict{Symbol,Any}()
    if !isempty(builtin)
        r = _get_quantities(dataobject, builtin, builtin_units, direction, center, mask, ref_time; hydro_data=hydro_data)
        if length(builtin) == 1
            results[builtin[1]] = r
        else
            for (k, val) in r; results[k::Symbol] = val; end
        end
    end

    for (v, u) in zip(user, user_units)
        spec = reg[v]
        depvals = Dict{Symbol,Any}()
        if !isempty(spec.depends_on)
            dd = _get_quantities(dataobject, spec.depends_on, fill(:standard, length(spec.depends_on)),
                                 direction, center, mask, ref_time; hydro_data=hydro_data)
            if length(spec.depends_on) == 1
                depvals[spec.depends_on[1]::Symbol] = dd
            else
                for (k, val) in dd; depvals[k::Symbol] = val; end
            end
        end
        # the rows of the mask, if the function needs no others
        object = spec.rowwise && length(mask) > 1 ? _take_rows(view, dataobject, mask) : dataobject
        raw = spec.compute(object, depvals)
        # a function that reads the object itself, not `deps`, gives a value for every row of it
        length(mask) > 1 && length(raw) == length(mask) != count(mask) && (raw = raw[mask])
        useunit = u === :standard ? spec.unit : u
        results[v] = raw .* _unit_factor(dataobject.info, useunit)
    end

    return length(vars) == 1 ? results[vars[1]] : results
end

# =====================================================================================
#  Custom units: let user fields (and getvar) use bespoke units
# =====================================================================================
# name => multiplicative factor applied to a code-unit value to get the unit value.
const USER_UNITS = Dict{Symbol,Float64}()

"""
Solar metallicity **as a convention**, not as a measurement: `Z⊙ = 0.0127`, the value
AREPO/GFM compiles in as `GFM_SOLAR_METALLICITY`.

This number is **not stored in any snapshot or parameter file**, so it cannot be read: it has
to be declared. Mera declares this one and says so rather than baking it in silently, because
the choice moves published numbers substantially. The common values differ by ~50 %:

| source | Z⊙ |
|---|---|
| AREPO / GFM (used here) | 0.0127 |
| Asplund et al. (2009) | 0.0134 |
| Grevesse & Sauval (1998) | 0.0201 |

`getvar(gas, :metallicity)` returns the raw **metal mass fraction** `M_Z/M_tot`;
`getvar(gas, :metallicity, :Zsun)` divides by this constant. To use a different convention,
re-register the unit. The value is yours to choose, and worth stating in any paper:

```julia
add_unit(:Zsun, 1 / 0.0134)      # Asplund et al. (2009) instead
```
"""
const MERA_ZSUN_GFM = 0.0127

"""
    add_unit(name::Symbol, factor::Real)

Register a custom unit: a value in code units is multiplied by `factor` to convert to this unit.
The name then works anywhere a unit symbol is accepted: in [`add_field`](@ref) (as the field's
default `unit`), and in `getvar(obj, var, name)`.

```julia
add_unit(:Msun_per_yr, 1.0)                      # e.g. for an SFR-like custom field
add_field(:mdot, (o,d)->d[:rho]; depends_on=[:rho], unit=:Msun_per_yr)
```
See also [`delete_unit`](@ref), [`list_units`](@ref).
"""
add_unit(name::Symbol, factor::Real) = (USER_UNITS[name] = Float64(factor); nothing)

"""    delete_unit(name::Symbol)

Remove a custom unit registered with [`add_unit`](@ref).

Returns `nothing`.
"""
delete_unit(name::Symbol) = (delete!(USER_UNITS, name); nothing)

"""    list_units() -> Vector{Symbol}

The custom unit names registered with [`add_unit`](@ref)."""
list_units() = sort!(collect(keys(USER_UNITS)))

# resolve a unit to a code→unit multiplicative factor: a number is taken literally; `:standard`
# is 1; a custom unit wins over a built-in scale field; otherwise it's an `info.scale` field.
function _unit_factor(info, unit)
    unit isa Real && return Float64(unit)
    unit === :standard && return 1.0
    haskey(USER_UNITS, unit) && return USER_UNITS[unit]
    return Float64(_resolve_unit(info.scale, unit))
end

# =====================================================================================
#  Dependency introspection
# =====================================================================================
"""
    field_dependencies(kind::Symbol, var::Symbol) -> (; direct, raw)

Inspect a derived field's dependencies for data-type `kind`: `direct` are its immediate
dependencies (raw or derived, as declared), `raw` is the transitive set of physical stored
variables it ultimately needs (same as [`getvar_requirements`](@ref)). Works for built-in and
[`add_field`](@ref)-registered quantities.
"""
function field_dependencies(kind::Symbol, var::Symbol)
    kind = _canon_kind(kind)
    direct = haskey(FIELD_DEPS, kind) ? get(FIELD_DEPS[kind], var, Symbol[]) : Symbol[]
    return (direct=copy(direct), raw=getvar_requirements(kind, var))
end

"""
    field_tree(kind::Symbol, var::Symbol; io=stdout)

Pretty-print the dependency tree of a derived field down to its raw leaves (cycle-safe).

Prints to `io` and returns `nothing`.
"""
function field_tree(kind::Symbol, var::Symbol; io::IO=stdout)
    function walk(v, prefix, isroot, last, seen)
        deps = haskey(FIELD_DEPS, kind) ? get(FIELD_DEPS[kind], v, nothing) : nothing
        leaf = deps === nothing || isempty(deps)
        tag  = leaf ? (v in _GEOMETRY_LEAVES ? "  (geometry)" : "  (raw)") : ""
        println(io, isroot ? string(v, tag) : string(prefix, last ? "└─ " : "├─ ", v, tag))
        (leaf || v in seen) && return
        push!(seen, v)
        child_prefix = isroot ? "" : prefix * (last ? "   " : "│  ")
        for (i, d) in enumerate(deps)
            walk(d, child_prefix, false, i == length(deps), seen)
        end
    end
    walk(var, "", true, true, Set{Symbol}())
    return nothing
end
