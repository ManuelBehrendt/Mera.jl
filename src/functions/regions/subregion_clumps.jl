# -----------------------------------------------------------------------------
##### CUBOID #####-------------------------------------------------------------
function subregioncuboid(dataobject::ClumpDataType;
        xrange::Array{<:Any,1}=[missing, missing],
        yrange::Array{<:Any,1}=[missing, missing],
        zrange::Array{<:Any,1}=[missing, missing],
        center::CenterType=[0., 0., 0.],
        range_unit::Symbol=:standard,
        inverse::Bool=false,
        periodic=false,
        verbose::Bool=true)

    printtime("", verbose)
    bflags = _periodic_flags(periodic)

       boxlen = dataobject.boxlen

       # convert given ranges and print overview on screen
       ranges, ranges_raw = prepranges(dataobject.info, range_unit, verbose,
                                       xrange, yrange, zrange, center; periodic, unclamped=true)


       xmin, xmax, ymin, ymax, zmin, zmax = any(bflags) ? ranges_raw : ranges

       #if !(xrange == [dataobject.ranges[1], dataobject.ranges[2]] &&
       #  yrange == [dataobject.ranges[3], dataobject.ranges[4]] &&
       #  zrange == [dataobject.ranges[5], dataobject.ranges[6]])
       if !(xrange[1] === missing && xrange[2] === missing &&
            yrange[1] === missing && yrange[2] === missing &&
            zrange[1] === missing && zrange[2] === missing)

          if inverse == false
              sub_data = _subset_table(dataobject.data,
                                 _mask_rows(dataobject.data, (c, i) ->   _axis_in_range(c.peak_x[i], xmin, xmax, boxlen, bflags[1]) &&
                                      _axis_in_range(c.peak_y[i], ymin, ymax, boxlen, bflags[2]) &&
                                      _axis_in_range(c.peak_z[i], zmin, zmax, boxlen, bflags[3])))
          elseif inverse == true
              sub_data = _subset_table(dataobject.data,
                                 _mask_rows(dataobject.data, (c, i) ->   !_axis_in_range(c.peak_x[i], xmin, xmax, boxlen, bflags[1]) ||
                                      !_axis_in_range(c.peak_y[i], ymin, ymax, boxlen, bflags[2]) ||
                                      !_axis_in_range(c.peak_z[i], zmin, zmax, boxlen, bflags[3])))
              ranges = dataobject.ranges
          end


          printtablememory(sub_data, verbose)

          clumpdata = ClumpDataType()
          clumpdata.data = sub_data
          clumpdata.info = dataobject.info
          clumpdata.boxlen = dataobject.boxlen
          clumpdata.ranges = _ranges_within(dataobject.ranges, ranges)
          clumpdata.selected_clumpvars = dataobject.selected_clumpvars
          clumpdata.used_descriptors = dataobject.used_descriptors
          clumpdata.scale = dataobject.scale
          return clumpdata
      else
          return dataobject
      #    println("[Mera]: Nothing to do! Given ranges match data ranges!")
      #    println()
      end
end



# -----------------------------------------------------------------------------
##### CYLINDER #####-----------------------------------------------------------
function subregioncylinder(dataobject::ClumpDataType;
                            radius::Real=0.,
                            height::Real=0.,
                            center::CenterType=[0.,0.,0.],
                            range_unit::Symbol=:standard,
                            direction::Symbol=:z,
                            inverse::Bool=false,
                            periodic=false,
                            verbose::Bool=true)
    pflags = _periodic_flags(periodic)

    printtime("", verbose)

    # a centre was never given -> the region lands at the box corner: say so once
    _region_corner_hint(:cylinder, center; shell=false, verbose=verbose)
    if radius == 0. || height == 0.
        error("[Mera]: subregion(:cylinder) needs a nonzero `radius` and `height` — got " *
              "radius = $(radius), height = $(height).")
    end

    boxlen = dataobject.boxlen
    scale = dataobject.scale

    # convert given ranges and print overview on screen
    ranges, cx_shift, cy_shift, cz_shift, radius_shift, height_shift = prepranges(dataobject.info, center, radius, height, range_unit, verbose; periodic)


    if inverse == false
        sub_data = _subset_table(dataobject.data,
                           _mask_rows(dataobject.data, (c, i) -> sqrt( _pdiff(c.peak_x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.peak_y[i] - cy_shift*boxlen, boxlen, pflags[2])^2)
                                    <= ( radius_shift*boxlen )  &&
                            abs(c.peak_z[i] - cz_shift*boxlen) <= ( height_shift*boxlen)))
    elseif inverse == true
        sub_data = _subset_table(dataobject.data,
                           _mask_rows(dataobject.data, (c, i) -> sqrt( _pdiff(c.peak_x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.peak_y[i] - cy_shift*boxlen, boxlen, pflags[2])^2)
                                    > ( radius_shift*boxlen )  ||
                            abs(c.peak_z[i] - cz_shift*boxlen) > ( height_shift*boxlen)))
        ranges = dataobject.ranges
    end

    printtablememory(sub_data, verbose)

    clumpdata = ClumpDataType()
    clumpdata.data = sub_data
    clumpdata.info = dataobject.info
    clumpdata.boxlen = dataobject.boxlen
    clumpdata.ranges = _ranges_within(dataobject.ranges, ranges)
    clumpdata.selected_clumpvars = dataobject.selected_clumpvars
    clumpdata.used_descriptors = dataobject.used_descriptors
    clumpdata.scale = dataobject.scale
    return clumpdata
end



# -----------------------------------------------------------------------------
##### SPHERE #####-------------------------------------------------------------
function subregionsphere(dataobject::ClumpDataType;
                            radius::Real=0.,
                            center::CenterType=[0.,0.,0.],
                            range_unit::Symbol=:standard,
                            inverse::Bool=false,
                            periodic=false,
                            verbose::Bool=true)
    pflags = _periodic_flags(periodic)

    printtime("", verbose)


    # a centre was never given -> the region lands at the box corner: say so once
    _region_corner_hint(:sphere, center; shell=false, verbose=verbose)
    if radius == 0.
        error("[Mera]: subregion(:sphere) needs a nonzero `radius` — got radius = $(radius).")
    end

    boxlen = dataobject.boxlen
    scale = dataobject.scale

    # convert given ranges and print overview on screen
    height = 0.
    ranges, cx_shift, cy_shift, cz_shift, radius_shift = prepranges(dataobject.info, center, radius, height, range_unit, verbose; periodic)

    if inverse == false
        sub_data = _subset_table(dataobject.data,
                           _mask_rows(dataobject.data, (c, i) -> sqrt( _pdiff(c.peak_x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.peak_y[i] - cy_shift*boxlen, boxlen, pflags[2])^2+
                                    _pdiff(c.peak_z[i] - cz_shift*boxlen, boxlen, pflags[3])^2 )
                                    <= ( radius_shift*boxlen )))
    elseif inverse == true
        sub_data = _subset_table(dataobject.data,
                           _mask_rows(dataobject.data, (c, i) -> sqrt( _pdiff(c.peak_x[i] - cx_shift*boxlen, boxlen, pflags[1])^2 +
                                    _pdiff(c.peak_y[i] - cy_shift*boxlen, boxlen, pflags[2])^2+
                                    _pdiff(c.peak_z[i] - cz_shift*boxlen, boxlen, pflags[3])^2 )
                                    > ( radius_shift*boxlen )))
        ranges = dataobject.ranges
    end


    printtablememory(sub_data, verbose)


    clumpdata = ClumpDataType()
    clumpdata.data = sub_data
    clumpdata.info = dataobject.info
    clumpdata.boxlen = dataobject.boxlen
    clumpdata.ranges = _ranges_within(dataobject.ranges, ranges)
    clumpdata.selected_clumpvars = dataobject.selected_clumpvars
    clumpdata.used_descriptors = dataobject.used_descriptors
    clumpdata.scale = dataobject.scale
    return clumpdata
end
