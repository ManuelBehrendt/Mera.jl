# The shapes of `subregion(data, :shape; ...)` for points: particles, clumps and sinks. A point has no size,
# so it lies either inside or outside, and there is no keyword `cell`.

const _PointData = Union{PartDataType, ClumpDataType, SinkDataType}

# The columns with the positions; a clump lies at its density peak
_position_names(::_PointData) = (:x, :y, :z)
_position_names(::ClumpDataType) = (:peak_x, :peak_y, :peak_z)

# For every point, does `inside(x, y, z)` hold? With `@inline` in that function it becomes a part of the loop
# here; a call for each point takes three times as long.
function _points_where(inside::F, dataobject::_PointData) where {F}
    columns = IndexedTables.columns(dataobject.data)
    x, y, z = map(name -> columns[name], _position_names(dataobject))
    return _mask_rows(dataobject.data, (_, i) -> @inbounds inside(x[i], y[i], z[i]))
end

# A distance `d` along one axis of a box of length L, on a periodic axis the shortest one around the box
@inline _pdiff(d, L, on::Bool) = on ? _minimum_image(d, L) : d

# ---- cuboid -----------------------------------------------------------------------------------

# Does a position lie between `lo` and `hi`, both given as fractions of the box?
@inline function _axis_in_range(v, lo, hi, L, on::Bool)
    middle = (lo + hi) / 2 * L
    half   = (hi - lo) / 2 * L
    return abs(_pdiff(v - middle, L, on)) <= half
end

"""
    subregioncuboid(points; xrange, yrange, zrange, center, range_unit, inverse=false, periodic=false,
                    verbose=true) -> same type as points

Internal, behind `subregion(data, :cuboid; ...)`, whose docstring explains the keywords. For particles,
clumps and sinks: those inside a box.
"""
function subregioncuboid(dataobject::_PointData;
                         xrange::Array{<:Any,1}=[missing, missing],
                         yrange::Array{<:Any,1}=[missing, missing],
                         zrange::Array{<:Any,1}=[missing, missing],
                         center::CenterType=[0., 0., 0.],
                         range_unit::Symbol=:standard,
                         inverse::Bool=false,
                         periodic=false,
                         verbose::Bool=true)
    printtime("", verbose)
    wraps = _periodic_flags(periodic)
    ranges, requested = prepranges(dataobject.info, range_unit, verbose, xrange, yrange, zrange, center;
                                   periodic, unclamped=true)
    all(ismissing, (xrange..., yrange..., zrange...)) && return dataobject      # the whole box

    # on a periodic axis the clamped range has already lost the part that wraps
    xmin, xmax, ymin, ymax, zmin, zmax = any(wraps) ? requested : ranges
    boxlen = dataobject.boxlen
    inside = _points_where(dataobject) do x, y, z; @inline
        _axis_in_range(x, xmin, xmax, boxlen, wraps[1]) &&
        _axis_in_range(y, ymin, ymax, boxlen, wraps[2]) &&
        _axis_in_range(z, zmin, zmax, boxlen, wraps[3])
    end
    return _keep_rows(dataobject, inside, inverse, _ranges_within(dataobject.ranges, ranges), verbose)
end

# ---- cylinder and sphere ----------------------------------------------------------------------

# Distance from the axis of a cylinder and from the centre of a sphere at (x0, y0, z0), in the units of the positions
@inline _axis_distance(x, y, x0, y0, L, wraps) =
    sqrt(_pdiff(x - x0, L, wraps[1])^2 + _pdiff(y - y0, L, wraps[2])^2)
@inline _center_distance(x, y, z, x0, y0, z0, L, wraps) =
    sqrt(_pdiff(x - x0, L, wraps[1])^2 + _pdiff(y - y0, L, wraps[2])^2 + _pdiff(z - z0, L, wraps[3])^2)

"""
    subregioncylinder(points; radius, height, center, range_unit, direction=:z, inverse=false, periodic=false,
                      verbose=true) -> same type as points

Internal, behind `subregion(data, :cylinder; ...)`, whose docstring explains the keywords. For particles,
clumps and sinks: those inside a cylinder along z, from `-height` to `+height` about the centre.
"""
function subregioncylinder(dataobject::_PointData;
                           radius::Real=0.,
                           height::Real=0.,
                           center::CenterType=[0., 0., 0.],
                           range_unit::Symbol=:standard,
                           direction::Symbol=:z,
                           inverse::Bool=false,
                           periodic=false,
                           verbose::Bool=true)
    wraps = _periodic_flags(periodic)
    printtime("", verbose)
    _region_corner_hint(:cylinder, center; shell=false, verbose=verbose)     # if no centre was given
    if radius == 0. || height == 0.
        error("[Mera]: subregion(:cylinder) needs a nonzero `radius` and `height`, got " *
              "radius = $(radius), height = $(height).")
    end

    ranges, fractions... = prepranges(dataobject.info, center, radius, height, range_unit, verbose; periodic)
    boxlen = dataobject.boxlen
    x0, y0, z0, r, h = fractions .* boxlen
    inside = _points_where(dataobject) do x, y, z; @inline
        _axis_distance(x, y, x0, y0, boxlen, wraps) <= r && abs(z - z0) <= h
    end
    return _keep_rows(dataobject, inside, inverse, ranges, verbose)
end

"""
    subregionsphere(points; radius, center, range_unit, inverse=false, periodic=false, verbose=true)
        -> same type as points

Internal, behind `subregion(data, :sphere; ...)`, whose docstring explains the keywords. For particles,
clumps and sinks: those inside a sphere.
"""
function subregionsphere(dataobject::_PointData;
                         radius::Real=0.,
                         center::CenterType=[0., 0., 0.],
                         range_unit::Symbol=:standard,
                         inverse::Bool=false,
                         periodic=false,
                         verbose::Bool=true)
    wraps = _periodic_flags(periodic)
    printtime("", verbose)
    _region_corner_hint(:sphere, center; shell=false, verbose=verbose)       # if no centre was given
    radius == 0. && error("[Mera]: subregion(:sphere) needs a nonzero `radius`, got radius = $(radius).")

    ranges, fractions... = prepranges(dataobject.info, center, radius, 0., range_unit, verbose; periodic)
    boxlen = dataobject.boxlen
    x0, y0, z0, r = fractions .* boxlen
    inside = _points_where(dataobject) do x, y, z; @inline
        _center_distance(x, y, z, x0, y0, z0, boxlen, wraps) <= r
    end
    return _keep_rows(dataobject, inside, inverse, ranges, verbose)
end
