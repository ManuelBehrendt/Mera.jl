# The shapes of `shellregion(data, :shape; ...)` for cell data: gas, gravity and radiation. The distances
# and the selection of the cells are those of subregion_cells.jl.

"""
    shellregioncylinder(dataobject; radius, height, center, range_unit, direction=:z, cell=true, inverse=false,
                        periodic=false, verbose=true) -> same type as dataobject

Internal, behind `shellregion(data, :cylinder; ...)`, whose docstring explains the keywords. For cell data:
the cells that reach into the space between two cylinders along z with `radius=[inner, outer]`, from `-height`
to `+height` about the centre, or with `cell=false` the cells whose centre lies there.
"""
function shellregioncylinder(dataobject::_CellData;
                             radius::Array{<:Real,1}=[0., 0.],
                             height::Real=0.,
                             center::CenterType=[0., 0., 0.],
                             range_unit::Symbol=:standard,
                             direction::Symbol=:z,
                             cell::Bool=true,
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

    ranges, x0, y0, z0, r_in, r_out, h =
        prep_cylindrical_shellranges(dataobject.info, center, radius_in, radius_out, height, range_unit, verbose; periodic)
    inside = _cells_where(dataobject) do cx, cy, cz, level
        get_far_radius_cylinder(cx, cy, level, x0, y0, cell, wraps) >= r_in &&
        get_radius_cylinder(cx, cy, level, x0, y0, cell, wraps) <= r_out &&
        get_height_cylinder(cz, level, z0, cell) <= h
    end
    return _keep_rows(dataobject, inside, inverse, ranges, verbose)
end

"""
    shellregionsphere(dataobject; radius, center, range_unit, cell=true, inverse=false, periodic=false,
                      verbose=true) -> same type as dataobject

Internal, behind `shellregion(data, :sphere; ...)`, whose docstring explains the keywords. For cell data:
the cells that reach into the space between two spheres with `radius=[inner, outer]`, or with `cell=false`
the cells whose centre lies there.
"""
function shellregionsphere(dataobject::_CellData;
                           radius::Array{<:Real,1}=[0., 0.],
                           center::CenterType=[0., 0., 0.],
                           range_unit::Symbol=:standard,
                           cell::Bool=true,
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

    ranges, x0, y0, z0, r_in, r_out =
        prep_spherical_shellranges(dataobject.info, center, radius_in, radius_out, range_unit, verbose; periodic)
    inside = _cells_where(dataobject) do cx, cy, cz, level
        get_far_radius_sphere(cx, cy, cz, level, x0, y0, z0, cell, wraps) >= r_in &&
        get_radius_sphere(cx, cy, cz, level, x0, y0, z0, cell, wraps) <= r_out
    end
    return _keep_rows(dataobject, inside, inverse, ranges, verbose)
end
