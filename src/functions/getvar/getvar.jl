
function getvar()
    println("Predefined vars that can be calculated for each cell/particle:")
    println("----------------------------------------------------------------")
    println("=============================[gas]:=============================")
    println("       -all the non derived hydro vars-")
    println(":cpu, :level, :rho, :cx, :cy, :cz, :vx, :vy, :vz, :p, var6,...")
    println()
    println("              -derived hydro vars-")
    println(":x, :y, :z")
    println(":mass, :cellsize, :volume, :freefall_time")
    println(":ncell  (one per cell; ask for it in an off-axis projection to get a count map)")
    println(":cs, :mach, :machx, :machy, :machz, :jeanslength, :jeansnumber, :jeansmass")
    println(":jeanslength_iso, :jeanslength_ad, :jeansnumber_iso, :jeansnumber_ad, :jeansnumber_truelove")
    println(":virial_parameter_local")
    println(":T, :Temp, :Temperature with p/rho")
    println(":etherm (thermal energy of each cell, p·V/(γ-1))")
    println(":overdensity, :delta (gas overdensity ρ/ρ̄_b−1; cosmological runs only)")
    println()
    println(":entropy_specific (specific entropy)")
    println(":entropy_index (dimensionless adiabatic constant)")
    println(":entropy_density (entropy per unit volume)")
    println(":entropy_per_particle (entropy per particle)")
    println(":entropy_total (total entropy per cell/particle)")
    println()
    println("                    -magnetic field-")
    println(":bx, :by, :bz (cell-centred components), :b or :bmag (magnitude)")
    println(":pmag (magnetic pressure), :e_magnetic, :beta (plasma beta)")
    println(":v_alfven")
    println(":br_cylinder, :bϕ_cylinder, :b_magnitude_cylinder (components about a center)")
    println(":br_sphere, :bθ_sphere, :bϕ_sphere")
    println()
    println("          -magnetohydrodynamic Mach numbers-")
    println(":mach_alfven, :mach_fast, :mach_slow")
    println()
    println("            -other derived hydro quantities-")
    println(":pressure, :sound_speed, :mu (mean molecular weight)")
    println(":σ_thermal or :sigma_thermal (thermal velocity dispersion)")
    println(":t_cool, :l_cool (cooling time and length)")
    println()
    println("==========================[particles]:==========================")
    println("       -all the non derived particle vars-")
    println(":cpu, :level, :id, :family, :tag ")
    println(":x, :y, :z, :vx, :vy, :vz, :mass, :birth, :metal....")
    println()
    println("              -derived particle vars-")
    println(":age (cosmology-aware: physical age from conformal birth time)")
    println(":zform, :formation_redshift, :formation_time (stars; cosmological runs only)")
    println(":npart  (one per particle; ask for it in an off-axis projection to get a count map)")
    println(":metals, :metallicity (the same quantity; either name reads the column the data has)")
    println()
    println("===========================[gravity]:===========================")
    println("       -all the non derived gravity vars-")
    println(":cpu, :level, cx, cy, cz, :epot, :ax, :ay, :az")
    println()
    println("              -derived gravity vars-")
    println(":x, :y, :z")
    println(":cellsize, :volume")
    println()
    println("     -gravitational field properties-")
    println(":a_magnitude, :a_magnitude_cylinder")
    println(":specific_gravitational_energy")
    println(":Fg (force magnitude), :Fx, :Fy, :Fz (components)")
    println(":gravitational_energy, :total_binding_energy")
    println()
    println("======================[radiative transfer]:=====================")
    println(":xHI, :xHII, :xH2, :xHeII, :xHeIII (ionisation fractions)")
    println(":n_HI, :n_HII, :n_H2, :n_e (number densities, in cm⁻³ without a unit)")
    println(":Np_total, :rad_energy_density, :rad_temperature")
    println("  (also on gas that stores radiation as energy density, e.g. Quokka's :Erad_<n>:")
    println("   :rad_energy_density, :photon_energy_density<g>, :reducedflux<g>, :rad_temperature)")
    println(":Gamma_HI, :photoionizations, :photoheating_HI")
    println(":recomb_rate, :em_recomb, :ionization_balance")
    println(":T_rt")
    println()
    println("===========================[clumps]:===========================")
    println(":peak_x or :x, :peak_y or :y, :peak_z or :z")
    println(":v, :ekin,...")
    println()
    println("=====================[gas, particles or gravity]:=======================")
    println(":v, :ekin")
    println()
    println("related to a given center:")
    println("---------------------------")
    println(":r_cylinder, :r_sphere (radial distances)")
    println(":r_cylinder_periodic, :r_sphere_periodic (minimum-image, for a periodic box)")
    println(":ϕ (azimuthal angle)")
    println()
    println("     -squared velocity components (for dispersions)-")
    println(":v2, :vx2, :vy2, :vz2 (:km_s and :km2_s2 both give km²/s²)")
    println(":vr_cylinder2, :vϕ_cylinder2, :vr_sphere2, :vθ_sphere2, :vϕ_sphere2")
    println()
    println("     -cylindrical velocity components-")
    println(":vr_cylinder, :vϕ_cylinder")
    println()
    println("     -spherical velocity components-")
    println(":vr_sphere, :vθ_sphere, :vϕ_sphere")
    println()
    println("     -coordinate-dependent Mach numbers-") 
    println(":mach_r_cylinder, :mach_phi_cylinder")
    println(":mach_r_sphere, :mach_theta_sphere, :mach_phi_sphere")
    println()
    println("     -specific angular momentum-")
    println(":h, :hx, :hy, :hz")
    println()
    println("     -angular momentum-")
    println(":l, :lx, :ly, :lz (Cartesian components)")
    println(":lr_cylinder, :lϕ_cylinder (cylindrical components)")
    println(":lr_sphere, :lθ_sphere, :lϕ_sphere (spherical components)")
    println()
    println("     -cylindrical acceleration components, gravity-")
    println(":ar_cylinder, :aϕ_cylinder")
    println()
    println("     -spherical acceleration components, gravity-")
    println(":ar_sphere, :aθ_sphere, :aϕ_sphere")
    println("----------------------------------------------------------------")
    println(":cellsize is V^(1/3), the side of the EQUAL-VOLUME CUBE, comparable to a")
    println("Cartesian grid spacing. A published Voronoi \"cell radius\" is usually the")
    println("sphere-equivalent (3V/4pi)^(1/3) = 0.62x this, not the same number.")
    println("----------------------------------------------------------------")
    println("Velocity-derived quantities are BOX-FRAME unless you pass vcenter=.")
    println("center= sets the origin, vcenter= sets the frame: you need both.")
    println("  v0 = bulk_velocity(halo)         # or vcenter=:auto")
    println("  getvar(halo, :lz; center=c, vcenter=v0)")
    println("----------------------------------------------------------------")
    return
end


# ─────────────────────────────────────────────────────────────────────────────
# Centre reminder for frame-relative quantities
#
# `center` in `getvar` is the ORIGIN of the derived coordinate frame. It is a
# DIFFERENT argument from the `center` that places a region (`sphere(10; center=…)`),
# and it defaults to `[0.,0.,0.]`, the box CORNER.
#
# For absolute positions (`:x/:y/:z`) the corner is the right default: it returns
# coordinates in the simulation's own frame. For a quantity measured about a point
# or an axis (a spherical radius, an azimuthal velocity, an angular momentum) the
# corner is well defined but almost never what was meant, and the wrong origin
# produces a plausible number rather than an error.
#
# So: nothing is forbidden and no default changes; each such quantity just says so
# once per session the first time it is computed about the corner. `verbose(false)`
# silences it with every other Mera message.
# ─────────────────────────────────────────────────────────────────────────────
const _CENTER_RELATIVE_VARS = Set{Symbol}([
    :r_sphere, :r_cylinder, :ϕ,
    :vr_sphere, :vθ_sphere, :vϕ_sphere, :vr_cylinder, :vϕ_cylinder,
    :vr_cylinder2, :vϕ_cylinder2, :vr_sphere2, :vθ_sphere2, :vϕ_sphere2,
    :ar_sphere, :aθ_sphere, :aϕ_sphere, :ar_cylinder, :aϕ_cylinder,
    :lr_sphere, :lθ_sphere, :lϕ_sphere, :lr_cylinder, :lϕ_cylinder,
    :lx, :ly, :lz, :l, :hx, :hy, :hz, :h,
    :mach_r_sphere, :mach_theta_sphere, :mach_phi_sphere,
    :mach_r_cylinder, :mach_phi_cylinder,
    # Gravity forces and the in-plane acceleration magnitude. Each is measured about the same
    # origin as the acceleration it comes from, so it needs the same reminder.
    :Fr_sphere, :Fθ_sphere, :Fϕ_sphere, :Fr_cylinder, :Fϕ_cylinder,
    :a_magnitude_cylinder, :F_magnitude_cylinder,
    # Magnetic field in cylindrical/spherical components.
    :br_sphere, :bθ_sphere, :bϕ_sphere, :br_cylinder, :bϕ_cylinder, :b_magnitude_cylinder,
    # Periodic radii: they wrap the box, but they still measure FROM the given centre.
    :r_sphere_periodic, :r_cylinder_periodic,
])

# Cell size from the level column, in whole-column form. The row-wise version it replaces built
# a NamedTuple per row and called a closure over `selected_unit`, a variable the getvar loop
# reassigns, so Julia boxed it and dispatched dynamically on every row: about a minute for 51
# million cells. Same arithmetic in the same order, so the values are bit-identical. An empty
# selection (a sphere smaller than one cell, a cut that misses the data) gives a typed empty
# vector rather than an error about internal fields.
_cellsize_col(boxlen, level, unit) = @. boxlen / _cells_across(level) * unit

# The position of each cell along one axis, :x, :y or :z, measured from `center` (in units of the box): the cells are
# numbered within the grid of their level.
function _position_col(data, axis::Symbol, level, boxlen, center, unit)
    k = findfirst(==(axis), (:x, :y, :z))
    return _position_col(select(data, (:cx, :cy, :cz)[k]), level, boxlen, boxlen * center[k], unit)
end
_position_col(cell, level, boxlen, origin, unit) = @. ((cell - 0.5) * boxlen / _cells_across(level) - origin) * unit

# 2^level, how many cells of this level fit across the box. The shift gives the same number in a fraction of the time.
_cells_across(level::Integer) = 1 << level
_cells_across(level) = 2^level

# getvar's default `center`. Only this object means "no centre given": an origin passed on purpose,
# such as [0, 0, 0] for a source in the box corner, is a different array and gets no hint.
# Nothing may modify it.
const _CORNER = Float64[0.0, 0.0, 0.0]

function _center_hint(vars, center)
    # Cheap guard first: in the common (correct) case an origin was given, and this returns
    # before `hint_once` is ever reached. Bookkeeping is shared, see checks.jl.
    center === _CORNER || return nothing                 # an origin was given: nothing to say
    for v in vars
        v in _CENTER_RELATIVE_VARS || continue
        hint(v,
             "getvar(:$v) has no `center`: it is measured about the box CORNER.",
             "Pass center=:bc, or center=[x, y, z] with center_unit. This is a separate",
             "argument from the `center` that places a region; give both the same origin.")
    end
    return nothing
end


"""
    getvar(data, var::Symbol, unit::Symbol=:standard; kwargs...) -> Vector{Float64}
    getvar(data, vars::Vector{Symbol}, units::Vector{Symbol}; kwargs...) -> Dict
    getvar(data, vars::Vector{Symbol}, unit::Symbol=:standard; kwargs...) -> Dict
    getvar(grav_or_rt, gas::HydroDataType, var_or_vars, unit_or_units; kwargs...)
    getvar()

Return a stored variable or a derived quantity for every cell, particle or clump of `data`, in
any unit.

Stored columns (e.g. `:rho`, `:vx`) are returned as they are; derived quantities (e.g. `:mass`,
`:T`, `:r_sphere`, `:vϕ_cylinder`, `:lz`) are computed on request. `getvar()` without arguments
prints the list of quantities; the formulas are on the Computation Reference page.

# Arguments
- `data`: any Mera data object, e.g. from [`gethydro`](@ref), [`getparticles`](@ref),
  [`getgravity`](@ref), `getrt` or [`getclumps`](@ref), or a selection made from one.
- `var`, `vars`: one quantity, or several.
- `unit`, `units`: the unit of the result, one for all or one per quantity, e.g. `:Msol`,
  `:km_s`, `:K`, `:g_cm3`. `:SI` and `:cgs` give each quantity in its unit of that system.
  `:standard` (the default) means code units. They can also be given as the keywords `unit` and
  `units`.
- `gas`: for gravity energies and forces, and for the RT rates that need the gas state, the hydro
  object of the same cells; see the notes below. The two objects can be given in either order.

# Keywords
Frame:
- `center = [0, 0, 0]`: the origin for quantities measured about a point or an axis, such as
  radii, cylindrical and spherical velocities and angular momenta. `[:bc]` is the box centre.
- `center_unit::Symbol = :standard`: the unit of `center`; `:standard` means fractions of the box.
- `direction::Symbol = :z`: the axis of the cylindrical and spherical quantities, `:x`, `:y` or `:z`.
  In Cartesian output (`:x`, `:vx`, `:lx`, ...) it comes last, as for [`getpositions`](@ref).
- `vcenter = nothing`: the velocity of the frame for velocity quantities: a vector
  `[vx, vy, vz]` in `vunit`, `:auto` for the bulk velocity of `data` ([`bulk_velocity`](@ref)), or
  a function `f(x, y, z)` of the position (code units, from `center`) for an ordered flow such as
  rotation. Without it, velocities are in the frame of the box.
- `vunit::Symbol = :standard`: the unit of `vcenter`.

Selection:
- `mask`: a `Bool` vector with one entry per row; only rows marked `true` are returned.
- `filtered_db`: a table derived from `data.data`, used instead of it.

Particles:
- `ref_time = info.time`: the time from which stellar ages are counted, in code units.

Threads:
- `max_threads::Int = Threads.nthreads()`: the most threads to use.

# Returns
A `Vector{Float64}` for one quantity, a `Dict` of vectors, keyed by quantity, for several.

!!! note "`center` is the origin of the frame, and it defaults to the box corner"
    This `center` is a different argument from the `center` that places a region, as in
    `sphere(10; center=[:bc])`. For positions `:x`, `:y`, `:z` the corner is right: they are the
    simulation's own coordinates. For radii, rotation and angular momentum it is almost never
    meant, and gives a plausible but wrong number, so Mera reminds you once per quantity. Give
    the same origin as the region.

!!! note "A unit has to fit its quantity"
    A unit of another kind, such as `:km_s` for `:T`, is an error. A squared velocity (`:v2`,
    `:vx2`, …) takes the unit of a velocity, `:km_s` for km²/s², or a squared one, `:km2_s2` for
    the same. Quantities of the radiative transfer that are in a physical unit already (`:n_HII` in
    cm⁻³, `:T_rt` in K, `:rad_energy_density` in erg cm⁻³) need no unit; they accept its name and
    that of its partner in SI (`:m_3`, `:J_m3`).

!!! note "SI and cgs units"
    `:SI` and `:cgs` work in every Mera function that takes a unit, for the results as for the
    ranges and centres you give (`range_unit=:SI`, a length, is metres). `:rho` is then in kg/m³ or
    g/cm³, `:p` in Pa or Ba, `:bmag` in T or G, and a pure number such as `:mach` stays as it is.
    `getunit(info, :rho, :SI; uname=true)` gives the factor and the name of the unit. A quantity
    whose unit Mera does not know, such as a field of yours, needs the name of a unit.

!!! note "`:mass` and `:volume` count only the part inside a region"
    A selection made with a region value, `subregion(gas, sphere(10))`, stores for each cell the
    fraction that lies inside (`:fraction`). `:volume` and `:mass` use it, so totals are the
    amounts inside the boundary, and neighbouring regions add up exactly. Selections by the
    loaders' ranges or the older `subregion(gas, :sphere; ...)` keep whole cells.

!!! note "Gravity energies and forces need the hydro object"
    A potential is an energy per unit mass and an acceleration a force per unit mass, so
    `:gravitational_energy`, `:total_binding_energy`, `:Fg` and the force components need the
    mass of each cell, which only the hydro object has: `getvar(grav, gas, :total_binding_energy,
    :erg)`. Load both with the same `lmax` and ranges, and cut both with the same region; Mera
    checks that the cells match. RAMSES stores the potential short by a factor `boxlen`;
    `getvar(grav, :epot)` corrects it, while the raw column in `grav.data` keeps the stored value.

!!! note "Radiative transfer"
    Photon fields (`:Np<g>`, `:Np<g>_cgs`, fluxes, `:reducedflux<g>`, energy densities) and the
    rates `:Gamma_HI` and `:photoheating_HI` are requested on the RT object; the ionization state
    (`:xHII`, `:n_e`, `:mu`, `:T_rt`, `:recomb_rate`) on the hydro object of the RT run; the
    coupling terms `:photoionizations` and `:ionization_balance` on the RT object with
    `hydro_data=gas`. In RT runs use `:T_rt`, which takes the local mean molecular weight; plain
    `:T` assumes a constant one. All formulas are in the RT section of the Computation Reference.

!!! note "Threads"
    A table with more than 131 072 rows is computed on all threads of Julia, or on `max_threads` of them.
    The values are the same, to the last digit, with any number of threads. A field of your own takes part
    if you add it with `rowwise=true`, see [`add_field`](@ref).

# Examples
```julia
julia> gas = gethydro(info);

julia> getvar(gas, :mass, :Msol)                         # cell masses in solar masses

julia> d = getvar(gas, [:mass, :T], [:Msol, :K]);        # several quantities

julia> d[:T]

julia> getvar(gas, [:vx, :vy, :vz], :km_s);              # the same unit for all

julia> getvar(gas, [:rho, :vx, :T], :SI);                # kg/m³, m/s and K

julia> getvar(gas, :vϕ_cylinder, :km_s; center=[:bc], vcenter=:auto)   # rotation about the centre

julia> getvar(grav, gas, :total_binding_energy, :erg)    # needs gravity and hydro
```

See also [`getpositions`](@ref), [`getvelocities`](@ref), [`msum`](@ref), [`subregion`](@ref),
[`bulk_velocity`](@ref).
"""
function getvar(dataobject::DataSetType, vars::Array{Symbol,1}, units::Array{Symbol,1};
                filtered_db::IndexedTables.AbstractIndexedTable=IndexedTables.table([1]),
                center::CenterType=_CORNER,
                center_unit::Symbol=:standard,
                direction::Symbol=:z,
                vcenter=nothing,
                vunit::Symbol=:standard,
                mask::MaskType=[false],
                ref_time::Real=dataobject.info.time,
                max_threads::Int=Threads.nthreads())

    dataobject = _with_table(dataobject, filtered_db)
    center = center === _CORNER ? _CORNER : center_in_standardnotation(dataobject.info, center, center_unit)
    _vframe_hint(dataobject, vars, vcenter)
    return @with_threads max_threads begin
        dataobject = _apply_vframe(dataobject, _vframe_vector(dataobject, vcenter, vunit, mask, center))
        _get_quantities(dataobject, vars, units, direction, center, mask, ref_time)
    end
end

# Gravity and radiation data can borrow from the gas of the same cells: the mass for energies and
# forces, the density for photoionizations, and every variable that they do not have themselves.
# The gas is the second argument, the first, or the keyword `hydro_data`. It must cover the same
# cells (same lmax and ranges).
function getvar(dataobject::Union{GravDataType, RtDataType}, vars::Array{Symbol,1}, units::Array{Symbol,1};
                hydro_data::Union{HydroDataType, Nothing}=nothing,
                filtered_db::IndexedTables.AbstractIndexedTable=IndexedTables.table([1]),
                center::CenterType=_CORNER,
                center_unit::Symbol=:standard,
                direction::Symbol=:z,
                mask::MaskType=[false],
                ref_time::Real=dataobject.info.time,
                max_threads::Int=Threads.nthreads())

    dataobject = _with_table(dataobject, filtered_db)
    hydro_data === nothing || _check_same_cells(dataobject, hydro_data)
    center = center === _CORNER ? _CORNER : center_in_standardnotation(dataobject.info, center, center_unit)

    return @with_threads max_threads _get_quantities(dataobject, vars, units, direction, center, mask, ref_time;
                                                     hydro_data=hydro_data)
end

getvar(dataobject::Union{GravDataType, RtDataType}, hydro_data::HydroDataType, args...; kwargs...) =
    getvar(dataobject, args...; hydro_data=hydro_data, kwargs...)
getvar(hydro_data::HydroDataType, dataobject::Union{GravDataType, RtDataType}, args...; kwargs...) =
    getvar(dataobject, args...; hydro_data=hydro_data, kwargs...)

# The short forms for every kind of data: one quantity, one unit for all, units as keywords
getvar(dataobject::DataSetType, var::Symbol, unit::Symbol; kwargs...) =
    getvar(dataobject, [var], [unit]; kwargs...)
getvar(dataobject::DataSetType, var::Symbol; unit::Symbol=:standard, kwargs...) =
    getvar(dataobject, [var], [unit]; kwargs...)
getvar(dataobject::DataSetType, vars::Array{Symbol,1}, unit::Symbol; kwargs...) =
    getvar(dataobject, vars, fill(unit, length(vars)); kwargs...)
getvar(dataobject::DataSetType, vars::Array{Symbol,1}; unit::Symbol=:standard,
       units::Array{Symbol,1}=fill(unit, length(vars)), kwargs...) = getvar(dataobject, vars, units; kwargs...)

# `filtered_db` in place of the table of the object. Its default is a table of one number.
const _NoTable = typeof(IndexedTables.table([1]))
_with_table(dataobject, table) = table isa _NoTable ? dataobject : construct_datatype(table, dataobject)

# `center` as fractions of the box: a new vector, the one that was passed in stays as it is
function center_in_standardnotation(info::InfoType, center::CenterType, center_unit::Symbol)
    center = _as_center(center)
    length(center) == 1 && _is_middle(center[1]) && return [0.5, 0.5, 0.5]
    _is_position(center) || error("[Mera]: center must be [:bc] or a 3-element [x, y, z], not $center.")
    fraction(c) = center_unit === :standard ? c : c / getunit(info, :length, center_unit) / info.boxlen
    return Float64[_is_middle(c) ? 0.5 : fraction(c) for c in center]
end



"""
    getmass(data) -> Vector{Float64}

The mass of every cell, particle, clump or sink of `data` in code units, the same as
`getvar(data, :mass)`. See also [`msum`](@ref), [`getvar`](@ref).
"""
getmass(dataobject::DataSetType) = getvar(dataobject, :mass)


"""
    getpositions(data, unit=:standard; center=[0, 0, 0], center_unit=:standard,
                 direction=:z, mask=[false]) -> (x, y, z)

Return the positions of the cells, particles or clumps of `data` as three vectors.

A short form of `getvar(data, [:x, :y, :z], unit; ...)`.

# Arguments
- `data`: any Mera data object, e.g. from [`gethydro`](@ref) or [`getparticles`](@ref).
- `unit::Symbol = :standard`: the unit of the result, e.g. `:kpc`, or `:SI` for metres.
  `:standard` means code length. It can also be given as the keyword `unit`.

# Keywords
- `center = [0, 0, 0]`: the origin of the positions, in `center_unit`. `[:bc]` is the box centre.
- `center_unit::Symbol = :standard`: the unit of `center`; `:standard` means fractions of the box.
- `direction::Symbol = :z`: the axis that comes last. `:x` returns `(z, y, x)` and `:y` returns
  `(z, x, y)`, so the chosen axis plays the role of `z`, as the line of sight in a projection.
- `mask`: a `Bool` vector with one entry per row; only rows marked `true` are returned.

# Returns
A tuple of three `Vector{Float64}`.

# Examples
```julia
julia> x, y, z = getpositions(gas, :kpc; center=[:bc]);   # in kpc, from the box centre
```

See also [`getvelocities`](@ref), [`getextent`](@ref), [`getvar`](@ref).
"""
function getpositions(dataobject::DataSetType, unit::Symbol;
                      direction::Symbol=:z,
                      center::CenterType=[0., 0., 0.],
                      center_unit::Symbol=:standard,
                      mask::MaskType=[false])

    positions = getvar(dataobject, [:x, :y, :z], unit; direction, center, center_unit, mask)
    return positions[:x], positions[:y], positions[:z]
end

getpositions(dataobject::DataSetType; unit::Symbol=:standard, kwargs...) =
    getpositions(dataobject, unit; kwargs...)


"""
    getvelocities(data, unit=:standard; direction=:z, center=[0, 0, 0],
                  center_unit=:standard, mask=[false]) -> (vx, vy, vz)

Return the velocities of the cells, particles or clumps of `data` as three vectors.

A short form of `getvar(data, [:vx, :vy, :vz], unit; ...)`.

# Arguments
- `data`: any Mera data object with velocities, e.g. from [`gethydro`](@ref) or
  [`getparticles`](@ref).
- `unit::Symbol = :standard`: the unit of the result, e.g. `:km_s`, or `:SI` for m/s.
  `:standard` means code units. It can also be given as the keyword `unit`.

# Keywords
- `direction::Symbol = :z`: the axis that comes last. `:x` returns `(vz, vy, vx)` and `:y`
  returns `(vz, vx, vy)`, as for [`getpositions`](@ref).
- `center`, `center_unit`: passed on to [`getvar`](@ref); they do not change the Cartesian
  velocities.
- `mask`: a `Bool` vector with one entry per row; only rows marked `true` are returned.

# Returns
A tuple of three `Vector{Float64}`.

# Examples
```julia
julia> vx, vy, vz = getvelocities(gas, :km_s);
```

See also [`getpositions`](@ref), [`getvar`](@ref).
"""
function getvelocities(dataobject::DataSetType, unit::Symbol;
                       direction::Symbol=:z,
                       center::CenterType=[0., 0., 0.],
                       center_unit::Symbol=:standard,
                       mask::MaskType=[false])

    velocities = getvar(dataobject, [:vx, :vy, :vz], unit; direction, center, center_unit, mask)
    return velocities[:vx], velocities[:vy], velocities[:vz]
end

getvelocities(dataobject::DataSetType; unit::Symbol=:standard, kwargs...) =
    getvelocities(dataobject, unit; kwargs...)


"""
    getextent(proj::DataMapsType, unit::Symbol=:standard; center::Bool=false) -> [xmin,xmax,ymin,ymax]

Map extent of a [`projection`](@ref) result in a physical `unit` (e.g. `:kpc`, `:pc`, `:Mpc`).

The stored `proj.extent`/`proj.cextent` fields are in **code length** units, so when the map values
are physical (e.g. surface density in `:Msol_pc2`) the plotting axes would otherwise be mismatched.
This scales them: `getextent(proj, :kpc)` gives `[xmin,xmax,ymin,ymax]` in kpc. `center=true` returns
the centre-relative extent (`proj.cextent`). Equivalent to `proj.extent .* proj.scale.<unit>`.
"""
function getextent(proj::DataMapsType, unit::Symbol=:standard; center::Bool=false)
    e = center ? proj.cextent : proj.extent
    return e .* getunit(proj.info, :length, unit)
end


"""
    getextent(data, unit=:standard; center=[0, 0, 0], center_unit=:standard,
              direction=:z) -> ((xmin, xmax), (ymin, ymax), (zmin, zmax))

Return the region that `data` was read from, as three `(min, max)` pairs.

The region is the one selected when loading (or by [`subregion`](@ref)), not the extent of the
cells that happen to be in it. For the extent of a map, use `getextent(map, unit)`.

# Arguments
- `data`: any Mera data object, e.g. from [`gethydro`](@ref).
- `unit::Symbol = :standard`: the unit of the result, e.g. `:kpc`, or `:SI` for metres.
  `:standard` means code length. It can also be given as the keyword `unit`.

# Keywords
- `center = [0, 0, 0]`: the origin of the result, in `center_unit`. `[:bc]` is the box centre.
- `center_unit::Symbol = :standard`: the unit of `center`; `:standard` means fractions of the box.
- `direction::Symbol = :z`: the axis that comes last, as for [`getpositions`](@ref).

# Examples
```julia
julia> getextent(gas, :kpc; center=[:bc])
((-24.0, 24.0), (-24.0, 24.0), (-24.0, 24.0))
```

See also [`getpositions`](@ref), [`subregion`](@ref).
"""
function getextent( dataobject::DataSetType, unit::Symbol;
                     center::CenterType=[0., 0., 0.],
                     center_unit::Symbol=:standard,
                     direction::Symbol=:z)

    return  getextent( dataobject,
                         center=center,
                         center_unit=center_unit,
                         direction=direction,
                         unit=unit)
end

function getextent( dataobject::DataSetType;
                     unit::Symbol=:standard,
                     center::CenterType=[0., 0., 0.],
                     center_unit::Symbol=:standard,
                     direction::Symbol=:z)

    range = dataobject.ranges
    boxlen = dataobject.boxlen



    selected_unit = 1. # :standard
    conv = 1. # :standard, variable used to convert to standard units
    if center_unit != :standard
        selected_unit = getunit(dataobject.info, :length, center_unit)
        conv = dataobject.boxlen * selected_unit
    end


    center = Mera.prepboxcenter(dataobject.info, center_unit, center) # code units
    center = center ./ conv


    selected_unit = getunit(dataobject.info, :length, unit)
    xmin = ( range[1] - center[1] ) * boxlen * selected_unit
    xmax = ( range[2] - center[1] ) * boxlen * selected_unit
    ymin = ( range[3] - center[2] ) * boxlen * selected_unit
    ymax = ( range[4] - center[2] ) * boxlen * selected_unit
    zmin = ( range[5] - center[3] ) * boxlen * selected_unit
    zmax = ( range[6] - center[3] ) * boxlen * selected_unit


    if direction == :y
        xmin_buffer = xmin
        xmax_buffer = xmax

        xmin= zmin
        xmax= zmax
        zmin= ymin
        zmax= ymax
        ymin= xmin_buffer
        ymax= xmax_buffer

    elseif direction == :x
        xmin_buffer = xmin
        xmax_buffer = xmax

        xmin= zmin
        xmax= zmax
        zmin= xmin_buffer
        zmax= xmax_buffer

    end

    return (xmin, xmax), (ymin ,ymax ), (zmin ,zmax )
end
