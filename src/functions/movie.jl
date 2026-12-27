# ====================================================================================
# getmovie / savemovie — turn a projection-over-outputs into movie frames
#
#   getmovie(path, quantity; <view kwargs>)   -> MeraMovie  (a stack of 2D maps + metadata)
#   savemovie(movie, "out.gif"; …)            -> animated GIF (FileIO with ImageMagick)
#
# Builds on the timeseries machinery (one snapshot resident at a time, RAM-safe) and the
# projection engine. Frame orientation/region is whatever you pass to projection (axis-
# aligned by default, or a face_on/edge_on `los`/`up`), kept fixed across frames so the movie
# is steady. A global colour range across all frames keeps the brightness from flickering.
# ====================================================================================

"""
    MeraMovie

A stack of projected frames over a simulation's outputs, returned by [`getmovie`](@ref):
`frames` (a vector of 2D maps), the per-frame `outputs` and `times`, the map `extent`, and
the `quantity`/`unit`/`time_unit`. Write it to an animated GIF with [`savemovie`](@ref).
"""
struct MeraMovie
    frames::Vector{Matrix{Float64}}
    outputs::Vector{Int}
    times::Vector{Float64}
    extent::Vector{Float64}
    quantity::Symbol
    unit::Symbol
    time_unit::Symbol
end

Base.length(m::MeraMovie) = length(m.frames)
function Base.show(io::IO, m::MeraMovie)
    print(io, "MeraMovie: ", length(m), " frames of :", m.quantity,
          " [", m.unit, "], ", isempty(m.frames) ? "—" : string(size(m.frames[1])),
          " px, outputs ", isempty(m.outputs) ? "—" : "$(first(m.outputs))–$(last(m.outputs))")
end

"""
    getmovie(path, quantity; unit=:standard, datatype=:hydro, outputs=:all, mera_files=false,
             direction=:z, los=nothing, up=nothing, theta=nothing, phi=nothing,
             inclination=nothing, azimuth=nothing, position_angle=nothing, axis=nothing,
             angle_unit=:deg, center=[:boxcenter], range_unit=:standard,
             xrange=[missing,missing], yrange=[missing,missing], zrange=[missing,missing],
             res=nothing, lmax=nothing, pxsize=nothing, weighting=nothing,
             fov=nothing, fov_unit=nothing, aperture=nothing, binning=nothing, nmax=nothing,
             angles=nothing, sweep=nothing, angle_var=:azimuth,
             time_unit=:Myr, verbose=true) -> MeraMovie

Project `quantity` for every output of a simulation and collect the maps into a
[`MeraMovie`](@ref), the frames of a movie of the run evolving. Like [`timeseries`](@ref) it
loads **one snapshot at a time** (RAM-safe) and discovers outputs the same way (RAMSES or
`mera_files`).

Axis-aligned by default (`direction=:z`); for an **off-axis** movie use any
of projection's view controls: a `los`/`up` (e.g. from [`face_on`](@ref)/[`edge_on`](@ref)),
the angles `inclination`/`azimuth` (or `theta`/`phi`, `position_angle`, with `angle_unit`),
or `axis=:angmom` to auto-orient face-on. `res`/`pxsize`/`lmax` and the region keywords cut
cost per frame.

**Hold the frame still.** Without `fov` an off-axis projection auto-fits its window to the
rotated data, which differs from snapshot to snapshot: the object appears to zoom, only the
first frame's extent is recorded, and a size change between snapshots stops the encode. Pass
`fov`/`fov_unit` (with `aperture=:circle|:square`) to select a fixed sphere about `center`,
exactly as [`rotation_sequence`](@ref) does, so every frame shares one window.

**Moving the camera.** There are two different movies, and neither invents a frame; every one is a real
projection from a real viewpoint:

* `angles` sweeps that whole list at **every** snapshot, giving `outputs x angles` frames:
  *orbit, then step time*. The snapshot stays resident while its angles render, trading the
  one-snapshot-at-a-time memory profile for the extra viewpoints.
* `sweep` advances **one** angle across the series: one frame per snapshot, each a different
  time *and* angle, *orbit while time passes*. Give one value per output, or a `(lo, hi)` pair
  to spread linearly over them. Memory profile unchanged.

`angle_var` picks which angle they drive: `:azimuth` (default), `:inclination` or
`:position_angle`. Setting that same angle explicitly as well is an error, not a silent
override.

`datatype=:particles` works and takes a `Symbol` weighting; the hydro `[quantity, unit]`
spelling is accepted too. Gravity and clumps cannot be projected alone and are refused with a
message naming the alternative.

```julia
m  = getmovie("/data/sim", :sd)                              # face-up density movie, all outputs
fr = face_on(gethydro(getinfo(1, "/data/sim")))             # a fixed orientation …
m  = getmovie("/data/sim", :sd; los=fr.los, up=fr.up, center=fr.center)

# a steady off-axis movie: one fixed camera frame for every snapshot
m  = getmovie("/data/sim", :sd; inclination=60, axis=:angmom,
              fov=15, fov_unit=:kpc, aperture=:square, pxsize=[0.5, :kpc])

m  = getmovie("/data/sim", :sd; angles=0:5:355, fov=15, fov_unit=:kpc)  # a turn at each snapshot
m  = getmovie("/data/sim", :sd; sweep=(0, 180), fov=15, fov_unit=:kpc)  # turning as it evolves
m  = getmovie("/data/sim", :sd; datatype=:particles, fov=15, fov_unit=:kpc)   # stars, not gas
savemovie(m, "density.gif")
```

Returns a [`MeraMovie`](@ref); `m.frames[k]` is the 2D map of output `m.outputs[k]` at time
`m.times[k]`. See [`savemovie`](@ref) to write a GIF.
"""
function getmovie(path::String, quantity::Symbol;
                  unit::Symbol=:standard,
                  datatype::Symbol=:hydro, outputs=:all, mera_files::Bool=false,
                  direction::Symbol=:z, los=nothing, up=nothing,
                  theta=nothing, phi=nothing, inclination=nothing, azimuth=nothing,
                  position_angle=nothing, axis=nothing, angle_unit::Symbol=:deg,
                  center=[:boxcenter], range_unit::Symbol=:standard,
                  xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                  res=nothing, lmax=nothing, pxsize=nothing, weighting=nothing,
                  fov=nothing, fov_unit=nothing, aperture=nothing,
                  binning=nothing, nmax=nothing,
                  angles=nothing, sweep=nothing, angle_var::Symbol=:azimuth,
                  time_unit::Symbol=:Myr, verbose::Bool=true)
    verbose = checkverbose(verbose)

    # `projection` has no method for gravity or clumps on its own: gravity is only reachable as the
    # hydro+gravity pair, and clumps have no projection at all. _timeseries_load will happily load
    # either, so without this the failure was a bare MethodError from deep inside the frame loop.
    datatype in (:hydro, :particles, :rt) ||
        error("getmovie: datatype=:$datatype cannot be projected. Use :hydro, :particles or :rt. " *
              "Gravity is projected as the pair projection(hydro, gravity, ...), which getmovie " *
              "does not drive; clumps have no projection.")

    # Two ways to add camera motion, and they make DIFFERENT movies:
    #   `angles` sweeps the full list at EVERY snapshot  -> outputs x angles frames ("orbit, then
    #            step time"). The snapshot stays resident while its angles render.
    #   `sweep`  advances ONE angle across the series    -> outputs frames, each a different time
    #            AND angle ("orbit while time passes"). Give a vector matching the outputs, or a
    #            (lo, hi) pair to spread linearly over them.
    # Both are real projections from real viewpoints: no frame is interpolated.
    angle_var in (:azimuth, :inclination, :position_angle) ||
        error("getmovie: angle_var must be :azimuth, :inclination or :position_angle, got :$angle_var")
    angles === nothing || sweep === nothing ||
        error("getmovie: give `angles` (a full sweep at each snapshot) or `sweep` (one angle per " *
              "snapshot), not both.")
    fixed = angle_var === :azimuth ? azimuth :
            angle_var === :inclination ? inclination : position_angle
    (angles === nothing && sweep === nothing) || fixed === nothing ||
        error("getmovie: `$angle_var` is set to $fixed and also driven by " *
              "$(angles === nothing ? "`sweep`" : "`angles`"); drop one.")

    unit, time_unit = _unit_name(quantity, unit), _unit_name(:time, time_unit)      # what the result says
    sel = _timeseries_outputs(path; mera_files=mera_files, outputs=outputs)
    isempty(sel) && error("getmovie: no matching outputs found in \"$path\".")

    # per-snapshot list of angle values to render
    perout = if angles !== nothing
        [collect(float.(angles)) for _ in sel]
    elseif sweep !== nothing
        vals = if length(sweep) == 2 && length(sel) != 2
            # a (lo, hi) pair spread over the outputs; with a single output there is nothing to
            # spread over, so take the start rather than fail inside range()
            length(sel) == 1 ? [float(sweep[1])] :
                collect(range(float(sweep[1]), float(sweep[2]), length=length(sel)))
        else
            collect(float.(sweep))
        end
        length(vals) == length(sel) ||
            error("getmovie: `sweep` has $(length(vals)) values but there are $(length(sel)) " *
                  "outputs. Give one value per output, or a (lo, hi) pair to spread over them.")
        [[v] for v in vals]
    else
        [[nothing] for _ in sel]
    end
    nframes = sum(length, perout)
    verbose && println("getmovie: $nframes frame(s) of :$quantity from \"$path\"" *
                       (nframes == length(sel) ? "" : " ($(length(sel)) output(s))"))

    frames = Matrix{Float64}[]; outs = Int[]; times = Float64[]
    extent = Float64[]
    for (k, n) in enumerate(sel)
        data = mera_files ? loaddata(n, path, datatype; verbose=false) :
               _timeseries_load(n, path, datatype, false, nothing;
                                lmax=lmax, xrange=xrange, yrange=yrange, zrange=zrange,
                                center=center, range_unit=range_unit, smallr=0.)
        tk = gettime(data; unit=time_unit)
        for a in perout[k]
            az  = angle_var === :azimuth        && a !== nothing ? a : azimuth
            inc = angle_var === :inclination    && a !== nothing ? a : inclination
            pa  = angle_var === :position_angle && a !== nothing ? a : position_angle
            pr = _movie_project(data, quantity, unit; direction=direction, los=los, up=up,
                                theta=theta, phi=phi, inclination=inc, azimuth=az,
                                position_angle=pa, axis=axis, angle_unit=angle_unit,
                                center=center, range_unit=range_unit,
                                xrange=xrange, yrange=yrange, zrange=zrange, res=res,
                                lmax=lmax, pxsize=pxsize, weighting=weighting, datatype=datatype,
                                fov=fov, fov_unit=fov_unit, aperture=aperture,
                                binning=binning, nmax=nmax)
            push!(frames, Float64.(pr.maps[quantity]))
            push!(outs, n); push!(times, tk)
            isempty(extent) && (extent = collect(Float64, pr.extent))
        end
        data = nothing; GC.gc(false)
        verbose && println("  [$k/$(length(sel))] output $(lpad(n,5,'0'))")
    end
    return MeraMovie(frames, outs, times, extent, quantity, unit, time_unit)
end

# Forward the projection view/region kwargs that are set — including the full off-axis set
# (los/up, theta/phi, inclination/azimuth, position_angle, axis) — so getmovie can make an
# off-axis movie exactly as `projection` would (res/lmax default to projection's own).
function _movie_project(data, quantity, unit; direction, los, up, theta, phi, inclination,
                        azimuth, position_angle, axis, angle_unit, center, range_unit,
                        xrange, yrange, zrange, res, lmax, pxsize, weighting, datatype,
                        fov, fov_unit, aperture, binning, nmax)
    # `weighting` is spelled differently by the two projection paths: hydro takes a
    # [quantity, unit] pair, particles take a bare Symbol. getmovie used to hardcode the hydro
    # form, so every particle movie died with a TypeError before a single frame was projected.
    wdefault = datatype === :particles ? :auto : [:mass, missing]
    w = weighting === nothing ? wdefault : weighting
    if datatype === :particles && w isa AbstractArray
        w = first(skipmissing(w))                       # accept the hydro spelling, use the Symbol
    end
    kw = Dict{Symbol,Any}(:verbose => false, :show_progress => false,
                          :center => center, :range_unit => range_unit,
                          :xrange => xrange, :yrange => yrange, :zrange => zrange,
                          :weighting => w, :angle_unit => angle_unit)
    # the line of sight: an explicit los/up, or angle-based off-axis, else an axis direction
    any(!isnothing, (los, theta, phi, inclination, azimuth, axis)) || (kw[:direction] = direction)
    for (name, val) in (:los => los, :up => up, :theta => theta, :phi => phi,
                        :inclination => inclination, :azimuth => azimuth,
                        :position_angle => position_angle, :axis => axis,
                        :res => res, :lmax => lmax, :pxsize => pxsize,
                        :fov => fov, :fov_unit => fov_unit, :aperture => aperture,
                        :binning => binning, :nmax => nmax)
        val === nothing || (kw[name] = val)
    end
    return projection(data, quantity, unit; kw...)
end

# --- a small, dependency-free colormap: t∈[0,1] → (r,g,b)∈[0,1] -----------------------
# "fire" (black → dark-red → orange → yellow → white), good for density/column maps.
function _fire(t::Float64)
    t = clamp(t, 0.0, 1.0)
    r = clamp(1.5t,            0.0, 1.0)
    g = clamp(1.5t - 0.5,      0.0, 1.0)
    b = clamp(3.0t - 2.0,      0.0, 1.0)
    return (r, g, b)
end
_gray(t::Float64) = (c = clamp(t, 0.0, 1.0); (c, c, c))

_movie_cmap(f) = f      # a user function t∈[0,1] -> (r,g,b), or -> a colour
function _movie_cmap(c::Symbol)
    c === :fire && return _fire
    (c === :gray || c === :grey) && return _gray
    haskey(colorschemes, c) && return t -> get(colorschemes[c], t)
    error("savemovie: unknown colormap :$c. Use :fire, :gray, a name from ColorSchemes such as :inferno, " *
          "or a function t -> (r, g, b).")
end

_rgb(c::Colorant) = RGB{Float64}(c)
_rgb(c) = RGB{Float64}(c...)

# --- from a map to a picture ---------------------------------------------------------------
# A value has a place on the colour scale when it is finite and, on a log scale, positive. The others are
# drawn in the lowest colour and do not count for the range: pixels without gas, and NaN, with which an
# off-axis map marks the pixels that no cell covers.
_on_scale(v, log::Bool) = isfinite(v) && (!log || v > 0)

# The colour range of some maps, between the two quantiles in `clip`; `nothing` without a usable value
function _movie_range(maps, log::Bool, clip)
    values = (log ? log10(v) : Float64(v) for A in maps for v in A if _on_scale(v, log))
    isempty(values) && return nothing
    clip[1] <= 0 && clip[2] >= 1 && return extrema(values)
    sorted = sort!(collect(Float64, values)); n = length(sorted)
    return (sorted[clamp(floor(Int, clip[1] * n) + 1, 1, n)], sorted[clamp(ceil(Int, clip[2] * n), 1, n)])
end

# A map is indexed [ix, iy] and a picture [row from the top, column], so the map is turned: x runs to the
# right and y upwards, as in a plot.
function _movie_picture(A, cmap, log::Bool, (lo, hi))
    width = hi > lo ? hi - lo : 1.0
    shade(v) = _on_scale(v, log) ? clamp(((log ? log10(v) : v) - lo) / width, 0.0, 1.0) : 0.0
    return rotl90([_rgb(cmap(shade(v))) for v in A])
end

# --- a tiny self-contained 5×7 bitmap font, so a tag (timestamp, output…) can be burned
#     onto a frame without any text/font dependency. Uppercase + digits + a few symbols;
#     unknown characters render blank. -----------------------------------------------------
const _FONT5x7 = let
    spec = Dict(
        ' '=>["     ","     ","     ","     ","     ","     ","     "],
        '0'=>[".XXX.","X...X","X..XX","X.X.X","XX..X","X...X",".XXX."],
        '1'=>["..X..",".XX..","..X..","..X..","..X..","..X..",".XXX."],
        '2'=>[".XXX.","X...X","....X","...X.","..X..",".X...","XXXXX"],
        '3'=>["XXXXX","...X.","..X..","...X.","....X","X...X",".XXX."],
        '4'=>["...X.","..XX.",".X.X.","X..X.","XXXXX","...X.","...X."],
        '5'=>["XXXXX","X....","XXXX.","....X","....X","X...X",".XXX."],
        '6'=>["..XX.",".X...","X....","XXXX.","X...X","X...X",".XXX."],
        '7'=>["XXXXX","....X","...X.","..X..",".X...",".X...",".X..."],
        '8'=>[".XXX.","X...X","X...X",".XXX.","X...X","X...X",".XXX."],
        '9'=>[".XXX.","X...X","X...X",".XXXX","....X","...X.",".XX.."],
        'A'=>[".XXX.","X...X","X...X","XXXXX","X...X","X...X","X...X"],
        'B'=>["XXXX.","X...X","X...X","XXXX.","X...X","X...X","XXXX."],
        'C'=>[".XXX.","X...X","X....","X....","X....","X...X",".XXX."],
        'D'=>["XXXX.","X...X","X...X","X...X","X...X","X...X","XXXX."],
        'E'=>["XXXXX","X....","X....","XXXX.","X....","X....","XXXXX"],
        'F'=>["XXXXX","X....","X....","XXXX.","X....","X....","X...."],
        'G'=>[".XXX.","X...X","X....","X.XXX","X...X","X...X",".XXX."],
        'H'=>["X...X","X...X","X...X","XXXXX","X...X","X...X","X...X"],
        'I'=>[".XXX.","..X..","..X..","..X..","..X..","..X..",".XXX."],
        'J'=>["..XXX","...X.","...X.","...X.","X..X.","X..X.",".XX.."],
        'K'=>["X...X","X..X.","X.X..","XX...","X.X..","X..X.","X...X"],
        'L'=>["X....","X....","X....","X....","X....","X....","XXXXX"],
        'M'=>["X...X","XX.XX","X.X.X","X.X.X","X...X","X...X","X...X"],
        'N'=>["X...X","XX..X","X.X.X","X..XX","X...X","X...X","X...X"],
        'O'=>[".XXX.","X...X","X...X","X...X","X...X","X...X",".XXX."],
        'P'=>["XXXX.","X...X","X...X","XXXX.","X....","X....","X...."],
        'Q'=>[".XXX.","X...X","X...X","X...X","X.X.X","X..X.",".XX.X"],
        'R'=>["XXXX.","X...X","X...X","XXXX.","X.X..","X..X.","X...X"],
        'S'=>[".XXXX","X....","X....",".XXX.","....X","....X","XXXX."],
        'T'=>["XXXXX","..X..","..X..","..X..","..X..","..X..","..X.."],
        'U'=>["X...X","X...X","X...X","X...X","X...X","X...X",".XXX."],
        'V'=>["X...X","X...X","X...X","X...X","X...X",".X.X.","..X.."],
        'W'=>["X...X","X...X","X...X","X.X.X","X.X.X","XX.XX","X...X"],
        'X'=>["X...X","X...X",".X.X.","..X..",".X.X.","X...X","X...X"],
        'Y'=>["X...X","X...X",".X.X.","..X..","..X..","..X..","..X.."],
        'Z'=>["XXXXX","....X","...X.","..X..",".X...","X....","XXXXX"],
        '.'=>["     ","     ","     ","     ","     ","..XX.","..XX."],
        '-'=>["     ","     ","     ","XXXXX","     ","     ","     "],
        '='=>["     ","     ","XXXXX","     ","XXXXX","     ","     "],
        ':'=>["     ","..XX.","..XX.","     ","..XX.","..XX.","     "],
        '/'=>["....X","...X.","...X.","..X..",".X...",".X...","X...."],
        '+'=>["     ","..X..","..X..","XXXXX","..X..","..X..","     "],
        '('=>["..X..",".X...",".X...",".X...",".X...",".X...","..X.."],
        ')'=>["..X..","...X.","...X.","...X.","...X.","...X.","..X.."],
    )
    Dict(c => [[ch == 'X' for ch in r] for r in rows] for (c, rows) in spec)
end

# Draw `text` at pixel (row0, col0) into an RGB image, scaled by `scale`, in `color`.
function _draw_text!(img::AbstractMatrix{<:RGB}, text::AbstractString, row0::Int, col0::Int;
                     color=RGB(1.0, 1.0, 1.0), scale::Int=1)
    ny, nx = size(img); cx = col0
    for ch in uppercase(text)
        glyph = get(_FONT5x7, ch, _FONT5x7[' '])
        for (gr, rowbits) in enumerate(glyph), (gc, on) in enumerate(rowbits)
            on || continue
            for sr in 0:scale-1, sc in 0:scale-1
                i = row0 + (gr-1)*scale + sr; j = cx + (gc-1)*scale + sc
                (1 <= i <= ny && 1 <= j <= nx) && (img[i, j] = color)
            end
        end
        cx += (5 + 1) * scale       # glyph width 5 + 1px spacing
    end
    return img
end

# Resolve the `tags` option into one label string per frame (or nothing).
function _movie_tags(m::MeraMovie, tags)
    tags === nothing && return nothing
    tags === :time   && return ["t=$(round(t, sigdigits=4)) $(m.time_unit)" for t in m.times]
    tags === :output && return ["output $(lpad(n, 5, '0'))" for n in m.outputs]
    tags isa Function && return [string(tags(k)) for k in 1:length(m)]
    if tags isa AbstractVector
        length(tags) == length(m) ||
            error("savemovie: `tags` has $(length(tags)) labels for $(length(m)) frames.")
        return string.(tags)
    end
    error("savemovie: `tags` must be :time, :output, a vector of strings, or a function k->String.")
end

# Resolve `tags` into the lines to draw per frame → Vector (frame) of Vector (lines) of String.
# A Tuple of specs stacks multiple lines per frame, e.g. tags=(:output, :time).
function _tag_lines(m::MeraMovie, tags)
    tags === nothing && return nothing
    specs = tags isa Tuple ? collect(tags) : Any[tags]
    perspec = [_movie_tags(m, s) for s in specs]                 # each: one string per frame
    return [[perspec[s][k] for s in eachindex(perspec)] for k in 1:length(m)]
end

# A few named tag colours (or pass an RGB / an (r,g,b) tuple).
const _TAG_COLORS = Dict(:white=>(1.,1.,1.), :black=>(0.,0.,0.), :yellow=>(1.,1.,0.2),
                         :red=>(1.,0.25,0.25), :cyan=>(0.3,1.,1.), :green=>(0.3,1.,0.3))
_tag_color(c::RGB) = c
_tag_color(c::Tuple) = RGB(c...)
_tag_color(c::Symbol) = haskey(_TAG_COLORS, c) ? RGB(_TAG_COLORS[c]...) :
    error("savemovie: unknown tag_color :$c (use $(keys(_TAG_COLORS)), an RGB, or an (r,g,b) tuple).")

# Draw the (possibly multi-line) label at one of the four corners, or at an explicit (row,col).
function _draw_label!(img::AbstractMatrix{<:RGB}, lines::Vector{<:AbstractString};
                      position=:topleft, scale::Int=1, color=RGB(1.,1.,1.))
    ny, nx = size(img); gw = 6*scale; gh = 8*scale; margin = max(2, scale)
    textw = isempty(lines) ? 0 : maximum(length(l) for l in lines) * gw
    texth = length(lines) * gh
    row0, col0 = if position isa Tuple || position isa AbstractVector
        (Int(position[1]), Int(position[2]))
    elseif position === :topleft;     (margin, margin)
    elseif position === :topright;    (margin, max(margin, nx - textw - margin))
    elseif position === :bottomleft;  (max(margin, ny - texth - margin), margin)
    elseif position === :bottomright; (max(margin, ny - texth - margin), max(margin, nx - textw - margin))
    else error("savemovie: unknown tag_position $position (use :topleft/:topright/:bottomleft/:bottomright or (row,col)).")
    end
    for (li, line) in enumerate(lines)
        _draw_text!(img, line, row0 + (li-1)*gh, col0; color=color, scale=scale)
    end
    return img
end

"""
    savemovie(m::MeraMovie, file="movie.gif"; colormap=:fire, log=true, colorrange=:global,
              clip=(0.0, 1.0), fps=10, tags=nothing, annotate=true, save_frames=nothing,
              source=nothing, sidecar=true, anonymize=false, note="", include_script=false,
              verbose=true) -> file

Write a [`MeraMovie`](@ref) to an **animated GIF** (`file`), using FileIO with ImageMagick
(no extra package needed). Each frame is normalised over a colour range and mapped through a
colormap. In the picture x runs to the right and y upwards, as in a plot.

- `colormap`: `:fire` (default), `:gray`, a name from ColorSchemes such as `:inferno`, or a function
  `t∈[0,1] -> (r,g,b)`.
- `log`: map `log10` of the values (default; good for density). Pixels with 0 or less have no
  logarithm and get the lowest colour, so use `log=false` for a signed quantity such as a velocity.
- `colorrange`: `:global` (one range across all frames, steady brightness), `:perframe` (each frame
  its own), or an explicit `(lo, hi)`, which is in log space when `log=true`.
- `clip`: the two quantiles between which an automatic range lies, e.g. `(0.01, 0.999)`.
- `fps`: playback frame rate of the GIF.

**Tags (per-frame labels).** Pass `tags` to label each frame:

- `:time` → `"t=<time> <unit>"`, `:output` → `"output 00001"`;
- a vector of strings (one per frame); or a function `k -> String`;
- a **tuple** of any of the above stacks **multiple lines**, e.g. `tags=(:output, :time)`.

The labels are printed (when `verbose`) and, when `annotate=true`, **burned onto the frames**
with a built-in bitmap font (no font dependency). Control the look:

- `tag_scale`: font size, `:auto` (default, scales with the frame) or an integer.
- `tag_position`: `:topleft` (default), `:topright`, `:bottomleft`, `:bottomright`, or an
  explicit `(row, col)` pixel.
- `tag_color`: `:white` (default), `:yellow`, `:red`, `:cyan`, `:green`, `:black`, an `RGB`,
  or an `(r,g,b)` tuple.

**Scratch frames.** Set `save_frames` to a directory to also write each rendered frame as
`frame_00001.png`, … in it (the directory is created). Those PNGs can be re-assembled later
with [`moviefromframes`](@ref), or fed to `ffmpeg` for an MP4.

**Persisting the movie object.** A `file` ending in `.jld2` stores the whole `MeraMovie`
(the numeric frames + metadata) to a JLD2 file instead of encoding a GIF. Reload it with
[`loadmovie`](@ref). Same Julia-native way [`savemap`](@ref) persists a map;
nothing is re-rendered, so it round-trips exactly.

**Sidecar.** With `sidecar=true` (the default; the global switch [`sidecar`](@ref) overrides it)
a readable `<file>.meta.json` is written next to the movie: frames, outputs, times, units, the
rendering settings and the environment. A movie does not carry its simulation path, so pass
`source` (the `InfoType` or a data object of the run) to record the provenance too.
`anonymize=true` keeps only the last two parts of that path; `note` is a free text stored in the
sidecar; `include_script=true` also stores the text of the running script.

```julia
savemovie(m, "density.gif"; tags=:time, fps=12)
savemovie(m, "density.gif"; tags=(:output, :time), tag_position=:bottomright, tag_color=:yellow)
savemovie(m, "density.gif"; tags=:output, tag_scale=3, save_frames="frames/")
savemovie(m, "density.jld2")        # persist the MeraMovie object (→ loadmovie)
```
"""
function savemovie(m::MeraMovie, file::AbstractString="movie.gif";
                   colormap=:fire, log::Bool=true, colorrange=:global, clip=(0.0, 1.0),
                   fps::Real=10, tags=nothing, annotate::Bool=true,
                   tag_scale=:auto, tag_position=:topleft, tag_color=:white,
                   save_frames=nothing, source=nothing, sidecar::Bool=true,
                   anonymize::Bool=false, note::AbstractString="", include_script::Bool=false,
                   verbose::Bool=true)
    verbose = checkverbose(verbose)
    isempty(m.frames) && error("savemovie: the movie has no frames.")
    if endswith(file, ".jld2")            # persist the MeraMovie object (no rendering) → loadmovie
        _write_jld2(file, ("meramovie" => m,))
        checksidecar(sidecar) &&
            _movie_sidecar(file, m, "jld2", nothing, source; anonymize=anonymize, note=note,
                           include_script=include_script)
        verbose && println("Saved MeraMovie ($(length(m)) frames) → ", file)
        return file
    end
    cmap = _movie_cmap(colormap)
    labels = _tag_lines(m, tags)
    tcolor = _tag_color(tag_color)
    allequal(size.(m.frames)) || error("savemovie: the frames have different sizes: " *
        "$(join(unique(size.(m.frames)), ", ")). Give `getmovie` a `fov`, so every frame shows the same field of view.")
    log && any(A -> any(<(0), A), m.frames) && @warn "savemovie: :$(m.quantity) has negative values. They " *
        "have no logarithm and are drawn in the lowest colour; use log=false for a signed quantity."

    # one colour range for each frame
    ranges = if colorrange === :global
        fill(_movie_range(m.frames, log, clip), length(m))
    elseif colorrange === :perframe
        [_movie_range((A,), log, clip) for A in m.frames]
    elseif colorrange isa Symbol
        error("savemovie: colorrange must be :global, :perframe or (lo, hi), got :$colorrange")
    else
        lo, hi = colorrange
        lo < hi || error("savemovie: colorrange=(lo, hi) needs lo < hi, got ($lo, $hi)")
        fill((Float64(lo), Float64(hi)), length(m))
    end
    all(isnothing, ranges) && error("savemovie: there is nothing to scale, no pixel has a " *
        (log ? "positive value (log=false shows the others)" : "finite value"))

    sf = save_frames === nothing ? nothing : (mkpath(save_frames); String(save_frames))
    nx, ny = size(m.frames[1])
    scale = tag_scale === :auto ? max(1, ny ÷ 90) : max(1, Int(tag_scale))   # legible default, or user size
    cube = Array{RGB{Float64}}(undef, ny, nx, length(m))
    for k in 1:length(m)
        img = _movie_picture(m.frames[k], cmap, log, something(ranges[k], (0.0, 1.0)))
        if labels !== nothing
            verbose && println("  frame $k: ", join(labels[k], " | "))
            annotate && _draw_label!(img, labels[k]; position=tag_position, scale=scale, color=tcolor)
        end
        cube[:, :, k] = img
        sf === nothing || FileIO.save(joinpath(sf, "frame_$(lpad(k, 5, '0')).png"), img)
    end

    FileIO.save(file, cube; fps=fps)
    if checksidecar(sidecar)
        rendering = OrderedDict{String,Any}("colormap" => string(colormap), "log" => log,
                                            "colorrange" => colorrange isa Symbol ? colorrange : collect(ranges[1]),
                                            "clip" => collect(clip), "fps" => fps)
        _movie_sidecar(file, m, "gif", rendering, source; anonymize=anonymize, note=note,
                       include_script=include_script)
    end
    verbose && println("savemovie: wrote $(length(m)) frames → $file",
                       sf === nothing ? "" : "  (+ PNG frames in $sf)")
    return file
end

function _movie_sidecar(file, m::MeraMovie, format::String, rendering, source;
                        anonymize::Bool=false, note::AbstractString="", include_script::Bool=false)
    result = OrderedDict{String,Any}(
        "format"     => format,
        "kind"       => "movie",
        "frames"     => length(m),
        "frame_size" => collect(size(m.frames[1])),
        "quantity"   => m.quantity,
        "unit"       => m.unit,
        "outputs"    => m.outputs,
        "times"      => m.times,
        "time_unit"  => m.time_unit,
        "extent"     => m.extent)
    rendering === nothing || (result["rendering"] = rendering)
    return _write_sidecar(file, result, source; anonymize=anonymize, note=note,
                          include_script=include_script)
end

"""
    moviefromframes(dir, file="movie.gif"; pattern=r"\\.(png|jpg|jpeg|tif|tiff)\$"i, fps=10, verbose=true) -> file

Assemble an animated GIF from **existing image files** in `dir` (e.g. PNG frames you rendered
yourself, or wrote earlier with `savemovie(...; save_frames=dir)`). Files matching `pattern`
are sorted by name and stacked in that order. The complement to [`savemovie`](@ref)'s
`save_frames`.

```julia
moviefromframes("frames/", "movie.gif"; fps=12)
```
"""
function moviefromframes(dir::AbstractString, file::AbstractString="movie.gif";
                         pattern=r"\.(png|jpg|jpeg|tif|tiff)$"i, fps::Real=10, verbose::Bool=true)
    verbose = checkverbose(verbose)
    isdir(dir) || error("moviefromframes: directory \"$dir\" does not exist.")
    files = sort!(filter(f -> occursin(pattern, f), readdir(dir)))
    isempty(files) && error("moviefromframes: no image files matching $pattern in \"$dir\".")
    imgs = [RGB{Float64}.(FileIO.load(joinpath(dir, f))) for f in files]
    sz = size(imgs[1])
    all(size(im) == sz for im in imgs) ||
        error("moviefromframes: the images have different sizes; all frames must match.")
    FileIO.save(file, cat(imgs...; dims=3); fps=fps)
    verbose && println("moviefromframes: $(length(files)) image(s) from $dir → $file")
    return file
end

"""
    loadmovie(filename; verbose=true) -> MeraMovie

Load a [`MeraMovie`](@ref) saved with `savemovie(m, "….jld2")`. The numeric frames and metadata
round-trip exactly, so you can re-`savemovie` it to a GIF (with different tags/colormap) without
re-running [`getmovie`](@ref). JLD2-native, like [`loadmap`](@ref).
"""
function loadmovie(filename::AbstractString; verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = endswith(filename, ".jld2") ? filename : filename * ".jld2"
    m = JLD2.load(fn, "meramovie")
    m isa MeraMovie || error("loadmovie: $(fn) does not contain a MeraMovie (got $(typeof(m))).")
    verbose && println("Loaded MeraMovie ($(length(m)) frames) ← ", fn)
    return m
end
