"""
    shellregion(data, shape::Symbol=:cylinder; radius=[r_in, r_out], height, center,
                range_unit=:standard, cell=true, inverse=false, periodic=false, kwargs...)

Select the part of `data` inside a spherical or cylindrical shell given by a shape name.

This older form keeps whole cells and stores no fractions. Prefer the region form,
`subregion(data, sphericalshell(r_in, r_out; ...))` or `cylindricalshell(...)`, which counts the
cells on both surfaces by the part inside, so neighbouring shells add up exactly.

# Arguments
- `data`: any Mera data object or a selection.
- `shape::Symbol = :cylinder`: `:cylinder` (also `:disc`) or `:sphere`.

# Keywords
Shape:
- `radius = [r_in, r_out]`: the inner and outer radius, in `range_unit`.
- `height`: the half-height of a `:cylinder`, from -`height` to +`height` about `center`.
- `direction::Symbol = :z`: the axis of a `:cylinder`; only `:z` is supported, others raise an error.

Position:
- `center = [0, 0, 0]`: in `range_unit`. The default is the box corner, which is rarely meant
  for a shell; give `[:bc]` for the box centre, a point `[x, y, z]`, or mix them, e.g.
  `[:bc, :bc, 12.0]`. Mera reminds you once per shape when the corner is used. A measured centre has to
  be a vector in the same unit: `center=collect(center_of_mass(gas, :kpc)), range_unit=:kpc`.
- `range_unit::Symbol = :standard`: `:standard` means fractions of the box, not code length as in
  [`center_of_mass`](@ref); any length unit works, e.g. `:kpc`, or `:SI` for metres.
- `periodic = false`: wrap the shell around the faces of a periodic box, `true` for all axes or
  per axis as `(x=true, y=true, z=false)`.

Selection:
- `cell::Bool = true`: cell data only. `true` keeps every cell the shell touches, on both
  surfaces, so neighbouring shells share the cells on their common surface; `false` keeps a cell
  when its centre lies in the shell.
- `inverse::Bool = false`: select everything outside the shell; with `cell=true` that is exactly
  the cells not returned without it.
- `verbose::Bool = true`: print what is selected.
- `myargs::ArgumentsType`: set `radius`, `height`, `direction`, `center`, `range_unit` and
  `verbose` in one object. A keyword given directly takes precedence.
- `max_threads::Int = Threads.nthreads()`: the most threads to use.

# Returns
An object of the same type as `data`, holding only the selected rows.

The work is shared by all threads of Julia, and [`show_threading_info`](@ref) says how to get more of them. The result is
the same with any number of threads, bit for bit.

# Examples
```julia
julia> s = shellregion(gas, :sphere; radius=[5, 10], center=[:bc], range_unit=:kpc);

julia> s = shellregion(gas, :cylinder; radius=[5, 10], height=2, center=[:bc], range_unit=:kpc);
```

See also [`subregion`](@ref), [`sphericalshell`](@ref), [`cylindricalshell`](@ref).
"""
function shellregion(dataobject::DataSetType, shape::Symbol=:cylinder;
    radius::Array{<:Real,1}=[0.,0.],        # cylinder, sphere
    height::Real=0.,                        # cylinder
    direction::Symbol=:z,                   # cylinder

    center::CenterType=[0., 0., 0.],        # all
    range_unit::Symbol=:standard,           # all
    cell::Bool=true,                        # hydro, gravity and RT (AMR cell data)
    inverse::Bool=false,                    # all
    periodic=false,                         # all
    verbose::Bool=true,                     # all
    myargs::ArgumentsType=ArgumentsType(),  # all
    max_threads::Int=Threads.nthreads())    # all

    # take values from myargs if given
    if !(myargs.direction === missing) && isequal(direction, :z) direction = myargs.direction end
    if !(myargs.radius === missing) && isequal(radius, [0.,0.])
        myargs.radius isa AbstractVector || throw(ArgumentError("shellregion: a shell needs radius=[inner, outer], but " *
                                                                "the bundle holds $(myargs.radius)."))
        radius = myargs.radius
    end
    if !(myargs.height === missing) && isequal(height, 0.) height = myargs.height end
    if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
    if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end

    verbose = checkverbose(verbose)
    verbose && typeof(dataobject) == HydroDataType &&
        _region_value_type_hint(shape; radius=radius, height=height, center=center,
                                range_unit=range_unit, shell=true)

    shape in (:cylinder, :disc, :sphere) || throw(ArgumentError(
        "shellregion: unknown shape :$shape. Use :cylinder or :sphere."))
    common = (; radius, center, range_unit, inverse, periodic, verbose)
    dataobject isa _CellData && (common = (; common..., cell))      # points take no `cell`
    shape == :sphere && return @with_threads max_threads shellregionsphere(dataobject; common...)
    # `direction` is not yet implemented for cylindrical shells (radial test always on x,y, height
    # on z). Reject :x/:y rather than silently returning a z-oriented shell.
    direction === :z || error("shellregion :cylinder currently supports only direction=:z; direction=:$(direction) is not implemented.")
    return @with_threads max_threads shellregioncylinder(dataobject; height, direction, common...)
end
