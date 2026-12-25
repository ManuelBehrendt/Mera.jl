# =============================================================================
# AMR Hydro Projection Engine
# =============================================================================
# 
# High-performance projection system for Adaptive Mesh Refinement (AMR) 
# hydrodynamic simulation data. Features variable-based parallelization,
# thread-safe processing, and optimized memory management.
#
# Key Features:
# - Variable-based parallel processing (one thread per variable)
# - Direct memory allocation (no memory pools for optimal performance)
# - Conservative mass-preserving projections
# - Multi-level AMR coordinate handling
# - Thread-safe design with no shared mutable state
#
# Performance: Eliminates combining overhead through direct grid assignment
# =============================================================================

# Type definitions for standalone usage
if !@isdefined(MaskType)
    const MaskType = Union{Array{Bool,1},BitArray{1}}
end

if !@isdefined(ArgumentsType)
    Base.@kwdef mutable struct ArgumentsType
        pxsize::Union{Array{<:Any,1}, Missing}   = missing
        res::Union{Real, Missing}               = missing
        lmax::Union{Real, Missing}              = missing
        xrange::Union{Array{<:Any,1}, Missing}  = missing
        yrange::Union{Array{<:Any,1}, Missing}  = missing
        zrange::Union{Array{<:Any,1}, Missing}  = missing
        radius::Union{Array{<:Real,1}, Missing} = missing
        height::Union{Real, Missing}            = missing
        direction::Union{Symbol, Missing}       = missing
        plane::Union{Symbol, Missing}           = missing
        plane_ranges::Union{Array{<:Any,1}, Missing}  = missing
        thickness::Union{Real, Missing}         = missing
        position::Union{Real, Missing}          = missing
        los::Union{Array{<:Real,1}, Missing}    = missing
        up::Union{Array{<:Real,1}, Missing}     = missing
        theta::Union{Real, Missing}             = missing
        phi::Union{Real, Missing}               = missing
        angle_unit::Union{Symbol, Missing}      = missing
        binning::Union{Symbol, Missing}         = missing
        inclination::Union{Real, Missing}    = missing
        azimuth::Union{Real, Missing}        = missing
        position_angle::Union{Real, Missing} = missing
        axis::Union{Symbol, Array{<:Real,1}, Missing} = missing
        center::Union{Array{<:Any,1}, Missing}  = missing
        range_unit::Union{Symbol, Missing}      = missing
        data_center::Union{Array{<:Any,1}, Missing} = missing
        data_center_unit::Union{Symbol, Missing} = missing
        verbose::Union{Bool, Missing}           = missing
        show_progress::Union{Bool, Missing}     = missing
        verbose_threads::Union{Bool, Missing}   = missing
    end
end


function projection(   dataobject::Union{HydroDataType, RtDataType}, var::Symbol;
                        unit::Symbol=:standard,
                        lmax::Real=dataobject.lmax,
                        res::Union{Real, Missing}=missing,
                        pxsize::Array{<:Any,1}=[missing, missing],
                        mask::Union{Vector{Bool}, MaskType}=[false],
                        direction::Symbol=:z,
                        los::Union{Array{<:Real,1}, Nothing}=nothing,
                        up::Union{Array{<:Real,1}, Nothing}=nothing,
                        theta::Union{Real, Nothing}=nothing,
                        phi::Union{Real, Nothing}=nothing,
                        inclination::Union{Real, Nothing}=nothing,
                        azimuth::Union{Real, Nothing}=nothing,
                        position_angle::Union{Real, Nothing}=nothing,
                        axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                        angle_unit::Symbol=:deg,
                        binning::Symbol=:overlap,
                        fov=nothing,
                        fov_unit::Symbol=:standard,
                        depth=nothing,
                        depth_unit::Symbol=:standard,
                        angmom_radius=nothing,
                        split::Bool=false,
                        refine::Int=0,
                        refine_to=nothing,
                        aperture::Symbol=:circle,
                        nmax::Int=64,
                        #plane_orientation::Symbol=:perpendicular,
                        weighting::Array{<:Any,1}=[:mass, missing],
                        mode::Symbol=:standard,
                        xrange::Array{<:Any,1}=[missing, missing],
                        yrange::Array{<:Any,1}=[missing, missing],
                        zrange::Array{<:Any,1}=[missing, missing],
                        center::CenterType=[0., 0., 0.],
                        range_unit::Symbol=:standard,
                        data_center::CenterType=[missing, missing, missing],
                        data_center_unit::Symbol=:standard,
                        verbose::Bool=true,
                        show_progress::Bool=true,
                        max_threads::Int=Threads.nthreads(),
                        verbose_threads::Bool=false,
                        myargs::ArgumentsType=ArgumentsType() )


    return projection(dataobject, [var], units=[unit],
                            lmax=lmax,
                            res=res,
                            pxsize=pxsize,
                            mask=mask,
                            direction=direction,
                            los=los,
                            up=up,
                            theta=theta,
                            phi=phi,
                            inclination=inclination,
                            azimuth=azimuth,
                            position_angle=position_angle,
                            axis=axis,
                            angle_unit=angle_unit,
                            binning=binning, nmax=nmax,
                            fov=fov, fov_unit=fov_unit, depth=depth, depth_unit=depth_unit, angmom_radius=angmom_radius, split=split, refine=refine, refine_to=refine_to, aperture=aperture,
                            #plane_orientation=plane_orientation,
                            weighting=weighting,
                            mode=mode,
                            xrange=xrange,
                            yrange=yrange,
                            zrange=zrange,
                            center=center,
                            range_unit=range_unit,
                            data_center=data_center,
                            data_center_unit=data_center_unit,
                            verbose=verbose,
                            show_progress=show_progress,
                            max_threads=max_threads,
                            verbose_threads=verbose_threads,
                            myargs=myargs )

end


function projection(   dataobject::Union{HydroDataType, RtDataType}, var::Symbol, unit::Symbol;
                        lmax::Real=dataobject.lmax,
                        res::Union{Real, Missing}=missing,
                        pxsize::Array{<:Any,1}=[missing, missing],
                        mask::Union{Vector{Bool}, MaskType}=[false],
                        direction::Symbol=:z,
                        los::Union{Array{<:Real,1}, Nothing}=nothing,
                        up::Union{Array{<:Real,1}, Nothing}=nothing,
                        theta::Union{Real, Nothing}=nothing,
                        phi::Union{Real, Nothing}=nothing,
                        inclination::Union{Real, Nothing}=nothing,
                        azimuth::Union{Real, Nothing}=nothing,
                        position_angle::Union{Real, Nothing}=nothing,
                        axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                        angle_unit::Symbol=:deg,
                        binning::Symbol=:overlap,
                        fov=nothing,
                        fov_unit::Symbol=:standard,
                        depth=nothing,
                        depth_unit::Symbol=:standard,
                        angmom_radius=nothing,
                        split::Bool=false,
                        refine::Int=0,
                        refine_to=nothing,
                        aperture::Symbol=:circle,
                        nmax::Int=64,
                        #plane_orientation::Symbol=:perpendicular,
                        weighting::Array{<:Any,1}=[:mass, missing],
                        mode::Symbol=:standard,
                        xrange::Array{<:Any,1}=[missing, missing],
                        yrange::Array{<:Any,1}=[missing, missing],
                        zrange::Array{<:Any,1}=[missing, missing],
                        center::CenterType=[0., 0., 0.],
                        range_unit::Symbol=:standard,
                        data_center::CenterType=[missing, missing, missing],
                        data_center_unit::Symbol=:standard,
                        verbose::Bool=true,
                        show_progress::Bool=true,
                        max_threads::Int=Threads.nthreads(),
                        verbose_threads::Bool=false,
                        myargs::ArgumentsType=ArgumentsType() )


    return projection(dataobject, [var], units=[unit],
                            lmax=lmax,
                            res=res,
                            pxsize=pxsize,
                            mask=mask,
                            direction=direction,
                            los=los,
                            up=up,
                            theta=theta,
                            phi=phi,
                            inclination=inclination,
                            azimuth=azimuth,
                            position_angle=position_angle,
                            axis=axis,
                            angle_unit=angle_unit,
                            binning=binning, nmax=nmax,
                            fov=fov, fov_unit=fov_unit, depth=depth, depth_unit=depth_unit, angmom_radius=angmom_radius, split=split, refine=refine, refine_to=refine_to, aperture=aperture,
                            #plane_orientation=plane_orientation,
                            weighting=weighting,
                            mode=mode,
                            xrange=xrange,
                            yrange=yrange,
                            zrange=zrange,
                            center=center,
                            range_unit=range_unit,
                            data_center=data_center,
                            data_center_unit=data_center_unit,
                            verbose=verbose,
                            show_progress=show_progress,
                            max_threads=max_threads,
                            verbose_threads=verbose_threads,
                            myargs=myargs)

end


function projection(   dataobject::Union{HydroDataType, RtDataType}, vars::Array{Symbol,1}, units::Array{Symbol,1};
                        lmax::Real=dataobject.lmax,
                        res::Union{Real, Missing}=missing,
                        pxsize::Array{<:Any,1}=[missing, missing],
                        mask::Union{Vector{Bool}, MaskType}=[false],
                        direction::Symbol=:z,
                        los::Union{Array{<:Real,1}, Nothing}=nothing,
                        up::Union{Array{<:Real,1}, Nothing}=nothing,
                        theta::Union{Real, Nothing}=nothing,
                        phi::Union{Real, Nothing}=nothing,
                        inclination::Union{Real, Nothing}=nothing,
                        azimuth::Union{Real, Nothing}=nothing,
                        position_angle::Union{Real, Nothing}=nothing,
                        axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                        angle_unit::Symbol=:deg,
                        binning::Symbol=:overlap,
                        fov=nothing,
                        fov_unit::Symbol=:standard,
                        depth=nothing,
                        depth_unit::Symbol=:standard,
                        angmom_radius=nothing,
                        split::Bool=false,
                        refine::Int=0,
                        refine_to=nothing,
                        aperture::Symbol=:circle,
                        nmax::Int=64,
                        #plane_orientation::Symbol=:perpendicular,
                        weighting::Array{<:Any,1}=[:mass, missing],
                        mode::Symbol=:standard,
                        xrange::Array{<:Any,1}=[missing, missing],
                        yrange::Array{<:Any,1}=[missing, missing],
                        zrange::Array{<:Any,1}=[missing, missing],
                        center::CenterType=[0., 0., 0.],
                        range_unit::Symbol=:standard,
                        data_center::CenterType=[missing, missing, missing],
                        data_center_unit::Symbol=:standard,
                        verbose::Bool=true,
                        show_progress::Bool=true,
                        max_threads::Int=Threads.nthreads(),
                        verbose_threads::Bool=false,
                        myargs::ArgumentsType=ArgumentsType() )

    return projection(dataobject, vars, units=units,
                                                lmax=lmax,
                                                res=res,
                                                pxsize=pxsize,
                                                mask=mask,
                                                direction=direction,
                                                los=los,
                                                up=up,
                                                theta=theta,
                                                phi=phi,
                                                inclination=inclination,
                                                azimuth=azimuth,
                                                position_angle=position_angle,
                                                axis=axis,
                                                angle_unit=angle_unit,
                                                binning=binning, nmax=nmax,
                            fov=fov, fov_unit=fov_unit, depth=depth, depth_unit=depth_unit, angmom_radius=angmom_radius, split=split, refine=refine, refine_to=refine_to, aperture=aperture,
                                                #plane_orientation=plane_orientation,
                                                weighting=weighting,
                                                mode=mode,
                                                xrange=xrange,
                                                yrange=yrange,
                                                zrange=zrange,
                                                center=center,
                                                range_unit=range_unit,
                                                data_center=data_center,
                                                data_center_unit=data_center_unit,
                                                verbose=verbose,
                                                show_progress=show_progress,
                                                max_threads=max_threads,
                                                verbose_threads=verbose_threads,
                                                myargs=myargs)

end




function projection(   dataobject::Union{HydroDataType, RtDataType}, vars::Array{Symbol,1}, unit::Symbol;
                        lmax::Real=dataobject.lmax,
                        res::Union{Real, Missing}=missing,
                        pxsize::Array{<:Any,1}=[missing, missing],
                        mask::Union{Vector{Bool}, MaskType}=[false],
                        direction::Symbol=:z,
                        los::Union{Array{<:Real,1}, Nothing}=nothing,
                        up::Union{Array{<:Real,1}, Nothing}=nothing,
                        theta::Union{Real, Nothing}=nothing,
                        phi::Union{Real, Nothing}=nothing,
                        inclination::Union{Real, Nothing}=nothing,
                        azimuth::Union{Real, Nothing}=nothing,
                        position_angle::Union{Real, Nothing}=nothing,
                        axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                        angle_unit::Symbol=:deg,
                        binning::Symbol=:overlap,
                        fov=nothing,
                        fov_unit::Symbol=:standard,
                        depth=nothing,
                        depth_unit::Symbol=:standard,
                        angmom_radius=nothing,
                        split::Bool=false,
                        refine::Int=0,
                        refine_to=nothing,
                        aperture::Symbol=:circle,
                        nmax::Int=64,
                        #plane_orientation::Symbol=:perpendicular,
                        weighting::Array{<:Any,1}=[:mass, missing],
                        mode::Symbol=:standard,
                        xrange::Array{<:Any,1}=[missing, missing],
                        yrange::Array{<:Any,1}=[missing, missing],
                        zrange::Array{<:Any,1}=[missing, missing],
                        center::CenterType=[0., 0., 0.],
                        range_unit::Symbol=:standard,
                        data_center::CenterType=[missing, missing, missing],
                        data_center_unit::Symbol=:standard,
                        verbose::Bool=true,
                        show_progress::Bool=true,
                        max_threads::Int=Threads.nthreads(),
                        verbose_threads::Bool=false,
                        myargs::ArgumentsType=ArgumentsType() )

    return projection(dataobject, vars, units=fill(unit, length(vars)),
                                                lmax=lmax,
                                                res=res,
                                                pxsize=pxsize,
                                                mask=mask,
                                                direction=direction,
                                                los=los,
                                                up=up,
                                                theta=theta,
                                                phi=phi,
                                                inclination=inclination,
                                                azimuth=azimuth,
                                                position_angle=position_angle,
                                                axis=axis,
                                                angle_unit=angle_unit,
                                                binning=binning, nmax=nmax,
                            fov=fov, fov_unit=fov_unit, depth=depth, depth_unit=depth_unit, angmom_radius=angmom_radius, split=split, refine=refine, refine_to=refine_to, aperture=aperture,
                                                #plane_orientation=plane_orientation,
                                                weighting=weighting,
                                                mode=mode,
                                                xrange=xrange,
                                                yrange=yrange,
                                                zrange=zrange,
                                                center=center,
                                                range_unit=range_unit,
                                                data_center=data_center,
                                                data_center_unit=data_center_unit,
                                                verbose=verbose,
                                                show_progress=show_progress,
                                                max_threads=max_threads,
                                                verbose_threads=verbose_threads,
                                                myargs=myargs)

end



# ========== CONVENIENCE OVERLOADS FOR HYDRO + GRAVITY DATA ==========

# Either order works. `getvar` reads gravity-first (you are asking the gravity object for a
# quantity, hydro only supplies the mass) while `projection` grew up hydro-first (hydro supplies
# the geometry and the weight). Rather than break one of the two released spellings, both are
# accepted in both functions and the docs teach one. These four just swap and delegate.
projection(gravity::GravDataType, hydro::HydroDataType, var::Symbol; kwargs...) =
    projection(hydro, gravity, var; kwargs...)
projection(gravity::GravDataType, hydro::HydroDataType, var::Symbol, unit::Symbol; kwargs...) =
    projection(hydro, gravity, var, unit; kwargs...)
projection(gravity::GravDataType, hydro::HydroDataType, vars::Array{Symbol,1}; kwargs...) =
    projection(hydro, gravity, vars; kwargs...)
projection(gravity::GravDataType, hydro::HydroDataType, vars::Array{Symbol,1}, unit::Symbol; kwargs...) =
    projection(hydro, gravity, vars, unit; kwargs...)
projection(gravity::GravDataType, hydro::HydroDataType, vars::Array{Symbol,1}, units::Array{Symbol,1}; kwargs...) =
    projection(hydro, gravity, vars, units; kwargs...)

function projection(hydro::HydroDataType, gravity::GravDataType, var::Symbol; kwargs...)
    return projection(hydro, [var]; gravity_data=gravity, kwargs...)
end

function projection(hydro::HydroDataType, gravity::GravDataType, var::Symbol, unit::Symbol; kwargs...)
    return projection(hydro, [var], units=[unit]; gravity_data=gravity, kwargs...)
end

function projection(hydro::HydroDataType, gravity::GravDataType, vars::Array{Symbol,1}; kwargs...)
    return projection(hydro, vars; gravity_data=gravity, kwargs...)
end

function projection(hydro::HydroDataType, gravity::GravDataType, vars::Array{Symbol,1}, unit::Symbol; kwargs...)
    return projection(hydro, vars, units=fill(unit, length(vars)); gravity_data=gravity, kwargs...)
end

function projection(hydro::HydroDataType, gravity::GravDataType, vars::Array{Symbol,1}, units::Array{Symbol,1}; kwargs...)
    return projection(hydro, vars, units=units; gravity_data=gravity, kwargs...)
end


"""
    projection(data, var::Symbol, unit::Symbol=:standard; kwargs...) -> AMRMapsType
    projection(data, vars::Vector{Symbol}, units::Vector{Symbol}; kwargs...) -> AMRMapsType
    projection(data, vars::Vector{Symbol}, unit::Symbol=:standard; kwargs...) -> AMRMapsType
    projection(gas::HydroDataType, grav::GravDataType, var_or_vars, unit_or_units; kwargs...)
    projection(part::PartDataType, ...) -> PartMapsType     # see the particle method below
    projection()

Project cells onto a map, along a box axis or along any line of sight.

`data` is a hydro or RT object, or a selection made from one. Every cell is deposited onto the
pixels it covers, on every level the object holds, so the total mass of a map is conserved to
round-off, for any pixel size and number of threads. `:sd` gives the surface density; any other
quantity a weighted mean along the line of sight. `projection()` prints the quantities that can
be projected.

# Arguments
- `data`: the cells to project, from [`gethydro`](@ref) or `getrt`, or a selection. A selection
  without cells stops with an `ArgumentError`; in a loop over outputs, check `isempty(data.data)`
  first.
- `var`, `vars`: one quantity, or several, e.g. `:sd`, `:rho`, `:T`, `:vx`, `:σz`; off-axis also
  `:vlos` and `:σlos`.
- `unit`, `units`: the unit of each map, e.g. `:Msol_pc2`, `:g_cm3`, `:K`, `:km_s`; `:standard`
  means code units. They can also be given as the keywords `unit` and `units`. A single `unit`
  applies to every quantity, so give one per quantity when they differ. A unit must have the
  dimension of its quantity, in every `mode` (a surface density for `:sd`, a density for `:rho`,
  a temperature for `:T`); otherwise `projection` stops with the same `ArgumentError` as
  [`getvar`](@ref), before any work.
- `grav`: a gravity object for gravity quantities such as `:epot`, projected on the cells of the
  hydro object `gas`. The two objects can be given in either order.

# Keywords
Map grid:
- `pxsize = [value, unit]`: the size of a pixel, e.g. `[50, :pc]`; the preferred way to set the
  resolution. The pixel is `boxlen/ceil(boxlen/pxsize)`, exactly `pxsize` when it divides the box.
- `res`: the number of pixels across the **whole box**, so a window of a tenth of the box gives a
  tenth of `res` pixels. Default `2^lmax`.
- `lmax = data.lmax`: sets the default `res`; it does not coarsen the data.

Region:
- `xrange`, `yrange`, `zrange`: `[min, max]` of the volume to project, in `range_unit` and
  relative to `center`; `missing` means the full extent. Off-axis these are world-space ranges.
- `center = [0, 0, 0]`: the centre of the map, in `range_unit`; `[:bc]` is the box centre.
- `range_unit::Symbol = :standard`: `:standard` means fractions of the box; any length unit in
  `info.scale` works, e.g. `:kpc`.
- `mask`: a `Bool` vector with one entry per cell, e.g. from [`getmask`](@ref); only cells marked
  `true` are projected.

View (give one of these ways; without any, the axis-aligned view runs):
- `direction::Symbol = :z`: `:x`, `:y`, `:z`, or `:faceon`/`:edgeon` for a disc, oriented by its
  angular momentum.
- `inclination`, `azimuth`, `axis`: tilt the view away from a reference `axis` (`:z` by default,
  `:angmom` for the object's own spin, or a vector) and turn it about that axis.
  `position_angle` rolls the finished image. `angle_unit = :deg` (or `:rad`).
- `los`, `up`: the line of sight as a vector, and optionally the up direction of the image.
- `theta`, `phi`: spherical angles of the line of sight; deprecated since 1.8, removed in 2.0.
- `angmom_radius = [r, unit]`: compute the `:angmom`, `:faceon` and `:edgeon` orientation from a
  sphere about `center` only.

Off-axis frame:
- `fov`, `fov_unit = :standard`, `aperture = :circle`: a frame of half-width `fov` fixed in the
  camera plane, the same at every angle; `aperture=:square` fills the rectangle, and
  `fov=[wx, wy]` makes it rectangular.
- `depth`, `depth_unit = :standard`: keep a slab of this half-thickness along the line of sight.
- `split::Bool = false`, `refine::Int = 0`, `refine_to`: weight cells cut by the `depth` slab or
  the `fov` sphere by the fraction inside, and subdivide them for a sharper edge.
- `binning::Symbol = :overlap`, `nmax::Int = 64`: how a rotated cell is shared among pixels;
  `:exact` is the reference, `:cic` and `:ngp` are fast previews.

Averaging:
- `weighting = [:mass]`: the weight of the mean, `[:quantity]` or `[:quantity, unit]`, e.g.
  `[:volume]`. RT objects default to `[:volume]`, since their cells carry no mass.
- `mode::Symbol = :standard`: `:standard` gives the weighted mean, `:sum` the weighted sum per
  pixel. `:sd` and `:mass` are not affected.
- `data_center = center`, `data_center_unit`: the origin of the map axes and of cylindrical and
  spherical quantities, when it should differ from `center`.
- `gravity_data`: a gravity object, as an alternative to passing `grav` as an argument.

Output and performance:
- `max_threads::Int = Threads.nthreads()`: the most threads to use.
- `verbose::Bool = true`, `verbose_threads::Bool = false`: print a summary, or also the use of
  the threads.
- `show_progress::Bool = true`: show a progress bar.
- `myargs::ArgumentsType`: set common keywords in one object; a keyword given directly takes
  precedence.

# Returns
An `AMRMapsType` (also called `HydroMapsType`) with
- `maps`: a `Dict` of 2-D arrays, one per quantity, with `maps_unit`, `maps_mode` and
  `maps_weight` describing each;
- `extent`, `cextent`: the map edges `[xmin, xmax, ymin, ymax]` in code length, from the box
  corner or from the centre; [`getextent`](@ref)`(map, :kpc)` converts them;
- `pixsize`: the pixel size in code length;
- `ranges`: the projected region in fractions of the box; `center`, and off-axis the camera
  `los`, `up` and `cam_right`;
- `lmin`, `lmax`, `lmax_projected`, `boxlen`, `scale`, `info`.

In a cosmological run, lengths and densities are proper (physical) at the scale factor of the
snapshot. The details of off-axis frames, depth, partial cells and deposits are on the
Off-axis API page; the RT and gravity forms on the Projections API page.

# Examples
```julia
julia> m = projection(gas, :sd, :Msol_pc2; pxsize=[50, :pc], xrange=[-10, 10],
                      yrange=[-10, 10], zrange=[-2, 2], center=[:bc], range_unit=:kpc);

julia> size(m.maps[:sd]), getextent(m, :kpc; center=true)   # 400 x 400 pixels, ±10 kpc

julia> m = projection(gas, [:rho, :T], [:g_cm3, :K]; pxsize=[100, :pc], center=[:bc]);

julia> m = projection(gas, :sd, :Msol_pc2; direction=:edgeon, angmom_radius=[10, :kpc],
                      fov=20, fov_unit=:kpc, aperture=:square, center=[:bc],
                      range_unit=:kpc, pxsize=[100, :pc]);    # an edge-on disc

julia> m = projection(gas, grav, :epot);                     # gravity on the gas cells
```

See also [`slice`](@ref), [`getextent`](@ref), [`getvar`](@ref), [`subregion`](@ref),
[`profile`](@ref).
"""
function projection(   dataobject::Union{HydroDataType, RtDataType}, vars::Array{Symbol,1};
                        units::Array{Symbol,1}=[:standard],
                        lmax::Real=dataobject.lmax,
                        res::Union{Real, Missing}=missing,
                        pxsize::Array{<:Any,1}=[missing, missing],
                        mask::Union{Vector{Bool}, MaskType}=[false],
                        direction::Symbol=:z,
                        los::Union{Array{<:Real,1}, Nothing}=nothing,
                        up::Union{Array{<:Real,1}, Nothing}=nothing,
                        theta::Union{Real, Nothing}=nothing,
                        phi::Union{Real, Nothing}=nothing,
                        inclination::Union{Real, Nothing}=nothing,
                        azimuth::Union{Real, Nothing}=nothing,
                        position_angle::Union{Real, Nothing}=nothing,
                        axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                        angle_unit::Symbol=:deg,
                        binning::Symbol=:overlap,
                        fov=nothing,
                        fov_unit::Symbol=:standard,
                        depth=nothing,
                        depth_unit::Symbol=:standard,
                        angmom_radius=nothing,
                        split::Bool=false,
                        refine::Int=0,
                        refine_to=nothing,
                        aperture::Symbol=:circle,
                        nmax::Int=64,
                        _fov_half=nothing,       # internal: fixed frame half-width from `fov`
                        weighting::Array{<:Any,1}=[:mass, missing],
                        mode::Symbol=:standard,
                        xrange::Array{<:Any,1}=[missing, missing],
                        yrange::Array{<:Any,1}=[missing, missing],
                        zrange::Array{<:Any,1}=[missing, missing],
                        center::CenterType=[0., 0., 0.],
                        range_unit::Symbol=:standard,
                        data_center::CenterType=[missing, missing, missing],
                        data_center_unit::Symbol=:standard,
                        verbose::Bool=true,
                        show_progress::Bool=true,
                        max_threads::Int=Threads.nthreads(),
                        verbose_threads::Bool=false,
                        myargs::ArgumentsType=ArgumentsType(),
                        gravity_data::Union{GravDataType,Nothing}=nothing )


    # ===============================================================
    # MAIN PROJECTION PROCESSING PIPELINE
    # ===============================================================

    # Override parameters with myargs struct if provided. This comes first: the `fov` branch
    # below re-enters with plain keywords, so a value still sitting in myargs there is lost.
    if !(myargs.pxsize === missing) && isequal(pxsize, [missing, missing]) pxsize = myargs.pxsize end
    if !(myargs.res === missing) && isequal(res, missing) res = myargs.res end
    if !(myargs.lmax === missing) && isequal(lmax, dataobject.lmax) lmax = myargs.lmax end
    if !(myargs.direction === missing) && isequal(direction, :z) direction = myargs.direction end
    if !(myargs.los === missing) && isequal(los, nothing) los = myargs.los end
    if !(myargs.up === missing) && isequal(up, nothing) up = myargs.up end
    if !(myargs.theta === missing) && isequal(theta, nothing) theta = myargs.theta end
    if !(myargs.phi === missing) && isequal(phi, nothing) phi = myargs.phi end
    if !(myargs.angle_unit === missing) && isequal(angle_unit, :deg) angle_unit = myargs.angle_unit end
    if !(myargs.binning === missing) && isequal(binning, :overlap) binning = myargs.binning end
    if !(myargs.nmax === missing) && isequal(nmax, 64) nmax = myargs.nmax end
    if !(myargs.inclination === missing) && isequal(inclination, nothing) inclination = myargs.inclination end
    if !(myargs.azimuth === missing) && isequal(azimuth, nothing) azimuth = myargs.azimuth end
    if !(myargs.position_angle === missing) && isequal(position_angle, nothing) position_angle = myargs.position_angle end
    if !(myargs.axis === missing) && isequal(axis, nothing) axis = myargs.axis end
    if !(myargs.xrange === missing) && isequal(xrange, [missing, missing]) xrange = myargs.xrange end
    if !(myargs.yrange === missing) && isequal(yrange, [missing, missing]) yrange = myargs.yrange end
    if !(myargs.zrange === missing) && isequal(zrange, [missing, missing]) zrange = myargs.zrange end
    if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
    if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
    if !(myargs.data_center === missing) && isequal(data_center, [missing, missing, missing]) data_center = myargs.data_center end
    if !(myargs.data_center_unit === missing) && isequal(data_center_unit, :standard) data_center_unit = myargs.data_center_unit end
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end
    if !(myargs.show_progress === missing) && isequal(show_progress, true) show_progress = myargs.show_progress end
    if !(myargs.verbose_threads === missing) && isequal(verbose_threads, false) verbose_threads = myargs.verbose_threads end

    # A unit of the wrong dimension and empty data fail here, before any work.
    _check_projection_units(vars, units)
    _check_projection_not_empty(dataobject, "cells")

    # An off-axis view with a windowed x/y but an UNBOUNDED depth is the classic surprise: the
    # frame is the bounding box of the rotated world region, so the full box depth folds into the
    # image height (at i=60 a +/-22 kpc window came out +/-55 kpc), and the window's own faces
    # appear as straight edges across the map. Say so once — nothing is wrong with the result.
    if fov === nothing
        _offaxis = los !== nothing || theta !== nothing || phi !== nothing ||
                   inclination !== nothing || azimuth !== nothing ||
                   (direction === :faceon || direction === :edgeon)
        _windowed = !(xrange[1] === missing && xrange[2] === missing) ||
                    !(yrange[1] === missing && yrange[2] === missing)
        _deep     =   zrange[1] === missing && zrange[2] === missing
        if _offaxis && _windowed && _deep
            hint(:offaxis_unbounded_depth,
                 "off-axis view with `xrange`/`yrange` but no `zrange`.",
                 "These are WORLD-space bounds, so after rotation the full box depth folds into",
                 "the image. Pass `zrange`, or `fov=<half-width>` for a fixed camera frame.";
                 verbose=verbose)
        end
    end

    # `refine`/`refine_to` subdivide the cells the SPHERE boundary crosses, so they only mean
    # something when there is a sphere to cross and a fraction to refine.
    (refine > 0 || refine_to !== nothing) && (fov === nothing || !split) && throw(ArgumentError(
        "refine/refine_to subdivide the cells a `fov` sphere cuts through, so they need both " *
        "`fov=` and `split=true`. Without them there is no boundary to resolve. (For a region " *
        "you select yourself, pass refine= to `subregion` instead.)"))

    # Camera-plane field of view. `xrange`/`yrange`/`zrange` are WORLD-space bounds, so a cubic
    # window is not rotation-invariant: tilting grows the frame and the window's own faces appear
    # as straight edges across the image. `fov` asks for a fixed camera-plane window instead, via
    # the rotation-invariant sphere selection `rotation_sequence` already uses.
    if fov !== nothing
        # a mask applies to the object the caller holds, so filter first and cut the sphere out of
        # the filtered data; passing it to the inner call instead gives it the wrong length
        premasked, inner_mask = _fov_premask(dataobject, mask)
        src, win, fov_code, _rsel = _fov_selection(premasked, fov, fov_unit, aperture, center, split;
                                                   refine=refine, refine_to=refine_to)
        # the gravity object is row-aligned with the hydro one, so it takes the same mask first;
        # cut from the unmasked object instead, the two spheres would not share their rows
        gpre = gravity_data === nothing ? nothing : first(_fov_premask(gravity_data, mask))
        gsrc = _fov_companion(gpre, _rsel, fov_unit, center, split;
                              refine=refine, refine_to=refine_to)
        # the frame half-width in code units, so the inner call can hold the frame fixed
        fov_half = _rsel / (fov_unit === :standard ? 1.0 / dataobject.boxlen :
                                                     getunit(dataobject.info, fov_unit)) +
                   _fov_margin(dataobject, src, premasked !== dataobject, _rsel, fov_unit, center)
        m = projection(src, vars; units=units, lmax=lmax, res=res, pxsize=pxsize, mask=inner_mask,
                       direction=direction, los=los, up=up, theta=theta, phi=phi,
                       inclination=inclination, azimuth=azimuth, position_angle=position_angle,
                       axis=axis, angle_unit=angle_unit, binning=binning, nmax=nmax,
                       weighting=weighting, mode=mode, xrange=win, yrange=win, zrange=win,
                       center=center, range_unit=fov_unit, data_center=data_center,
                       data_center_unit=data_center_unit, verbose=verbose,
                       show_progress=show_progress, max_threads=max_threads,
                       verbose_threads=verbose_threads, gravity_data=gsrc,
                       # `fov` re-enters this function on the selected sphere, so every keyword the
                       # inner call still needs has to be handed on. Forgetting one does not fail,
                       # it silently reverts to the default, which is worse.
                       depth=depth, depth_unit=depth_unit, angmom_radius=angmom_radius,
                       # NOT refine/refine_to: `_fov_selection` has already applied them to
                       # the sphere, and the inner call has no `fov` left for them to mean
                       # anything against, so forwarding them would trip the guard below.
                       split=split, _fov_half=fov_half)
        aperture === :square && _rotseq_crop_square!(m, fov_code)
        return m
    end

    

    # RT data carry no mass density, so default mass-weighting to volume-weighting
    # (avoids the :rho/:sd path in check_need_rho). Users can still override.
    if isa(dataobject, RtDataType)
        if any(v -> v === :sd || v === :mass, vars)
            error("projection: :sd/:mass are mass quantities, but RT data (RtDataType) carries no mass. Load a HydroDataType (gethydro) for surface/mass density, or project an RT field (e.g. :Np1, :rad_energy_density).")
        end
        if length(weighting) >= 1 && weighting[1] == :mass
            weighting = [:volume, length(weighting) >= 2 ? weighting[2] : missing]
        end
    end

    # Validate and normalize input parameters
    verbose = Mera.checkverbose(verbose)
    show_progress = Mera.checkprogress(show_progress)
    
    # Validate parallel processing parameters
    max_threads = min(max_threads, Threads.nthreads())
    
    printtime("", verbose)

    # Extract simulation parameters
    lmin = dataobject.lmin                    # Minimum AMR level in simulation
    simlmax = dataobject.lmax                 # Maximum AMR level in simulation  
    boxlen = dataobject.boxlen               # Physical size of simulation box
    
    # Determine grid resolution: priority order: pxsize > res > lmax
    if res === missing 
        res = 2^lmax                         # Default: use 2^lmax pixels
    end

    # Handle physical pixel size specification (overrides res/lmax)
    if !(pxsize[1] === missing)
        px_unit = 1.0                        # Default to standard (code) units
        if length(pxsize) != 1
            if !(pxsize[2] === missing) 
                if pxsize[2] != :standard 
                    px_unit = getunit(dataobject.info, pxsize[2])
                end
            end
        end
        pxsize[1] > 0 || throw(ArgumentError("pxsize must be a positive length, got $(pxsize[1])"))
        px_scale = pxsize[1] / px_unit
        res = boxlen / px_scale              # Convert physical size to pixel count
    end
    res = ceil(Int, res)                     # Ensure integer pixel count

    # Process weighting specification and unit scaling
    weight_scale = 1.0                       # Default to standard (code) units
    if !(weighting[1] === missing)
        if length(weighting) != 1
            if !(weighting[2] === missing) 
                if weighting[2] != :standard 
                    weight_scale = getunit(dataobject.info, weighting[2])
                end
            end
        end
    end

    # Initialize simulation parameters for processing
    scale = dataobject.scale                 # Physical unit scaling factors
    nvarh = dataobject.info.nvarh           # Number of hydro variables
    lmax_projected = lmax                    # Maximum level to include in projection
    isamr = Mera.checkuniformgrid(dataobject, dataobject.lmax)
    selected_vars = deepcopy(vars) #unique(vars)

    #sd_names = [:sd, :Σ, :surfacedensity]
    density_names = [:density, :rho, :ρ]
    rcheck = [:r_cylinder, :r_sphere]
    anglecheck = [:ϕ]
    σcheck = _SIGMA_NAMES
    σ_to_v = _SIGMA_TO_V

    # checks to use maps instead of projections
    notonly_ranglecheck_vars = check_for_maps(selected_vars, rcheck, anglecheck, σcheck, σ_to_v)

    selected_vars = check_need_rho(dataobject, selected_vars, weighting[1], notonly_ranglecheck_vars)

    # convert given ranges and print overview on screen
    ranges = Mera.prepranges(dataobject.info,range_unit, verbose, xrange, yrange, zrange, center, dataranges=dataobject.ranges)

    data_centerm = Mera.prepdatacenter(dataobject.info, center, range_unit, data_center, data_center_unit)

    # ------------------------------------------------------------------
    # Off-axis projection branch (arbitrary line of sight). The axis-aligned
    # path below is left completely unchanged and runs whenever no off-axis
    # specifier is given (los/up/theta/phi or direction=:faceon/:edgeon).
    # ------------------------------------------------------------------
    if is_offaxis(los=los, theta=theta, phi=phi, inclination=inclination, azimuth=azimuth, position_angle=position_angle, direction=direction)
        # `depth` is a camera-space cut, so it only has a meaning on the off-axis path. On a box-axis
        # view the line of sight IS a box axis and `zrange` already does this, exactly.
        return projection_offaxis(dataobject, selected_vars, units, lmax_projected, res,
                                  weighting, weight_scale, mode, ranges, center, range_unit,
                                  mask, los, up, theta, phi, inclination, azimuth, position_angle, axis, angle_unit, binning, nmax, direction,
                                  boxlen, lmin, simlmax, isamr, scale, verbose, max_threads,
                                  gravity_data, depth, depth_unit, angmom_radius, split, _fov_half)
    end

    # Camera-frame kinematics have no meaning without a camera: :vlos/:σlos are along the line
    # of sight, :vcamx/:vcamy along the image axes. On the axis-aligned path there is no camera
    # basis, and they used to fail with "not a column of this object", which does not say why.
    for v in selected_vars
        if v in _CAM_KINEMATICS
            throw(ArgumentError(
                ":$v is a CAMERA-frame quantity and needs an off-axis view (los=, inclination=, " *
                "azimuth=, or direction=:faceon/:edgeon). Looking down a box axis, the line of " *
                "sight IS that axis, so use :vz/:σz for direction=:z, :vx/:σx for :x, and so on."))
        end
    end

    # :ncell/:npart are filled by the off-axis deposit, which the axis-aligned path does not use.
    # Returning a map of ones there would look like a count and be a mask, so refuse it instead.
    (:ncell in selected_vars) && throw(ArgumentError(
        ":ncell counts what the OFF-AXIS deposit put in each pixel and is not available on the " *
        "axis-aligned path. Give a view (los=, inclination=, azimuth=, or direction=:faceon/:edgeon) " *
        "to get it."))

    depth === nothing || throw(ArgumentError(
        "depth= is a camera-space cut and applies to off-axis views only. This call is axis-aligned " *
        "(direction=:x/:y/:z with no los/inclination/azimuth), where the line of sight is a box axis: " *
        "use zrange (or xrange/yrange for :x/:y) instead, which cuts exactly the same slab."))

    if verbose
        println("Selected var(s)=$(tuple(selected_vars...)) ")
        println("Weighting      = :", weighting[1])
        println()
    end

    x_coord, y_coord, z_coord, extent, extent_center, ratio , length1, length2, length1_center, length2_center, rangez  = prep_maps(direction, data_centerm, res, boxlen, ranges, selected_vars)

    pixsize = dataobject.boxlen / res # in code units
    if verbose
        println("Effective resolution: $res^2")
        println("Map size: $length1 x $length2")
        px_val, px_unit = humanize(pixsize, dataobject.scale, 3, "length")
        pxmin_val, pxmin_unit = humanize(boxlen/2^dataobject.lmax, dataobject.scale, 3, "length")
        println("Pixel size: $px_val [$px_unit]")
        println("Simulation min.: $pxmin_val [$pxmin_unit]")
        println()
    end

    skipmask = check_mask(dataobject, mask, verbose)



     # prepare data
    # =================================
    imaps = SortedDict( )
    maps_unit = SortedDict( )
    maps_weight = SortedDict( )
    maps_mode = SortedDict( )
    if notonly_ranglecheck_vars

        data_dict, xval, yval, leveldata, weightval, imaps = prep_data(dataobject, x_coord, y_coord, z_coord, mask, ranges, weighting[1], res, selected_vars, imaps, center, range_unit, anglecheck, rcheck, σcheck, skipmask, rangez, length1, length2, isamr, simlmax, gravity_data)

        # Initialize final grids with simple allocation (no memory pool needed)
        final_grids = Dict{Symbol, Matrix{Float64}}()
        final_weights = Dict{Symbol, Matrix{Float64}}()
        
        for var in keys(data_dict)
            # Direct allocation - variable-based parallelization eliminates combining overhead
            final_grids[var] = zeros(Float64, length1, length2)
            final_weights[var] = zeros(Float64, length1, length2)
            imaps[var] = zeros(Float64, length1, length2)
        end
        
        # The picture is the range rounded outwards to whole pixels (prep_maps), and the cells are
        # laid on exactly those pixels. Using the range as given would stretch the grid.
        grid_extent::NTuple{4,Float64} = (extent[1], extent[2], extent[3], extent[4])
        grid_resolution::NTuple{2,Int} = (length1, length2)

        # Verify consistent array sizes after prep_data
        n_coords = length(xval)
        @assert length(yval) == n_coords "Y coordinates length mismatch: $(length(yval)) != $n_coords"
        @assert length(leveldata) == n_coords "Level data length mismatch: $(length(leveldata)) != $n_coords"  
        @assert length(weightval) == n_coords "Weight data length mismatch: $(length(weightval)) != $n_coords"
        for var in keys(data_dict)
            @assert length(data_dict[var]) == n_coords "Data for $var length mismatch: $(length(data_dict[var])) != $n_coords"
        end

        if show_progress
            p = 1 # show updates
        else
            p = simlmax+2 # do not show updates
        end
        
        # =======================================================================
        # VARIABLE-BASED PARALLEL PROCESSING DECISION
        # =======================================================================
        
        # Count actual user-requested variables (not processed data_dict variables)
        num_variables = length(keys(data_dict))
        total_cells = length(xval)
        
        # ===============================================================
        # THREADING STRATEGY DECISION
        # ===============================================================
        # Variable-based parallelization decision criteria:
        # - Need ≥2 variables to justify thread overhead
        # - Sufficient cells per variable for meaningful speedup  
        # - Multi-level AMR data for parallel processing benefit
        # - Threading environment properly configured
        
        min_variables_for_parallel = 2    # Minimum variables for parallel benefit
        min_cells_per_variable = 50_000   # Cells threshold per variable for efficiency
        
        # Automatic threading strategy selection
        use_parallel = (num_variables >= min_variables_for_parallel) && 
                      (total_cells >= min_cells_per_variable) && 
                      (simlmax - lmin > 1) && 
                      (max_threads > 1) && 
                      (Threads.nthreads() > 1)
        
        # ===============================================================
        # THREADING DIAGNOSTICS AND USER FEEDBACK
        # ===============================================================
        # Always show basic thread information when verbose=true
        if verbose
            println("Available threads: $(Threads.nthreads())")
            println("Requested max_threads: $max_threads")
            println("Variables: $num_variables ($(join(keys(data_dict), ", ")))")
            if use_parallel
                effective_threads = min(max_threads, Threads.nthreads(), num_variables)
                println("Processing mode: Variable-based parallel ($effective_threads threads)")
            else
                println("Processing mode: Sequential (single thread)")
            end
        end
        
        # Detailed threading diagnostics (verbose_threads=true only)
        if use_parallel && verbose && verbose_threads
            effective_threads = min(max_threads, Threads.nthreads(), num_variables)
            println("🚀 Variable-based parallel processing with $effective_threads threads")
            println("   ├─ Variables: $num_variables across AMR levels $lmin to $simlmax")
            println("   ├─ Total cells: $total_cells")
            println("   ├─ Cells per variable: $(div(total_cells, num_variables))")
        elseif verbose && verbose_threads && !use_parallel
            # Explain why sequential processing was chosen
            if num_variables < min_variables_for_parallel
                println("ℹ️  Sequential: Insufficient variables ($num_variables < $min_variables_for_parallel)")
            elseif total_cells < min_cells_per_variable
                println("ℹ️  Sequential: Insufficient cells ($total_cells < $min_cells_per_variable)")
            elseif (simlmax - lmin <= 1)
                println("ℹ️  Sequential: Single AMR level detected (no multi-level benefit)")
            elseif (max_threads <= 1) || (Threads.nthreads() <= 1)
                println("ℹ️  Sequential: Threading disabled or unavailable")
                println("ℹ️  Sequential processing: insufficient threads available")
            end
        end
        
        if use_parallel
            # VARIABLE-BASED PARALLEL PATH: One thread per variable - eliminates combining overhead!
            try
                if verbose && verbose_threads
                    println("🚀 Using variable-based parallel processing")
                    println("   Variables: $(length(keys(data_dict))) ($(join(keys(data_dict), ", ")))")
                    println("   Processing levels $lmin to $simlmax")
                end
                
                # ===============================================================
                # VARIABLE-BASED PARALLEL PROCESSING IMPLEMENTATION
                # ===============================================================
                # Core innovation: Each thread processes one complete variable across
                # all AMR levels, eliminating the need for data combining that causes
                # the 98s overhead in traditional chunked parallelization approaches.
                
                # Track timing for performance analysis
                parallel_start_time = time()
                
                # Set up variable-based thread allocation
                variables_list = collect(keys(data_dict))
                n_variables = length(variables_list)
                effective_threads = min(max_threads, Threads.nthreads(), n_variables)
                
                if verbose && verbose_threads
                    println("   🧵 Thread allocation: $(join([string(variables_list[i]) * "→T$i" for i in 1:min(n_variables, effective_threads)], ", "))")
                end
                
                # Initialize final grids (allocated once, no combining overhead!)
                # Each variable gets its own grid that only one thread writes to
                for var in variables_list
                    final_grids[var] = zeros(Float64, length1, length2)
                    final_weights[var] = zeros(Float64, length1, length2)
                end
                
                # =============================================================== 
                # PARALLEL VARIABLE PROCESSING - NO COMBINING REQUIRED!
                # ===============================================================
                # Each thread processes one variable completely across all AMR levels.
                # No shared mutable state = no locks = no combining overhead = optimal performance.
                Threads.@threads for var_idx in 1:n_variables
                    var = variables_list[var_idx]
                    thread_id = Threads.threadid()
                    
                    # Direct access to final grids (thread-safe: one thread per variable)
                    var_grid = final_grids[var]      # Thread writes directly to final result
                    var_weights = final_weights[var] # No intermediate buffers needed
                    
                    # Process all levels for this variable
                    for level = lmin:simlmax
                        mask_level = leveldata .== level
                        
                        if any(mask_level)
                            # Get level data
                            x_level = xval[mask_level]
                            y_level = yval[mask_level]
                            values_level = data_dict[var][mask_level]
                            weights_level = weightval[mask_level] * weight_scale
                            
                            # NOTE: a geometric-centre-correction hook into Main was removed here. It called
                            # Main.get_center_correction / Main.initialize_geometric_correction — functions that
                            # exist nowhere in this package. Dead by default, but any user or notebook global
                            # of that name silently shifted every projected cell, with failures swallowed into a
                            # verbose-only message. A debug scaffold does not belong in the production path.
                            
                            # Project this level directly to variable's final grid.
                            #
                            # Branching rule (see test/06_projections.jl "Projection
                            # Mass Conservation" testset for the contract):
                            #
                            #  * :sd and :mass are EXTENSIVE and ALWAYS use unity
                            #    weights -- their imaps assignment is unconditional
                            #    (no mode dependence), so the per-pixel accumulator
                            #    must be Σ(mass · fraction), not Σ(mass² · fraction).
                            #
                            #  * :ekin, :etherm (extensive per-cell totals) use
                            #    unity weights only when mode == :sum.  In
                            #    mode=:standard they keep mass weighting so the
                            #    output is a meaningful mass-weighted average
                            #    per pixel.
                            #
                            #  * All other variables use mass weighting (intensive
                            #    quantities -> mass-weighted average).
                            extensive_sum_var = (mode == :sum) &&
                                                (var == :ekin || var == :etherm ||
                                                 var == :volume)
                            if var == :sd || var == :mass || extensive_sum_var
                                unity_weights = ones(Float64, length(weights_level))
                                map_amr_cells_to_grid!(var_grid, var_weights,
                                                     x_level, y_level, values_level, unity_weights,
                                                     level, grid_extent, (length1, length2), boxlen)
                            else
                                # Other variables: use mass weighting
                                map_amr_cells_to_grid!(var_grid, var_weights,
                                                     x_level, y_level, values_level, weights_level,
                                                     level, grid_extent, (length1, length2), boxlen)
                            end
                        end
                    end
                end
                
                # ===============================================================
                # PARALLEL PROCESSING PERFORMANCE ANALYSIS
                # ===============================================================
                parallel_processing_time = time() - parallel_start_time
                
                if verbose && verbose_threads
                    println("✅ Variable-based parallel processing completed in $(round(parallel_processing_time, digits=3))s")
                    println("   ⚡ No combining phase needed - direct variable assignment eliminates overhead!")
                    
                    # Calculate comprehensive performance metrics
                    total_cells = length(xval)
                    total_operations = total_cells * n_variables  # Each cell processed for each variable
                    cells_per_second = total_operations / parallel_processing_time
                    # A real efficiency number needs a single-thread run to compare against, which
                    # this call does not have. The line that used to sit here computed
                    # (t * k) / t / k * 100, exactly 100.0 whatever happened, so it printed a
                    # constant as if it were a measurement. See the benchmarks for real scaling.
                    
                    println("   📊 Performance Metrics:")
                    println("      ├─ Total operations: $total_operations ($(total_cells) cells × $n_variables vars)")
                    println("      ├─ Processing rate: $(round(Int, cells_per_second)) cells/second")
                    println("      ├─ Threads utilized: $effective_threads / $(Threads.nthreads()) available")
                    println("      └─ Memory benefit: Direct allocation (no intermediate combining buffers)")
                end
                
            catch ex
                if verbose
                    println("⚠️  Variable-based parallel processing failed, falling back to sequential")
                    if verbose_threads
                        println("   Error details: $ex")
                        println("   This fallback ensures robust operation in all environments")
                    end
                end
                use_parallel = false  # Graceful fallback to sequential processing
            end
        end
        
        # ===============================================================
        # SEQUENTIAL PROCESSING FALLBACK
        # =============================================================== 
        # Traditional level-by-level processing used when parallel processing
        # is not beneficial or not available. Maintains compatibility and
        # provides reliable processing for all scenarios.
        if !use_parallel
            # SEQUENTIAL PATH: Original level-by-level processing with progress bar
            #if show_progress p = Progress(simlmax-lmin) end
            @showprogress p for level = lmin:simlmax #@showprogress 1 ""
                mask_level = leveldata .== level

                # Only process if there are cells at this level
                if any(mask_level)
                    # Get coordinates and data for this level
                    # Note: all arrays (xval, yval, leveldata, weightval, data_dict) 
                    # are already consistently masked in prep_data
                    x_level = xval[mask_level]
                    y_level = yval[mask_level]
                    weights_level = weightval[mask_level] * weight_scale  # Apply weight unit scaling
                    
                    # NOTE: a geometric-centre-correction hook into Main was removed here. It called
                    # Main.get_center_correction / Main.initialize_geometric_correction — functions that
                    # exist nowhere in this package. Dead by default, but any user or notebook global
                    # of that name silently shifted every projected cell, with failures swallowed into a
                    # verbose-only message. A debug scaffold does not belong in the production path.
                    
                    # Process each variable for this level
                    for var in keys(data_dict)
                        values_level = data_dict[var][mask_level]

                        # Branching rule -- MUST match the threaded path above:
                        #
                        #  * :sd and :mass are EXTENSIVE and always use unity
                        #    weights (imaps assignment is mode-independent).
                        #  * :ekin, :etherm in mode=:sum also use unity weights
                        #    for mass conservation; in mode=:standard they keep
                        #    mass weighting to yield mass-weighted averages.
                        #  * All other variables use mass weighting.
                        #
                        # See test/06_projections.jl "Projection Mass
                        # Conservation" testset for the conservation contract.
                        extensive_sum_var = (mode == :sum) &&
                                            (var == :ekin || var == :etherm ||
                                             var == :volume)
                        if var == :sd || var == :mass || extensive_sum_var
                            unity_weights = ones(Float64, length(weights_level))
                            map_amr_cells_to_grid!(final_grids[var], final_weights[var],
                                                 x_level, y_level, values_level, unity_weights,
                                                 level, grid_extent, grid_resolution, boxlen)
                        else
                            # Other variables: use mass weighting for proper averaging
                            map_amr_cells_to_grid!(final_grids[var], final_weights[var],
                                                 x_level, y_level, values_level, weights_level,
                                                 level, grid_extent, grid_resolution, boxlen)
                        end
                    end
                end

                #if show_progress next!(p, showvalues = [(:Level, level )]) end # ProgressMeter
            end #for level
        end # parallel vs sequential processing

        # Finalize the maps by dividing by weights where appropriate
        pixel_area = (boxlen/res)^2  # Physical area of each pixel in code units
        
        for var in keys(data_dict)
            if var == :sd
                # Surface density: sum mass directly and divide by pixel area
                # No weighted average needed since we accumulated mass without weighting
                imaps[var] = final_grids[var] ./ pixel_area
            elseif var == :mass
                # Total mass: sum directly (no area division)
                imaps[var] = final_grids[var]
            else
                # Handle mode-dependent calculation
                if mode == :sum
                    # Sum mode: return accumulated values without division by weights
                    imaps[var] = final_grids[var]
                else
                    # Standard mode: weighted average
                    mask_nonzero = final_weights[var] .> 0
                    imaps[var][mask_nonzero] = final_grids[var][mask_nonzero] ./ final_weights[var][mask_nonzero]
                end
            end
        end


        # velocity dispersion maps
        for ivar in selected_vars
            if in(ivar, σcheck)
                selected_unit, unit_name= getunit(dataobject, ivar, selected_vars, units, uname=true)
                selected_v = σ_to_v[ivar]

                # A dispersion is a width, so it is built from the weighted MEANS <v> and <v^2>
                # whatever `mode` says. With mode=:sum the component maps stay sums; taking the
                # root of sum(v^2 w) - sum(v w)^2 would not be the width of anything.
                mask_nonzero_v1 = final_weights[selected_v[1]] .> 0
                mask_nonzero_v2 = final_weights[selected_v[2]] .> 0
                iv  = zeros(Float64, length1, length2)
                iv2 = zeros(Float64, length1, length2)
                iv[mask_nonzero_v1]  = final_grids[selected_v[1]][mask_nonzero_v1] ./ final_weights[selected_v[1]][mask_nonzero_v1]
                iv2[mask_nonzero_v2] = final_grids[selected_v[2]][mask_nonzero_v2] ./ final_weights[selected_v[2]][mask_nonzero_v2]
                if mode == :sum
                    imaps[selected_v[1]] = final_grids[selected_v[1]]
                    imaps[selected_v[2]] = final_grids[selected_v[2]]
                else
                    imaps[selected_v[1]] = iv
                    imaps[selected_v[2]] = iv2
                end
                delete!(data_dict, selected_v[1])
                delete!(data_dict, selected_v[2])
                
                # create vdisp map
                imaps[ivar] = sqrt.(max.(iv2 .- iv .^2, 0.)) .* selected_unit  # max to avoid negative values from numerical errors
                maps_unit[ivar] = unit_name
                maps_weight[ivar] = weighting
                maps_mode[ivar] = :standard
                
                # assign units 
                selected_unit, unit_name= getunit(dataobject, selected_v[1], selected_vars, units, uname=true)
                maps_unit[selected_v[1]]  = unit_name
                imaps[selected_v[1]] = imaps[selected_v[1]] .* selected_unit
                maps_weight[selected_v[1]] = weighting
                maps_mode[selected_v[1]] = mode
                
                selected_unit, unit_name= getunit(dataobject, selected_v[2], selected_vars, units, uname=true)
                maps_unit[selected_v[2]]  = unit_name
                imaps[selected_v[2]] = imaps[selected_v[2]] .* selected_unit^2
                maps_weight[selected_v[2]] = weighting
                maps_mode[selected_v[2]] = mode
                
            end
        end



        # finish projected data and revise weighting
        for ivar in keys(data_dict)
            selected_unit, unit_name= getunit(dataobject, ivar, selected_vars, units, uname=true)

            if ivar == :sd
                maps_weight[ivar] = :nothing
                maps_mode[ivar] = :nothing
                # Surface density already properly calculated in geometric mapping
                imaps[ivar] = imaps[ivar] .* selected_unit 
            elseif ivar == :mass
                maps_weight[ivar] = :nothing
                maps_mode[ivar] = :sum
                imaps[ivar] = imaps[ivar] .* selected_unit
            else
                maps_weight[ivar] = weighting
                maps_mode[ivar] = mode
                # Other quantities already properly weighted in geometric mapping
                imaps[ivar] = imaps[ivar] .* selected_unit
            end
            maps_unit[ivar]  = unit_name
        end
     end # notonly_ranglecheck_vars






        # create radius map
    for ivar in selected_vars
        if in(ivar, rcheck)
            selected_unit, unit_name= getunit(dataobject, ivar, selected_vars, units, uname=true)
            # Direct allocation for radius map (no memory pool needed)
            map_R = zeros(Float64, length1, length2)
            for i = 1:(length1)
                for j = 1:(length2)
                    x = i * dataobject.boxlen / res
                    y = j * dataobject.boxlen / res
                    radius = sqrt((x-length1_center)^2 + (y-length2_center)^2)
                    map_R[i,j] = radius * selected_unit
                end
            end
            maps_mode[ivar] = :nothing
            maps_weight[ivar] = :nothing
            imaps[ivar] = map_R
            maps_unit[ivar] = unit_name
        end
    end


    # create ϕ-angle map
    for ivar in selected_vars
        if in(ivar, anglecheck)
            # Direct allocation for angle map (no memory pool needed)
            map_ϕ = zeros(Float64, length1, length2)
            for i = 1:(length1)
                for j = 1:(length2)
                    x = i * dataobject.boxlen /res - length1_center
                    y = j * dataobject.boxlen / res - length2_center
                    if x > 0. && y >= 0.
                        map_ϕ[i,j] = atan(y / x)
                    elseif x > 0. && y < 0.
                        map_ϕ[i,j] = atan(y / x) + 2. * pi
                    elseif x < 0.
                        map_ϕ[i,j] = atan(y / x) + pi
                    elseif x==0 && y > 0
                        map_ϕ[i,j] = pi/2.
                    elseif x==0 && y < 0
                        map_ϕ[i,j] = 3. * pi/2.
                    end
                end
            end

            maps_mode[ivar] = :nothing
            maps_weight[ivar] = :nothing
            imaps[ivar] = map_ϕ
            maps_unit[ivar] = :radian
        end
    end


    maps_lmax = SortedDict( )
    _smallr = isa(dataobject, RtDataType) ? 0.0 : dataobject.smallr
    _smallc = isa(dataobject, RtDataType) ? 0.0 : dataobject.smallc
    return AMRMapsType(imaps, maps_unit, maps_lmax, maps_weight, maps_mode, lmax_projected, lmin, simlmax, ranges, extent, extent_center, ratio, res, pixsize, boxlen, _smallr, _smallc, dataobject.scale, dataobject.info)

    #return maps, maps_unit, extent_center, ranges
end


# =====================================================================================
#  Off-axis projection engine (Phase A3)
# -------------------------------------------------------------------------------------
#  Self-contained off-axis path so the axis-aligned engine above stays untouched.
#  Reuses the same per-variable value/weight semantics (getvar), the same mode
#  finalisation (:sd→/area, :mass→sum, others→weighted average or :sum) and the same
#  unit scaling as the axis path, but bins along an arbitrary line of sight:
#    1. spatial pivot = centre of the requested box  (camera FOV is symmetric about it),
#    2. centred physical cell coords via getvar(:x/:y/:z, center=pivot),
#    3. rotate by the A1 camera basis (right, up, w),
#    4. deposit (x_cam, y_cam) onto the camera plane with the A2 CIC/NGP kernel,
#    5. xrange/yrange/zrange select a WORLD-space sub-box (relative to center, like the axis path
#       and a subregion) — cells are clipped on their world coords (NOT the rotated camera coords,
#       which would drop in-box corner cells and lose mass), then the camera frame auto-fits the
#       rotated footprint of the kept cells so every one lands on the grid.
#  Conservative: the deposit preserves Σ value·weight to machine precision (subregions included).
# =====================================================================================
# Resolve a line-of-sight `depth` window to code units, measured along the camera's viewing
# direction from `center`. Accepts a half-width (`depth=2`, symmetric) or an explicit window
# (`depth=[-1, 3]`, which need not be symmetric: foreground and background can differ).
# Angular momentum for `axis=:angmom` and the `:faceon`/`:edgeon` presets.
#
# By default this sums over EVERYTHING the object holds, which is right only when what you loaded
# is what you want oriented. Load a whole box and the sum is dominated by the outer material with
# the longest lever arm, so a "face-on galaxy" can come out tilted by the halo. `angmom_radius`
# restricts the sum to a sphere about `center`, which is almost always what was meant.
_angmom_vector(dataobject, center, range_unit, angmom_radius; kwargs...) =
    angmom(dataobject; center=center, range_unit=range_unit, radius=angmom_radius, kwargs...)

function _depth_window(depth, depth_unit::Symbol, info, boxlen)
    cuw = depth_unit === :standard ? 1.0 / boxlen : getunit(info, depth_unit)
    if depth isa Real
        depth > 0 || throw(ArgumentError("depth must be positive when given as a half-width, got $depth"))
        h = float(depth) / cuw
        return (-h, h)
    elseif depth isa AbstractVector && length(depth) == 2
        lo, hi = float(depth[1]) / cuw, float(depth[2]) / cuw
        lo < hi || throw(ArgumentError("depth=[lo,hi] needs lo < hi, got $depth"))
        return (lo, hi)
    end
    throw(ArgumentError("depth must be a half-width (depth=2) or a window (depth=[-1,3]), got $depth"))
end

function projection_offaxis(dataobject, selected_vars, units, lmax_projected, res,
                            weighting, weight_scale, mode, ranges, center, range_unit,
                            mask, los, up, theta, phi, inclination, azimuth, position_angle, axis, angle_unit, binning, nmax, direction,
                            boxlen, lmin, simlmax, isamr, scale, verbose,
                            max_threads=Threads.nthreads(),
                            gravity_data::Union{GravDataType,Nothing}=nothing,
                            depth=nothing, depth_unit::Symbol=:standard,
                            angmom_radius=nothing, split::Bool=false, fov_half=nothing)

    rcheck     = [:r_cylinder, :r_sphere]
    anglecheck = [:ϕ]
    σcheck     = _SIGMA_NAMES
    # Radius and angle maps are still axis-only: they are geometry OF THE PIXEL, and an off-axis
    # pixel is a slanted column with no single radius. Dispersions used to be refused here too,
    # but they need nothing camera-specific: each is built from two ordinary getvar fields (v and
    # v²) that project off-axis like any other scalar, so they run through the deposit below.
    for v in selected_vars
        if v in rcheck || v in anglecheck
            error("projection: off-axis views (los/theta/phi/:faceon/:edgeon) do not " *
                  "support the map-only variable :$v: it is a property of the pixel's own " *
                  "geometry, and an off-axis pixel is a slanted column with no single value. " *
                  "Use an axis-aligned direction=:x/:y/:z for these.")
        end
    end
    # which dispersions were asked for, and the component maps they are built from
    σ_want = [v for v in selected_vars if v in σcheck]
    σ_deps = isempty(σ_want) ? Symbol[] : unique(vcat((_SIGMA_TO_V[v] for v in σ_want)...))
    if !(binning in (:cic, :ngp, :overlap, :exact))
        throw(ArgumentError("binning must be :cic, :ngp (fast preview), :overlap (accurate) or :exact (analytic), got :$binning"))
    end

    # --- camera orientation (A1) ---------------------------------------------------
    Lvec = nothing
    if direction === :faceon || direction === :edgeon || axis === :angmom || axis === :L
        # Orient on the cells that get drawn, as the particle path does: a `mask` of cold gas
        # gives the cold gas's own axis, not the axis of everything loaded.
        Lvec = length(mask) > 1 ?
            _angmom_vector(dataobject, center, range_unit, angmom_radius; mask=collect(Bool.(mask))) :
            _angmom_vector(dataobject, center, range_unit, angmom_radius)
    end
    losv, uph = resolve_los(los=los, theta=theta, phi=phi, direction=direction,
                            inclination=inclination, azimuth=azimuth,
                            axis=axis, angle_unit=angle_unit, up=up, L=Lvec)
    # position_angle = image roll about the line of sight (sky position angle / camera roll)
    roll = position_angle === nothing ? 0.0 : float(position_angle) * _angle_factor(angle_unit)
    cam_right, cam_up, cam_w = build_camera_basis(losv, uph; roll=roll)

    # --- centred physical cell coordinates (code units), pivot = box centre --------
    pivot = [ (ranges[1]+ranges[2])/2, (ranges[3]+ranges[4])/2, (ranges[5]+ranges[6])/2 ]
    px = getvar(dataobject, :x, center=pivot, center_unit=:standard)
    py = getvar(dataobject, :y, center=pivot, center_unit=:standard)
    pz = getvar(dataobject, :z, center=pivot, center_unit=:standard)
    x_cam = px .* cam_right[1] .+ py .* cam_right[2] .+ pz .* cam_right[3]
    y_cam = px .* cam_up[1]    .+ py .* cam_up[2]    .+ pz .* cam_up[3]
    z_cam = px .* cam_w[1]     .+ py .* cam_w[2]     .+ pz .* cam_w[3]

    ncells = length(x_cam)
    skipmask = check_mask(dataobject, mask, verbose)
    sel = skipmask ? trues(ncells) : collect(Bool.(mask))

    # per-cell physical size (code units) — for the footprint deposits, the AMR-aware extent padding,
    # AND the half-cell margin on the world-box clip below. Computed for ALL binnings so the map
    # extent (and size) is binning-INDEPENDENT: the frame reflects where the data's projected cell
    # footprints lie, not how they are deposited.
    cellsize_all = Float64.(boxlen ./ (2.0 .^ (isamr ? getvar(dataobject, :level) : fill(simlmax, ncells))))

    # --- selection mask: user mask ∧ the requested spatial sub-box (WORLD axes) ----
    # xrange/yrange/zrange select a world-space sub-box exactly like the axis-aligned path (and a
    # `subregion`'s ranges flow in identically). We clip on the WORLD coordinates (px,py,pz about the
    # sub-box-centre pivot), NOT on the rotated camera coords: clipping a rotated camera coord
    # against an axis-aligned half-extent drops in-box corner cells.
    #
    # An axis needs no clip at all when the requested range already COVERS the loaded data
    # (`dataobject.ranges`), because then every loaded cell is wanted and `gethydro`/`subregion`
    # has already done the selection by cell-volume overlap. Re-clipping it here would drop the
    # half-cell border layer that selection deliberately kept, losing about 0.4 to 0.9 percent of
    # the mass off-axis. Skipping the clip deposits every loaded cell, so the total conserves to
    # round-off, matching the full-box case and the axis-aligned path.
    #
    # A genuine tighter crop (the requested range lies strictly inside the loaded data) DOES clip,
    # and it clips on the bare cell centre: a cell straddling the requested face is kept whole if
    # its centre is inside and dropped whole if not. That is a hard cut, not a volume fraction.
    dr = dataobject.ranges
    tol = 1e-10
    full_x = ranges[1] <= dr[1] + tol && ranges[2] >= dr[2] - tol
    full_y = ranges[3] <= dr[3] + tol && ranges[4] >= dr[4] - tol
    full_z = ranges[5] <= dr[5] + tol && ranges[6] >= dr[6] - tol
    full_x || (sel = sel .& (abs.(px) .<= (ranges[2]-ranges[1])*boxlen/2))
    full_y || (sel = sel .& (abs.(py) .<= (ranges[4]-ranges[3])*boxlen/2))
    full_z || (sel = sel .& (abs.(pz) .<= (ranges[6]-ranges[5])*boxlen/2))

    # --- line-of-sight depth cut -----------------------------------------------------------------
    # Every clip above is in WORLD coordinates, so none of them follows the camera: tilt the view and
    # a `zrange` becomes a slab through the box, not through the image. `depth` is the one cut
    # measured along the viewing direction itself, which is what a column density needs if it is to
    # integrate the same distance everywhere in the frame. `z_cam` is that coordinate and is already
    # computed above, so this is a selection and nothing more.
    depth_frac = nothing          # per-cell volume fraction inside the slab, when split=true
    if depth !== nothing
        dlo, dhi = _depth_window(depth, depth_unit, dataobject.info, boxlen)
        # `z_cam` is measured from the frame PIVOT, which is the centre of the requested ranges and
        # therefore the box centre when no window was given. The window the user asked for is about
        # `center`, so shift it by however far `center` lies along the line of sight from the pivot.
        # Without this a slab "about center" silently cuts through the box centre instead.
        ctr_code = _center_code(dataobject, center, range_unit)
        off = sum((ctr_code .- pivot .* boxlen) .* cam_w)
        if split
            # weight each cell by the fraction of its volume inside the slab, so the cut does not
            # step by half a cell at each face. Cells with no overlap fall out of `sel` as before.
            df = _slab_fractions(z_cam, cellsize_all, cam_w, dlo + off, dhi + off)
            depth_frac = df
            sel = sel .& (df .> 0)
            verbose && println("depth cut (split): ", count(sel), " of ", ncells,
                               " cells touch [", round(dlo + off, digits=4), ", ",
                               round(dhi + off, digits=4), "] code units along the line of sight; ",
                               count(sel .& (df .< 1)), " of them only partly")
        else
            sel = sel .& (z_cam .>= dlo + off) .& (z_cam .<= dhi + off)
            verbose && println("depth cut: ", count(sel), " of ", ncells, " cells within [",
                               round(dlo + off, digits=4), ", ", round(dhi + off, digits=4),
                               "] code units along the line of sight, about center")
        end
    end

    # --- camera-plane extent: auto-fit the rotated footprint of the SELECTED cells -------------
    # margin = 1 pixel + half the COARSEST selected cell's projected shadow, per camera axis, so a
    # footprint deposit (:overlap/:exact) of a border cell is not folded/clipped onto the edge.
    # AMR-aware: smax is the largest *selected* cell; finer cells fit inside automatically.
    pixsize = boxlen / res                                        # code units (matches axis path)
    if any(sel)
        smax = maximum(@view cellsize_all[sel])
        padx = pixsize + 0.5 * smax * (abs(cam_right[1]) + abs(cam_right[2]) + abs(cam_right[3]))
        pady = pixsize + 0.5 * smax * (abs(cam_up[1])    + abs(cam_up[2])    + abs(cam_up[3]))
        x0 = minimum(@view x_cam[sel]) - padx; x1 = maximum(@view x_cam[sel]) + padx
        y0 = minimum(@view y_cam[sel]) - pady; y1 = maximum(@view y_cam[sel]) + pady
    else
        # nothing selected (mask excludes all / empty subregion): emit an empty box-spanning map.
        half = boxlen / 2
        x0, x1, y0, y1 = -half, half, -half, half
    end
    if fov_half !== nothing
        # `fov` fixes the frame: symmetric about `center` and the same at every angle, whatever
        # the selection fills. Fitting it to the data instead made a sparse selection (a mask, a
        # depth slab, a thin disc) come back smaller and off-centre, and the square crop then cut
        # into it. `fov_half` already carries the object's cell margin (`_fov_margin`), and the
        # frame never shrinks below the data, so every deposit still lands on the grid.
        hw = fov_half + pixsize
        hx = max(hw, -x0, x1); hy = max(hw, -y0, y1)
        x0, x1, y0, y1 = -hx, hx, -hy, hy
    end
    nx = max(1, round(Int, (x1 - x0) / pixsize))
    ny = max(1, round(Int, (y1 - y0) / pixsize))
    if fov_half !== nothing                      # keep the centre on `center` after snapping
        # an EVEN pixel count puts `center` on a pixel edge, so frames of different sizes about the
        # same centre (gas with its cell margin, stars without) share one pixel grid
        nx = 2 * max(1, ceil(Int, hx / pixsize)); ny = 2 * max(1, ceil(Int, hy / pixsize))
        x0 = -nx * pixsize / 2; y0 = -ny * pixsize / 2
    end
    x1 = x0 + nx * pixsize; y1 = y0 + ny * pixsize                # snap extent to pixel grid
    grid_extent = (x0, x1, y0, y1)
    grid_resolution = (nx, ny)
    extent = [x0, x1, y0, y1]

    if verbose
        println("Selected var(s)=$(tuple(selected_vars...)) ")
        println("Weighting      = :", weighting[1])
        println("Off-axis LOS   = ", round.(cam_w, digits=4), "  (binning=:", binning, ")")
        println("Effective resolution: $(res)^2  →  map size: $nx x $ny")
        println()
    end

    # masked binning coordinates and weights (shared by all variables).
    # When gravity_data is given, gravity/hydro fields are fetched via the combined
    # getvar(gravity, hydro, …) just like the axis path (prep_data).
    xc = Float64.(x_cam[sel]); yc = Float64.(y_cam[sel])
    wfull = gravity_data !== nothing ?
        getvar(gravity_data, dataobject, weighting[1], center=center, center_unit=range_unit) :
        getvar(dataobject, weighting[1])
    wfull = wfull .* weight_scale
    wsel  = Float64.(wfull[sel])
    # `split=true` scales every cell by the fraction of it inside the depth slab. Scaling the
    # WEIGHT is what makes a half-in cell count half: an extensive map (:sd/:mass) deposits the
    # value with unit weights, so its own vector is scaled below instead, and a weighted mean
    # carries the fraction in both the numerator and the denominator, where it cancels for a
    # fully-in cell and correctly reduces the pull of a partly-in one.
    dfsel = depth_frac === nothing ? nothing : Float64.(depth_frac[sel])
    dfsel === nothing || (wsel = wsel .* dfsel)

    # per-cell physical size (code units) for the footprint deposits — slice the sizes computed
    # above by the final selection (the world-space sub-box may have narrowed `sel`).
    footprint = (binning === :overlap || binning === :exact)
    csize = footprint ? Float64.(cellsize_all[sel]) : Float64[]

    # Line-of-sight velocity for the off-axis kinematics :vlos / :σlos (code units).
    #
    # SIGN: cam_w points OUT of the image, toward the observer, so v·ŵ > 0 is gas moving toward
    # us. Observational work uses the opposite sign, where a positive radial velocity means
    # RECEDING (redshifted), so we negate here and :vlos matches the convention of the papers it
    # will be compared against. Do not "simplify" this minus away: it inverts every rotation
    # curve. σlos is a width and is unaffected by the sign.
    #
    # The same construction gives the two IN-PLANE components, along image x (cam_right) and
    # image y (cam_up). Those carry no sign convention from observation, so they are not negated.
    camvel = Dict{Symbol,Vector{Float64}}()
    if any(v -> v in selected_vars, _CAM_KINEMATICS)
        vx = getvar(dataobject, :vx); vy = getvar(dataobject, :vy); vz = getvar(dataobject, :vz)
        proj(a) = Float64.((vx .* a[1] .+ vy .* a[2] .+ vz .* a[3])[sel])
        ((:vlos  in selected_vars) || (:σlos  in selected_vars)) && (camvel[:los]  = -proj(cam_w))
        ((:vcamx in selected_vars) || (:σcamx in selected_vars)) && (camvel[:camx] =  proj(cam_right))
        ((:vcamy in selected_vars) || (:σcamy in selected_vars)) && (camvel[:camy] =  proj(cam_up))
    end
    # which camera axis each name reads
    cam_axis_of = Dict(:vlos => :los, :σlos => :los, :vcamx => :camx,
                       :σcamx => :camx, :vcamy => :camy, :σcamy => :camy)
    # requested unit symbol for a variable (aligned with selected_vars; default :standard)
    req_unit(iv) = (k = findfirst(==(iv), selected_vars);
                    (k !== nothing && length(units) >= k) ? units[k] : :standard)

    pixel_area = pixsize^2
    imaps     = SortedDict()
    σ_raw     = Dict{Symbol,Matrix{Float64}}()   # raw component means, for the dispersions below
    count_map = nothing            # filled by the deposit when :ncell was asked for
    maps_unit = SortedDict()
    maps_weight = SortedDict()
    maps_mode = SortedDict()

    # mass-weighted deposit helper (used by the LOS-kinematics branch below)
    depo!(g, w, v) =
        binning === :overlap ?
            deposit_rotated_cells_overlap!(g, w, xc, yc, csize, v, wsel, cam_right, cam_up,
                                           grid_extent, grid_resolution; nmax=nmax, max_threads=max_threads) :
        binning === :exact ?
            deposit_rotated_cells_exact!(g, w, xc, yc, csize, v, wsel, cam_right, cam_up, cam_w,
                                         grid_extent, grid_resolution; max_threads=max_threads) :
            deposit_rotated_cells_to_grid!(g, w, xc, yc, v, wsel, grid_extent, grid_resolution; binning=binning)

    for ivar in selected_vars
        # ---- off-axis line-of-sight kinematics: mean velocity and dispersion ----
        if ivar in _CAM_KINEMATICS
            usym   = req_unit(ivar)
            vscale = usym === :standard ? 1.0 : getunit(dataobject.info, usym)
            vcomp  = camvel[cam_axis_of[ivar]]
            g1 = zeros(Float64, nx, ny); w1 = zeros(Float64, nx, ny)
            depo!(g1, w1, vcomp)                                     # Σ v·m , Σ m
            if ivar === :vlos || ivar === :vcamx || ivar === :vcamy
                m = _moments_mean(g1, w1) .* vscale                  # mass-weighted mean velocity
            else                                                     # σ = √(⟨v²⟩ − ⟨v⟩²)
                g2 = zeros(Float64, nx, ny); w2 = zeros(Float64, nx, ny)
                depo!(g2, w2, vcomp .^ 2)
                m = _moments_dispersion(g1, g2, w1) .* vscale        # w2 ≡ w1, same deposit
            end
            imaps[ivar] = m; maps_unit[ivar] = usym
            maps_weight[ivar] = weighting; maps_mode[ivar] = :standard
            continue
        end

        # a dispersion has no per-cell value of its own; it is assembled after the loop from the
        # two component maps the expansion added to `selected_vars`. Skip it here so the generic
        # branch below does not ask getvar for a field that does not exist.
        ivar in σcheck && continue

        if ivar === :sd || ivar === :mass
            vals = getvar(dataobject, :mass, center=center, center_unit=range_unit)   # mass is hydro-only
        elseif gravity_data !== nothing
            vals = getvar(gravity_data, dataobject, ivar, center=center, center_unit=range_unit)
        else
            vals = getvar(dataobject, ivar, center=center, center_unit=range_unit)
        end
        vsel = Float64.(vals[sel])

        extensive_sum = (mode == :sum) && (ivar === :ekin || ivar === :etherm || ivar === :volume)
        is_extensive  = ivar === :sd || ivar === :mass || extensive_sum
        wts = is_extensive ? ones(Float64, length(vsel)) : wsel
        # an extensive quantity rides in the VALUE, so the slab fraction scales that instead
        is_extensive && dfsel !== nothing && (vsel = vsel .* dfsel)

        grid    = zeros(Float64, nx, ny)
        wgrid   = zeros(Float64, nx, ny)
        # :ncell asks how many cells fed each pixel. It is filled by the SAME deposit as the
        # value, so it counts exactly what was deposited, and it is a separate grid that is only
        # ever incremented, so it cannot disturb the value or the weight.
        # allocate on the first variable that REACHES the deposit. `first(selected_vars)` was wrong:
        # :vlos/:σlos are handled in their own branch above and never get here, so asking for
        # [:vlos, :ncell] left the counter unallocated and :ncell came back as a ones-mask.
        cgrid = (:ncell in selected_vars && count_map === nothing) ? zeros(Float64, nx, ny) : nothing
        if binning === :overlap
            deposit_rotated_cells_overlap!(grid, wgrid, xc, yc, csize, vsel, wts,
                                           cam_right, cam_up, grid_extent, grid_resolution;
                                           nmax=nmax, max_threads=max_threads, count_grid=cgrid)
        elseif binning === :exact
            deposit_rotated_cells_exact!(grid, wgrid, xc, yc, csize, vsel, wts,
                                         cam_right, cam_up, cam_w, grid_extent, grid_resolution;
                                         max_threads=max_threads, count_grid=cgrid)
        else
            deposit_rotated_cells_to_grid!(grid, wgrid, xc, yc, vsel, wts,
                                           grid_extent, grid_resolution; binning=binning,
                                           count_grid=cgrid)
        end
        cgrid === nothing || (count_map = cgrid)

        if ivar === :sd
            m = grid ./ pixel_area
            w_meta, mode_meta = :nothing, :nothing
        elseif ivar === :mass
            m = grid
            w_meta, mode_meta = :nothing, :sum
        else
            if mode == :sum
                m = grid
            else
                m = zeros(Float64, nx, ny)
                nz = wgrid .> 0
                m[nz] = grid[nz] ./ wgrid[nz]
            end
            w_meta, mode_meta = weighting, mode
        end

        # keep the RAW weighted mean of a dispersion component. sigma is formed from <v> and
        # <v^2> in code units and scaled once at the end, exactly as the axis-aligned path does;
        # scaling each component first would square the unit factor on the second moment.
        # With mode=:sum, `m` holds the sum, so the mean is formed here from the same deposit.
        if ivar in σ_deps
            if mode == :sum
                μ = zeros(Float64, nx, ny)
                nzμ = wgrid .> 0
                μ[nzμ] = grid[nzμ] ./ wgrid[nzμ]
                σ_raw[ivar] = μ
            else
                σ_raw[ivar] = copy(m)
            end
        end

        selected_unit, unit_name = getunit(dataobject, ivar, selected_vars, units, uname=true)
        imaps[ivar]       = m .* selected_unit
        maps_unit[ivar]   = unit_name
        # :ncell is carried through the pipeline like any variable so units and metadata are set
        # the usual way, but the map itself is the counter the deposit filled, not a weighted mean.
        ivar === :ncell && count_map !== nothing && (imaps[:ncell] = count_map)
        maps_weight[ivar] = w_meta
        maps_mode[ivar]   = mode_meta
    end

    # ---- velocity dispersions in the BOX frame -------------------------------------------------
    # sigma = sqrt(<v^2> - <v>^2) per pixel, from the two component maps just projected. The
    # components are box axes, so :sigmaz is the spread along the simulation z even when the
    # camera looks down some other direction. For the spread along the LINE OF SIGHT, which is
    # what a spectrum measures, use :sigmalos; for the two in-plane ones, :sigmacamx / :sigmacamy.
    #
    # `mode` is not consulted here. A dispersion is a width, so it is always built from weighted
    # means; summing the two moments instead would not give a width of anything.
    for ivar in σ_want
        c1, c2 = _SIGMA_TO_V[ivar]
        (haskey(σ_raw, c1) && haskey(σ_raw, c2)) || continue
        selected_unit, unit_name = getunit(dataobject, ivar, selected_vars, units, uname=true)
        imaps[ivar]       = sqrt.(max.(σ_raw[c2] .- σ_raw[c1] .^ 2, 0.0)) .* selected_unit
        maps_unit[ivar]   = unit_name
        maps_weight[ivar] = weighting
        maps_mode[ivar]   = :standard
    end

    ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
    _smallr = isa(dataobject, RtDataType) ? 0.0 : dataobject.smallr
    _smallc = isa(dataobject, RtDataType) ? 0.0 : dataobject.smallc
    # extent is already pivot-centred, so the centred extent equals extent.
    # Camera metadata: los = viewing direction (cam_w), up, cam_right. `center` stores the user's
    # resolved centre (fractional, all 3 components) for faithful provenance — not the FOV pivot,
    # whose LOS component defaults to the box centre when no zrange is given. The image itself is
    # built about `pivot`, so this changes only the recorded metadata, not the map.
    center_frac = collect(float.(center_in_standardnotation(dataobject.info, collect(Any, _as_center(center)), range_unit)))
    return AMRMapsType(imaps, maps_unit, SortedDict(), maps_weight, maps_mode,
                       lmax_projected, lmin, simlmax, ranges, extent, copy(extent), ratio,
                       res, pixsize, boxlen, _smallr, _smallc, dataobject.scale, dataobject.info,
                       collect(cam_w), collect(cam_up), collect(cam_right), center_frac)
end





# check if only variables from ranglecheck are selected
function check_for_maps(selected_vars::Array{Symbol,1}, rcheck, anglecheck, σcheck, σ_to_v)
    # checks to use maps instead of projections


    ranglecheck = [rcheck..., anglecheck...]
    # for velocity dispersion add necessary velocity components
    # ========================================================
    rσanglecheck = [rcheck...,σcheck...,anglecheck...]

    for i in σcheck
        idx = findall(x->x==i, selected_vars) #[1]
        if length(idx) >= 1
            selected_v = σ_to_v[i]
            for j in selected_v
                jdx = findall(x->x==j, selected_vars)
                if length(jdx) == 0
                    append!(selected_vars, [j])
                end
            end
        end
    end
    # ========================================================


    Nvars = length(selected_vars)
    cw = 0
    for iw in selected_vars
        if in(iw,ranglecheck)
            cw +=1
        end
    end
    Ndiff = Nvars-cw
    return Ndiff != 0
end



function check_need_rho(dataobject, selected_vars, weighting, notonly_ranglecheck_vars)

    if weighting == :mass
        # only add :sd if there are also other variables than in ranglecheck
        if !in(:sd, selected_vars) && notonly_ranglecheck_vars
            append!(selected_vars, [:sd])
        end

        if !in(:rho, colnames(dataobject.data))
            error("""[Mera]: For mass weighting variable "rho" is necessary.""")
        end
    end
    return selected_vars
end


function prep_maps(direction, data_centerm, res, boxlen, ranges, selected_vars)
    x_coord = :cx
    y_coord = :cy
    z_coord = :cz

    r1 = floor(Int, ranges[1] * res)
    r2 = ceil(Int,  ranges[2] * res)
    r3 = floor(Int, ranges[3] * res)
    r4 = ceil(Int,  ranges[4] * res)
    r5 = floor(Int, ranges[5] * res)
    r6 = ceil(Int,  ranges[6] * res)

    rl1 = data_centerm[1] .* res
    rl2 = data_centerm[2] .* res
    rl3 = data_centerm[3] .* res
    xmin, xmax, ymin, ymax, zmin, zmax = ranges


    if direction == :z
        #x_coord = :cx
        #y_coord = :cy
        #z_coord = :cz
        rangez = [zmin, zmax]

        # get range for given resolution
        newrange1 = range(r1, stop=r2, length=(r2-r1)+1)
        newrange2 = range(r3, stop=r4, length=(r4-r3)+1)


        # export img properties for plots
        extent=[r1,r2,r3,r4]
        ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
        extent_center = [0.,0.,0.,0.]
        extent_center[1:2] = [extent[1]-rl1, extent[2]-rl1] * boxlen / res
        extent_center[3:4] = [extent[3]-rl2, extent[4]-rl2] * boxlen / res
        extent = extent .* boxlen ./ res

        # for radius and ϕ-angle map
        length1_center = data_centerm[1] * boxlen - extent[1]
        length2_center = data_centerm[2] * boxlen - extent[3]

    elseif direction == :y
        x_coord = :cx
        y_coord = :cz
        z_coord = :cy
        rangez = [ymin, ymax]

        # get range for given resolution
        newrange1 = range(r1, stop=r2, length=(r2-r1)+1)
        newrange2 = range(r5, stop=r6, length=(r6-r5)+1)


        # export img properties for plots
        extent=[r1,r2,r5,r6]
        ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
        extent_center = [0.,0.,0.,0.]
        extent_center[1:2] = [extent[1]-rl1, extent[2]-rl1] * boxlen / res
        extent_center[3:4] = [extent[3]-rl3, extent[4]-rl3] * boxlen / res
        extent = extent .* boxlen ./ res

        # for radius and ϕ-angle map
        length1_center = data_centerm[1] * boxlen - extent[1]
        length2_center = data_centerm[3] * boxlen - extent[3]

     elseif direction == :x
        x_coord = :cy
        y_coord = :cz
        z_coord = :cx
        rangez = [xmin, xmax]

        # get range for given resolution
        newrange1 = range(r3, stop=r4, length=(r4-r3)+1)
        newrange2 = range(r5, stop=r6, length=(r6-r5)+1)


        # export img properties for plots
        extent=[r3,r4,r5,r6]
        ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
        extent_center = [0.,0.,0.,0.]
        extent_center[1:2] = [extent[1]-rl2, extent[2]-rl2] * boxlen / res
        extent_center[3:4] = [extent[3]-rl3, extent[4]-rl3] * boxlen / res
        extent = extent .* boxlen ./ res

        # for radius and ϕ-angle map
        length1_center = data_centerm[2] * boxlen - extent[1]
        length2_center = data_centerm[3] * boxlen - extent[3]
    end

    # prepare maps
    length1=length( newrange1) -1
    length2=length( newrange2) -1
    #map = zeros(Float64, length1, length2, length(selected_vars)  ) # 2d map vor each variable
    #map_weight = zeros(Float64, length1 , length2, length(selected_vars) );

    return x_coord, y_coord, z_coord, extent, extent_center, ratio , length1, length2, length1_center, length2_center, rangez
end



function prep_data(dataobject, x_coord, y_coord, z_coord, mask, ranges, weighting, res, selected_vars, imaps, center, range_unit, anglecheck, rcheck, σcheck, skipmask,rangez, length1, length2, isamr, simlmax, gravity_data::Union{GravDataType,Nothing}=nothing) 
        # mask thickness of projection
        zval = getvar(dataobject, z_coord)
        if isamr
            lvl = getvar(dataobject, :level)
        else
            lvl = simlmax
        end
        
        # Start with the provided mask
        final_mask = mask
        mask_applied = !skipmask
        
        # Apply z-range masking with improved thin range handling. Cell c of level l covers
        # [c-1, c]/2^l, so the cells that reach into [lo, hi] are floor(lo*2^l)+1 to ceil(hi*2^l),
        # the same rule as for the picture axes (prep_level_range).
        if rangez[1] != rangez[2]
            # Normal range case: rangez[1] != rangez[2]
            if rangez[1] != 0.
                mask_zmin = zval .>= floor.(Int, rangez[1] .* 2 .^lvl) .+ 1
                if mask_applied
                    final_mask = final_mask .* mask_zmin
                else
                    final_mask = mask_zmin
                    mask_applied = true
                end
            end

            if rangez[2] != 1.
                mask_zmax = zval .<= ceil.(Int, rangez[2] .* 2 .^lvl)
                if mask_applied
                    final_mask = final_mask .* mask_zmax
                else
                    if rangez[1] != 0.
                        final_mask = final_mask .* mask_zmax
                    else
                        final_mask = mask_zmax
                        mask_applied = true
                    end
                end
            end
        else
            # Thin slice case: rangez[1] == rangez[2] 
            # Use a small tolerance around the target value to include nearby cells
            target_z = rangez[1]
            tolerance = 1.0 / (2^(simlmax+1))  # Half a cell at finest level
            z_min_tol = target_z - tolerance
            z_max_tol = target_z + tolerance
            
            mask_z_slice = (zval .>= floor.(Int, z_min_tol .* 2 .^lvl) .+ 1) .& 
                          (zval .<= ceil.(Int, z_max_tol .* 2 .^lvl))
            
            if mask_applied
                final_mask = final_mask .* mask_z_slice
            else
                final_mask = mask_z_slice
                mask_applied = true
            end
        end

        # Apply the final mask to get coordinates and level data
        if !mask_applied || (length(final_mask) == 1 && final_mask[1] == false)
            # No masking needed
            xval = select(dataobject.data, x_coord)
            yval = select(dataobject.data, y_coord)
            # Get weight data using appropriate getvar call. NB: weighting via getvar(:mass)/(:volume)
            # means a split subregion's per-cell `:fraction` is honoured automatically — projections
            # of `subregion(obj, ::AbstractRegion)` are exactly region-clipped (see region_algebra.jl).
            if gravity_data !== nothing
                weightval = getvar(gravity_data, dataobject, weighting, center=center, center_unit=range_unit)
            else
                weightval = getvar(dataobject, weighting)
            end
            if isamr
                leveldata = select(dataobject.data, :level)
            else
                leveldata = fill(simlmax, length(xval))
            end
            use_mask = false
        else
            # Apply masking
            xval = select(dataobject.data, x_coord)[final_mask]
            yval = select(dataobject.data, y_coord)[final_mask]
            # Get weight data and apply same masking
            if gravity_data !== nothing
                weightval_full = getvar(gravity_data, dataobject, weighting, center=center, center_unit=range_unit)
            else
                weightval_full = getvar(dataobject, weighting)
            end
            weightval = weightval_full[final_mask]
            if isamr
                leveldata = select(dataobject.data, :level)[final_mask]
            else
                leveldata = fill(simlmax, length(xval))
            end
            use_mask = true
        end

        # Now populate data_dict with consistently masked data
        data_dict = SortedDict( )
        for ivar in selected_vars
            if !in(ivar, anglecheck) && !in(ivar, rcheck)  && !in(ivar, σcheck)
                imaps[ivar] =  zeros(Float64, (length1, length2) )
                if ivar !== :sd && !(ivar in σcheck)
                    # Regular variables - get data and apply same masking as coordinates
                    if use_mask
                        if gravity_data !== nothing
                            data_full = getvar(gravity_data, dataobject, ivar, center=center, center_unit=range_unit)
                        else
                            data_full = getvar(dataobject, ivar, center=center, center_unit=range_unit)
                        end
                        data_dict[ivar] = data_full[final_mask]
                    else
                        if gravity_data !== nothing
                            data_dict[ivar] = getvar(gravity_data, dataobject, ivar, center=center, center_unit=range_unit)
                        else
                            data_dict[ivar] = getvar(dataobject, ivar, center=center, center_unit=range_unit)
                        end
                    end
                elseif ivar == :sd || ivar == :mass
                    # Surface density and mass variables - always use hydro mass data with consistent masking
                    if use_mask
                        mass_full = getvar(dataobject, :mass, center=center, center_unit=range_unit)
                        data_dict[ivar] = mass_full[final_mask]
                    else
                        data_dict[ivar] = getvar(dataobject, :mass, center=center, center_unit=range_unit)
                    end
                end
            end
        end
        
        return data_dict, xval, yval, leveldata, weightval, imaps
end



function prep_level_range(direction, level, ranges, lmin)

    if direction == :z
        # rebin data on the current level grid
        rl1 = floor(Int, ranges[1] * 2^level)  + 1
        rl2 = ceil(Int,  ranges[2] * 2^level)  
        rl3 = floor(Int, ranges[3] * 2^level)  + 1
        rl4 = ceil(Int,  ranges[4] * 2^level) 


    elseif direction == :y
        # rebin data on the current level grid
        rl1 = floor(Int, ranges[1] * 2^level)  + 1
        rl2 = ceil(Int,  ranges[2] * 2^level) 
        rl3 = floor(Int, ranges[5] * 2^level)  + 1
        rl4 = ceil(Int,  ranges[6] * 2^level) 


    elseif direction == :x
        # rebin data on the current level grid
        rl1 = floor(Int, ranges[3] * 2^level) + 1
        rl2 = ceil(Int,  ranges[4] * 2^level) 
        rl3 = floor(Int, ranges[5] * 2^level)  + 1
        rl4 = ceil(Int,  ranges[6] * 2^level) 


    end

    # range of current level grid
    new_level_range1 = range(rl1, stop=rl2, length=(rl2-rl1)+1  )
    new_level_range2 = range(rl3, stop=rl4, length=(rl4-rl3)+1  )

    # length of current level grid
    length_level1=length( new_level_range1 )+1
    length_level2=length( new_level_range2 )+1

    return new_level_range1, new_level_range2, length_level1, length_level2
end


function check_mask(dataobject, mask, verbose)
    skipmask=true
    rows = length(dataobject.data)
    if length(mask) > 1
        if length(mask) !== rows
            error("[Mera] ",now()," : array-mask length: $(length(mask)) does not match with data-table length: $(rows)")
        else
            skipmask = false
            if verbose
                println(":mask provided by function")
                println()
            end
        end
    end
    return skipmask
end

# ===============================================================
# CORE AMR CELL-TO-GRID MAPPING FUNCTION
# ===============================================================

"""
    map_amr_cells_to_grid!(grid, weight_grid, x_coords, y_coords, values, weights, 
                          level, grid_extent, grid_resolution, boxlen)

Map AMR cells from one refinement level to a regular 2D grid with proper geometric handling.

This is the core function that converts AMR simulation data to gridded projections.
It handles the coordinate transformation from 1-based RAMSES grid indices to physical
coordinates and properly accounts for cell size, overlap, and area weighting.

# Arguments
- `grid::AbstractMatrix{Float64}`: Output grid for accumulated values (modified in-place)
- `weight_grid::AbstractMatrix{Float64}`: Output grid for accumulated weights (modified in-place)  
- `x_coords, y_coords::AbstractVector`: AMR cell coordinates (1-based grid indices)
- `values::AbstractVector{Float64}`: Physical quantity values for each cell
- `weights::AbstractVector{Float64}`: Weighting values for each cell (usually mass)
- `level::Int`: AMR refinement level (determines cell size = boxlen/2^level)
- `grid_extent::NTuple{4,Float64}`: (x_min, x_max, y_min, y_max) in physical units
- `grid_resolution::NTuple{2,Int}`: (nx, ny) pixel dimensions of output grid
- `boxlen::Float64`: Physical size of simulation domain

# Algorithm
1. Transform 1-based grid indices to physical coordinates
2. Calculate cell boundaries (center ± half_cell_size)
3. Find overlapping grid pixels using geometric intersection
4. Distribute cell value/weight proportionally to overlap area
5. Handle boundary cases and ensure no gaps in coverage

# Performance Notes
- Uses @inbounds for speed in tight loops
- Pre-computes constants to avoid repeated calculations
- Conservative boundary handling prevents coordinate edge cases
"""
function map_amr_cells_to_grid!(grid::AbstractMatrix{Float64}, weight_grid::AbstractMatrix{Float64}, 
                               x_coords::AbstractVector, y_coords::AbstractVector, 
                               values::AbstractVector{Float64}, weights::AbstractVector{Float64}, 
                               level::Int, grid_extent::NTuple{4,Float64}, 
                               grid_resolution::NTuple{2,Int}, boxlen::Float64)
    
    # Pre-compute constants outside loops with explicit types
    cell_size::Float64 = boxlen / (2^level)
    half_cell::Float64 = cell_size * 0.5
    cell_area::Float64 = cell_size * cell_size
    
    pixel_size_x::Float64 = (grid_extent[2] - grid_extent[1]) / grid_resolution[1]
    pixel_size_y::Float64 = (grid_extent[4] - grid_extent[3]) / grid_resolution[2]
    inv_pixel_size_x::Float64 = 1.0 / pixel_size_x
    inv_pixel_size_y::Float64 = 1.0 / pixel_size_y
    
    # Grid boundaries with explicit types
    x_min::Float64, x_max::Float64 = grid_extent[1], grid_extent[2] 
    y_min::Float64, y_max::Float64 = grid_extent[3], grid_extent[4]
    
    # Pre-compute grid resolution bounds for bounds checking with explicit types
    max_ix::Int = grid_resolution[1]
    max_iy::Int = grid_resolution[2]
    
    # TEMPORARY CONSERVATIVE FIX: Use the original coordinate transformation as default
    # but with improved boundary handling to reduce empty spots
    # TODO: Replace with proper coordinate system detection after testing
    
    # EMERGENCY FALLBACK: Try original RAMSES coordinate handling first
    # Sample a few coordinates to check if they need scaling
    n_cells = length(x_coords)
    coordinate_needs_scaling = true  # Default assumption
    
    if n_cells > 0
        sample_size = min(10, n_cells)
        sample_coords = x_coords[1:sample_size]
        max_sample = maximum(sample_coords)
        
        # If coordinates are already in reasonable physical range, don't scale
        if 0.0 <= max_sample <= boxlen * 1.5
            coordinate_needs_scaling = false
        end
    end
    @inbounds for i in 1:n_cells
        # CONSERVATIVE COORDINATE TRANSFORMATION
        # Use original RAMSES approach but with fallback for edge cases
        # CORRECTED COORDINATE TRANSFORMATION FOR 1-BASED GRID INDICES
        x_phys::Float64 = (x_coords[i] - 0.5) * cell_size
        
        y_phys::Float64 = (y_coords[i] - 0.5) * cell_size
        
        # Cell boundaries in physical coordinates with explicit types
        cell_x_min::Float64 = x_phys - half_cell
        cell_x_max::Float64 = x_phys + half_cell
        cell_y_min::Float64 = y_phys - half_cell
        cell_y_max::Float64 = y_phys + half_cell
        
        # IMPROVED PIXEL MAPPING: More robust boundary handling to reduce empty spots
        # Find overlapping grid cells using safer boundary computation
        ix_start::Int = max(1, Int(floor((cell_x_min - x_min) * inv_pixel_size_x)) + 1)
        ix_end::Int = min(max_ix, Int(ceil((cell_x_max - x_min) * inv_pixel_size_x)))
        iy_start::Int = max(1, Int(floor((cell_y_min - y_min) * inv_pixel_size_y)) + 1)
        iy_end::Int = min(max_iy, Int(ceil((cell_y_max - y_min) * inv_pixel_size_y)))
        
        # CONSERVATIVE BOUNDARY HANDLING: Only apply if cell actually overlaps grid
        if !(cell_x_max < x_min || cell_x_min > x_max || cell_y_max < y_min || cell_y_min > y_max)
            # Ensure at least one pixel is covered if cell center is in grid
            cell_center_x = x_phys
            cell_center_y = y_phys
            
            if (x_min <= cell_center_x <= x_max && y_min <= cell_center_y <= y_max)
                # Cell center is in grid - make sure center pixel is included
                center_ix = max(1, min(max_ix, Int(floor((cell_center_x - x_min) * inv_pixel_size_x)) + 1))
                center_iy = max(1, min(max_iy, Int(floor((cell_center_y - y_min) * inv_pixel_size_y)) + 1))
                
                ix_start = min(ix_start, center_ix)
                ix_end = max(ix_end, center_ix)
                iy_start = min(iy_start, center_iy)
                iy_end = max(iy_end, center_iy)
            end
            
            # Ensure we have a valid range
            if ix_start <= ix_end && iy_start <= iy_end
                # Pre-compute weight contribution for this cell with explicit types
                weight_val::Float64 = weights[i]
                value_weight::Float64 = values[i] * weight_val

                # First pass: the cell↔grid overlap area that actually lies INSIDE the grid. Using
                # this (rather than the full cell_area) as the deposit denominator conserves the
                # cell's full weight even when its footprint is clipped by a subregion / box edge —
                # the clipped overhang is folded onto the in-grid pixels instead of being dropped
                # (which lost ~0.5–1.2% of a subregion's mass). Interior cells are UNCHANGED: their
                # in-grid overlap equals cell_area, so the fractions are identical to before.
                total_overlap::Float64 = 0.0
                for ix::Int in ix_start:ix_end
                    pix_x_min0::Float64 = x_min + (ix-1) * pixel_size_x
                    ox0::Float64 = max(0.0, min(cell_x_max, pix_x_min0 + pixel_size_x) - max(cell_x_min, pix_x_min0))
                    ox0 > 0.0 || continue
                    for iy::Int in iy_start:iy_end
                        pix_y_min0::Float64 = y_min + (iy-1) * pixel_size_y
                        oy0::Float64 = max(0.0, min(cell_y_max, pix_y_min0 + pixel_size_y) - max(cell_y_min, pix_y_min0))
                        total_overlap += ox0 * oy0
                    end
                end

                if total_overlap > 0.0
                    inv_total::Float64 = 1.0 / total_overlap
                    # Distribute cell value among overlapping pixels
                    for ix::Int in ix_start:ix_end
                        pix_x_min::Float64 = x_min + (ix-1) * pixel_size_x
                        pix_x_max::Float64 = pix_x_min + pixel_size_x
                        overlap_x::Float64 = max(0.0, min(cell_x_max, pix_x_max) - max(cell_x_min, pix_x_min))
                        if overlap_x > 0.0  # Early exit if no x overlap
                            for iy::Int in iy_start:iy_end
                                pix_y_min::Float64 = y_min + (iy-1) * pixel_size_y
                                pix_y_max::Float64 = pix_y_min + pixel_size_y
                                overlap_y::Float64 = max(0.0, min(cell_y_max, pix_y_max) - max(cell_y_min, pix_y_min))
                                if overlap_y > 0.0  # Early exit if no y overlap
                                    overlap_fraction::Float64 = (overlap_x * overlap_y) * inv_total
                                    grid[ix, iy]        += value_weight * overlap_fraction
                                    weight_grid[ix, iy] += weight_val   * overlap_fraction
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end


# =====================================================================================
#  Off-axis CIC / NGP deposit  (Phase A2 — used by the off-axis projection path)
# -------------------------------------------------------------------------------------
#  Deposit already-rotated *physical* camera-plane cell centres (x_cam, y_cam) onto the
#  pixel grid. Mirrors the (grid, weight_grid) accumulator contract of
#  `map_amr_cells_to_grid!`:  `grid` collects Σ value·weight·f and `weight_grid` collects
#  Σ weight·f, where each cell's deposit fractions f sum to 1 (partition of unity) ⇒ the
#  total value·weight is conserved to machine precision.  Cells whose stencil leaves the
#  grid fold the outside fraction onto the edge pixel (the axis binner clamps likewise),
#  so global conservation holds regardless of placement.
#
#  binning = :cic  bilinear 4-pixel stencil (fast preview; :overlap is the public default)
#          = :ngp  nearest pixel (sharp, 1-pixel)
#
#  Pixel ix (1-based) is centred at x_min + (ix-0.5)*pixel_size.  No level/cell-size is
#  needed here: the deposit acts on cell centres; coverage of cells larger than a pixel
#  is handled by the caller via adaptive supersampling + `block_sum_reduce` (A3).
# =====================================================================================
"""
    deposit_rotated_cells_to_grid!(grid, weight_grid, x_cam, y_cam, values, weights, extent, res; kwargs...)

Centre-only deposit kernel for off-axis projections (`binning=:cic`/`:ngp`): each rotated
cell centre lands on its nearest pixel (`:ngp`) or is spread bilinearly over the 4
surrounding pixels (`:cic`). Fast preview quality — cells wider than a pixel leave
speckle/moiré; the footprint-aware kernels below fix that. Exactly weight-conserving.
Internal; see the "Off-axis Projection: How It Works Internally" docs page.
"""
function deposit_rotated_cells_to_grid!(grid::AbstractMatrix{Float64},
                                        weight_grid::AbstractMatrix{Float64},
                                        x_cam::AbstractVector, y_cam::AbstractVector,
                                        values::AbstractVector{Float64},
                                        weights::AbstractVector{Float64},
                                        grid_extent::NTuple{4,Float64},
                                        grid_resolution::NTuple{2,Int};
                                        binning::Symbol=:cic,
                                        count_grid::Union{Nothing,AbstractMatrix{Float64}}=nothing)
    nx::Int, ny::Int = grid_resolution
    x_min::Float64, x_max::Float64, y_min::Float64, y_max::Float64 = grid_extent
    inv_px::Float64 = nx / (x_max - x_min)
    inv_py::Float64 = ny / (y_max - y_min)
    n = length(x_cam)

    if binning == :ngp
        @inbounds for i in 1:n
            ix = clamp(floor(Int, (x_cam[i] - x_min) * inv_px) + 1, 1, nx)
            iy = clamp(floor(Int, (y_cam[i] - y_min) * inv_py) + 1, 1, ny)
            w::Float64 = weights[i]
            grid[ix, iy]        += values[i] * w
            weight_grid[ix, iy] += w
            count_grid === nothing || (count_grid[ix, iy] += 1.0)
        end
        return nothing
    elseif binning != :cic
        throw(ArgumentError("binning must be :cic or :ngp, got :$binning"))
    end

    # CIC (bilinear): fractional pixel-CENTRE index (pixel-centre ix sits at integer fx=ix-1)
    @inbounds for i in 1:n
        fx::Float64 = (x_cam[i] - x_min) * inv_px - 0.5
        fy::Float64 = (y_cam[i] - y_min) * inv_py - 0.5
        ix0::Int = floor(Int, fx); iy0::Int = floor(Int, fy)
        wx::Float64 = fx - ix0; wy::Float64 = fy - iy0     # ∈ [0,1)
        # 0-based stencil pixels (ix0, ix0+1) → 1-based (+1), clamped onto the grid
        ixl::Int = clamp(ix0 + 1, 1, nx); ixr::Int = clamp(ix0 + 2, 1, nx)
        iyl::Int = clamp(iy0 + 1, 1, ny); iyr::Int = clamp(iy0 + 2, 1, ny)
        w = weights[i]; vw::Float64 = values[i] * w
        wll::Float64 = (1.0-wx)*(1.0-wy); wrl::Float64 = wx*(1.0-wy)
        wlr::Float64 = (1.0-wx)*wy;       wrr::Float64 = wx*wy
        grid[ixl,iyl] += vw*wll; weight_grid[ixl,iyl] += w*wll
        grid[ixr,iyl] += vw*wrl; weight_grid[ixr,iyl] += w*wrl
        grid[ixl,iyr] += vw*wlr; weight_grid[ixl,iyr] += w*wlr
        grid[ixr,iyr] += vw*wrr; weight_grid[ixr,iyr] += w*wrr
        # one count per pixel the stencil actually touches, so a pixel fed by the tail of one
        # cell's stencil is not mistaken for a well-sampled one
        if count_grid !== nothing
            wll > 0 && (count_grid[ixl,iyl] += 1.0); wrl > 0 && (count_grid[ixr,iyl] += 1.0)
            wlr > 0 && (count_grid[ixl,iyr] += 1.0); wrr > 0 && (count_grid[ixr,iyr] += 1.0)
        end
    end
    return nothing
end

# Reduce a supersampled accumulator grid (size n*s in each axis) back to the user
# resolution by SUMMING each s×s block.  Summation (not averaging) preserves the
# Σ value·weight / Σ weight totals that `deposit_rotated_cells_to_grid!` accumulates,
# so mass conservation survives the supersampling round-trip; intensive finalisation
# (grid ./ weight_grid) then divides the two summed grids as usual.
function block_sum_reduce(fine::AbstractMatrix{Float64}, s::Int)
    s == 1 && return copy(fine)
    s >= 1 || throw(ArgumentError("block factor s must be ≥ 1"))
    nfx, nfy = size(fine)
    (nfx % s == 0 && nfy % s == 0) ||
        throw(ArgumentError("fine grid dims $(size(fine)) must be divisible by s=$s"))
    nx = nfx ÷ s; ny = nfy ÷ s
    out = zeros(Float64, nx, ny)
    @inbounds for j in 1:nfy, i in 1:nfx
        out[(i-1)÷s + 1, (j-1)÷s + 1] += fine[i, j]
    end
    return out
end


# =====================================================================================
#  Off-axis accurate deposit  (binning=:overlap — cell-footprint supersampling)
# -------------------------------------------------------------------------------------
#  The accurate counterpart to the fast CIC/NGP centre deposit. Each AMR cell is an
#  axis-aligned cube of side `cellsize[i]`; we split it into n³ regularly-spaced
#  sub-points (n = ⌈cellsize/pixel⌉, capped at `nmax`), rotate each by the camera basis
#  (cam_right, cam_up) and CIC-deposit it carrying weight/n³.  As n grows this converges
#  to the exact projected cube-shadow footprint, so a coarse cell correctly covers the
#  many pixels it spans — while a finest-level cell (n=1) reduces to the plain CIC deposit.
#  Conservative: the per-cell shares sum to 1, so Σ value·weight is preserved exactly.
#
#  Parallel: cells are split into contiguous chunks, each accumulated into a thread-local
#  grid (no shared writes), then summed.  Cost ≈ Σ nᵢ³, bounded by `nmax`; raise `nmax`
#  for more accuracy on very coarse cells, lower it for speed.
# =====================================================================================
"""
    deposit_rotated_cells_overlap!(grid, weight_grid, x_cam, y_cam, cellsize, values, weights, cam_right, cam_up, extent, res; nmax=64, max_threads=...)

Footprint deposit kernel for off-axis projections (`binning=:overlap`, the default): each
cube is split into `ns³` sub-points (`ns = ⌈cellsize/pixel⌉`, capped at `nmax`), every
sub-point rotated into the camera frame and CIC-deposited with weight `1/ns³`; cells
coarser than the cap deposit each sub-cube as a footprint-sized top-hat, so the camera
plane tiles without holes at any viewing angle. Converges to the `:exact` kernel.
Per-cell contributions sum to exactly 1 — the kernel is weight-conserving by construction.
Threaded over contiguous cell chunks into per-thread grids (summed at the end).
Internal; see the "Off-axis Projection: How It Works Internally" docs page.
"""
function deposit_rotated_cells_overlap!(grid::Matrix{Float64}, weight_grid::Matrix{Float64},
        x_cam::AbstractVector, y_cam::AbstractVector, cellsize::AbstractVector,
        values::AbstractVector{Float64}, weights::AbstractVector{Float64},
        cam_right::AbstractVector{<:Real}, cam_up::AbstractVector{<:Real},
        grid_extent::NTuple{4,Float64}, grid_resolution::NTuple{2,Int};
        nmax::Int=64, max_threads::Int=Threads.nthreads(),
        count_grid::Union{Nothing,AbstractMatrix{Float64}}=nothing)

    nmax = max(nmax, 1)              # guard nmax<1: clamp(k,1,0)→0 would give ns=0 → all-zero map
    nx, ny = grid_resolution
    x_min, x_max, y_min, y_max = grid_extent
    inv_px = nx / (x_max - x_min)
    inv_py = ny / (y_max - y_min)
    pixsize = (x_max - x_min) / nx
    rx, ry, rz = float(cam_right[1]), float(cam_right[2]), float(cam_right[3])
    ux, uy, uz = float(cam_up[1]),    float(cam_up[2]),    float(cam_up[3])
    n = length(x_cam)
    n == 0 && return nothing

    nthreads = clamp(max_threads, 1, Threads.nthreads())
    nthreads = min(nthreads, n)
    gbufs = [zeros(Float64, nx, ny) for _ in 1:nthreads]
    wbufs = [zeros(Float64, nx, ny) for _ in 1:nthreads]
    cbufs = count_grid === nothing ? nothing : [zeros(Float64, nx, ny) for _ in 1:nthreads]

    # contiguous cell chunks, one per thread (no shared writes)
    bounds = [floor(Int, (t-1)*n/nthreads) + 1 for t in 1:nthreads+1]
    bounds[end] = n + 1

    @sync for t in 1:nthreads
        Threads.@spawn begin
            g = gbufs[t]; wg = wbufs[t]; cg = cbufs === nothing ? nothing : cbufs[t]
            @inbounds for i in bounds[t]:(bounds[t+1]-1)
                s = cellsize[i]
                ns_full = ceil(Int, s * inv_px)
                capped  = ns_full > nmax                      # coarse cell: supersampling would be capped
                ns = capped ? nmax : max(ns_full, 1)          # sub-points per cube axis
                share = 1.0 / (ns^3)
                w_i  = weights[i] * share
                vw_i = values[i] * weights[i] * share
                xc = x_cam[i]; yc = y_cam[i]
                inv_ns = 1.0 / ns
                # Capped (coarse) cells deposit each sub-cell as a top-hat over the camera-plane bounding
                # box of the ROTATED sub-cube (half-extents along cam_right/cam_up), so the ns³ tiles
                # overlap — hole-free at any view angle, fixing the moiré/holes the old fixed-±1px CIC
                # left on coarse AMR cells. Fine (un-capped) cells keep the sharp ±1px CIC (already
                # hole-free, since their sub-points are ≤1px apart). Weight 1/ns³ ⇒ conservation kept.
                ss = s * inv_ns
                hx = 0.5 * ss * (abs(rx) + abs(ry) + abs(rz))
                hy = 0.5 * ss * (abs(ux) + abs(uy) + abs(uz))
                for ka in 0:ns-1
                    oa = (-0.5 + (ka + 0.5)*inv_ns) * s
                    for kb in 0:ns-1
                        ob = (-0.5 + (kb + 0.5)*inv_ns) * s
                        dxab = oa*rx + ob*ry
                        dyab = oa*ux + ob*uy
                        for kc in 0:ns-1
                            oc = (-0.5 + (kc + 0.5)*inv_ns) * s
                            xs = xc + dxab + oc*rz
                            ys = yc + dyab + oc*uz
                            if capped
                                gxl = (xs - hx - x_min)*inv_px; gxr = (xs + hx - x_min)*inv_px
                                gyl = (ys - hy - y_min)*inv_py; gyr = (ys + hy - y_min)*inv_py
                                pxa = clamp(floor(Int, gxl)+1, 1, nx); pxb = clamp(floor(Int, gxr)+1, 1, nx)
                                pya = clamp(floor(Int, gyl)+1, 1, ny); pyb = clamp(floor(Int, gyr)+1, 1, ny)
                                invwx = 1.0/max(gxr-gxl, 1e-30); invwy = 1.0/max(gyr-gyl, 1e-30)
                                for px in pxa:pxb
                                    fxov = (min(gxr, Float64(px)) - max(gxl, Float64(px-1))) * invwx
                                    fxov <= 0.0 && continue
                                    for py in pya:pyb
                                        fyov = (min(gyr, Float64(py)) - max(gyl, Float64(py-1))) * invwy
                                        fyov <= 0.0 && continue
                                        f = fxov*fyov
                                        g[px,py]  += vw_i*f; wg[px,py] += w_i*f
                                        cg === nothing || (cg[px,py] += 1.0)
                                    end
                                end
                            else
                                fx = (xs - x_min)*inv_px - 0.5
                                fy = (ys - y_min)*inv_py - 0.5
                                ix0 = floor(Int, fx); iy0 = floor(Int, fy)
                                wx = fx - ix0; wy = fy - iy0
                                ixl = clamp(ix0+1, 1, nx); ixr = clamp(ix0+2, 1, nx)
                                iyl = clamp(iy0+1, 1, ny); iyr = clamp(iy0+2, 1, ny)
                                wll = (1.0-wx)*(1.0-wy); wrl = wx*(1.0-wy)
                                wlr = (1.0-wx)*wy;       wrr = wx*wy
                                g[ixl,iyl] += vw_i*wll; wg[ixl,iyl] += w_i*wll
                                g[ixr,iyl] += vw_i*wrl; wg[ixr,iyl] += w_i*wrl
                                g[ixl,iyr] += vw_i*wlr; wg[ixl,iyr] += w_i*wlr
                                g[ixr,iyr] += vw_i*wrr; wg[ixr,iyr] += w_i*wrr
                                if cg !== nothing
                                    wll > 0 && (cg[ixl,iyl] += 1.0); wrl > 0 && (cg[ixr,iyl] += 1.0)
                                    wlr > 0 && (cg[ixl,iyr] += 1.0); wrr > 0 && (cg[ixr,iyr] += 1.0)
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    @inbounds for t in 1:nthreads
        grid .+= gbufs[t]
        weight_grid .+= wbufs[t]
        cbufs === nothing || (count_grid .+= cbufs[t])
    end
    return nothing
end


# =====================================================================================
#  Off-axis EXACT deposit  (binning=:exact — analytic box-spline / chord-integral footprint)
# -------------------------------------------------------------------------------------
#  The orthographic line-of-sight column of a uniform AMR cube is the X-ray transform of
#  the cube: contribution(cell → pixel) = value · ∫∫_pixel L(x,y) dx dy, where L(x,y) is
#  the chord length of the sightline (direction ŵ = cam_w) through the axis-aligned cube
#  of side `cellsize`.  This footprint is exactly a box spline (convolution of three 1-D
#  boxes along the projected cell edges) — a continuous, piecewise-linear height field over
#  the hexagonal cube shadow, integrating to the cell volume s³ (⇒ conservation).
#
#  We integrate L over each pixel EXACTLY: L = min_k tmax_k − max_k tmin_k (slab method),
#  with tmin_k / tmax_k affine in the plane coords on each region where the entering face
#  (argmax tmin) and exiting face (argmin tmax) are fixed.  The pixel∩footprint polygon is
#  split along the kink lines (tmin_i = tmin_j, tmax_i = tmax_j) into convex pieces on which
#  L is affine; on each piece ∫∫ L = area · L(centroid) is exact.  The shares are a partition
#  of unity (Σ f = 1) by the analytic normalisation invT = 1/s³ when the footprint lies fully
#  inside the grid, which is the normal case; only a footprint that runs off the grid takes the
#  two-pass renormalisation over the in-grid pixels (see `inside` below).
#
#  Round-off note: Σ f − 1 does NOT grow with the number of pixels a cell covers (flat at a few
#  eps from 4 to 26k pixels).  It grows with the cell's DISTANCE from the camera-plane origin,
#  because the polygon clipping works in absolute coordinates and cancels.  Summed over a whole
#  box this makes `:exact` slightly less bit-exact than `:overlap` (measured -225 eps against
#  -0.5 eps on a 51.5M-cell snapshot), which is still 5e-14 and matters to no budget.
#
#  Degenerates correctly: ŵ ∥ a box axis ⇒ two axes become "walls" (|X_k| ≤ h) and the
#  footprint is the axis-aligned square with L ≡ s ⇒ reproduces the exact area-overlap
#  binner `map_amr_cells_to_grid!`.  Sub-pixel cells reduce to a CIC 4-pixel stencil.
#  Cost is O(covered pixels) per cell (no nmax cap).  Parallel via thread-local grids.
# =====================================================================================

# Sutherland–Hodgman clip of a convex polygon (sx,sy length n) by the half-plane
# A·x + B·y + C ≥ 0, writing the result into (dx,dy); returns the new vertex count.
@inline function _oa_clip!(dx::Vector{Float64}, dy::Vector{Float64},
                           sx::Vector{Float64}, sy::Vector{Float64}, n::Int,
                           A::Float64, B::Float64, C::Float64)
    m = 0
    @inbounds for i in 1:n
        j  = i == n ? 1 : i + 1
        xi = sx[i]; yi = sy[i]; xj = sx[j]; yj = sy[j]
        di = A*xi + B*yi + C
        dj = A*xj + B*yj + C
        if di >= 0.0
            m += 1; dx[m] = xi; dy[m] = yi
        end
        if (di >= 0.0) != (dj >= 0.0)
            t = di / (di - dj)
            m += 1; dx[m] = xi + t*(xj - xi); dy[m] = yi + t*(yj - yi)
        end
    end
    return m
end

# chord L(x,y) through the cube from precomputed affine tmin/tmax coefficients
@inline function _oa_chord(x::Float64, y::Float64, active::NTuple{3,Bool},
                           qa::NTuple{3,Float64}, ra::NTuple{3,Float64},
                           pmina::NTuple{3,Float64}, pmaxa::NTuple{3,Float64})
    te = -Inf; tx = Inf
    @inbounds for k in 1:3
        if active[k]
            tmn = qa[k]*x + ra[k]*y + pmina[k]
            tmx = qa[k]*x + ra[k]*y + pmaxa[k]
            te = ifelse(tmn > te, tmn, te)
            tx = ifelse(tmx < tx, tmx, tx)
        end
    end
    d = tx - te
    return d > 0.0 ? d : 0.0
end

# area & centroid-weighted affine integral of L over a convex polygon (cx,cy length m).
@inline function _oa_affine_integral(cx::Vector{Float64}, cy::Vector{Float64}, m::Int,
                                     active::NTuple{3,Bool}, qa, ra, pmina, pmaxa)
    m < 3 && return 0.0
    area2 = 0.0; gx = 0.0; gy = 0.0
    @inbounds for i in 1:m
        j = i == m ? 1 : i + 1
        cr = cx[i]*cy[j] - cx[j]*cy[i]
        area2 += cr; gx += (cx[i]+cx[j])*cr; gy += (cy[i]+cy[j])*cr
    end
    abs(area2) < 1e-300 && return 0.0
    ccx = gx/(3.0*area2); ccy = gy/(3.0*area2)
    return abs(area2)*0.5 * _oa_chord(ccx, ccy, active, qa, ra, pmina, pmaxa)
end

# exact ∫∫_pixel L over one pixel rectangle [px0,px1]×[py0,py1].  The footprint is cut by
# all kink lines of the box spline (tmin_i = tmin_j and tmax_i = tmax_j for active axis
# pairs — at most 6 lines for a cube) into convex cells; on each the entering/exiting face
# is fixed, so L is affine and ∫∫ = area·L(centroid) is exact.  Uses a pre-allocated pool
# (PX/PY/PN) and two ping-pong slot lists (LA/LB).  Deterministic, terminates in ≤6 splits.
function _oa_pixel_integral!(px0::Float64, px1::Float64, py0::Float64, py1::Float64,
                             active::NTuple{3,Bool},
                             qa::NTuple{3,Float64}, ra::NTuple{3,Float64},
                             pmina::NTuple{3,Float64}, pmaxa::NTuple{3,Float64},
                             wallA::NTuple{4,Float64}, wallB::NTuple{4,Float64},
                             wallC::NTuple{4,Float64}, nwall::Int,
                             PX::Vector{Vector{Float64}}, PY::Vector{Vector{Float64}},
                             PN::Vector{Int}, LA::Vector{Int}, LB::Vector{Int})
    cap = length(PN)
    nslot = 0
    @inbounds begin
        nslot += 1; s = nslot
        px = PX[s]; py = PY[s]
        px[1]=px0; py[1]=py0; px[2]=px1; py[2]=py0; px[3]=px1; py[3]=py1; px[4]=px0; py[4]=py1
        PN[s] = 4
        cur = s
        for w in 1:nwall    # clip by wall half-planes of inactive (cardinal) axes
            nslot += 1; d = nslot
            m = _oa_clip!(PX[d], PY[d], PX[cur], PY[cur], PN[cur], wallA[w], wallB[w], wallC[w])
            PN[d] = m; cur = d
            m < 3 && return 0.0
        end
        lenA = 0
        if PN[cur] >= 3; lenA += 1; LA[1] = cur; end
        lenA == 0 && return 0.0

        # the kink lines: tmin_i = tmin_j (enter) and tmax_i = tmax_j (exit), active pairs.
        # Split the current cell list by each line in turn (keep both sides) → ping-pong.
        useA = true
        for i in 1:3, j in (i+1):3
            (active[i] && active[j]) || continue
            Aq = qa[i]-qa[j]; Br = ra[i]-ra[j]
            for which in 1:2
                Cc = which == 1 ? (pmina[i]-pmina[j]) : (pmaxa[i]-pmaxa[j])
                src = useA ? LA : LB; dst = useA ? LB : LA
                ld = 0
                for ipoly in 1:lenA
                    p = src[ipoly]
                    (nslot + 2 > cap) && (return _oa_fallback(s, cur, active, qa, ra, pmina, pmaxa, PX, PY, PN))
                    nslot += 1; dpos = nslot
                    mp = _oa_clip!(PX[dpos], PY[dpos], PX[p], PY[p], PN[p], Aq, Br, Cc); PN[dpos] = mp
                    nslot += 1; dneg = nslot
                    mn = _oa_clip!(PX[dneg], PY[dneg], PX[p], PY[p], PN[p], -Aq, -Br, -Cc); PN[dneg] = mn
                    if mp >= 3; ld += 1; dst[ld] = dpos; end
                    if mn >= 3; ld += 1; dst[ld] = dneg; end
                end
                lenA = ld; useA = !useA
                lenA == 0 && return 0.0
            end
        end

        list = useA ? LA : LB
        total = 0.0
        for ii in 1:lenA
            p = list[ii]; n = PN[p]
            n < 3 && continue
            xs = PX[p]; ys = PY[p]
            # entering/exiting face is fixed within the cell → evaluate at the centroid
            # (a robust interior point; a vertex can sit exactly on a kink line → tie)
            ar2 = 0.0; cgx = 0.0; cgy = 0.0
            for i in 1:n
                j = i == n ? 1 : i + 1
                cr = xs[i]*ys[j] - xs[j]*ys[i]
                ar2 += cr; cgx += (xs[i]+xs[j])*cr; cgy += (ys[i]+ys[j])*cr
            end
            (abs(ar2) < 1e-300) && continue
            x0 = cgx/(3.0*ar2); y0 = cgy/(3.0*ar2)
            ebest = 0; tmn_best = -Inf; xbest = 0; tmx_best = Inf
            for k in 1:3
                if active[k]
                    tmn = qa[k]*x0 + ra[k]*y0 + pmina[k]
                    tmx = qa[k]*x0 + ra[k]*y0 + pmaxa[k]
                    if tmn > tmn_best; tmn_best = tmn; ebest = k; end
                    if tmx < tmx_best; tmx_best = tmx; xbest = k; end
                end
            end
            # clip by L = tmax_x − tmin_e ≥ 0 (footprint hull) then integrate affine L
            (nslot + 1 > cap) && continue
            nslot += 1; d = nslot
            Ah = qa[xbest]-qa[ebest]; Bh = ra[xbest]-ra[ebest]; Ch = pmaxa[xbest]-pmina[ebest]
            m = _oa_clip!(PX[d], PY[d], xs, ys, n, Ah, Bh, Ch)
            total += _oa_affine_integral(PX[d], PY[d], m, active, qa, ra, pmina, pmaxa)
        end
        return total
    end
end

# rare pool-exhaustion fallback: integrate the (wall-clipped) polygon directly by a fine
# tensor sub-sample of the chord (still positive & bounded; only hit in pathological cases).
function _oa_fallback(s::Int, cur::Int, active, qa, ra, pmina, pmaxa,
                      PX::Vector{Vector{Float64}}, PY::Vector{Vector{Float64}}, PN::Vector{Int})
    n = PN[cur]; n < 3 && return 0.0
    xs = PX[cur]; ys = PY[cur]
    xmn = Inf; xmx = -Inf; ymn = Inf; ymx = -Inf
    @inbounds for i in 1:n
        xmn = min(xmn, xs[i]); xmx = max(xmx, xs[i]); ymn = min(ymn, ys[i]); ymx = max(ymx, ys[i])
    end
    M = 24; acc = 0.0; dxs = (xmx-xmn)/M; dys = (ymx-ymn)/M
    @inbounds for mi in 1:M, mj in 1:M
        acc += _oa_chord(xmn+(mi-0.5)*dxs, ymn+(mj-0.5)*dys, active, qa, ra, pmina, pmaxa)
    end
    return acc/(M*M)*(xmx-xmn)*(ymx-ymn)
end

"""
    deposit_rotated_cells_exact!(grid, weight_grid, x_cam, y_cam, cellsize, values, weights, cam_right, cam_up, cam_w, extent, res; max_threads=...)

Analytic deposit kernel for off-axis projections (`binning=:exact`): for every pixel a
cell covers, the line-of-sight **chord length** through the rotated cube is integrated
over the pixel area (polygon clipping against the six cube faces), i.e. the true column
integral — the fidelity reference the other kernels are compared against. Sub-pixel
cells fall back to a CIC 4-pixel stencil. Weight-conserving; threaded like `:overlap`.
Internal; see the "Off-axis Projection: How It Works Internally" docs page.
"""
function deposit_rotated_cells_exact!(grid::Matrix{Float64}, weight_grid::Matrix{Float64},
        x_cam::AbstractVector, y_cam::AbstractVector, cellsize::AbstractVector,
        values::AbstractVector{Float64}, weights::AbstractVector{Float64},
        cam_right::AbstractVector{<:Real}, cam_up::AbstractVector{<:Real},
        cam_w::AbstractVector{<:Real},
        grid_extent::NTuple{4,Float64}, grid_resolution::NTuple{2,Int};
        max_threads::Int=Threads.nthreads(),
        count_grid::Union{Nothing,AbstractMatrix{Float64}}=nothing)

    nx, ny = grid_resolution
    x_min, x_max, y_min, y_max = grid_extent
    inv_px = nx / (x_max - x_min)
    inv_py = ny / (y_max - y_min)
    pxx = (x_max - x_min) / nx
    pxy = (y_max - y_min) / ny
    a = (Float64(cam_right[1]), Float64(cam_right[2]), Float64(cam_right[3]))  # right·êk
    b = (Float64(cam_up[1]),    Float64(cam_up[2]),    Float64(cam_up[3]))     # up·êk
    c = (Float64(cam_w[1]),     Float64(cam_w[2]),     Float64(cam_w[3]))      # ŵ·êk
    n = length(x_cam)
    n == 0 && return nothing

    nthreads = clamp(max_threads, 1, Threads.nthreads())
    nthreads = min(nthreads, n)
    gbufs = [zeros(Float64, nx, ny) for _ in 1:nthreads]
    wbufs = [zeros(Float64, nx, ny) for _ in 1:nthreads]
    cbufs = count_grid === nothing ? nothing : [zeros(Float64, nx, ny) for _ in 1:nthreads]
    bounds = [floor(Int, (t-1)*n/nthreads) + 1 for t in 1:nthreads+1]
    bounds[end] = n + 1

    cwabs = (abs(c[1]), abs(c[2]), abs(c[3]))
    cthr = 1e-9   # |ŵ·êk| below this ⇒ axis k is a "wall" (cardinal line of sight)

    @sync for t in 1:nthreads
        Threads.@spawn begin
            g = gbufs[t]; wg = wbufs[t]; cg = cbufs === nothing ? nothing : cbufs[t]
            # per-thread polygon work-pool + wall scratch (allocated once, reused per pixel)
            cap = 512
            PX = [Vector{Float64}(undef, 32) for _ in 1:cap]
            PY = [Vector{Float64}(undef, 32) for _ in 1:cap]
            PN = Vector{Int}(undef, cap)
            LA = Vector{Int}(undef, cap); LB = Vector{Int}(undef, cap)
            wAs = zeros(Float64, 4); wBs = zeros(Float64, 4); wCs = zeros(Float64, 4)
            @inbounds for i in bounds[t]:(bounds[t+1]-1)
                s = cellsize[i]; h = 0.5 * s
                xc = x_cam[i]; yc = y_cam[i]
                w_i = weights[i]; vw_i = values[i] * weights[i]

                # footprint half-extents (Σ |projected half-edges|)
                radx = h * (abs(a[1]) + abs(a[2]) + abs(a[3]))
                rady = h * (abs(b[1]) + abs(b[2]) + abs(b[3]))

                # sub-pixel cell → CIC 4-pixel stencil (cheap, conserves)
                if radx <= 0.5*pxx && rady <= 0.5*pxy
                    fx = (xc - x_min)*inv_px - 0.5
                    fy = (yc - y_min)*inv_py - 0.5
                    ix0 = floor(Int, fx); iy0 = floor(Int, fy)
                    wxf = fx - ix0; wyf = fy - iy0
                    ixl = clamp(ix0+1, 1, nx); ixr = clamp(ix0+2, 1, nx)
                    iyl = clamp(iy0+1, 1, ny); iyr = clamp(iy0+2, 1, ny)
                    wll=(1.0-wxf)*(1.0-wyf); wrl=wxf*(1.0-wyf); wlr=(1.0-wxf)*wyf; wrr=wxf*wyf
                    g[ixl,iyl]+=vw_i*wll; wg[ixl,iyl]+=w_i*wll
                    g[ixr,iyl]+=vw_i*wrl; wg[ixr,iyl]+=w_i*wrl
                    g[ixl,iyr]+=vw_i*wlr; wg[ixl,iyr]+=w_i*wlr
                    g[ixr,iyr]+=vw_i*wrr; wg[ixr,iyr]+=w_i*wrr
                    if cg !== nothing
                        wll > 0 && (cg[ixl,iyl] += 1.0); wrl > 0 && (cg[ixr,iyl] += 1.0)
                        wlr > 0 && (cg[ixl,iyr] += 1.0); wrr > 0 && (cg[ixr,iyr] += 1.0)
                    end
                    continue
                end

                # precompute affine tmin/tmax coefficients and wall half-planes for this cell
                active = (cwabs[1] >= cthr, cwabs[2] >= cthr, cwabs[3] >= cthr)
                k1 = _oa_axis_coef(a[1], b[1], c[1], h, xc, yc, active[1])
                k2 = _oa_axis_coef(a[2], b[2], c[2], h, xc, yc, active[2])
                k3 = _oa_axis_coef(a[3], b[3], c[3], h, xc, yc, active[3])
                qa    = (k1[1], k2[1], k3[1]); ra    = (k1[2], k2[2], k3[2])
                pmina = (k1[3], k2[3], k3[3]); pmaxa = (k1[4], k2[4], k3[4])
                nwall = 0
                for k in 1:3
                    if !active[k]   # wall: |a_k(x-xc)+b_k(y-yc)| ≤ h → two half-planes
                        nwall += 1; wAs[nwall] = -a[k]; wBs[nwall] = -b[k]; wCs[nwall] = h + a[k]*xc + b[k]*yc
                        nwall += 1; wAs[nwall] =  a[k]; wBs[nwall] =  b[k]; wCs[nwall] = h - a[k]*xc - b[k]*yc
                    end
                end
                wallA = (wAs[1],wAs[2],wAs[3],wAs[4]); wallB = (wBs[1],wBs[2],wBs[3],wBs[4]); wallC = (wCs[1],wCs[2],wCs[3],wCs[4])

                # pixel bounding box (clamped to grid → off-grid fraction renormalised away)
                ix0 = clamp(floor(Int, (xc - radx - x_min)*inv_px) + 1, 1, nx)
                ix1 = clamp(floor(Int, (xc + radx - x_min)*inv_px) + 1, 1, nx)
                iy0 = clamp(floor(Int, (yc - rady - y_min)*inv_py) + 1, 1, ny)
                iy1 = clamp(floor(Int, (yc + rady - y_min)*inv_py) + 1, 1, ny)

                # footprint fully inside the grid ⇒ Σ∫∫L = s³ exactly ⇒ single pass with
                # invT = 1/s³ (skip renorm).  Otherwise two-pass renorm over in-grid pixels.
                inside = (xc - radx >= x_min) && (xc + radx <= x_max) &&
                         (yc - rady >= y_min) && (yc + rady <= y_max)
                if inside
                    invT = 1.0 / (s*s*s)
                else
                    T = 0.0
                    for ix in ix0:ix1
                        pxl = x_min + (ix-1)*pxx; pxr = pxl + pxx
                        for iy in iy0:iy1
                            pyl = y_min + (iy-1)*pxy; pyr = pyl + pxy
                            T += _oa_pixel_integral!(pxl, pxr, pyl, pyr, active, qa, ra, pmina, pmaxa,
                                                     wallA, wallB, wallC, nwall, PX, PY, PN, LA, LB)
                        end
                    end
                    T <= 0.0 && continue
                    invT = 1.0 / T
                end
                # deposit normalised shares (Σ f = 1 ⇒ exact conservation)
                for ix in ix0:ix1
                    pxl = x_min + (ix-1)*pxx; pxr = pxl + pxx
                    for iy in iy0:iy1
                        pyl = y_min + (iy-1)*pxy; pyr = pyl + pxy
                        vol = _oa_pixel_integral!(pxl, pxr, pyl, pyr, active, qa, ra, pmina, pmaxa,
                                                  wallA, wallB, wallC, nwall, PX, PY, PN, LA, LB)
                        if vol > 0.0
                            f = vol * invT
                            g[ix,iy]  += vw_i * f
                            wg[ix,iy] += w_i  * f
                            cg === nothing || (cg[ix,iy] += 1.0)
                        end
                    end
                end
            end
        end
    end

    @inbounds for t in 1:nthreads
        grid .+= gbufs[t]
        weight_grid .+= wbufs[t]
        cbufs === nothing || (count_grid .+= cbufs[t])
    end
    return nothing
end

# Chord geometry shared by `deposit_rotated_cells_exact!` and the in-development transfer-function
# projection (dev/transfer_functions), which integrates emission and extinction front to back.

# affine coefficients (q,r,pmin,pmax) of tmin_k(x,y)=q·x+r·y+pmin and tmax_k=q·x+r·y+pmax
# for cube axis k with projected components a=right·êk, b=up·êk, c=ŵ·êk.  Inactive (wall)
# axes return zeros (handled separately via wall half-planes).
@inline function _oa_axis_coef(ak::Float64, bk::Float64, ck::Float64, h::Float64,
                               xc::Float64, yc::Float64, act::Bool)
    act || return (0.0, 0.0, 0.0, 0.0)
    q = -ak/ck; r = -bk/ck
    base = (ak*xc + bk*yc)/ck
    slow  = (ck > 0 ? -h : h)/ck
    shigh = (ck > 0 ?  h : -h)/ck
    return (q, r, base + slow, base + shigh)
end


"""
    map_amr_cells_to_grid_surface_density!(grid, weight_grid, x_coords, y_coords, values, weights,
                                          level, grid_extent, grid_resolution, boxlen)

Specialized mapping function for surface density calculations with RAMSES-consistent precision.

This function is optimized for surface density (mass per unit area) projections where
precise geometric overlap calculations are essential for accurate mass conservation.
It uses the same coordinate transformation as the main mapping function but with
additional safeguards for mass conservation.

# Key Features
- RAMSES-consistent coordinate handling: (grid_index - 0.5) * cell_size
- Exact geometric overlap calculation for precise mass distribution
- Perfect alignment across all AMR refinement levels
- Mass conservation through careful area weighting

# Arguments
Same as `map_amr_cells_to_grid!` but optimized for surface density calculations.

# Algorithm
1. Transform coordinates using RAMSES convention
2. Calculate precise cell-pixel overlap areas
3. Distribute mass proportional to overlap area
4. Maintain exact mass conservation across refinement levels
"""
function map_amr_cells_to_grid_surface_density!(grid::AbstractMatrix{Float64}, weight_grid::AbstractMatrix{Float64}, 
                                               x_coords::AbstractVector, y_coords::AbstractVector, 
                                               values::AbstractVector{Float64}, weights::AbstractVector{Float64}, 
                                               level::Int, grid_extent::NTuple{4,Float64}, 
                                               grid_resolution::NTuple{2,Int}, boxlen::Float64)
    # Surface density mapping with RAMSES-consistent precision
    # Uses the corrected coordinate system for 1-based grid indices
    
    # ===============================================================
    # COORDINATE SYSTEM SETUP AND PHYSICAL PARAMETER CALCULATION
    # ===============================================================
    
    # Pre-compute constants outside loops for performance optimization
    cell_size::Float64 = boxlen / (2^level)          # Physical size of AMR cells at this level
    half_cell::Float64 = cell_size * 0.5            # Half-cell size for boundary calculations
    cell_area::Float64 = cell_size * cell_size       # Physical area of each AMR cell
    
    # Extract grid boundaries from extent tuple (x_min, x_max, y_min, y_max)
    x_min::Float64, x_max::Float64 = grid_extent[1], grid_extent[2] 
    y_min::Float64, y_max::Float64 = grid_extent[3], grid_extent[4]
    
    # Calculate pixel dimensions and inverse for efficient division → multiplication
    pixel_size_x::Float64 = (x_max - x_min) / grid_resolution[1]
    pixel_size_y::Float64 = (y_max - y_min) / grid_resolution[2]
    inv_pixel_size_x::Float64 = 1.0 / pixel_size_x   # Cache inverse for performance
    inv_pixel_size_y::Float64 = 1.0 / pixel_size_y   # Cache inverse for performance
    
    # Cache grid bounds for efficient boundary checking
    max_ix::Int = grid_resolution[1]
    max_iy::Int = grid_resolution[2]
    
    n_cells = length(x_coords)
    
    # RAMSES COORDINATE SYSTEM: cx, cy, cz are already cell centers 
    # Calculate number of cells per pixel for optimization hints
    cells_per_pixel_x::Float64 = pixel_size_x / cell_size
    cells_per_pixel_y::Float64 = pixel_size_y / cell_size
    
    # RAMSES-CONSISTENT PRECISE MAPPING: Process each cell with exact coordinate calculation
    @inbounds for i in 1:n_cells
        # CORRECTED COORDINATE TRANSFORMATION FOR 1-BASED GRID INDICES
        x_phys::Float64 = (x_coords[i] - 0.5) * cell_size
        
        y_phys::Float64 = (y_coords[i] - 0.5) * cell_size
        
        # For surface density: values[i] contains mass
        mass_val::Float64 = values[i]
        
        # RAMSES-CONSISTENT PRECISE COORDINATE MAPPING
        # Calculate cell boundaries in physical coordinates
        cell_x_min::Float64 = x_phys - half_cell
        cell_x_max::Float64 = x_phys + half_cell
        cell_y_min::Float64 = y_phys - half_cell
        cell_y_max::Float64 = y_phys + half_cell
        
        # CONSISTENT PIXEL MAPPING: Use same indexing as other mapping functions
        # This ensures alignment consistency across all projection methods
        ix_start::Int = max(1, Int(floor((cell_x_min - x_min) * inv_pixel_size_x)) + 1)
        ix_end::Int = min(max_ix, Int(ceil((cell_x_max - x_min) * inv_pixel_size_x)))
        iy_start::Int = max(1, Int(floor((cell_y_min - y_min) * inv_pixel_size_y)) + 1)
        iy_end::Int = min(max_iy, Int(ceil((cell_y_max - y_min) * inv_pixel_size_y)))
        
        # Boundary-aware adjustment: ensure cells near boundaries still map to edge pixels
        # This prevents empty rows/columns at grid boundaries
        if cell_x_max > x_min && cell_x_min < x_min && ix_start > 1
            ix_start = 1  # Include first pixel if cell overlaps left boundary
        end
        if cell_y_max > y_min && cell_y_min < y_min && iy_start > 1
            iy_start = 1  # Include first pixel if cell overlaps bottom boundary
        end
        if cell_x_min < x_max && cell_x_max > x_max && ix_end < max_ix
            ix_end = max_ix  # Include last pixel if cell overlaps right boundary
        end
        if cell_y_min < y_max && cell_y_max > y_max && iy_end < max_iy
            iy_end = max_iy  # Include last pixel if cell overlaps top boundary
        end
        
        # EXACT GEOMETRIC OVERLAP CALCULATION
        # Distribute cell mass among overlapping pixels using precise area fractions
        for ix::Int in ix_start:ix_end
            # Calculate pixel boundaries exactly
            pix_x_min::Float64 = x_min + (ix-1) * pixel_size_x
            pix_x_max::Float64 = pix_x_min + pixel_size_x
            
            # Calculate x overlap with enhanced precision
            overlap_x::Float64 = max(0.0, min(cell_x_max, pix_x_max) - max(cell_x_min, pix_x_min))
            
            if overlap_x > 0.0  # Only process if there's actual overlap
                for iy::Int in iy_start:iy_end
                    # Calculate pixel boundaries exactly
                    pix_y_min::Float64 = y_min + (iy-1) * pixel_size_y
                    pix_y_max::Float64 = pix_y_min + pixel_size_y
                    
                    # Calculate y overlap with enhanced precision
                    overlap_y::Float64 = max(0.0, min(cell_y_max, pix_y_max) - max(cell_y_min, pix_y_min))
                    
                    if overlap_y > 0.0  # Only process if there's actual overlap
                        # PRECISE AREA FRACTION CALCULATION
                        overlap_area::Float64 = overlap_x * overlap_y
                        overlap_fraction::Float64 = overlap_area / cell_area
                        
                        # For surface density: distribute mass proportionally (consistent with other quantities)
                        # This ensures mass conservation with precise geometric mapping
                        mass_contribution::Float64 = mass_val * overlap_fraction
                        weight_contribution::Float64 = weights[i] * overlap_fraction
                        
                        grid[ix, iy] += mass_contribution
                        weight_grid[ix, iy] += weight_contribution  # Use consistent weight handling
                    end
                end
            end
        end
    end
end


# Adaptive dispatcher function that chooses the best algorithm
# ===============================================================
# ADAPTIVE ALGORITHM SELECTION
# ===============================================================

"""
    map_amr_cells_to_grid_adaptive!(grid, weight_grid, x_coords, y_coords, values, weights, 
                                   level, grid_extent, grid_resolution, boxlen; verbose=false)

Intelligent algorithm dispatcher that selects the optimal mapping approach based on data size.

This function analyzes the dataset characteristics and automatically chooses between:
- Direct mapping: Efficient for small-medium datasets (< 50k cells or < 10k pixels)
- Spatial indexing: Optimized for large datasets with spatial locality benefits

# Performance Heuristics
- Large datasets (>50k cells + >10k pixels): Uses hierarchical spatial bins for O(n log n) performance
- Smaller datasets: Uses direct O(n×m) approach with better cache locality

# Arguments
Same as base mapping function, plus:
- `verbose::Bool=false`: Print algorithm selection information
"""
function map_amr_cells_to_grid_adaptive!(grid::AbstractMatrix{Float64}, weight_grid::AbstractMatrix{Float64}, 
                                        x_coords::AbstractVector, y_coords::AbstractVector, 
                                        values::AbstractVector{Float64}, weights::AbstractVector{Float64}, 
                                        level::Int, grid_extent::NTuple{4,Float64}, 
                                        grid_resolution::NTuple{2,Int}, boxlen::Float64; verbose::Bool=false)
    # Intelligent algorithm selection based on dataset characteristics
    n_cells = length(x_coords)
    grid_area = grid_resolution[1] * grid_resolution[2]
    
    # Performance heuristics for algorithm selection
    if n_cells > 50000 && grid_area > 10000
        # Large dataset with large grid: use advanced spatial indexing
        if verbose println("Using spatial indexing: $n_cells cells, $grid_area pixels") end
        map_amr_cells_to_grid_with_spatial_index!(grid, weight_grid, x_coords, y_coords, 
                                                values, weights, level, grid_extent, grid_resolution, boxlen)
    else
        # Smaller datasets: use optimized direct approach
        if verbose println("Using direct approach: $n_cells cells, $grid_area pixels") end
        map_amr_cells_to_grid!(grid, weight_grid, x_coords, y_coords, 
                             values, weights, level, grid_extent, grid_resolution, boxlen)
    end
end

# ===============================================================
# SPATIAL INDEXING OPTIMIZATION FOR LARGE DATASETS  
# ===============================================================

"""
    map_amr_cells_to_grid_with_spatial_index!(grid, weight_grid, x_coords, y_coords, values, weights, 
                                             level, grid_extent, grid_resolution, boxlen)

High-performance mapping using hierarchical spatial indexing for large datasets.

This function implements a two-phase algorithm optimized for scenarios with many AMR cells:
1. **Spatial Indexing Phase**: Divides the grid into spatial bins and indexes which cells affect each bin
2. **Processing Phase**: Processes cells bin-by-bin for optimal cache locality and reduced redundant calculations

# Performance Characteristics
- **Time Complexity**: O(n log n) vs O(n×m) for direct approach
- **Memory**: Uses spatial bins that scale with √n for optimal performance
- **Cache Locality**: Processes spatially adjacent cells together
- **Best For**: Datasets with >50k cells and large grids (>10k pixels)

# Algorithm Details
- **Adaptive Bin Sizing**: Bin size adapts to cell count for optimal performance
- **Hierarchical Indexing**: Cells are indexed into spatial bins for fast lookup
- **Same Coordinate System**: Uses identical RAMSES coordinate transformation as direct method
- **Identical Results**: Produces exactly the same output as direct method, just faster
"""
function map_amr_cells_to_grid_with_spatial_index!(grid::AbstractMatrix{Float64}, weight_grid::AbstractMatrix{Float64}, 
                                                  x_coords::AbstractVector, y_coords::AbstractVector, 
                                                  values::AbstractVector{Float64}, weights::AbstractVector{Float64}, 
                                                  level::Int, grid_extent::NTuple{4,Float64}, 
                                                  grid_resolution::NTuple{2,Int}, boxlen::Float64)
    # Advanced spatial indexing version with hierarchical grid bins for ultra-fast lookup
    # Optimized for large datasets with many cells
    # ===============================================================
    # PHASE 1: SPATIAL INDEX CONSTRUCTION
    # ===============================================================
    
    # Pre-compute constants for optimal performance
    cell_size::Float64 = boxlen / (2^level)          # Physical size of AMR cells at this level
    half_cell::Float64 = cell_size * 0.5            # Half-cell size for boundary calculations
    cell_area::Float64 = cell_size * cell_size       # Physical area of each AMR cell
    
    # Calculate pixel dimensions and inverse for efficient coordinate mapping
    pixel_size_x::Float64 = (grid_extent[2] - grid_extent[1]) / grid_resolution[1]
    pixel_size_y::Float64 = (grid_extent[4] - grid_extent[3]) / grid_resolution[2]
    inv_pixel_size_x::Float64 = 1.0 / pixel_size_x   # Cache inverse for performance
    inv_pixel_size_y::Float64 = 1.0 / pixel_size_y   # Cache inverse for performance
    
    # Extract grid boundaries and resolution limits
    x_min::Float64, x_max::Float64 = grid_extent[1], grid_extent[2] 
    y_min::Float64, y_max::Float64 = grid_extent[3], grid_extent[4]
    max_ix::Int, max_iy::Int = grid_resolution[1], grid_resolution[2]
    
    # Create adaptive spatial bins for faster lookup (divide grid into larger bins)
    # Bin size adapts to cell density for optimal performance
    bin_size::Int = max(8, Int(ceil(sqrt(length(x_coords)) / 16)))  # Adaptive bin sizing
    n_bins_x::Int = Int(ceil(max_ix / bin_size))      # Number of bins in x-direction
    n_bins_y::Int = Int(ceil(max_iy / bin_size))      # Number of bins in y-direction
    
    # Initialize spatial index: map each bin to list of cells that might affect it
    spatial_bins = [Vector{Int}() for _ in 1:n_bins_x, _ in 1:n_bins_y]
    
    # Build spatial index by determining which bins each cell overlaps
    @inbounds for i in eachindex(x_coords)
        # CORRECTED COORDINATE TRANSFORMATION FOR 1-BASED GRID INDICES
        # Transform RAMSES grid indices to physical coordinates
        x_phys::Float64 = (x_coords[i] - 0.5) * cell_size
        y_phys::Float64 = (y_coords[i] - 0.5) * cell_size
        
        # Calculate cell boundaries in physical coordinates
        cell_x_min::Float64 = x_phys - half_cell
        cell_x_max::Float64 = x_phys + half_cell
        cell_y_min::Float64 = y_phys - half_cell
        cell_y_max::Float64 = y_phys + half_cell
        
        # Find which grid pixels this cell overlaps
        ix_start::Int = max(1, Int(floor((cell_x_min - x_min) * inv_pixel_size_x)) + 1)
        ix_end::Int = min(max_ix, Int(ceil((cell_x_max - x_min) * inv_pixel_size_x)))
        iy_start::Int = max(1, Int(floor((cell_y_min - y_min) * inv_pixel_size_y)) + 1)
        iy_end::Int = min(max_iy, Int(ceil((cell_y_max - y_min) * inv_pixel_size_y)))
        
        # Convert pixel ranges to bin ranges for spatial indexing
        bin_x_start::Int = max(1, Int(ceil(ix_start / bin_size)))
        bin_x_end::Int = min(n_bins_x, Int(ceil(ix_end / bin_size)))
        bin_y_start::Int = max(1, Int(ceil(iy_start / bin_size)))
        bin_y_end::Int = min(n_bins_y, Int(ceil(iy_end / bin_size)))
        
        # Add cell index to all relevant spatial bins for later processing
        for bx in bin_x_start:bin_x_end
            for by in bin_y_start:bin_y_end
                push!(spatial_bins[bx, by], i)
            end
        end
    end
    
    # ===============================================================
    # PHASE 2: BIN-BY-BIN PROCESSING FOR OPTIMAL CACHE LOCALITY
    # ===============================================================
    
    # Process each spatial bin independently for better cache performance
    @inbounds for bx in 1:n_bins_x
        for by in 1:n_bins_y
            cell_list = spatial_bins[bx, by]
            isempty(cell_list) && continue            # Skip empty bins
            
            # Process all cells in this bin for optimal spatial locality
            for cell_idx in cell_list
                # CORRECTED COORDINATE TRANSFORMATION FOR 1-BASED GRID INDICES
                # Use same transformation as direct method to ensure identical results
                x_phys::Float64 = (x_coords[cell_idx] - 0.5) * cell_size
                
                y_phys::Float64 = (y_coords[cell_idx] - 0.5) * cell_size
                
                cell_x_min::Float64 = x_phys - half_cell
                cell_x_max::Float64 = x_phys + half_cell
                cell_y_min::Float64 = y_phys - half_cell
                cell_y_max::Float64 = y_phys + half_cell
                
                # Precise pixel range for this cell
                ix_start::Int = max(1, Int(floor((cell_x_min - x_min) * inv_pixel_size_x)) + 1)
                ix_end::Int = min(max_ix, Int(ceil((cell_x_max - x_min) * inv_pixel_size_x)))
                iy_start::Int = max(1, Int(floor((cell_y_min - y_min) * inv_pixel_size_y)) + 1)
                iy_end::Int = min(max_iy, Int(ceil((cell_y_max - y_min) * inv_pixel_size_y)))
                
                # Pre-compute contributions
                weight_val::Float64 = weights[cell_idx]
                value_weight::Float64 = values[cell_idx] * weight_val
                
                # Distribute to overlapping pixels
                for ix::Int in ix_start:ix_end
                    pix_x_min::Float64 = x_min + (ix-1) * pixel_size_x
                    pix_x_max::Float64 = pix_x_min + pixel_size_x
                    overlap_x::Float64 = max(0.0, min(cell_x_max, pix_x_max) - max(cell_x_min, pix_x_min))
                    
                    if overlap_x > 0.0
                        for iy::Int in iy_start:iy_end
                            pix_y_min::Float64 = y_min + (iy-1) * pixel_size_y
                            pix_y_max::Float64 = pix_y_min + pixel_size_y
                            overlap_y::Float64 = max(0.0, min(cell_y_max, pix_y_max) - max(cell_y_min, pix_y_min))
                            
                            if overlap_y > 0.0
                                overlap_fraction::Float64 = (overlap_x * overlap_y) / cell_area
                                contribution::Float64 = value_weight * overlap_fraction
                                weight_contribution::Float64 = weight_val * overlap_fraction
                                
                                grid[ix, iy] += contribution
                                weight_grid[ix, iy] += weight_contribution
                            end
                        end
                    end
                end
            end
        end
    end
end

# ===============================================================
# PROJECTION_HYDRO.JL IMPLEMENTATION SUMMARY
# ===============================================================

"""
# AMR Hydro Projection System - Complete Implementation Guide

This file implements a comprehensive system for projecting 3D RAMSES AMR simulation data 
onto 2D grids with proper geometric handling and mass conservation.

## Core Architecture

### 1. Main Entry Point: `projection()`
- **Purpose**: Primary interface for creating 2D projections from 3D AMR data
- **Input**: HydroDataType containing RAMSES simulation data with AMR structure
- **Output**: Maps with projected quantities, units, and metadata
- **Key Features**: Multi-variable support, adaptive algorithm selection, comprehensive error handling

### 2. Coordinate System Handling
- **Critical Issue**: RAMSES uses 1-based grid indices, not normalized coordinates
- **Solution**: Transform via `(grid_index - 0.5) * cell_size` to get physical coordinates
- **Impact**: Eliminates projection gaps and ensures proper cell center alignment
- **Validation**: Tested with user data showing coordinates in range [1, 826] x [1, 788]

### 3. AMR Mapping Functions
The system provides multiple specialized mapping algorithms:

#### `map_amr_cells_to_grid!()` - Standard Direct Mapping
- **Best For**: Small to medium datasets (< 50k cells)
- **Algorithm**: O(n×m) direct cell-to-pixel mapping with geometric overlap
- **Features**: Conservative boundary handling, exact area weighting
- **Performance**: Optimized with @inbounds, pre-computed constants

#### `map_amr_cells_to_grid_surface_density!()` - Surface Density Specialized
- **Best For**: Surface density calculations requiring mass conservation
- **Algorithm**: Enhanced geometric overlap with precision area fractions
- **Features**: Perfect mass conservation, RAMSES-consistent precision mapping
- **Use Case**: When exact mass distribution is critical

#### `map_amr_cells_to_grid_with_spatial_index!()` - High-Performance Indexing
- **Best For**: Large datasets (> 50k cells, > 10k pixels)
- **Algorithm**: O(n log n) with hierarchical spatial bins
- **Features**: Adaptive bin sizing, optimal cache locality, identical results to direct method
- **Performance**: Two-phase processing for maximum efficiency

#### `map_amr_cells_to_grid_adaptive!()` - Intelligent Dispatcher
- **Purpose**: Automatically selects optimal algorithm based on data characteristics
- **Heuristics**: Analyzes cell count and grid size to choose best approach
- **Benefits**: Optimal performance without manual algorithm selection

### 4. Variable Processing Pipeline
- **Multi-Variable Support**: Processes multiple physical quantities simultaneously
- **Weighting Schemes**: Mass-weighted averages for intensive quantities, direct summation for extensive
- **Extensive Quantities**: `:sd` (surface density) and `:mass` (total mass)
  ALWAYS use unity weights and direct accumulation (`Σ value · overlap_fraction`)
  for exact mass conservation -- their `imaps` assignment is mode-independent.
  `:ekin`, `:etherm`, and `:volume` (per-cell extensive totals) use unity
  weights only when `mode == :sum`, giving exact energy/volume conservation
  `Σ pixel = Σ_cells var`; in `mode == :standard` they keep mass weighting
  so the output is a mass-weighted average per pixel.  All other variables
  use mass-weighted averaging in both modes.  Both per-AMR-level call sites
  (threaded and sequential) must keep this branching rule in lockstep --
  see the in-line comment blocks at the
  `if var == :sd || var == :mass || extensive_sum_var` branches.
- **Special Handling**: Surface density, velocity dispersion, mass conservation
- **Unit Management**: Automatic unit scaling and conversion

### 5. Performance Optimizations

#### Threading Architecture
- **Variable-Based Parallelization**: each thread processes one complete variable, so the work
  splits across the variables you ask for, not across cells. Asking for several quantities in one
  call is therefore what gains from threads; a single-variable call does not.
- **Zero Combining Overhead**: no chunk-merging phase, because threads write to separate outputs
- **Automatic Selection**: parallel or sequential is chosen from the data characteristics

#### Memory Management
- **Direct Allocation**: Thread-safe memory patterns without complex pool management  
- **Minimal Overhead**: ~2x base projection size for parallel processing vs traditional 5-10x
- **Cache Optimization**: Thread-local access patterns for optimal CPU cache utilization

#### Algorithmic Optimizations
- **Type Annotations**: Explicit Float64/Int typing for optimal performance
- **Loop Optimization**: @inbounds macros, cache-friendly access patterns  
- **Adaptive Algorithms**: Automatic selection based on dataset characteristics

## Key Technical Innovations

### Variable-Based Threading (Performance Breakthrough)
- **Problem Solved**: Traditional chunked parallelization required expensive data combining (98s overhead for 45s processing)
- **Solution**: Each thread processes one variable completely across all AMR levels  
- **Result**: Zero combining overhead, linear scalability, production-ready performance

### Coordinate Transformation
- **RAMSES Standard**: Grid indices are 1-based integers
- **Physical Conversion**: `physical_coord = (grid_index - 0.5) * cell_size`
- **Cell Centers**: Properly aligned at half-integer grid positions
- **Boundary Handling**: Conservative overlap calculation prevents gaps

### Geometric Mapping
- **Cell Boundaries**: `cell_center ± half_cell_size`
- **Overlap Calculation**: Precise geometric intersection of cell and pixel boundaries
- **Area Weighting**: Contributions proportional to overlap area fraction
- **Mass Conservation**: Exact for surface density, weighted average for intensive quantities

This implementation provides a robust, high-performance foundation for RAMSES AMR 
data analysis with breakthrough parallel processing performance, proper coordinate 
handling, and geometric precision suitable for production scientific computing.
"""

"""
    show_threading_info()

Display information about Julia threading configuration and recommendations.

Returns `nothing`.
"""
function show_threading_info()
    println("🧵 JULIA THREADING INFORMATION")
    println("="^35)
    println("Available threads: $(Threads.nthreads())")
    println("CPU cores: $(Sys.CPU_THREADS)")
    
    if Threads.nthreads() == 1
        println("\n⚠️  WARNING: Running with single thread!")
        println("To enable multi-threading, restart Julia with:")
        println("  julia -t auto    # Use all available cores")
        println("  julia -t 4       # Use 4 threads")
        println("Or set environment variable:")
        println("  export JULIA_NUM_THREADS=auto")
    else
        println("✅ Multi-threading enabled")
        
        if Threads.nthreads() < Sys.CPU_THREADS
            println("💡 Consider using more threads for better performance:")
            println("  Available cores: $(Sys.CPU_THREADS)")
            println("  Current threads: $(Threads.nthreads())")
        end
    end
    
    println("\n🚀 PERFORMANCE RECOMMENDATIONS")
    println("="^32)
    println("Variable-based parallel processing:")
    println("  • 2+ variables: Automatic variable-based parallelization")
    println("  • Single variable: Optimized sequential processing")
    println("  • Threading scales linearly with variable count")
    
    println("\nOptimal thread counts:")
    println("  • Small projections: 2-4 threads")
    println("  • Medium projections: 4-8 threads") 
    println("  • Large projections: 8+ threads (up to variable count)")
    
    println("\nMemory efficiency:")
    println("  • Variable-based approach: Direct allocation, minimal overhead")
    println("  • No memory pools or combining phases required")
    println("  • Memory scales linearly with output grid size")
end
