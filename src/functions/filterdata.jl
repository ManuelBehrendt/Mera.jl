# =====================================================================================
#  filterdata.jl: value-space selection on ANY getvar quantity
# -------------------------------------------------------------------------------------
#  The value-space analogue of `subregion`: composable `FilterCondition` value types that
#  select cells/particles by a *physical quantity* (`:T`, `:vr`, `:mach`, `:rho`, …, anything
#  `getvar` computes, in any unit), with boolean algebra (`&` `|` `!`). Two verbs:
#    getmask(obj, cond)    -> BitVector   (pass to getvar/projection/statistics `mask=`)
#    filterdata(obj, cond) -> a NEW Mera object of the same type (chainable with projection,
#                             getvar, subregion, …).
#  Masks are built vectorised through `getvar` (fast; no per-row closures), so they work on
#  derived quantities that the raw-column `@filter` macro cannot see. Works on every type
#  `getvar` supports: hydro, gravity, RT, particles, clumps.
# =====================================================================================

"""    FilterCondition

Supertype of the composable value-space selectors passed to [`getmask`](@ref) /
[`filterdata`](@ref): [`Above`](@ref), [`Below`](@ref), [`InRange`](@ref). Combine them with
`&` (and), `|` (or) and `!` (not), e.g. `Above(:T, 1e4; unit=:K) & Below(:rho, 100; unit=:nH)`."""
abstract type FilterCondition end

"""    Above(quantity, value; unit=:standard)

Keep rows where `getvar(obj, quantity, unit) > value`."""
struct Above <: FilterCondition; quantity::Symbol; value::Float64; unit::Symbol; end
Above(q::Symbol, v::Real; unit::Symbol=:standard) = Above(q, Float64(v), unit)

"""    Below(quantity, value; unit=:standard)

Keep rows where `getvar(obj, quantity, unit) < value`."""
struct Below <: FilterCondition; quantity::Symbol; value::Float64; unit::Symbol; end
Below(q::Symbol, v::Real; unit::Symbol=:standard) = Below(q, Float64(v), unit)

"""    InRange(quantity, lo, hi; unit=:standard)

Keep rows where `lo ≤ getvar(obj, quantity, unit) ≤ hi`."""
struct InRange <: FilterCondition; quantity::Symbol; lo::Float64; hi::Float64; unit::Symbol; end
InRange(q::Symbol, lo::Real, hi::Real; unit::Symbol=:standard) = InRange(q, Float64(lo), Float64(hi), unit)

"""    Equals(quantity, value; unit=:standard, atol=0.0)

Keep rows where `getvar(obj, quantity, unit) == value` (within `atol`). Best for discrete
fields such as `:level`, particle ids or `:family`."""
struct Equals <: FilterCondition; quantity::Symbol; value::Float64; unit::Symbol; atol::Float64; end
Equals(q::Symbol, v::Real; unit::Symbol=:standard, atol::Real=0.0) = Equals(q, Float64(v), unit, Float64(atol))

"""    IsFinite(quantity; unit=:standard)

Keep rows where `getvar(obj, quantity, unit)` is finite (drops `NaN`/`Inf`): data hygiene,
e.g. before a statistic. Combine with `!` to select the non-finite rows instead."""
struct IsFinite <: FilterCondition; quantity::Symbol; unit::Symbol; end
IsFinite(q::Symbol; unit::Symbol=:standard) = IsFinite(q, unit)

"""    AbovePercentile(quantity, p; unit=:standard)
    BelowPercentile(quantity, p; unit=:standard)

Keep rows above (below) the `p`-th percentile of `quantity` over `obj` (`p ∈ [0,100]`), an
**adaptive** threshold, e.g. the densest 10 % of cells: `AbovePercentile(:rho, 90)`."""
struct AbovePercentile <: FilterCondition; quantity::Symbol; p::Float64; unit::Symbol; end
AbovePercentile(q::Symbol, p::Real; unit::Symbol=:standard) = AbovePercentile(q, Float64(p), unit)

"""    BelowPercentile(quantity, p; unit=:standard)

Keep rows below the `p`-th percentile of `quantity` over `obj` (`p ∈ [0,100]`); the lower
counterpart of [`AbovePercentile`](@ref)."""
struct BelowPercentile <: FilterCondition; quantity::Symbol; p::Float64; unit::Symbol; end
BelowPercentile(q::Symbol, p::Real; unit::Symbol=:standard) = BelowPercentile(q, Float64(p), unit)

"""    Satisfies(quantity, f; unit=:standard)

Keep rows where `f(value)::Bool` for each `getvar(obj, quantity, unit)` value, a composable
arbitrary predicate (the value-type form of the `filterdata(obj, :q, pred)` shorthand)."""
struct Satisfies <: FilterCondition; quantity::Symbol; f; unit::Symbol; end
Satisfies(q::Symbol, f; unit::Symbol=:standard) = Satisfies(q, f, unit)

# internal boolean combinators (built via the operators below)
struct _And <: FilterCondition; a::FilterCondition; b::FilterCondition; end
struct _Or  <: FilterCondition; a::FilterCondition; b::FilterCondition; end
struct _Not <: FilterCondition; a::FilterCondition; end
Base.:&(a::FilterCondition, b::FilterCondition) = _And(a, b)
Base.:|(a::FilterCondition, b::FilterCondition) = _Or(a, b)
Base.:!(a::FilterCondition)                     = _Not(a)

# Vectorised quantity fetch (getvar in the requested unit; :standard = code units).
#
# `center` and `vcenter` are forwarded only when given, so a call that passes neither behaves
# exactly as before. They matter because a condition on a derived quantity inherits getvar's
# defaults: without `center` a radius like :r_cylinder is measured from the box CORNER, and
# without `vcenter` a velocity-derived quantity like :mach is in the BOX frame. On a galaxy
# sitting in the middle of its box, and rotating, both defaults give an answer nobody wants.
function _qvals(obj, q::Symbol, unit::Symbol; center=nothing, center_unit::Symbol=:standard,
                vcenter=nothing)
    kw = NamedTuple()
    center  === nothing || (kw = (; kw..., center=center, center_unit=center_unit))
    vcenter === nothing || (kw = (; kw..., vcenter=vcenter))
    isempty(kw) && return unit === :standard ? getvar(obj, q) : getvar(obj, q, unit)
    return unit === :standard ? getvar(obj, q; kw...) : getvar(obj, q, unit; kw...)
end

_mask(c::Above, obj; kw...)   = _qvals(obj, c.quantity, c.unit; kw...) .> c.value
_mask(c::Below, obj; kw...)   = _qvals(obj, c.quantity, c.unit; kw...) .< c.value
_mask(c::InRange, obj; kw...) = (v = _qvals(obj, c.quantity, c.unit; kw...); (v .>= c.lo) .& (v .<= c.hi))
_mask(c::Equals, obj; kw...)  = (v = _qvals(obj, c.quantity, c.unit; kw...); c.atol == 0.0 ? (v .== c.value) : (abs.(v .- c.value) .<= c.atol))
_mask(c::IsFinite, obj; kw...)        = isfinite.(_qvals(obj, c.quantity, c.unit; kw...))
_mask(c::AbovePercentile, obj; kw...) = (v = _qvals(obj, c.quantity, c.unit; kw...); v .>  quantile(v, c.p/100))
_mask(c::BelowPercentile, obj; kw...) = (v = _qvals(obj, c.quantity, c.unit; kw...); v .<  quantile(v, c.p/100))
_mask(c::Satisfies, obj; kw...)       = c.f.(_qvals(obj, c.quantity, c.unit; kw...))
_mask(c::_And, obj; kw...)    = _mask(c.a, obj; kw...) .& _mask(c.b, obj; kw...)
_mask(c::_Or, obj; kw...)     = _mask(c.a, obj; kw...) .| _mask(c.b, obj; kw...)
_mask(c::_Not, obj; kw...)    = .!_mask(c.a, obj; kw...)

"""
    getmask(obj, condition) -> BitVector
    getmask(obj, quantity, predicate; unit=:standard) -> BitVector

Build a boolean selection mask over `obj`'s rows from a value-space `condition`
([`FilterCondition`](@ref), composable with `&`/`|`/`!`) or from a `quantity`/`predicate`
pair (e.g. `getmask(gas, :T, >(1e4); unit=:K)`). The mask is computed vectorised through
[`getvar`](@ref), so it works on any derived quantity; pass it to `getvar`/`projection`/
statistics via their `mask=` keyword without copying the data.

A condition inherits [`getvar`](@ref)'s defaults, so give it the same frame you would give
`getvar`: `center` (with `center_unit`) for a quantity measured from a point, and `vcenter`
for one measured in a velocity frame. Without `center`, a radius such as `:r_cylinder` is
measured from the box corner. Without `vcenter`, `:mach` and the other velocity-derived
quantities are in the box frame, which on a rotating disc is not the number you want.

The quantity is computed on all threads of Julia, or on `max_threads` of them, as in [`getvar`](@ref). One thread tests
the condition, so a `predicate` of yours need not be ready for threads.
"""
getmask(obj, c::FilterCondition; center=nothing, center_unit::Symbol=:standard,
        vcenter=nothing, max_threads::Int=Threads.nthreads()) =
    BitVector(@with_threads max_threads _mask(c, obj; center=center, center_unit=center_unit, vcenter=vcenter))
getmask(obj, quantity::Symbol, pred; unit::Symbol=:standard, center=nothing,
        center_unit::Symbol=:standard, vcenter=nothing, max_threads::Int=Threads.nthreads()) =
    BitVector(@with_threads max_threads pred.(_qvals(obj, quantity, unit; center=center, center_unit=center_unit,
                                                     vcenter=vcenter)))

"""
    getmask(obj, region::AbstractRegion; max_threads=Threads.nthreads()) -> BitVector

A **geometric** selection mask: `true` for the rows inside `region`
([`sphere`](@ref), [`cylinder`](@ref), [`cuboid`](@ref), the shells, and anything built from
them with `&`/`|`/`!`/`-`).

`subregion`/`shellregion` return a new *object*; this returns the mask itself, so geometry
composes with the `mask=` keyword that `getvar`, `projection`, `profile`, `phase`, `msum` and
the statistics already accept, and with value-space conditions, via `&`:

```julia
inner = getmask(gas, sphere(r200, center=halo_pos, range_unit=:kpc))
msum(gas, :Msol, mask=inner)
profile(gas, :r_sphere, :T; mask = inner & getmask(gas, :T, >(1e4); unit=:K))
```

It uses the same containment test and AABB pruning as `subregion`, so a mask and a subregion
always agree on which rows are in. Hand-rolling the radius arithmetic instead is where the
`ckpc/h`-versus-normalised-centre confusion bites; `range_unit` is handled here once.

Cells straddling the boundary are **in or out** by their centre; a mask has no room for the
fractional membership that `subregion(obj, region)` computes with its default `split=true`. Use
`subregion` when the edge matters.

The work is shared by all threads of Julia, and [`show_threading_info`](@ref) says how to get more of them. `max_threads`
is the most threads that this call may use. The result is the same with any number of them, bit for bit.
"""
getmask(obj, region::AbstractRegion; max_threads::Int=Threads.nthreads()) =
    @with_threads max_threads _rows_inside(obj, region)

function _rows_inside(obj, region)
    prepared = _prepare(region, obj)
    # Cells: the loop of `subregion`, so that the two can never diverge. `split=false` gives the
    # centre-inside test that a mask needs.
    :cx in propertynames(IndexedTables.columns(obj.data)) &&
        return _cell_fractions(obj, region, prepared; split=false) .> 0.5
    # Points: particles, sinks, and clumps at their peak. Positions in code units.
    lo, hi = map(corner -> Float64.(corner), _bbox(region, obj))
    L = Float64(obj.boxlen)
    return BitVector(_points_where(obj) do x, y, z; @inline
        p = (x / L, y / L, z / L)
        lo[1] <= p[1] <= hi[1] && lo[2] <= p[2] <= hi[2] && lo[3] <= p[3] <= hi[3] && prepared(p...)
    end)
end

"""
    filterdata(obj, condition...; verbose=true) -> same-type Mera object
    filterdata(obj, quantity, predicate; unit=:standard, verbose=true) -> same-type Mera object

Select the rows of `obj` (hydro / gravity / RT / particles / clumps) matching a value-space
`condition` and return a **new object of the same type**, chainable with `projection`,
`getvar`, `subregion`, … . Conditions select by any [`getvar`](@ref) quantity in any unit, `:SI`
and `:cgs` too, and compose with `&`/`|`/`!`; several positional conditions are AND-combined. The
`quantity`/`predicate` form is a shorthand for a single condition.

```julia
hot   = filterdata(gas, Above(:T, 1e4; unit=:K))
cold_dense = filterdata(gas, Below(:T, 1e3; unit=:K) & Above(:rho, 100; unit=:nH))
disc  = filterdata(gas, InRange(:r_cylinder, 0, 15; unit=:kpc), center=[:bc])
```

`center`, `center_unit` and `vcenter` are passed straight to [`getvar`](@ref) and default to
its defaults, which means a radius is measured from the box corner and a velocity-derived
quantity is in the box frame. Give them whenever the condition names a quantity that depends
on where the object is, or on how fast it moves:

```julia
filterdata(gas, InRange(:r_cylinder, 0, 10; unit=:kpc), center=[:bc])   # about the box centre
filterdata(gas, Above(:mach, 1), vcenter=:auto)                        # in the gas rest frame
```

The quantity is computed, and the chosen rows are copied, on all threads of Julia, or on `max_threads` of them. The result
does not depend on their number. One thread tests the condition, so a `predicate` of yours need not be ready for threads.
"""
function filterdata(obj, c::FilterCondition; center=nothing, center_unit::Symbol=:standard,
                    vcenter=nothing, verbose::Bool=true, max_threads::Int=Threads.nthreads())
    verbose = checkverbose(verbose)
    @with_threads max_threads begin
        mask = _mask(c, obj; center=center, center_unit=center_unit, vcenter=vcenter)
        if verbose
            println("Filter: ", nameof(typeof(obj)))
            println("Selected rows: ", count(mask), " / ", length(obj.data))
        end
        return _copy_with_data(obj, obj.data[mask])
    end
end
filterdata(obj, c1::FilterCondition, c2::FilterCondition, rest::FilterCondition...; kw...) =
    filterdata(obj, foldl(&, (c1, c2, rest...)); kw...)
filterdata(obj, quantity::Symbol, pred; unit::Symbol=:standard, kw...) =
    filterdata(obj, _PredCond(quantity, pred, unit); kw...)

# adapter so the quantity/predicate shorthand reuses the same machinery
struct _PredCond <: FilterCondition; quantity::Symbol; pred; unit::Symbol; end
_mask(c::_PredCond, obj; kw...) = c.pred.(_qvals(obj, c.quantity, c.unit; kw...))
