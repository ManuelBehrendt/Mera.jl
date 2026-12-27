# -----------------------------------------------------------------------------
##### CYLINDER/SHELL #####-----------------------------------------------------
function shellregioncylinder(dataobject::PartDataType;
                            radius::Array{<:Real,1}=[0.,0.],
                            height::Real=0.,
                            center::CenterType=[0.,0.,0.],
                            range_unit::Symbol=:standard,
                            direction::Symbol=:z,
                            inverse::Bool=false,
                            periodic=false,
                            verbose::Bool=true)
    pflags = _periodic_flags(periodic)

    printtime("", verbose)

    radius_in  = radius[1]
    radius_out = radius[2]
    # a centre was never given -> the region lands at the box corner: say so once
    _region_corner_hint(:cylinder, center; shell=true, verbose=verbose)
    if radius_in == 0. || radius_out == 0. || height == 0.
        error("[Mera]: shellregion(:cylinder) needs nonzero inner and outer radii and `height` — got " *
              "radius = [$(radius_in), $(radius_out)], height = $(height).")
    end

    boxlen = dataobject.boxlen
    scale = dataobject.scale

    # convert given ranges and print overview on screen
    ranges, cx_shift, cy_shift, cz_shift, radius_in_shift, radius_out_shift, height_shift = prep_cylindrical_shellranges(dataobject.info, center, radius_in, radius_out, height, range_unit, verbose; periodic)

    if inverse == false
        sub_data = _subset_table(dataobject.data,
                           _mask_rows(dataobject.data, (c, i) -> sqrt( _pdiff(c.x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.y[i] - cy_shift*boxlen, boxlen, pflags[2])^2)
                                    >= ( radius_in_shift*boxlen )  &&

                              sqrt( _pdiff(c.x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                              _pdiff(c.y[i] - cy_shift*boxlen, boxlen, pflags[2])^2)
                              <= ( radius_out_shift*boxlen )  &&

                            abs(c.z[i] - cz_shift*boxlen) <= ( height_shift*boxlen)))
    elseif inverse == true
        sub_data = _subset_table(dataobject.data,
                           _mask_rows(dataobject.data, (c, i) -> sqrt( _pdiff(c.x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.y[i] - cy_shift*boxlen, boxlen, pflags[2])^2)
                                    < ( radius_in_shift*boxlen ) ||

                              sqrt( _pdiff(c.x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                              _pdiff(c.y[i] - cy_shift*boxlen, boxlen, pflags[2])^2)
                              > ( radius_out_shift*boxlen )  ||

                            abs(c.z[i] - cz_shift*boxlen) > ( height_shift*boxlen)))
        ranges = dataobject.ranges
    end

    printtablememory(sub_data, verbose)

    partdata = PartDataType()
    partdata.data = sub_data
    partdata.info = dataobject.info
    partdata.lmin = dataobject.lmin
    partdata.lmax = dataobject.lmax
    partdata.boxlen = dataobject.boxlen
    partdata.ranges = _ranges_within(dataobject.ranges, ranges)
    partdata.selected_partvars = dataobject.selected_partvars
    partdata.used_descriptors  = dataobject.used_descriptors
    partdata.scale = dataobject.scale
    return partdata

end


# -----------------------------------------------------------------------------
##### SPHERE/SHELL #####-------------------------------------------------------
function shellregionsphere(dataobject::PartDataType;
                            radius::Array{<:Real,1}=[0.,0.],
                            center::CenterType=[0.,0.,0.],
                            range_unit::Symbol=:standard,
                            inverse::Bool=false,
                            periodic=false,
                            verbose::Bool=true)
    pflags = _periodic_flags(periodic)

    printtime("", verbose)


    radius_in  = radius[1]
    radius_out = radius[2]
    # a centre was never given -> the region lands at the box corner: say so once
    _region_corner_hint(:sphere, center; shell=true, verbose=verbose)
    if radius_in == 0. || radius_out == 0.
        error("[Mera]: shellregion(:sphere) needs nonzero inner and outer radii — got " *
              "radius = [$(radius_in), $(radius_out)].")
    end

    boxlen = dataobject.boxlen
    scale = dataobject.scale

    # convert given ranges and print overview on screen
    ranges, cx_shift, cy_shift, cz_shift, radius_in_shift, radius_out_shift = prep_spherical_shellranges(dataobject.info, center, radius_in, radius_out, range_unit, verbose; periodic)


    if inverse == false
        sub_data = _subset_table(dataobject.data,
                           _mask_rows(dataobject.data, (c, i) -> sqrt( _pdiff(c.x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.y[i] - cy_shift*boxlen, boxlen, pflags[2])^2 +
                                    _pdiff(c.z[i] - cz_shift*boxlen, boxlen, pflags[3])^2 )
                                    >= ( radius_in_shift*boxlen ) &&

                                    sqrt( _pdiff(c.x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.y[i] - cy_shift*boxlen, boxlen, pflags[2])^2 +
                                    _pdiff(c.z[i] - cz_shift*boxlen, boxlen, pflags[3])^2 )
                                    <= ( radius_out_shift*boxlen )))
    elseif inverse == true
        sub_data = _subset_table(dataobject.data,
                           _mask_rows(dataobject.data, (c, i) -> sqrt( _pdiff(c.x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.y[i] - cy_shift*boxlen, boxlen, pflags[2])^2 +
                                    _pdiff(c.z[i] - cz_shift*boxlen, boxlen, pflags[3])^2 )
                                    < ( radius_in_shift*boxlen ) ||

                                    sqrt( _pdiff(c.x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.y[i] - cy_shift*boxlen, boxlen, pflags[2])^2 +
                                    _pdiff(c.z[i] - cz_shift*boxlen, boxlen, pflags[3])^2 )
                                    > ( radius_out_shift*boxlen )))
        ranges = dataobject.ranges
    end

    printtablememory(sub_data, verbose)

    partdata = PartDataType()
    partdata.data = sub_data
    partdata.info = dataobject.info
    partdata.lmin = dataobject.lmin
    partdata.lmax = dataobject.lmax
    partdata.boxlen = dataobject.boxlen
    partdata.ranges = _ranges_within(dataobject.ranges, ranges)
    partdata.selected_partvars = dataobject.selected_partvars
    partdata.used_descriptors  = dataobject.used_descriptors
    partdata.scale = dataobject.scale
    return partdata
end
