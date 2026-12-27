# The overview that the region functions print: the centre, the limits and further lengths, as fractions
# of the box and in units that are easy to read. A zero has no unit of its own and takes a common one.
function show_region(info::InfoType, center, ranges, lengths::Pair{String}...)
    readable(x) = humanize(Float64(x * info.boxlen), info.scale, 3, "length")
    limits = filter(!iszero, ranges[[2, 4, 6, 1, 3, 5]])              # the upper ones first
    common = isempty(limits) ? "x" : last(readable(first(limits)))
    function named(x)
        value, unit = readable(x)
        return "$value [$(value == 0 ? common : unit)]"
    end

    if any(!iszero, center)
        println("center: ", round.(center, digits=7), " ==> [", join(named.(center), " :: "), "]")
        println()
    end
    println("domain:")
    for (axis, low, high) in zip("xyz", ranges[1:2:5], ranges[2:2:6])
        println(axis, "min::", axis, "max: ", round(low, digits=7), " :: ", round(high, digits=7),
                "  \t==> ", named(low), " :: ", named(high))
    end
    println()
    foreach(((what, x),) -> println(what, ": ", named(x)), lengths)
end


# The ranges that a region notes down for later maps. Where it wraps around the box, its cells lie at both
# ends of that axis, and only the whole axis holds them all.
function _whole_axes_where_wrapped(ranges, requested, periodic)
    noted = Float64[ranges...]
    for (axis, wraps) in enumerate(_periodic_flags(periodic))
        low, high = requested[2axis-1], requested[2axis]
        wraps && (low < 0 || high > 1) && (noted[2axis-1:2axis] .= (0.0, 1.0))
    end
    return noted
end


"""
cuboid ranges
convert given ranges and print overview on screen
used for gethydro, getparticles, getgravity, getclumps..., subregions...
"""
function prepranges(    dataobject::InfoType,
                        range_unit::Symbol,
                        verbose::Bool,
                        xrangem::Array{<:Any,1},
                        yrangem::Array{<:Any,1},
                        zrangem::Array{<:Any,1},
                        center::CenterType;
                        dataranges::Array{<:Real,1}=[0.,1., 0.,1., 0.,1.],
                        periodic=false,
                        unclamped::Bool=false )

    xrange = zeros(Float64,2)
    yrange = zeros(Float64,2)
    zrange = zeros(Float64,2)

    selected_unit = 1. # :standard
    conv = 1. # :standard, variable used to convert to standard units
    if range_unit != :standard
        selected_unit = getunit(dataobject, :length, range_unit)
        conv = dataobject.boxlen * selected_unit
    end


    center = prepboxcenter(dataobject, range_unit, center)

    # The mistake prepboxcenter warns about for `center`, made with the ranges: with
    # range_unit=:standard they are BOX FRACTIONS, so a range in code units (a radius in ckpc/h,
    # say) reaches past the box, is clamped to it, and the whole box loads without a word.
    if range_unit == :standard && !unclamped
        if any(v -> v isa Real && isfinite(v) && abs(v) > 1, (xrangem..., yrangem..., zrangem...))
            @warn "xrange/yrange/zrange with range_unit=:standard are BOX FRACTIONS, but " *
                  "x=$(xrangem), y=$(yrangem), z=$(zrangem) reach past ±1. They look like code " *
                  "units, and the selection is clamped to the whole box. Divide by info.boxlen, " *
                  "or give them in a physical unit with a matching range_unit (e.g. " *
                  "range_unit=:kpc)." maxlog=3
        end
    end

    # assign ranges to selected data range or missing ranges = full box
    if xrangem[1] === missing
        xmin = dataranges[1]
    else
        xrange[1]=xrangem[1]
        xmin = (xrange[1] + center[1]) / conv
    end

    if xrangem[2] === missing
        xmax = dataranges[2]
    else
        xrange[2]=xrangem[2]
        xmax = (xrange[2] + center[1]) / conv
    end

    if yrangem[1] === missing
        ymin = dataranges[3]
    else
        yrange[1]=yrangem[1]
        ymin = (yrange[1] + center[2]) / conv
    end

    if yrangem[2] === missing
        ymax = dataranges[4]
    else
        yrange[2] = yrangem[2]
        ymax = (yrange[2] + center[2]) / conv
    end

    if zrangem[1] === missing
        zmin = dataranges[5]
    else
        zrange[1] = zrangem[1]
        zmin = (zrange[1] + center[3]) / conv
    end

    if zrangem[2] === missing
        zmax = dataranges[6]
    else
        zrange[2]=zrangem[2]
        zmax = (zrange[2] + center[3]) / conv
    end

    center = center ./ conv



    # ensure that min-var is minimum and max-var is maximum of each dimension
    if xmin > xmax  error("[Mera]: xmin > xmax") end
    if ymin > ymax  error("[Mera]: ymin > ymax") end
    if zmin > zmax  error("[Mera]: zmin > zmax") end
    if xmax < xmin  error("[Mera]: xmax < xmin") end
    if ymax < ymin  error("[Mera]: ymax < ymin") end
    if zmax < zmin  error("[Mera]: zmax < zmin") end

    # ensure that ranges are inside the box (clamp to the loaded data extent)
    xmin0, ymin0, zmin0, xmax0, ymax0, zmax0 = xmin, ymin, zmin, xmax, ymax, zmax
    xmin = maximum( [xmin, dataranges[1]] )
    ymin = maximum( [ymin, dataranges[3]] )
    zmin = maximum( [zmin, dataranges[5]] )
    xmax = minimum( [xmax, dataranges[2]] )
    ymax = minimum( [ymax, dataranges[4]] )
    zmax = minimum( [zmax, dataranges[6]] )
    # warn if the requested selection actually extended past the box and was silently shrunk
    if verbose && (xmin > xmin0 + 1e-12 || ymin > ymin0 + 1e-12 || zmin > zmin0 + 1e-12 ||
                   xmax < xmax0 - 1e-12 || ymax < ymax0 - 1e-12 || zmax < zmax0 - 1e-12)
        @warn "[Mera]: requested range extends outside the simulation box; clamped to the box bounds."
    end


    verbose && show_region(dataobject, center, [xmin, xmax, ymin, ymax, zmin, zmax])


    requested = [xmin0, xmax0, ymin0, ymax0, zmin0, zmax0]
    ranges = _whole_axes_where_wrapped([xmin, xmax, ymin, ymax, zmin, zmax], requested, periodic)
    # A periodic selection needs the request BEFORE it was clamped to the box: the
    # half that fell outside is the half that wraps round to the other side.
    unclamped && return ranges, requested
    return ranges
end

# The ranges of a cuboid that was cut out of an object: its own, as far as the object reaches. What was
# loaded from a part of the box stays a part of the box after a cut. A cuboid outside of the object is
# empty and keeps its own ranges. Regions with a centre (sphere, cylinder, shell) always keep their own,
# also where they reach out of the data: a tilted view turns the data about the middle of the ranges.
function _ranges_within(loaded, region)
    ranges = collect(Float64, region)
    for i in (1, 3, 5)
        lo, hi = max(loaded[i], region[i]), min(loaded[i+1], region[i+1])
        lo < hi || lo == hi && region[i] == region[i+1] || return collect(Float64, region)
        ranges[i], ranges[i+1] = lo, hi
    end
    return ranges
end

"""
cylinder ranges (height != 0.), sphere ranges (height==0.)
convert given ranges + radius and print overview on screen
used for subregions...
"""
function prepranges(    dataobject::InfoType,
                            center::CenterType,
                            radius::Real,
                            height::Real,
                            range_unit::Symbol,
                            verbose::Bool;
                            periodic=false)

    center = prepboxcenter(dataobject, range_unit, center)

    selected_unit = 1.
    # Initialize shift variables with safe defaults to avoid UndefVarError downstream
    cx_shift = 0.0; cy_shift = 0.0; cz_shift = 0.0; radius_shift = radius; height_shift = height
    if range_unit == :standard
        xmin = -radius + center[1]
        xmax =  radius + center[1]
        ymin = -radius + center[2]
        ymax =  radius + center[2]
        if height != 0.
            zmin = - height + center[3]
            zmax =   height + center[3]
        else
            zmin = - radius + center[3]
            zmax =   radius + center[3]
        end
        # In :standard units, center/radius/height are ALREADY fractional box coordinates [0,1] — the
        # same space the cell helpers (get_radius_sphere/_cylinder) and particle filters compare against.
        # These shifts were previously left at 0.0 (the #todo), so a :standard sphere/cylinder ignored
        # `center` and selected about the origin. (radius_shift/height_shift already default correctly.)
        cx_shift = center[1]; cy_shift = center[2]; cz_shift = center[3]

    else
        selected_unit = getunit(dataobject, :length, range_unit)
        # Convert physical units → fractional box coordinates by dividing by boxlen·selected_unit.
        # (selected_unit is the value of one code length in `range_unit`, so code = unit/selected_unit
        # and fraction = unit/(boxlen·selected_unit) — the same form as `center` below.) These shifts
        # previously multiplied by selected_unit/boxlen, inverted by a factor selected_unit², which
        # collapsed the sphere/cylinder to a ~zero-radius ball at the origin (0 cells). Cuboids used
        # the correct form, so the bug stayed hidden.
        conv = dataobject.boxlen * selected_unit
        xmin = (-radius + center[1]) / conv
        xmax = ( radius + center[1]) / conv
        ymin = (-radius + center[2]) / conv
        ymax = ( radius + center[2]) / conv
        if height != 0.
            zmin = ( -height + center[3]) / conv
            zmax = (  height + center[3]) / conv
        else
            zmin = ( -radius + center[3]) / conv
            zmax = (  radius + center[3]) / conv
        end
        # given center relative to the data range in units: cell centers
        cx_shift = center[1] / conv
        cy_shift = center[2] / conv
        cz_shift = center[3] / conv
        radius_shift = radius / conv
        if height != 0. height_shift = height / conv end
        center  =  center / conv
    end

    if verbose
        lengths = height == 0. ? ("Radius" => radius_shift,) : ("Radius" => radius_shift, "Height" => height_shift)
        show_region(dataobject, center, [xmin, xmax, ymin, ymax, zmin, zmax], lengths...)
    end


    ranges = [xmin, xmax, ymin, ymax, zmin, zmax]
    wraps = _periodic_flags(periodic)
    height != 0. && (wraps = (wraps[1], wraps[2], false))          # a cylinder does not wrap along its axis
    ranges = _whole_axes_where_wrapped(ranges, ranges, wraps)

    if height != 0.
        return ranges, cx_shift, cy_shift, cz_shift, radius_shift, height_shift
    else
        return ranges, cx_shift, cy_shift, cz_shift, radius_shift
    end
end



"""
cylindrical shell ranges
convert given ranges + radius and print overview on screen
used for shellregions...
"""
function prep_cylindrical_shellranges(    dataobject::InfoType,
                            center::CenterType,
                            radius_in::Real,
                            radius_out::Real,
                            height::Real,
                            range_unit::Symbol,
                            verbose::Bool;
                            periodic=false)

    center = prepboxcenter(dataobject, range_unit, center)

    selected_unit = 1.
    # Initialize shift variables with safe defaults to avoid UndefVarError downstream
    cx_shift = 0.0; cy_shift = 0.0; cz_shift = 0.0
    radius_in_shift = radius_in; radius_out_shift = radius_out; height_shift = height
    if range_unit == :standard
        xmin = -radius_out + center[1]
        xmax =  radius_out + center[1]
        ymin = -radius_out + center[2]
        ymax =  radius_out + center[2]
        zmin = - height + center[3]
        zmax =   height + center[3]

        # :standard center is already fractional [0,1] (see prepranges sphere/cylinder note); set the
        # axis shifts so cylindrical shells honour `center` instead of selecting about the origin.
        cx_shift = center[1]; cy_shift = center[2]; cz_shift = center[3]

    else
        selected_unit = getunit(dataobject, :length, range_unit)
        # Same inverted-conversion bug that `prepranges` documents above: multiplying by
        # selected_unit/boxlen instead of dividing by boxlen·selected_unit is wrong by
        # selected_unit², which puts the shell centre in the wrong place and rescales its radii —
        # giving 0 cells. It hid because the RAMSES test fixture has boxlen = 100 code = 100 kpc,
        # so selected_unit == 1 and multiply ≡ divide. Any box where one code length is not one
        # `range_unit` (e.g. an IllustrisTNG snapshot, scale.kpc ≈ 1.476) exposes it.
        conv = dataobject.boxlen * selected_unit
        xmin = (-radius_out + center[1]) / conv
        xmax = ( radius_out + center[1]) / conv
        ymin = (-radius_out + center[2]) / conv
        ymax = ( radius_out + center[2]) / conv
        zmin = ( -height + center[3]) / conv
        zmax = (  height + center[3]) / conv

        # given center relative to the data range in units: cell centers
        cx_shift = center[1] / conv
        cy_shift = center[2] / conv
        cz_shift = center[3] / conv
        radius_in_shift = radius_in / conv
        radius_out_shift = radius_out / conv
        height_shift = height / conv
        center  =  center / conv
    end

    verbose && show_region(dataobject, center, [xmin, xmax, ymin, ymax, zmin, zmax],
                           "Inner radius" => radius_in_shift, "Outer radius" => radius_out_shift,
                           "Radius diff" => radius_out_shift - radius_in_shift, "Height" => height_shift)


    ranges = [xmin, xmax, ymin, ymax, zmin, zmax]
    wraps = _periodic_flags(periodic)
    ranges = _whole_axes_where_wrapped(ranges, ranges, (wraps[1], wraps[2], false))   # not along its axis
    return ranges, cx_shift, cy_shift, cz_shift, radius_in_shift, radius_out_shift, height_shift
end






"""
spherical shell ranges
convert given ranges + radius and print overview on screen
used for shellregions...
"""
function prep_spherical_shellranges(    dataobject::InfoType,
                            center::CenterType,
                            radius_in::Real,
                            radius_out::Real,
                            range_unit::Symbol,
                            verbose::Bool;
                            periodic=false)


    center = prepboxcenter(dataobject, range_unit, center)

    selected_unit = 1.
    # Initialize shift variables with safe defaults to avoid UndefVarError downstream
    cx_shift = 0.0; cy_shift = 0.0; cz_shift = 0.0
    radius_in_shift = radius_in; radius_out_shift = radius_out
    if range_unit == :standard
        xmin = -radius_out + center[1]
        xmax =  radius_out + center[1]
        ymin = -radius_out + center[2]
        ymax =  radius_out + center[2]
        zmin = - radius_out + center[3]
        zmax =   radius_out + center[3]

        # :standard center is already fractional [0,1] (see the prepranges note); set the shifts so the
        # spherical shell honours `center` instead of selecting about the origin. (radius_*_shift already
        # default correctly at the top.)
        cx_shift = center[1]; cy_shift = center[2]; cz_shift = center[3]

    else
        selected_unit = getunit(dataobject, :length, range_unit)
        # See the note in prep_cylindrical_shellranges: divide by boxlen·selected_unit, do not
        # multiply by selected_unit/boxlen — the inverted form is wrong by selected_unit² and
        # selects 0 cells on any box where one code length is not one `range_unit`.
        conv = dataobject.boxlen * selected_unit
        xmin = (-radius_out + center[1]) / conv
        xmax = ( radius_out + center[1]) / conv
        ymin = (-radius_out + center[2]) / conv
        ymax = ( radius_out + center[2]) / conv
        zmin = ( -radius_out + center[3]) / conv
        zmax = (  radius_out + center[3]) / conv

        # given center relative to the data range in units: cell centers
        cx_shift = center[1] / conv
        cy_shift = center[2] / conv
        cz_shift = center[3] / conv
        radius_in_shift = radius_in / conv
        radius_out_shift = radius_out / conv

        center  =  center / conv
    end

    verbose && show_region(dataobject, center, [xmin, xmax, ymin, ymax, zmin, zmax],
                           "Inner radius" => radius_in_shift, "Outer radius" => radius_out_shift,
                           "Radius diff" => radius_out_shift - radius_in_shift)


    ranges = [xmin, xmax, ymin, ymax, zmin, zmax]
    ranges = _whole_axes_where_wrapped(ranges, ranges, periodic)
    return ranges, cx_shift, cy_shift, cz_shift, radius_in_shift, radius_out_shift
end



# `center` as three numbers in `range_unit`, with the box centre put in for :bc and :boxcenter
function prepboxcenter(info::InfoType, range_unit::Symbol, center::CenterType)
    center = _as_center(center)
    middle = range_unit === :standard ? 0.5 : 0.5 * info.boxlen * getunit(info, :length, range_unit)
    length(center) == 1 && _is_middle(center[1]) && return fill(middle, 3)
    _is_position(center) || error("[Mera]: center must be [:bc] or a 3-element [x, y, z], not $center.")
    centerm = Float64[_is_middle(c) ? middle : c for c in center]

    # With range_unit=:standard the centre is a BOX FRACTION in [0,1]. Passing code-unit
    # coordinates instead — the natural thing to do with a group-catalogue position like
    # GroupPos, which is in ckpc/h — selects a region far outside the box and returns an
    # EMPTY object with no error at all. That silence is the problem: it has produced
    # confidently wrong downstream results (a rank-1 covariance / bogus principal axes)
    # rather than an obvious failure. Warn, and say exactly how to convert.
    if range_unit == :standard
        bad = findall(c -> c isa Real && (c < -1.0 || c > 1.0), centerm)
        if !isempty(bad)
            @warn "center=$(centerm) with range_unit=:standard, but :standard means a BOX " *
                  "FRACTION in [0,1]. The component(s) $(bad) look like code units. This selects " *
                  "a region outside the box and usually yields an empty result. Divide by " *
                  "info.boxlen (center = pos ./ info.boxlen), or pass the centre in a physical " *
                  "unit with a matching range_unit (e.g. range_unit=:kpc)." maxlog=3
        end
    end

    return centerm
end


# The origin of the map axes as fractions of the box: `data_center` where it is given, else `center`.
# Without a unit both count in fractions of the box. Up to Mera 1.12 `data_center` counted in code units
# there, so numbers outside the box are an error, and the change is said once.
function prepdatacenter(info::InfoType, center::CenterType, range_unit::Symbol, data_center::CenterType, data_center_unit::Symbol)
    center      = center_in_standardnotation(info, center, range_unit)
    data_center = _as_center(data_center)
    length(data_center) == 1 && _is_middle(data_center[1]) && return [0.5, 0.5, 0.5]
    length(data_center) == 3 || error("[Mera]: data_center must be [:bc] or a 3-element [x, y, z], not $data_center.")
    boxlen = info.boxlen
    if data_center_unit === :standard
        numbers = filter(d -> d isa Real, data_center)
        all(d -> 0 <= d <= 1, numbers) || throw(ArgumentError(
            "projection: data_center = $data_center lies outside the box. Without `data_center_unit` it counts in " *
            "fractions of the box, 0 to 1, as `center` does. Name the unit, for example data_center_unit=:kpc."))
        isempty(numbers) || boxlen == 1 || @info "[Mera]: `data_center` without a unit counts in fractions of the " *
            "box, as `center` does. Up to Mera 1.12 it counted in code units." maxlog=1
        box = 1.0
    else
        box = boxlen * getunit(info, :length, data_center_unit)
    end
    return Float64[d === missing ? c : _is_middle(d) ? 0.5 : d / box for (c, d) in zip(center, data_center)]
end
