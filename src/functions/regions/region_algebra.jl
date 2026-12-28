# =====================================================================================
#  region_algebra.jl: composable region value types with edge-cell splitting
# -------------------------------------------------------------------------------------
#  Adds a value-type region API to `subregion` alongside the `subregion(obj, :sphere; …)`
#  symbol API (which is untouched). A region selects cells and, with `split=true` (default),
#  attaches a per-cell `:fraction ∈ (0,1]`, the volume fraction of the cell inside the region,
#  so `getvar(:mass)`/`:volume`/`msum` report the in-region totals. Boxes and cylinders along a
#  grid axis are exact to rounding; spheres and tilted cylinders integrate columns of exact
#  length (errors of 1e-4 or below, test/55). Regions compose with boolean operators (∩ ∪ \ !);
#  the parts of a composite always add up (complement, inclusion and exclusion).
#
#  Everything works in the normalised [0,1] box frame, matching the existing region filters
#  (cell centre = cx/2^level, half-size = 0.5/2^level). Physical centre/lengths are converted
#  to that frame with `prepboxcenter` + the `·getunit/boxlen` rule (identical to `prepranges`).
# =====================================================================================

# Is `center` the (default) box corner, i.e. was one never given? A SINGLE zero component is
# legitimate (a sphere sitting on the x = 0 face), so only an all-zero centre counts as unset.
_center_is_corner(center) = all(c -> c isa Real && iszero(c), _as_center(center))

# One-off reminder when a distance-based region (sphere, cylinder, either shell) is placed at
# the box CORNER because no `center` was given. Nothing is refused: a corner-placed sphere is
# a well-defined region, it just keeps only the octant that lies inside the box, but it is
# almost never what was meant, so each shape says so once per session. Cuboid is exempt: its
# ranges are absolute box coordinates, for which the corner is the right origin.
function _region_corner_hint(shape::Symbol, center; shell::Bool=false, verbose::Bool=true)
    _center_is_corner(center) || return nothing
    call = shell ? "shellregion(:$(shape))" : "subregion(:$(shape))"
    hint(Symbol(shell ? "shellregion_" : "subregion_", shape),
         "$(call) has no `center`, so the region is placed at the box CORNER.",
         "That is a valid region, but only the part inside the box is kept: an eighth of a",
         "sphere, for example. This is rarely the intent. Pass center=[:bc] for the box centre,",
         "or center=[x, y, z] together with range_unit. A single 0.0 component is fine, only an",
         "all-zero centre means \"none given\".";
         verbose=verbose)
    return nothing
end

# One-shot discoverability hint: when the legacy symbol API (subregion/shellregion with a
# :sphere/:cuboid/:cylinder Symbol) is used on hydro, point the user at the value-type form,
# which splits the cells on the boundary. Shown once per session, only when verbose.
function _region_value_type_hint(shape::Symbol; radius=0., height=0., xrange=[0.,0.], yrange=[0.,0.],
                                 zrange=[0.,0.], center=[:bc], range_unit::Symbol=:standard, shell::Bool=false)
    eq = if shell
        shape === :sphere ? "sphericalshell($(radius[1]), $(radius[2]); center=$(center), range_unit=:$(range_unit))" :
                            "cylindricalshell($(radius[1]), $(radius[2]), $(height); center=$(center), range_unit=:$(range_unit))"
    elseif shape === :sphere
        "sphere($(radius); center=$(center), range_unit=:$(range_unit))"
    elseif shape === :cylinder || shape === :disc
        "cylinder($(radius), $(height); center=$(center), range_unit=:$(range_unit))"
    else
        "cuboid(xrange=$(xrange), yrange=$(yrange), zrange=$(zrange), center=$(center), range_unit=:$(range_unit))"
    end
    hint(:region_value_type_tip,
         "regions also work as value types, which split the cells on the boundary.",
         "subregion(data, $eq)",
         "weights getvar :mass/:volume/msum by the part inside and composes with ∩ ∪ \\ !. The symbol form",
         "above still works and keeps whole cells; split=false gives the centre test. See ?subregion.")
    return
end

"""    AbstractRegion

Supertype of the composable region value types passed to [`subregion`](@ref):
[`Cuboid`](@ref), [`Sphere`](@ref), [`Cylinder`](@ref), [`SphericalShell`](@ref),
[`CylindricalShell`](@ref). A region is a geometry-relative-to-`center` value type;
`subregion(obj, region)` selects the cells it covers and, with `split=true`, attaches the
per-cell inside-fraction. Regions compose with the boolean operators
`∩` (intersection), `∪` (union), `\\` (difference) and `!`
(complement), e.g. `sphere(20) \\ cylinder(5, 30)` drills a cylindrical hole through a ball."""
abstract type AbstractRegion end

"""    sphere(radius; center=[:bc], range_unit=:kpc)

A ball of `radius` (in `range_unit`) about `center`."""
struct Sphere <: AbstractRegion
    radius::Float64; center::Vector{Any}; range_unit::Symbol
end
Sphere(radius::Real; center=[:bc], range_unit::Symbol=:kpc) = Sphere(Float64(radius), Vector{Any}(_as_center(center)), range_unit)

"""    sphericalshell(r_in, r_out; center=[:bc], range_unit=:kpc)

The shell `r_in ≤ |r| ≤ r_out` (in `range_unit`) about `center`."""
struct SphericalShell <: AbstractRegion
    r_in::Float64; r_out::Float64; center::Vector{Any}; range_unit::Symbol
end
SphericalShell(r_in::Real, r_out::Real; center=[:bc], range_unit::Symbol=:kpc) =
    SphericalShell(Float64(r_in), Float64(r_out), Vector{Any}(_as_center(center)), range_unit)

"""    cylindricalshell(r_in, r_out, height; axis=[0,0,1], center=[:bc], range_unit=:kpc)

A cylindrical shell `r_in ≤ r_cyl ≤ r_out` of half-height `height` along `axis` (the value-type
analogue of `shellregion(:cylinder)`; `axis` allows a tilted shell)."""
struct CylindricalShell <: AbstractRegion
    r_in::Float64; r_out::Float64; height::Float64; axis::Vector{Float64}; center::Vector{Any}; range_unit::Symbol
end
CylindricalShell(r_in::Real, r_out::Real, height::Real; axis=[0.,0.,1.], center=[:bc], range_unit::Symbol=:kpc) =
    CylindricalShell(Float64(r_in), Float64(r_out), Float64(height), Float64.(axis), Vector{Any}(_as_center(center)), range_unit)

"""    cylinder(radius, height; axis=[0,0,1], center=[:bc], range_unit=:kpc)

A cylinder of cylindrical `radius` spanning `±height` along `axis` (so `height` is the
half-height, matching the existing `subregion(:cylinder)` convention). `axis` is the symmetry
direction (any non-zero 3-vector, normalised internally), e.g. a galaxy's spin vector for a
tilted disk; the default `[0,0,1]` is the classic z-aligned cylinder."""
struct Cylinder <: AbstractRegion
    radius::Float64; height::Float64; axis::Vector{Float64}; center::Vector{Any}; range_unit::Symbol
end
Cylinder(radius::Real, height::Real; axis=[0.,0.,1.], center=[:bc], range_unit::Symbol=:kpc) =
    Cylinder(Float64(radius), Float64(height), Float64.(axis), Vector{Any}(_as_center(center)), range_unit)

"""    cuboid(; xrange, yrange, zrange, center=[:bc], range_unit=:kpc)

An axis-aligned box; `xrange`/`yrange`/`zrange` are `[lo, hi]` offsets from `center` (in
`range_unit`), as in `subregion(:cuboid)`."""
struct Cuboid <: AbstractRegion
    xrange::Vector{Float64}; yrange::Vector{Float64}; zrange::Vector{Float64}
    center::Vector{Any}; range_unit::Symbol
end
Cuboid(; xrange, yrange, zrange, center=[:bc], range_unit::Symbol=:kpc) =
    Cuboid(Float64.(xrange), Float64.(yrange), Float64.(zrange), Vector{Any}(_as_center(center)), range_unit)

# ---------------------------------------------------------------------------------------------
# The exported spellings are lowercase.
#
# `Sphere` and `Cylinder` are also exported by Makie (through GeometryBasics), and Julia makes a
# name exported by two loaded packages ambiguous: the bare name then binds to NEITHER and dies
# with "UndefVarError: Sphere not defined", which reads like a missing export rather than a
# clash. Since every plotting session loads Makie, that was a trap with no signpost.
#
# So the types keep their capitalized names, as types should, and are no longer exported; the
# constructors are exported in lowercase, as functions should be. `Mera.Sphere` still names the
# type for anyone who wants to dispatch on it.
"""    sphere(radius; center=[:bc], range_unit=:kpc)

A ball of `radius` (in `range_unit`) about `center`. Returns a [`Mera.Sphere`](@ref)."""
sphere(radius::Real; kwargs...) = Sphere(radius; kwargs...)

"""    sphericalshell(r_in, r_out; center=[:bc], range_unit=:kpc)

The shell `r_in ≤ |r| ≤ r_out` (in `range_unit`) about `center`.

Returns a region value, for [`subregion`](@ref) and the region operators `∩`, `∪`, `\\` and `!`.
"""
sphericalshell(r_in::Real, r_out::Real; kwargs...) = SphericalShell(r_in, r_out; kwargs...)

"""    cylinder(radius, height; axis=[0,0,1], center=[:bc], range_unit=:kpc)

A cylinder of cylindrical `radius` spanning `±height` along `axis` (`height` is the half-height).

Returns a region value, for [`subregion`](@ref) and the region operators `∩`, `∪`, `\\` and `!`.
"""
cylinder(radius::Real, height::Real; kwargs...) = Cylinder(radius, height; kwargs...)

"""    cylindricalshell(r_in, r_out, height; axis=[0,0,1], center=[:bc], range_unit=:kpc)

A cylindrical shell `r_in ≤ r_cyl ≤ r_out` of half-height `height` along `axis`.

Returns a region value, for [`subregion`](@ref) and the region operators `∩`, `∪`, `\\` and `!`.
"""
cylindricalshell(r_in::Real, r_out::Real, height::Real; kwargs...) =
    CylindricalShell(r_in, r_out, height; kwargs...)

"""    cuboid(; xrange, yrange, zrange, center=[:bc], range_unit=:kpc)

An axis-aligned box; `xrange`/`yrange`/`zrange` are `[lo, hi]` offsets from `center`.

Returns a region value, for [`subregion`](@ref) and the region operators `∩`, `∪`, `\\` and `!`.
"""
cuboid(; kwargs...) = Cuboid(; kwargs...)

# physical center (handles :bc) + a length→normalised factor, exactly as prepranges does.
# NB "as prepranges does" means the CORRECTED form: divide by boxlen·selected_unit. The inverted
# `v * selected_unit / boxlen` (which this originally used, copied from prepranges before that
# function was fixed) is wrong by selected_unit² and collapses every region to a near-zero volume
# at the wrong place: zero cells, no error. Invisible only when one code length happens to equal
# one `range_unit` (selected_unit == 1), which is true of every RAMSES fixture in the test suite.
function _norm_frame(obj, center, range_unit)
    center = _as_center(center)
    c = prepboxcenter(obj.info, range_unit, center)
    tonorm(v) = range_unit === :standard ? Float64(v) :
                Float64(v) / (obj.boxlen * getunit(obj.info, :length, range_unit))
    return Float64[tonorm(c[1]), tonorm(c[2]), tonorm(c[3])], tonorm
end

# length of [lo,hi] inside the cell side [c-h, c+h], as a fraction of the side
@inline _overlap(lo, hi, c, h) = clamp(min(hi, c+h) - max(lo, c-h), 0.0, 2h) / (2h)

# area of the disc x²+y² <= R² inside [x1,x2]×[y1,y2], in closed form: the integral over x of the
# chord clipped to [y1,y2], split where the circle crosses y1 or y2
function _disc_rect_area(x1, x2, y1, y2, R)
    a = max(x1, -R); b = min(x2, R)
    a >= b && return 0.0
    prim(x) = (t = clamp(x/R, -1.0, 1.0); 0.5*R*R*(t*sqrt(1.0 - t*t) + asin(t)))   # ∫ sqrt(R²-x²)
    k1 = abs(y1) < R ? sqrt(R*R - y1*y1) : 0.0
    k2 = abs(y2) < R ? sqrt(R*R - y2*y2) : 0.0
    kmin, kmax = minmax(k1, k2)
    area = 0.0; lo = a
    for e in (-kmax, -kmin, kmin, kmax, b)
        hi = clamp(e, lo, b)
        hi > lo || continue
        xm = 0.5*(lo + hi); c = sqrt(max(0.0, R*R - xm*xm))
        if min(y2, c) > max(y1, -c)                      # the chord meets the rectangle here
            top = c < y2 ? prim(hi) - prim(lo) : y2*(hi - lo)
            bot = -c > y1 ? -(prim(hi) - prim(lo)) : y1*(hi - lo)
            area += top - bot
        end
        lo = hi
    end
    return max(0.0, area)
end

# `_prepare(region, obj)` makes a region ready for the loops over cells and points, in the
# normalised frame. The result `p` answers two questions:
#   p(x,y,z)         -> Bool, is this point inside?
#   p(nx,ny,nz,half) -> which part of the volume of this cell is inside, 0..1?
struct _Prepared{F,C}
    cellfrac::F
    inside::C
end
@inline (p::_Prepared)(x,y,z) = p.inside(x,y,z)
@inline (p::_Prepared)(nx,ny,nz,half) = p.cellfrac(nx,ny,nz,half)

function _prepare(r::Sphere, obj; nsub::Int=8)
    c, tonorm = _norm_frame(obj, r.center, r.range_unit); R = tonorm(r.radius)
    c1, c2, c3 = c
    inside(x,y,z) = (x-c1)^2 + (y-c2)^2 + (z-c3)^2 <= R*R
    vball = 4π/3 * R^3
    # Columns through a boundary cell, each with its exact length inside the sphere. In or out is
    # decided from the nearest and farthest point of the cell, not from its corners, so a sphere
    # smaller than a cell is found too; one that lies wholly in a cell gets its exact volume.
    function cellfrac(nx,ny,nz,h)
        dx = abs(nx-c1); dy = abs(ny-c2); dz = abs(nz-c3)
        (dx+h)^2 + (dy+h)^2 + (dz+h)^2 <= R*R && return 1.0
        max(dx-h,0.0)^2 + max(dy-h,0.0)^2 + max(dz-h,0.0)^2 >= R*R && return 0.0
        dx + R <= h && dy + R <= h && dz + R <= h && return vball / (8h^3)
        n = clamp(ceil(Int, 4h / R), 2nsub, 256)            # at least four columns across the sphere
        s = 0.0; step = 2h/n
        for i in 0:n-1, j in 0:n-1
            q = R*R - (nx-h+(i+0.5)*step-c1)^2 - (ny-h+(j+0.5)*step-c2)^2
            q > 0 || continue
            zh = sqrt(q); s += _overlap(c3-zh, c3+zh, nz, h)
        end
        return s / n^2
    end
    return _Prepared(cellfrac, inside)
end
function _prepare(r::Cylinder, obj; nsub::Int=8)
    c, tonorm = _norm_frame(obj, r.center, r.range_unit); R = tonorm(r.radius); H = tonorm(r.height)
    w = r.axis ./ sqrt(sum(abs2, r.axis))           # unit symmetry axis (direction is frame-invariant)
    function inside(x,y,z)                            # axial = d·ŵ; radial² = |d|² − axial²
        dx = x-c[1]; dy = y-c[2]; dz = z-c[3]
        ax = dx*w[1] + dy*w[2] + dz*w[3]
        return (dx*dx + dy*dy + dz*dz - ax*ax) <= R*R && abs(ax) <= H
    end
    # axis along x, y or z: exact, the overlap along the axis times the area of the cut disc
    k = findfirst(i -> abs(w[i]) >= 1.0 - 1e-14, 1:3)
    if k !== nothing
        c1, c2, c3 = c; kax = k::Int
        function cellfrac(nx,ny,nz,h)
            u, v, a = kax == 3 ? (nx-c1, ny-c2, nz-c3) : kax == 2 ? (nx-c1, nz-c3, ny-c2) :
                                                                    (ny-c2, nz-c3, nx-c1)
            fa = _overlap(-H, H, a, h)
            fa == 0.0 && return 0.0
            (abs(u)+h)^2 + (abs(v)+h)^2 <= R*R && return fa
            max(abs(u)-h,0.0)^2 + max(abs(v)-h,0.0)^2 >= R*R && return 0.0
            return fa * min(1.0, _disc_rect_area(u-h, u+h, v-h, v+h, R) / (4h*h))
        end
        return _Prepared(cellfrac, inside)
    end
    # any other axis: columns through a boundary cell, each with its exact length inside the
    # cylinder (a quadratic for the mantle, a linear condition for the caps). The columns run along
    # the grid axis closest to the cylinder axis, so they cross the flat caps instead of running
    # beside them. In or out is decided from the distance of the cell centre to the axis and to the
    # mid-plane, which change by at most the half diagonal inside the cell, so thin and small
    # cylinders are found too.
    kc = argmax(abs.(w))
    iu, iv = kc == 1 ? (2, 3) : kc == 2 ? (1, 3) : (1, 2)
    wu, wv, wt = w[iu], w[iv], w[kc]
    hdiag = sqrt(3.0)
    A = 1.0 - wt*wt
    function cellfrac_tilted(nx,ny,nz,h)
        d = (nx-c[1], ny-c[2], nz-c[3])
        ax = d[1]*w[1] + d[2]*w[2] + d[3]*w[3]
        rad = sqrt(max(0.0, d[1]^2 + d[2]^2 + d[3]^2 - ax*ax))
        hd = hdiag * h
        (rad >= R + hd || abs(ax) >= H + hd) && return 0.0
        (rad <= R - hd && abs(ax) <= H - hd) && return 1.0
        du, dv, dt = d[iu], d[iv], d[kc]
        n = clamp(ceil(Int, 4h / R), 2nsub, 256)
        s = 0.0; step = 2h/n
        tlo = dt - h; thi = dt + h                           # the cell along the columns
        for i in 0:n-1, j in 0:n-1
            pu = du - h + (i+0.5)*step; pv = dv - h + (j+0.5)*step
            a0 = pu*wu + pv*wv
            lo, hi = _cyl_mantle_interval(A, -2.0*a0*wt, pu*pu + pv*pv - a0*a0 - R*R)
            lo < hi || continue
            t1 = (-H - a0) / wt; t2 = (H - a0) / wt          # the caps: |a0 + wt t| <= H
            lo = max(lo, min(t1, t2), tlo); hi = min(hi, max(t1, t2), thi)
            hi > lo && (s += hi - lo)
        end
        return s / (n * n * 2h)
    end
    return _Prepared(cellfrac_tilted, inside)
end

# The t where A t² + B t + C <= 0, as an interval (A >= 0; ±Inf for a half line or all t).
function _cyl_mantle_interval(A, B, C)
    if A > 1e-12
        disc = B*B - 4A*C
        disc < 0 && return (0.0, 0.0)
        sq = sqrt(disc)
        q = -0.5 * (B + copysign(sq, B))                     # the stable form of the two roots
        t1 = q / A; t2 = q == 0 ? -t1 : C / q
        return minmax(t1, t2)
    end
    abs(B) < 1e-300 && return C <= 0 ? (-Inf, Inf) : (0.0, 0.0)
    t = -C / B
    return B > 0 ? (-Inf, t) : (t, Inf)
end
function _prepare(r::Cuboid, obj; nsub::Int=8)
    c, tonorm = _norm_frame(obj, r.center, r.range_unit)
    xlo=c[1]+tonorm(r.xrange[1]); xhi=c[1]+tonorm(r.xrange[2])
    ylo=c[2]+tonorm(r.yrange[1]); yhi=c[2]+tonorm(r.yrange[2])
    zlo=c[3]+tonorm(r.zrange[1]); zhi=c[3]+tonorm(r.zrange[2])
    inside(x,y,z) = xlo<=x<=xhi && ylo<=y<=yhi && zlo<=z<=zhi
    # axis-aligned ∩ axis-aligned is exact: product of per-axis overlap fractions
    cellfrac(nx,ny,nz,h) = _overlap(xlo,xhi,nx,h) * _overlap(ylo,yhi,ny,h) * _overlap(zlo,zhi,nz,h)
    return _Prepared(cellfrac, inside)
end
# A shell is its outer shape without the inner one, which lies wholly inside it: the difference is exact.
_shell(outer, inner) = _Prepared((nx,ny,nz,h) -> outer(nx,ny,nz,h) - inner(nx,ny,nz,h),
                                 (x,y,z) -> outer(x,y,z) && !inner(x,y,z))
_prepare(r::SphericalShell, obj; nsub::Int=8) =
    _shell(_prepare(sphere(r.r_out; center=r.center, range_unit=r.range_unit), obj; nsub=nsub),
           _prepare(sphere(r.r_in;  center=r.center, range_unit=r.range_unit), obj; nsub=nsub))
_prepare(r::CylindricalShell, obj; nsub::Int=8) =
    _shell(_prepare(cylinder(r.r_out, r.height; axis=r.axis, center=r.center, range_unit=r.range_unit), obj; nsub=nsub),
           _prepare(cylinder(r.r_in,  r.height; axis=r.axis, center=r.center, range_unit=r.range_unit), obj; nsub=nsub))

# ---- boolean combinators -----------------------------------------------------------
# The complement is one minus the fraction of its region. Union and difference follow from the
# joint fraction of two regions (`_joint`), which is sampled only in cells that both boundaries
# cut. All regions resolve in the same normalised frame, so they may even have different centres.
# Build via the operators below.
# (`Union` is a core Julia builtin, so the combinator types take a `Region` prefix; users
#  build them through the operators below, not by name.)
struct RegionIntersection <: AbstractRegion; a::AbstractRegion; b::AbstractRegion; end
struct RegionUnion        <: AbstractRegion; a::AbstractRegion; b::AbstractRegion; end
struct RegionDifference   <: AbstractRegion; a::AbstractRegion; b::AbstractRegion; end
struct RegionComplement   <: AbstractRegion; a::AbstractRegion; end

# The joint fraction of two regions that hold the parts a and b of a cell; `both` tells whether a
# point is in both. It needs sampling only where BOTH boundaries cut the cell; the other combinators
# follow from it by inclusion and exclusion, so A∩B and A\B add up to A, and a region and its
# complement to the cell, whatever the regions are.
@inline function _joint(both, a, b, nx, ny, nz, h, nsub)
    a == 0.0 && return 0.0
    (b == 0.0 || a == 1.0) && return b
    b == 1.0 && return a
    # the bounds hold for any two sets with volumes a and b
    return clamp(_sample_joint(both, nx,ny,nz,h, nsub), max(0.0, a+b-1.0), min(a, b))
end
@noinline function _sample_joint(both, nx, ny, nz, h, nsub)
    for n in (nsub, 4nsub)          # an overlap smaller than the sample spacing reads as zero: sample that cell finer
        j = _sample_fraction(both,nx,ny,nz,h;n=n)
        j == 0.0 || return j
    end
    return 0.0
end

# A combination of regions is evaluated as a chain, from left to right: `((A ∪ B) \ C) ∩ !D`. One loop
# goes through its parts, so the cost grows with their number and a long list, `reduce(∪, spheres)`,
# is no problem. What stands in brackets further right is a chain of its own. All chains of an
# expression have the same type, given by the kinds of shapes `S` in it, so the loops are compiled
# once for these shapes, however they are combined.
struct _Chain{S}
    parts::Vector{Union{S,_Chain{S}}}
    joins::Vector{Symbol}                 # how each part joins what stands before it
    outside::Vector{Bool}                 # does the outside of the part count, `!D`?
    nsub::Int
end
const _Joined = Union{RegionUnion,RegionIntersection,RegionDifference}
_how(::RegionUnion) = :union
_how(::RegionIntersection) = :intersection
_how(::RegionDifference) = :difference

function _prepare(r::Union{_Joined,RegionComplement}, obj; nsub::Int=8)
    shapes = Set{Type}()
    chain = _links(r, obj, nsub, shapes)
    return _retype(chain, Union{shapes...})
end
# the parts of a region from left to right, and the types of all shapes in it
function _links(r::AbstractRegion, obj, nsub::Int, shapes::Set{Type})
    c = _Chain{Any}([], Symbol[], Bool[], nsub)
    function link!(q, how)                                # in front of the parts found so far
        out = q isa RegionComplement
        out && (q = q.a)
        part = q isa Union{_Joined,RegionComplement} ? _links(q, obj, nsub, shapes) : _prepare(q, obj; nsub=nsub)
        part isa _Chain || push!(shapes, typeof(part))
        pushfirst!(c.parts, part); pushfirst!(c.joins, how); pushfirst!(c.outside, out)
    end
    while r isa _Joined
        link!(r.b, _how(r))
        r = r.a
    end
    link!(r, :first)
    return c
end
_retype(c::_Chain, S) = _Chain{S}([p isa _Chain ? _retype(p, S) : p for p in c.parts], c.joins, c.outside, c.nsub)

# one part of a chain: is the point inside, and the fraction of the cell
Base.@propagate_inbounds _inside(c::_Chain, k::Int, x,y,z) = (c.parts[k](x,y,z)::Bool) != c.outside[k]
Base.@propagate_inbounds function _fraction(c::_Chain, k::Int, nx,ny,nz,h)
    f = c.parts[k](nx,ny,nz,h)::Float64
    return c.outside[k] ? 1.0 - f : f
end
# is the point inside the first n parts, joined?
@inline function _inside_first(c::_Chain, n::Int, x,y,z)
    @inbounds ins = _inside(c, 1, x,y,z)
    @inbounds for k in 2:n
        how = c.joins[k]
        ins = how === :union        ? ins || _inside(c, k, x,y,z) :
              how === :intersection ? ins && _inside(c, k, x,y,z) :
                                      ins && !_inside(c, k, x,y,z)
    end
    return ins
end
(c::_Chain)(x,y,z) = _inside_first(c, length(c.parts), x,y,z)
function (c::_Chain)(nx,ny,nz,h)
    @inbounds a = _fraction(c, 1, nx,ny,nz,h)             # the part of the cell inside, so far
    @inbounds for k in 2:length(c.parts)
        how = c.joins[k]
        a == 0.0 && how !== :union && continue            # there is nothing to cut
        b = _fraction(c, k, nx,ny,nz,h)
        both(x,y,z) = _inside_first(c, k-1, x,y,z) && @inbounds(_inside(c, k, x,y,z))
        j = _joint(both, a, b, nx,ny,nz,h, c.nsub)
        a = how === :union ? a + b - j : how === :intersection ? j : a - j
    end
    return a
end

# region algebra: `A ∩ B`, `A ∪ B`, `A \ B`, `!A` (also ASCII `A & B`, `A | B`)
Base.intersect(a::AbstractRegion, b::AbstractRegion) = RegionIntersection(a, b)
Base.union(a::AbstractRegion, b::AbstractRegion)     = RegionUnion(a, b)
Base.setdiff(a::AbstractRegion, b::AbstractRegion)   = RegionDifference(a, b)
Base.:\(a::AbstractRegion, b::AbstractRegion)        = RegionDifference(a, b)
Base.:!(a::AbstractRegion)                           = RegionComplement(a)
Base.:&(a::AbstractRegion, b::AbstractRegion)        = RegionIntersection(a, b)
Base.:|(a::AbstractRegion, b::AbstractRegion)        = RegionUnion(a, b)

# Volume fraction of a cell inside a region from its point-membership predicate `inside`:
# an 8-corner + centre fast-path (fully in → 1, fully out → 0) then an n³ sub-sample of the
# boundary cells. Exact in the limit; assumes region features are resolved by the cell size
# (true of any cell-based method). Works for any predicate, so combinators reuse it directly.
# Fraction of a PARTICLE/Voronoi cell inside the region. An AMR cell is an axis-aligned cube, so
# _sample_fraction below samples a cube; a Voronoi cell is an irregular polyhedron we never receive
# (the snapshot gives only a generating point and a volume), so the cell is approximated by the
# SPHERE of the same volume, r_eff = (3V/4π)^(1/3), and sampled the same way. That is an
# approximation, but the alternative (a binary in/out test on the generator) is first-order wrong:
# on a CAMELS zoom, cell radii span 0.5–293 kpc, and for a 100 kpc sphere the mass in cells the
# boundary cuts through is 167 % of the mass enclosed. Sampling reuses the region's own `inside`
# predicate, so it works for every region type and every combinator.
@inline function _sphere_fraction(inside, cx, cy, cz, r; n::Int=8)
    allin = inside(cx, cy, cz); allout = !allin
    @inbounds for (dx, dy, dz) in ((r,0.0,0.0), (-r,0.0,0.0), (0.0,r,0.0),
                                   (0.0,-r,0.0), (0.0,0.0,r), (0.0,0.0,-r))
        if inside(cx+dx, cy+dy, cz+dz); allout = false; else; allin = false; end
    end
    allin  && return 1.0
    allout && return 0.0
    cnt = 0; tot = 0; step = 2r/n; r2 = r*r
    @inbounds for i in 0:n-1, j in 0:n-1, k in 0:n-1
        px = cx - r + (i+0.5)*step; py = cy - r + (j+0.5)*step; pz = cz - r + (k+0.5)*step
        ((px-cx)^2 + (py-cy)^2 + (pz-cz)^2) <= r2 || continue      # keep the ball, not the cube
        tot += 1; inside(px, py, pz) && (cnt += 1)
    end
    return tot == 0 ? 0.0 : cnt / tot
end

@inline function _sample_fraction(inside, nx, ny, nz, half; n::Int=8)
    allin = true; allout = true
    @inbounds for dz in (-half,half), dy in (-half,half), dx in (-half,half)
        if inside(nx+dx, ny+dy, nz+dz); allout = false; else; allin = false; end
    end
    if inside(nx,ny,nz); allout = false; else; allin = false; end
    allin  && return 1.0
    allout && return 0.0
    cnt = 0; step = 2half/n
    @inbounds for i in 0:n-1, j in 0:n-1, k in 0:n-1
        inside(nx-half+(i+0.5)*step, ny-half+(j+0.5)*step, nz-half+(k+0.5)*step) && (cnt += 1)
    end
    return cnt / (n^3)
end


# ---- axis-aligned bounding boxes (normalised [0,1] frame) --------------------------
# Conservative AABB per region, used to SKIP the membership/fraction evaluation for
# cells that cannot intersect the region. Results are bit-identical with and without
# the prune: a cell outside the box has fraction exactly 0 (and its complement exactly
# 1 under `inverse=true`). Boxes compose: union → hull, intersection → overlap,
# difference → the minuend's box, complement → everything.
function _bbox(r::Sphere, obj)
    c, tonorm = _norm_frame(obj, r.center, r.range_unit); R = tonorm(r.radius)
    return (c[1]-R, c[2]-R, c[3]-R), (c[1]+R, c[2]+R, c[3]+R)
end
function _bbox(r::Cylinder, obj)
    c, tonorm = _norm_frame(obj, r.center, r.range_unit)
    R = tonorm(r.radius); H = tonorm(r.height)
    w = r.axis ./ sqrt(sum(abs2, r.axis))
    # support function of an oriented cylinder along each coordinate axis
    e1 = abs(w[1])*H + R*sqrt(max(0.0, 1 - w[1]^2))
    e2 = abs(w[2])*H + R*sqrt(max(0.0, 1 - w[2]^2))
    e3 = abs(w[3])*H + R*sqrt(max(0.0, 1 - w[3]^2))
    return (c[1]-e1, c[2]-e2, c[3]-e3), (c[1]+e1, c[2]+e2, c[3]+e3)
end
function _bbox(r::Cuboid, obj)
    c, tonorm = _norm_frame(obj, r.center, r.range_unit)
    return (c[1]+tonorm(r.xrange[1]), c[2]+tonorm(r.yrange[1]), c[3]+tonorm(r.zrange[1])),
           (c[1]+tonorm(r.xrange[2]), c[2]+tonorm(r.yrange[2]), c[3]+tonorm(r.zrange[2]))
end
_bbox(r::SphericalShell, obj) =
    _bbox(sphere(r.r_out; center=r.center, range_unit=r.range_unit), obj)
_bbox(r::CylindricalShell, obj) =
    _bbox(cylinder(r.r_out, r.height; axis=r.axis, center=r.center, range_unit=r.range_unit), obj)
function _bbox(r::RegionUnion, obj)
    a = _bbox(r.a, obj); b = _bbox(r.b, obj)
    return min.(a[1], b[1]), max.(a[2], b[2])
end
function _bbox(r::RegionIntersection, obj)
    a = _bbox(r.a, obj); b = _bbox(r.b, obj)
    return max.(a[1], b[1]), min.(a[2], b[2])
end
_bbox(r::RegionDifference, obj) = _bbox(r.a, obj)
_bbox(r::RegionComplement, obj) = (-Inf, -Inf, -Inf), (Inf, Inf, Inf)



# point-membership hot loop (particles / clumps), specialized on the type of the prepared region
function _keeploop!(keep::Vector{Bool}, region::P, xs, ys, zs, bl::Float64, inverse::Bool,
                    blo1::Float64, blo2::Float64, blo3::Float64,
                    bhi1::Float64, bhi2::Float64, bhi3::Float64) where {P}
    @inbounds for i in eachindex(keep)
        px = xs[i]/bl; py = ys[i]/bl; pz = zs[i]/bl
        ins = blo1 <= px <= bhi1 && blo2 <= py <= bhi2 && blo3 <= pz <= bhi3 &&
              region(px, py, pz)
        keep[i] = inverse ? !ins : ins
    end
    return keep
end

# The part of each cell of a moving mesh that lies inside, the cell taken as a ball of its volume. A
# particle without a volume (stars, dark matter) is a point.
function _ballfracloop!(frac::Vector{Float64}, region::P, xs, ys, zs, volume, bl::Float64,
                        inverse::Bool, nsub::Int) where {P}
    @inbounds for i in eachindex(frac)
        px = xs[i]/bl; py = ys[i]/bl; pz = zs[i]/bl
        v = Float64(volume[i])
        f = isfinite(v) && v > 0 ? _sphere_fraction(region, px, py, pz, (3.0 * v / (4π)) ^ (1/3) / bl; n=nsub) :
            region(px, py, pz) ? 1.0 : 0.0
        frac[i] = inverse ? 1.0 - f : f
    end
    return frac
end

# Hot loop behind a FUNCTION BARRIER: the type of a prepared region is known only at run time;
# passing it as a parametric argument lets Julia compile one specialized loop per region type
# (≈10× over the dynamic-dispatch loop).
function _fracloop!(frac::Vector{Float64}, region::P,
                    cxv, cyv, czv, lvl, isamr::Bool, lmax::Int, split::Bool, inverse::Bool,
                    blo1::Float64, blo2::Float64, blo3::Float64,
                    bhi1::Float64, bhi2::Float64, bhi3::Float64) where {P}
    @inbounds for idx in eachindex(frac)
        f = 1.0 / 2^(isamr ? Int(lvl[idx]) : lmax)
        # the physical cell centre is (cx-0.5)·Δ (1-based level-lattice index; a cell spans
        # [(cx-1)Δ, cx·Δ]), the same convention the projection kernels use
        nx = (cxv[idx]-0.5)*f; ny = (cyv[idx]-0.5)*f; nz = (czv[idx]-0.5)*f; half = 0.5f
        fr = 0.0
        if nx+half >= blo1 && nx-half <= bhi1 &&
           ny+half >= blo2 && ny-half <= bhi2 &&
           nz+half >= blo3 && nz-half <= bhi3
            fr = split ? region(nx,ny,nz,half) : (region(nx,ny,nz) ? 1.0 : 0.0)
        end
        frac[idx] = inverse ? 1.0 - fr : fr
    end
    return frac
end

# Says once per session when a selection kept nothing or everything. The usual cause is a length
# in the wrong unit: region values read lengths in :kpc by default, the symbol form in box units.
function _coverage_hint(nsel::Integer, nrows::Integer, unit, what::AbstractString;
                        whole::Bool=true, verbose::Bool=true)
    nrows > 0 || return nothing
    body = ("Lengths and the center are read in range_unit = :$(unit). Region values such as",
            "sphere(10) default to :kpc, the form subregion(data, :sphere; ...) to :standard (box",
            "units). Check the size, the center and range_unit.")
    if nsel == 0
        hint(:region_selects_nothing, "the region holds none of the $nrows $what.", body...;
             verbose=verbose)
    elseif nsel == nrows && whole
        hint(:region_selects_everything, "the region holds all $nrows $what, as if there were no region.",
             body...; verbose=verbose)
    end
    return nothing
end
_region_unit(r::AbstractRegion) = hasproperty(r, :range_unit) ? r.range_unit : _region_unit(r.a)

# rebuild a data object of the same type with new data, copying every other (defined) field
function _copy_with_data(obj::T, newdata) where {T}
    out = T()
    @inbounds for f in fieldnames(T)
        f === :data ? setfield!(out, f, newdata) : (isdefined(obj, f) && setfield!(out, f, getfield(obj, f)))
    end
    return out
end

# How often a cut cell of this level is halved on each side: `refine` times, or until its children are no larger
# than `target`, a length in units of the box
_refine_depth(level::Int, refine::Int, target::Nothing) = refine
_refine_depth(level::Int, refine::Int, target::Float64) = clamp(ceil(Int, log2(1.0 / (target * 2^level))), 0, 10)

# About how many cells the refinement of a boundary makes: the surface inside each cut cell and what lies behind it
function _refined_cells(frac, keep, levels, refine::Int, target)
    cells = 0.0
    @inbounds for i in eachindex(frac)
        keep[i] && frac[i] < 1.0 - 1e-12 && (cells += 1.5 * 4.0^_refine_depth(Int(levels[i]), refine, target))
    end
    return cells
end

# Too many cells for the memory are an error at once, not after many minutes
function _check_refined_size(cells::Float64, columns::Int, what::AbstractString; room=2^30 * get_available_memory_gb())
    bytes = 8 * (2columns + 6) * cells                   # the columns, their copy in the table and six lists
    bytes <= room || throw(ArgumentError(
        "subregion: $what makes about $(round(cells, sigdigits=2)) cells at the edge of the region, which need " *
        "$(_human_bytes(bytes)). Free are $(_human_bytes(room)).\n" *
        "  Ask for a larger size with `refine_to`, or for a few levels with `refine=2`."))
    return nothing
end

"""
    subregion(data, region; split=true, inverse=false, nsub=8, refine=0, refine_to=nothing,
              verbose=true) -> same type as data

Select the part of `data` inside a region, counting cells cut by the boundary by the part that
lies inside. This is the recommended form.

A region is a value made by [`sphere`](@ref), [`cuboid`](@ref), [`cylinder`](@ref),
[`sphericalshell`](@ref) or [`cylindricalshell`](@ref), or a combination of regions with `∩`,
`∪`, `\\` and `!`. With `split=true` each kept cell stores the fraction of its volume inside
(`:fraction`), and `getvar(:mass)`, `getvar(:volume)` and [`msum`](@ref) use it, so totals are
the amounts inside the boundary and neighbouring regions add up exactly. Works on hydro,
gravity, RT, particle, clump and sink data.

# Arguments
- `data`: the object to select from, or an earlier selection; fractions of repeated cuts multiply.
- `region`: the region, e.g. `sphere(10; center=[:bc], range_unit=:kpc)`.

# Keywords
- `split::Bool = true`: store the fraction inside for cells on the boundary. `false` keeps a cell
  whole when its centre lies inside. For particles the default is `false`: points need no
  fraction, and `split=true` is allowed only for gas cells with a `:volume` (moving-mesh and SPH
  codes), sized as a sphere of the same volume. Clumps and sinks have no `split`.
- `inverse::Bool = false`: select the outside instead; with `split`, the fractions are `1 - f`.
- `nsub::Int = 8`: sample points per axis where the boundaries of two combined regions cut the
  same cell; spheres and tilted cylinders use at least `2nsub` columns per axis. A cuboid, and a
  cylinder or ring along a box axis, are computed exactly.
- `refine::Int = 0`: cell data only. Subdivide the boundary cells, as an octree, up to this many
  levels, so the boundary is placed to `cellsize/2^refine` and maps of the selection have sharper
  edges. Totals do not change. The cost grows with the boundary area, at most ``8^{refine}`` per
  boundary cell; 2 or 3 is usually enough.
- `refine_to = [length, unit]`: subdivide each boundary cell until its children are no larger
  than this, e.g. the `pxsize` of a later map. Not together with `refine`. When the cells would not
  fit into the memory, either keyword is an error before any work.
- `verbose::Bool = true`: print what is selected.

# Returns
An object of the same type as `data`, holding only the selected rows; cell data with `split=true`
also has the `:fraction` column.

On a 10 kpc sphere the split volume is off by -3·10⁻⁶ %, the centre test by +0.18 % with no
fixed sign, and whole cells by +12 %. For small regions the centre test is off by several per
cent; the table is on the Computation Reference page.

# Examples
```julia
julia> s = subregion(gas, sphere(10; center=[:bc], range_unit=:kpc));

julia> msum(s, :Msol)                                         # the mass inside 10 kpc

julia> disc = cylinder(15, 2; center=[:bc], range_unit=:kpc);

julia> ring = subregion(gas, disc ∩ !sphere(5; center=[:bc], range_unit=:kpc));

julia> stars = subregion(part, sphere(10; center=[:bc], range_unit=:kpc));
```

See also [`shellregion`](@ref), [`msum`](@ref), [`getmask`](@ref), [`filterdata`](@ref).
"""
function subregion(obj::_CellData, region::AbstractRegion; split::Bool=true,
                   inverse::Bool=false, nsub::Int=8, refine::Int=0,
                   refine_to::Union{Nothing,Real,AbstractVector}=nothing, verbose::Bool=true)
    verbose = checkverbose(verbose)
    refine > 0 && refine_to !== nothing &&
        error("subregion: give either `refine` (fixed depth) or `refine_to` (target size), not both.")
    # target child size in the normalised [0,1] frame (same frame as cellsize = 1/2^level)
    tnorm = refine_to === nothing ? nothing :
            refine_to isa AbstractVector ?
                Float64(refine_to[1]) / getunit(obj.info, :length, Symbol(refine_to[2])) / obj.boxlen :
                Float64(refine_to) / obj.boxlen
    tnorm !== nothing && tnorm <= 0 && error("subregion: `refine_to` must be a positive length.")
    prepared = _prepare(region, obj; nsub=nsub)
    data = obj.data
    cxv = IndexedTables.select(data, :cx); cyv = IndexedTables.select(data, :cy); czv = IndexedTables.select(data, :cz)
    # AMR carries a per-cell :level; a uniform grid has none → every cell is at lmax
    isamr = :level in propertynames(IndexedTables.columns(data))
    lvl = isamr ? IndexedTables.select(data, :level) : nothing
    if (refine > 0 || tnorm !== nothing) && !(split && isamr)
        split || @warn "subregion: `refine`/`refine_to` require `split=true`; ignoring them." maxlog=1
        (split && !isamr) && @warn "subregion: `refine`/`refine_to` require AMR data (a :level column); ignoring them." maxlog=1
        refine = 0; tnorm = nothing
    end
    # cells outside this box have fraction exactly 0; hoist into typed scalars so the
    # hot loop compares Float64s (the _bbox call itself is dynamic on the region type)
    _blo, _bhi = _bbox(region, obj)
    blo1 = Float64(_blo[1]); blo2 = Float64(_blo[2]); blo3 = Float64(_blo[3])
    bhi1 = Float64(_bhi[1]); bhi2 = Float64(_bhi[2]); bhi3 = Float64(_bhi[3])
    nrows = length(data); frac = Vector{Float64}(undef, nrows)
    _fracloop!(frac, prepared, cxv, cyv, czv, lvl, isamr, Int(obj.lmax),
               split, inverse, blo1, blo2, blo3, bhi1, bhi2, bhi3)
    cols = IndexedTables.columns(data)
    # The object may ALREADY carry a `:fraction` from an earlier split cut. Combine with it
    # rather than replacing it; otherwise a cell half inside the first region but fully inside
    # this one comes back as 1.0 and is counted whole. `f₁·f₂` is exact whenever either region
    # contains the cell outright (the common case) and approximates a doubly-straddled cell, so
    # the hint below points at `region₁ ∩ region₂`, which evaluates the true joint fraction.
    prior = (split && :fraction in propertynames(cols)) ?
            IndexedTables.select(data, :fraction) : nothing
    if prior !== nothing
        hint(:chained_split_region,
             "this object was already split by a region, the fractions are being combined.",
             "f = f_previous * f_this is exact unless a cell straddles BOTH boundaries, where it",
             "approximates the overlap. For the joint cut, compose the regions instead:",
             "subregion(obj, region1 ∩ region2).";
             verbose=verbose)
    end
    # `frac` stays the PURE fraction w.r.t. this region: the refine branch below needs it for its
    # geometry and stop tests. The combined value is what gets stored / decides what is kept.
    fcomb = prior === nothing ? frac : frac .* prior
    keep = fcomb .> 1e-12
    if refine == 0 && tnorm === nothing
        keptcols = map(c -> c[keep], cols)
        newcols = split ? merge(keptcols, (fraction = fcomb[keep],)) : keptcols
        newdata = IndexedTables.table(newcols; pkey = collect(IndexedTables.pkeynames(data)))
        if verbose
            println("Region: ", nameof(typeof(region)), split ? "  (cells split at the boundary)" : "  (whole cells)")
            println("Selected cells: ", length(newdata), " / ", nrows)
        end
        _coverage_hint(length(newdata), nrows, _region_unit(region), "cells";
                       whole=all(>=(1.0), fcomb), verbose=verbose)
        return _copy_with_data(obj, newdata)
    end
    # geometric boundary refinement: replace straddling cells by their octree children,
    # recursing up to `refine` levels; interior children stop, exterior children vanish
    how = tnorm === nothing ? "refine=$(refine)" : "refine_to=$(refine_to)"
    _check_refined_size(_refined_cells(frac, keep, lvl, refine, tnorm), length(cols), how)
    CT = eltype(cxv); LT = eltype(lvl)
    idxmap = Int[]; cxn = CT[]; cyn = CT[]; czn = CT[]; lvln = LT[]; fracn = Float64[]
    # `pscale` carries any fraction the parent cell already had from an earlier split cut; the
    # refinement itself is computed against THIS region only (so the stop tests stay meaningful)
    # and the prior is applied to the fraction that is finally stored.
    function emit!(i::Int, cx::Int, cy::Int, cz::Int, L::Int, fr::Float64, depth::Int,
                   pscale::Float64)
        fr <= 1e-12 && return
        if fr >= 1.0 - 1e-12 || depth == 0
            push!(idxmap, i); push!(cxn, CT(cx)); push!(cyn, CT(cy)); push!(czn, CT(cz))
            push!(lvln, LT(L)); push!(fracn, fr * pscale)
            return
        end
        Lc = L + 1; f = 1.0 / 2^Lc; halfc = 0.5f
        for kk in 0:1, jj in 0:1, ii in 0:1
            ccx = 2cx - 1 + ii; ccy = 2cy - 1 + jj; ccz = 2cz - 1 + kk
            frc = prepared((ccx-0.5)*f, (ccy-0.5)*f, (ccz-0.5)*f, halfc)
            inverse && (frc = 1.0 - frc)
            emit!(i, ccx, ccy, ccz, Lc, frc, depth - 1, pscale)
        end
    end
    @inbounds for i in 1:nrows
        keep[i] || continue
        d = frac[i] < 1.0 - 1e-12 ? _refine_depth(Int(lvl[i]), refine, tnorm) : 0
        emit!(i, Int(cxv[i]), Int(cyv[i]), Int(czv[i]), Int(lvl[i]), frac[i], d,
              prior === nothing ? 1.0 : prior[i])
    end
    newcols = merge(map(c -> c[idxmap], cols),
                    (level = lvln, cx = cxn, cy = cyn, cz = czn, fraction = fracn))
    newdata = IndexedTables.table(newcols; pkey = collect(IndexedTables.pkeynames(data)))
    out = _copy_with_data(obj, newdata)
    # children live at deeper levels: raise lmax so downstream getvar/projection take the
    # per-row :level path (this also makes refine work on uniform-grid inputs, whose
    # cellsize would otherwise be read as boxlen/2^lmax for every row)
    isempty(lvln) || (out.lmax = max(out.lmax, Int(maximum(lvln))))
    if verbose
        println("Region: ", nameof(typeof(region)), "  (cells split at the boundary, ", how, ")")
        println("Selected cells: ", length(newdata), " / ", nrows)
    end
    _coverage_hint(length(newdata), nrows, _region_unit(region), "cells"; whole=false, verbose=verbose)
    return out
end

function subregion(obj::PartDataType, region::AbstractRegion; split::Bool=false,
                   inverse::Bool=false, nsub::Int=8, verbose::Bool=true)
    verbose = checkverbose(verbose)
    split || return _points_inside(obj, region, "particles"; inverse, verbose)

    # `split` needs a cell size: only gas cells carry :volume. Point particles (DM, stars) have no
    # extent, so the in/out test on their position is already exact and split is meaningless.
    cols = IndexedTables.columns(obj.data)
    :volume in propertynames(cols) || throw(ArgumentError(
        "subregion(particles; split=true) needs a :volume column to size each " *
        "cell (AREPO/GADGET gas). Point particles have no extent, use split=false."))
    nrows = length(obj.data)
    frac = Vector{Float64}(undef, nrows)
    _ballfracloop!(frac, _prepare(region, obj), cols.x, cols.y, cols.z, cols.volume, Float64(obj.boxlen), inverse, nsub)
    :fraction in propertynames(cols) && (frac .*= cols.fraction)        # cut before: both parts count
    inside = frac .> 1e-12
    newdata = IndexedTables.table(merge(map(c -> c[inside], cols), (fraction = frac[inside],));
                                  pkey = collect(IndexedTables.pkeynames(obj.data)))
    if verbose
        println("Region: ", nameof(typeof(region)), "  (particles, split)")
        println("Selected particles: ", length(newdata), " / ", nrows,
                "   partial cells: ", count(f -> 1e-12 < f < 1 - 1e-12, frac))
    end
    _coverage_hint(length(newdata), nrows, _region_unit(region), "particles";
                   whole=all(>=(1.0), frac), verbose=verbose)
    return _copy_with_data(obj, newdata)
end

# clumps lie at their peak
subregion(obj::ClumpDataType, region::AbstractRegion; inverse::Bool=false, verbose::Bool=true) =
    _points_inside(obj, region, "clumps"; inverse, verbose=checkverbose(verbose))
subregion(obj::SinkDataType, region::AbstractRegion; inverse::Bool=false, verbose::Bool=true) =
    _points_inside(obj, region, "sinks"; inverse, verbose=checkverbose(verbose))

# points have no extent, they are inside or outside
function _points_inside(obj, region, what::AbstractString; inverse::Bool, verbose::Bool)
    keep = getmask(obj, region)
    inverse && (keep = .!keep)
    data = obj.data
    newdata = IndexedTables.table(map(c -> c[keep], IndexedTables.columns(data));
                                  pkey = collect(IndexedTables.pkeynames(data)))
    if verbose
        println("Region: ", nameof(typeof(region)), "  ($what)")
        println("Selected $what: ", length(newdata), " / ", length(data))
    end
    _coverage_hint(length(newdata), length(data), _region_unit(region), what; verbose=verbose)
    return _copy_with_data(obj, newdata)
end

# ---- @region: readability sugar for composite definitions --------------------------
const _REGION_CTORS = Set([:sphere, :cuboid, :cylinder, :sphericalshell, :cylindricalshell, :Sphere, :Cuboid, :Cylinder, :SphericalShell, :CylindricalShell])

_region_ctor_name(f) = f isa Symbol ? f :
    (f isa Expr && f.head === :. && f.args[2] isa QuoteNode ? f.args[2].value : nothing)

function _region_inject!(ex, unit, centr)
    ex isa Expr || return ex
    if ex.head === :call && _region_ctor_name(ex.args[1]) in _REGION_CTORS
        # collect kwarg names already present (both `f(x; k=v)` and `f(x, k=v)` forms)
        present = Set{Symbol}()
        params = nothing
        for a in ex.args[2:end]
            if a isa Expr && a.head === :parameters
                params = a
                for kw in a.args
                    kw isa Expr && kw.head === :kw && push!(present, kw.args[1])
                end
            elseif a isa Expr && a.head === :kw
                push!(present, a.args[1])
            end
        end
        if params === nothing
            params = Expr(:parameters)
            insert!(ex.args, 2, params)
        end
        unit  !== nothing && !(:range_unit in present) &&
            push!(params.args, Expr(:kw, :range_unit, unit))
        centr !== nothing && !(:center in present) &&
            push!(params.args, Expr(:kw, :center, centr))
    end
    for a in ex.args
        _region_inject!(a, unit, centr)
    end
    return ex
end

"""
    @region [unit=…] [center=…] begin … end

Build a (composite) region with shared constructor defaults and named parts. Inside the
block, every `Sphere`/`Cuboid`/`Cylinder`/`SphericalShell`/`CylindricalShell` call that
does not set `range_unit`/`center` itself receives the block's `unit`/`center`; explicit
keywords always win. Assignments name intermediate parts; the block's last expression is
the returned region, an ordinary [`AbstractRegion`](@ref) value, identical to writing
the constructors out by hand.

```julia
capstone = @region unit=:kpc center=[:bc] begin
    disc    = cylinder(12, 2)
    blister = sphere(2.5; center=[30, :bc, 26])   # explicit center wins
    chimney = cylinder(1.2, 5; center=[19, :bc, :bc])
    (disc ∪ blister) \\ chimney
end
subregion(gas, capstone)
```
"""
macro region(args...)
    isempty(args) && error("@region needs a begin…end block")
    block = args[end]
    block isa Expr && block.head === :block || error("@region: the last argument must be a begin…end block")
    unit = nothing; centr = nothing
    for a in args[1:end-1]
        (a isa Expr && a.head === :(=) && a.args[1] isa Symbol) ||
            error("@region options must be `unit=…` or `center=…`")
        if a.args[1] === :unit
            unit = a.args[2]
        elseif a.args[1] === :center
            centr = a.args[2]
        else
            error("@region: unknown option `$(a.args[1])` (use `unit=` / `center=`)")
        end
    end
    walked = _region_inject!(copy(block), unit, centr)
    return esc(Expr(:let, Expr(:block), walked))
end
