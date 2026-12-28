# The shapes of `shellregion(data, :shape; ...)` for points: particles, clumps and sinks. The distances and
# the selection of the points are those of subregion_points.jl.

"""
    shellregioncylinder(points; radius, height, center, range_unit, direction=:z, inverse=false,
                        periodic=false, verbose=true) -> same type as points

Internal, behind `shellregion(data, :cylinder; ...)`, whose docstring explains the keywords. For particles,
clumps and sinks: those between two cylinders along z with `radius=[inner, outer]`, from `-height` to
`+height` about the centre.
"""
function shellregioncylinder(dataobject::_PointData;
                             radius::Array{<:Real,1}=[0., 0.],
                             height::Real=0.,
                             center::CenterType=[0., 0., 0.],
                             range_unit::Symbol=:standard,
                             direction::Symbol=:z,
                             inverse::Bool=false,
                             periodic=false,
                             verbose::Bool=true)
    wraps = _periodic_flags(periodic)
    printtime("", verbose)
    radius_in, radius_out = radius[1], radius[2]
    _region_corner_hint(:cylinder, center; shell=true, verbose=verbose)      # if no centre was given
    if radius_in == 0. || radius_out == 0. || height == 0.
        error("[Mera]: shellregion(:cylinder) needs nonzero inner and outer radii and `height`, got " *
              "radius = [$(radius_in), $(radius_out)], height = $(height).")
    end

    ranges, fractions... =
        prep_cylindrical_shellranges(dataobject.info, center, radius_in, radius_out, height, range_unit, verbose; periodic)
    boxlen = dataobject.boxlen
    x0, y0, z0, r_in, r_out, h = fractions .* boxlen
    inside = _points_where(dataobject) do x, y, z; @inline
        r_in <= _axis_distance(x, y, x0, y0, boxlen, wraps) <= r_out && abs(z - z0) <= h
    end
    return _keep_rows(dataobject, inside, inverse, ranges, verbose)
end

"""
    shellregionsphere(points; radius, center, range_unit, inverse=false, periodic=false, verbose=true)
        -> same type as points

Internal, behind `shellregion(data, :sphere; ...)`, whose docstring explains the keywords. For particles,
clumps and sinks: those between two spheres with `radius=[inner, outer]`.
"""
function shellregionsphere(dataobject::_PointData;
                           radius::Array{<:Real,1}=[0., 0.],
                           center::CenterType=[0., 0., 0.],
                           range_unit::Symbol=:standard,
                           inverse::Bool=false,
                           periodic=false,
                           verbose::Bool=true)
    wraps = _periodic_flags(periodic)
    printtime("", verbose)
    radius_in, radius_out = radius[1], radius[2]
    _region_corner_hint(:sphere, center; shell=true, verbose=verbose)        # if no centre was given
    if radius_in == 0. || radius_out == 0.
        error("[Mera]: shellregion(:sphere) needs nonzero inner and outer radii, got " *
              "radius = [$(radius_in), $(radius_out)].")
    end

    ranges, fractions... =
        prep_spherical_shellranges(dataobject.info, center, radius_in, radius_out, range_unit, verbose; periodic)
    boxlen = dataobject.boxlen
    x0, y0, z0, r_in, r_out = fractions .* boxlen
    inside = _points_where(dataobject) do x, y, z; @inline
        r_in <= _center_distance(x, y, z, x0, y0, z0, boxlen, wraps) <= r_out
    end
    return _keep_rows(dataobject, inside, inverse, ranges, verbose)
end
