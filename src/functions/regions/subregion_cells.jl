# The shapes of `subregion(data, :shape; ...)` for cell data. Gas, gravity and radiation differ only in
# the variables of a cell, so one version serves all three.

# For every cell, does `inside(cx, cy, cz, level)` hold?
function _cells_where(inside::F, dataobject::_CellData) where {F}
    lmax  = dataobject.lmax
    isamr = checkuniformgrid(dataobject, lmax)                  # a uniform grid has no column :level
    return _mask_rows(dataobject.data, (c, i) -> inside(c.cx[i], c.cy[i], c.cz[i], isamr ? c.level[i] : lmax))
end

# ---- cuboid -----------------------------------------------------------------------------------

# Cuboid overlap on one axis. A wrapped cuboid is two intervals in box coordinates,
# which is awkward to test directly; expressed as a distance from the range centre it
# stays a single comparison, and the minimum image does the wrapping. `half_cell` is
# zero for point-based selection.
@inline function _axis_overlaps(cell_mid, lo, hi, half_cell, on::Bool)
    c = (lo + hi) / 2
    h = (hi - lo) / 2
    d = cell_mid - c
    on && (d -= round(d))          # coordinates run 0..1 here, so the period is 1
    return abs(d) < h + half_cell
end

"""
    subregioncuboid(dataobject; xrange, yrange, zrange, center, range_unit, cell=true, inverse=false,
                    periodic=false, verbose=true) -> same type as dataobject

Internal, behind `subregion(data, :cuboid; ...)`, whose docstring explains the keywords. For cell data:
the cells that reach into a box, or with `cell=false` the cells whose centre lies inside.
"""
function subregioncuboid(dataobject::_CellData;
                         xrange::Array{<:Any,1}=[missing, missing],
                         yrange::Array{<:Any,1}=[missing, missing],
                         zrange::Array{<:Any,1}=[missing, missing],
                         center::CenterType=[0., 0., 0.],
                         range_unit::Symbol=:standard,
                         cell::Bool=true,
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
    inside = _cells_where(dataobject) do cx, cy, cz, level
        cellsize = 1 / _cells_across(level)                     # the centre lies at (cx - 0.5) cell sizes
        reach = cell ? cellsize / 2 : 0.0
        _axis_overlaps((cx - 0.5) * cellsize, xmin, xmax, reach, wraps[1]) &&
        _axis_overlaps((cy - 0.5) * cellsize, ymin, ymax, reach, wraps[2]) &&
        _axis_overlaps((cz - 0.5) * cellsize, zmin, zmax, reach, wraps[3])
    end
    return _keep_rows(dataobject, inside, inverse, _ranges_within(dataobject.ranges, ranges), verbose)
end

"""
    get_filtered_ranges(dataobject) -> (xrange, yrange, zrange)

The ranges of cell data as three `[min, max]`, in fractions of the box, e.g. to give them to `projection`.

```julia
cut = subregion(gas, :cuboid; xrange=[0.4, 0.6], yrange=[0.4, 0.6])
xr, yr, zr = Mera.get_filtered_ranges(cut)
projection(cut, :sd; xrange=xr, yrange=yr, zrange=zr)
```
"""
function get_filtered_ranges(dataobject::_CellData)
    r = dataobject.ranges
    return ([r[1], r[2]], [r[3], r[4]], [r[5], r[6]])
end

# ---- cylinder ---------------------------------------------------------------------------------
# Positions and lengths are fractions of the box. A cell (cx, cy, cz) reaches from (cx-1) to cx cell sizes.

# Of the periodic images of `center`, the one nearest `cell_mid`. Coordinates run
# 0..1 here, so the period is 1. With `on=false` the centre is returned unchanged,
# which is what every existing caller gets.
@inline _nearest_image_center(center, cell_mid, on::Bool) =
    on ? center + round(cell_mid - center) : center

"""
    get_radius_cylinder(cx, cy, level, cx_shift, cy_shift, cell, periodic=(false, false, false))

Distance of a cell from the axis of a cylinder at (`cx_shift`, `cy_shift`): of its nearest point
(`cell=true`), or of its centre (`cell=false`).
"""
function get_radius_cylinder(cx, cy, level, cx_shift, cy_shift, cell,
                             periodic=(false, false, false))
    level_factor = _cells_across(level)
    axis_x = _nearest_image_center(cx_shift, (cx - 0.5) / level_factor, periodic[1])
    axis_y = _nearest_image_center(cy_shift, (cy - 0.5) / level_factor, periodic[2])

    if cell == false
        cell_x = (cx - 0.5) / level_factor
        cell_y = (cy - 0.5) / level_factor
        return sqrt((cell_x - axis_x)^2 + (cell_y - axis_y)^2)
    else
        closest_x = clamp(axis_x, (cx - 1.0) / level_factor, cx / level_factor)
        closest_y = clamp(axis_y, (cy - 1.0) / level_factor, cy / level_factor)
        return sqrt((closest_x - axis_x)^2 + (closest_y - axis_y)^2)
    end
end

"""
    get_far_radius_cylinder(cx, cy, level, cx_shift, cy_shift, cell, periodic=(false, false, false))

Distance from the cylinder axis to the FARTHEST point of a cell (`cell=true`), or to the cell
centre (`cell=false`). A classic cylindrical shell with `cell=true` keeps every cell it touches:
the nearest point of the cell lies inside `r_out` and its farthest point outside `r_in`.
"""
function get_far_radius_cylinder(cx, cy, level, cx_shift, cy_shift, cell,
                                 periodic=(false, false, false))
    cell || return get_radius_cylinder(cx, cy, level, cx_shift, cy_shift, cell, periodic)
    level_factor = _cells_across(level)
    axis_x = _nearest_image_center(cx_shift, (cx - 0.5) / level_factor, periodic[1])
    axis_y = _nearest_image_center(cy_shift, (cy - 0.5) / level_factor, periodic[2])
    far_x = max(abs(axis_x - (cx - 1.0) / level_factor), abs(axis_x - cx / level_factor))
    far_y = max(abs(axis_y - (cy - 1.0) / level_factor), abs(axis_y - cy / level_factor))
    return sqrt(far_x^2 + far_y^2)
end

"""
    get_height_cylinder(cz, level, cz_shift, cell)

Distance of a cell from the middle plane of a cylinder at `cz_shift`: of its nearest point
(`cell=true`, 0 for a cell that the plane cuts), or of its centre (`cell=false`).
"""
function get_height_cylinder(cz, level, cz_shift, cell)
    level_factor = _cells_across(level)
    cell == false && return abs((cz - 0.5) / level_factor - cz_shift)
    cell_zmin = (cz - 1.0) / level_factor
    cell_zmax = cz / level_factor
    cell_zmin <= cz_shift <= cell_zmax && return 0.0
    return min(abs(cell_zmin - cz_shift), abs(cell_zmax - cz_shift))
end

"""
    subregioncylinder(dataobject; radius, height, center, range_unit, direction=:z, cell=true, inverse=false,
                      periodic=false, verbose=true) -> same type as dataobject

Internal, behind `subregion(data, :cylinder; ...)`, whose docstring explains the keywords. For cell data:
the cells that reach into a cylinder along z, from `-height` to `+height` about the centre, or with
`cell=false` the cells whose centre lies inside.
"""
function subregioncylinder(dataobject::_CellData;
                           radius::Real=0.,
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
    _region_corner_hint(:cylinder, center; shell=false, verbose=verbose)     # if no centre was given
    if radius == 0. || height == 0.
        error("[Mera]: subregion(:cylinder) needs a nonzero `radius` and `height`, got " *
              "radius = $(radius), height = $(height).")
    end

    ranges, x0, y0, z0, r, h = prepranges(dataobject.info, center, radius, height, range_unit, verbose; periodic)
    inside = _cells_where(dataobject) do cx, cy, cz, level
        get_radius_cylinder(cx, cy, level, x0, y0, cell, wraps) <= r &&
        get_height_cylinder(cz, level, z0, cell) <= h
    end
    return _keep_rows(dataobject, inside, inverse, ranges, verbose)
end

# ---- sphere -----------------------------------------------------------------------------------

"""
    get_radius_sphere(cx, cy, cz, level, cx_shift, cy_shift, cz_shift, cell, periodic=(false, false, false))

Distance of a cell from the centre of a sphere at (`cx_shift`, `cy_shift`, `cz_shift`): of its nearest
point (`cell=true`), or of its centre (`cell=false`).
"""
function get_radius_sphere(cx, cy, cz, level, cx_shift, cy_shift, cz_shift, cell,
                           periodic=(false, false, false))
    level_factor = _cells_across(level)
    # Coordinates here run 0..1, so the period is 1. On a periodic axis, move the
    # centre to its nearest image of THIS cell first; everything below is then the
    # ordinary non-periodic maths, and a region on a face reaches around correctly.
    center_x = _nearest_image_center(cx_shift, (cx - 0.5) / level_factor, periodic[1])
    center_y = _nearest_image_center(cy_shift, (cy - 0.5) / level_factor, periodic[2])
    center_z = _nearest_image_center(cz_shift, (cz - 0.5) / level_factor, periodic[3])

    if cell == false
        cell_x = (cx - 0.5) / level_factor
        cell_y = (cy - 0.5) / level_factor
        cell_z = (cz - 0.5) / level_factor
        return sqrt((cell_x - center_x)^2 + (cell_y - center_y)^2 + (cell_z - center_z)^2)
    else
        closest_x = clamp(center_x, (cx - 1.0) / level_factor, cx / level_factor)
        closest_y = clamp(center_y, (cy - 1.0) / level_factor, cy / level_factor)
        closest_z = clamp(center_z, (cz - 1.0) / level_factor, cz / level_factor)
        return sqrt((closest_x - center_x)^2 + (closest_y - center_y)^2 + (closest_z - center_z)^2)
    end
end

"""
    get_far_radius_sphere(cx, cy, cz, level, cx_shift, cy_shift, cz_shift, cell, periodic=(false, false, false))

Distance from the sphere centre to the FARTHEST point of a cell (`cell=true`), or to the cell
centre (`cell=false`). A classic spherical shell with `cell=true` keeps every cell it touches:
the nearest point of the cell lies inside `r_out` and its farthest point outside `r_in`.
"""
function get_far_radius_sphere(cx, cy, cz, level, cx_shift, cy_shift, cz_shift, cell,
                               periodic=(false, false, false))
    cell || return get_radius_sphere(cx, cy, cz, level, cx_shift, cy_shift, cz_shift, cell, periodic)
    level_factor = _cells_across(level)
    center_x = _nearest_image_center(cx_shift, (cx - 0.5) / level_factor, periodic[1])
    center_y = _nearest_image_center(cy_shift, (cy - 0.5) / level_factor, periodic[2])
    center_z = _nearest_image_center(cz_shift, (cz - 0.5) / level_factor, periodic[3])
    far_x = max(abs(center_x - (cx - 1.0) / level_factor), abs(center_x - cx / level_factor))
    far_y = max(abs(center_y - (cy - 1.0) / level_factor), abs(center_y - cy / level_factor))
    far_z = max(abs(center_z - (cz - 1.0) / level_factor), abs(center_z - cz / level_factor))
    return sqrt(far_x^2 + far_y^2 + far_z^2)
end

"""
    subregionsphere(dataobject; radius, center, range_unit, cell=true, inverse=false, periodic=false,
                    verbose=true) -> same type as dataobject

Internal, behind `subregion(data, :sphere; ...)`, whose docstring explains the keywords. For cell data:
the cells that reach into a sphere, or with `cell=false` the cells whose centre lies inside.
"""
function subregionsphere(dataobject::_CellData;
                         radius::Real=0.,
                         center::CenterType=[0., 0., 0.],
                         range_unit::Symbol=:standard,
                         cell::Bool=true,
                         inverse::Bool=false,
                         periodic=false,
                         verbose::Bool=true)
    wraps = _periodic_flags(periodic)
    printtime("", verbose)
    _region_corner_hint(:sphere, center; shell=false, verbose=verbose)       # if no centre was given
    radius == 0. && error("[Mera]: subregion(:sphere) needs a nonzero `radius`, got radius = $(radius).")

    ranges, x0, y0, z0, r = prepranges(dataobject.info, center, radius, 0., range_unit, verbose; periodic)
    inside = _cells_where(dataobject) do cx, cy, cz, level
        get_radius_sphere(cx, cy, cz, level, x0, y0, z0, cell, wraps) <= r
    end
    return _keep_rows(dataobject, inside, inverse, ranges, verbose)
end
