# =====================================================================================
#  Composable report system — Phase 1 (cards + read-once engine + plan)
# -------------------------------------------------------------------------------------
#  Compose which quantities/functions to combine into ONE first-look output. You declare a
#  ReportPlan of typed *cards* (projection / phase / profile / scalar) across data types
#  (Phase 1: hydro + particles); the engine unions each card's variable requirements (via
#  `getvar_requirements`), reads each datatype ONCE with the minimal var set, computes every
#  card, and returns a single `QuickReport` that renders to ascii / jld2 / file backends.
#  The classic `quicklook` is the degenerate default plan (sd map + ρ–T phase + ρ(r) profile).
#
#  Phase 1 = end-to-end report(plan; output=:ascii|:jld2|:file) with a STATIC cost preview.
#  (Calibrated cost model, budget auto-downgrade, Makie plotting, and the full catalogue /
#  gravity·RT·clumps / cross-datatype cards are later phases.)
# =====================================================================================

# ---- what a card names (its `kind`) and what has to be read for it: `:stars` and `:dm` are parts of
# the particles. The registry of derived fields says `:particle`.
_card_kind(k::Symbol) = k === :particle ? :particles : k
_norm_dt(k::Symbol) = k in (:particle, :stars, :dm) ? :particles : k
_regkind(dt::Symbol) = dt === :particles ? :particle : dt

# the part of a loaded object that a card of this kind is about
function _of_kind(data, kind::Symbol)
    kind in (:stars, :dm) || return data
    stars, dm = _star_dm_masks(data)
    return _copy_with_data(data, _subset_table(getfield(data, :data), kind === :stars ? stars : dm))
end

_datatype_available(info, dt::Symbol) =
    dt === :hydro ? info.hydro : dt === :particles ? info.particles :
    dt === :gravity ? info.gravity : dt === :rt ? info.rt : dt === :clumps ? info.clumps : false

_finite_extrema(a) = (v = filter(isfinite, vec(a)); isempty(v) ? (NaN, NaN) : extrema(v))

# =====================================================================================
#  Recipe cards (what the user composes). The card TYPE selects the Mera function.
# =====================================================================================
"""
Abstract supertype of the recipe cards you compose into a [`report`](@ref).

A card describes one panel, what to compute and how to draw it, and its concrete type
selects which Mera function runs. `ProjectionCard` is the most common; others cover phase
diagrams, profiles and scalars. Build a list of cards and hand it to `report`.

The first argument of a card says what it is about: `:hydro`, `:particles`, `:stars` or `:dm` (the
stars or the dark matter among the particles), `:gravity`, `:rt` or `:clumps`.
"""
abstract type ReportCard end

struct ProjectionCard <: ReportCard
    kind::Symbol; var::Symbol; unit::Symbol; weight::Symbol
    res::Int; direction::Symbol; center::Vector{Any}; range_unit::Symbol; label::String
    # `pxsize` is `nothing` unless the card was built with one. Cards are constructed before any
    # data is loaded, so a physical pixel size cannot be turned into a pixel count here — it is
    # passed to `projection` as-is, and the cost model resolves it against `boxlen` once `info`
    # is known. `res` remains the data-independent fallback.
    pxsize::Union{Nothing,Vector{Any}}
end
"""    ProjectionCard(kind, var; unit=:standard, weight=:mass, res=256, pxsize=nothing, direction=:z, center=[:bc], range_unit=:standard, label="")

A [`projection`](@ref) card (surface-density / mass-weighted map) for a [`ReportPlan`](@ref).

Resolution is set either by `res` (pixels per side) or by `pxsize=[value, unit]` (physical size
of a pixel, e.g. `[100., :pc]`). `pxsize` wins when both are given. `weight` is what a mean along the
line of sight is weighted by. With `:mass`, particles that carry a size of their own are smoothed over
it, as in [`projection`](@ref); for particles `:sph` and `:voronoi` are possible as well. Because a card is built
before the simulation is read, a `pxsize` cannot be converted to a pixel count until `report`
runs — `estimate`/`preview` therefore resolve it against the box at that point.
"""
ProjectionCard(kind::Symbol, var::Symbol; unit::Symbol=:standard, weight::Symbol=:mass,
               res::Int=256, pxsize=nothing, direction::Symbol=:z, center=[:bc],
               range_unit::Symbol=:standard, label::String="") =
    ProjectionCard(_card_kind(kind), var, unit, weight, res, direction, collect(Any, _as_center(center)),
                   range_unit, label == "" ? "$(_card_kind(kind))_$(var)_map" : label,
                   pxsize === nothing ? nothing : collect(Any, pxsize))

struct PhaseCard <: ReportCard
    kind::Symbol; xvar::Symbol; yvar::Symbol; weight::Symbol
    nbins::Tuple{Int,Int}; xscale::Symbol; yscale::Symbol; xunit::Symbol; yunit::Symbol; label::String
end
"""    PhaseCard(kind, xvar, yvar; weight=:mass, nbins=(80,80), xscale=:log, yscale=:log, xunit=:standard, yunit=:standard, label="")

A [`phase`](@ref) (2-D histogram) card for a [`ReportPlan`](@ref)."""
PhaseCard(kind::Symbol, xvar::Symbol, yvar::Symbol; weight::Symbol=:mass, nbins=(80, 80),
          xscale::Symbol=:log, yscale::Symbol=:log, xunit::Symbol=:standard, yunit::Symbol=:standard,
          label::String="") =
    PhaseCard(_card_kind(kind), xvar, yvar, weight, (Int(nbins[1]), Int(nbins[2])), xscale, yscale,
              xunit, yunit, label == "" ? "$(xvar)_$(yvar)_phase" : label)

struct ProfileCard <: ReportCard
    kind::Symbol; xvar::Symbol; yvar::Union{Symbol,Nothing}; weight::Symbol; nbins::Int
    geometry::Symbol; unit::Symbol; xunit::Symbol; range_unit::Symbol; center::Vector{Any}
    yscale::Symbol; label::String
end
"""    ProfileCard(kind, xvar, yvar=nothing; weight=:mass, nbins=40, geometry=:none, unit=:standard, xunit=:standard, range_unit=:standard, center=[:bc], yscale=:auto, label="")

A [`profile`](@ref) (1-D radial/other profile) card for a [`ReportPlan`](@ref). For a disk galaxy use
`xvar=:r_cylinder, geometry=:cylindrical` (radius in the disk plane); `:r_sphere, geometry=:spherical`
suits a halo/spheroid. `yscale` sets the y-axis when plotted: `:log`/`:log10` (log₁₀), `:identity`
(linear), or `:auto` (log when the profile is positive and spans ≳ 1.5 decades, e.g. density)."""
ProfileCard(kind::Symbol, xvar::Symbol, yvar::Union{Symbol,Nothing}=nothing; weight::Symbol=:mass,
            nbins::Int=40, geometry::Symbol=:none, unit::Symbol=:standard, xunit::Symbol=:standard,
            range_unit::Symbol=:standard, center=[:bc], yscale::Symbol=:auto, label::String="") =
    ProfileCard(_card_kind(kind), xvar, yvar, weight, nbins, geometry, unit, xunit, range_unit,
                collect(Any, _as_center(center)), yscale, label == "" ? "$(yvar === nothing ? xvar : yvar)_profile" : label)

struct ScalarCard <: ReportCard
    kind::Symbol; var::Symbol; reduce::Symbol; unit::Symbol; fraction::Bool
    relative_to::Union{Symbol,Nothing}; mask::Union{Function,Nothing}; label::String
end
"""    ScalarCard(kind, var; reduce=:sum, unit=:standard, fraction=false, relative_to=nothing, mask=nothing, label="")

A scalar reduction card (`reduce ∈ :sum,:mean,:extrema,:count`); `mask=obj->BitVector` restricts the
rows. `fraction=true` divides by the total of `relative_to` (or `var`) over all rows, and with
`reduce=:count` by the number of all rows."""
function ScalarCard(kind::Symbol, var::Symbol; reduce::Symbol=:sum, unit::Symbol=:standard, fraction::Bool=false,
                    relative_to::Union{Symbol,Nothing}=nothing, mask::Union{Function,Nothing}=nothing,
                    label::String="")
    reduce in (:sum, :mean, :extrema, :count) ||
        throw(ArgumentError("ScalarCard: reduce must be :sum, :mean, :extrema or :count, not :$reduce"))
    fraction && !(reduce in (:sum, :count)) &&
        throw(ArgumentError("ScalarCard: a fraction is a share of the total, so it needs reduce=:sum or :count, not :$reduce"))
    return ScalarCard(_card_kind(kind), var, reduce, unit, fraction, relative_to, mask,
                      label == "" ? "$(var)_$(reduce)$(fraction ? "_frac" : "")" : label)
end

struct SFRCard <: ReportCard
    kind::Symbol; tbinsize::Float64; trange::Vector{Any}; unit::Symbol; mode::Symbol
    mass::Symbol; mask::Union{Function,Nothing}; label::String
end
"""    SFRCard(kind=:particles; tbinsize=10.0, trange=[0.0,missing], unit=:Msol_yr, mode=:none, mass=:auto, mask=nothing, label="")

A star-formation-history card ([`sfr`](@ref)), in M⊙/yr, the only `unit` there is. `mode=:probability`
gives the normalised SFH (a fraction); `mass=:auto` prefers a stored initial-mass field;
`mask=obj->BitVector` subselects."""
function SFRCard(kind::Symbol=:particles; tbinsize::Real=10.0, trange=[0.0, missing], unit::Symbol=:Msol_yr,
                 mode::Symbol=:none, mass::Symbol=:auto, mask::Union{Function,Nothing}=nothing, label::String="")
    unit === :Msol_yr || throw(ArgumentError("SFRCard: the rate comes in M⊙/yr (unit=:Msol_yr), not in :$unit"))
    return SFRCard(_card_kind(kind), Float64(tbinsize), collect(Any, trange), unit, mode, mass, mask,
                   label == "" ? "sfr$(mode === :probability ? "_frac" : "")" : label)
end

struct CombinedCard <: ReportCard
    datatypes::Vector{Symbol}; compute::Function; unit::Symbol; label::String
end
"""    CombinedCard(datatypes, compute; unit=:fraction, label="combined")
    CombinedCard(datatypes; unit=:fraction, label="combined") do datas … end

A cross-datatype scalar card. `compute(datas)` receives a `Dict{Symbol,Any}` of the read data
objects for `datatypes` and returns a number. `:stars` and `:dm` give the stars and the dark matter
among the particles. Computed only if all `datatypes` are present.
See the built-ins [`baryon_fraction`](@ref) and [`clump_mass_fraction`](@ref)."""
CombinedCard(compute::Function, datatypes; unit::Symbol=:fraction, label::String="combined") =
    CombinedCard(_card_kind.(collect(Symbol, datatypes)), compute, unit, label)
CombinedCard(datatypes::AbstractVector, compute::Function; kwargs...) =
    CombinedCard(compute, datatypes; kwargs...)

"""    baryon_fraction(; label="baryon_fraction")

Cross-datatype card: (gas + stars) / (gas + stars + dark matter), reading hydro + particles.

Returns a `CombinedCard`, to pass to [`report`](@ref).
"""
baryon_fraction(; label::String="baryon_fraction") =
    CombinedCard([:hydro, :stars, :dm], unit=:fraction, label=label) do d
        gas, stars, dm = (sum(getvar(d[kind], :mass, :Msol); init=0.0) for kind in (:hydro, :stars, :dm))
        (gas + stars) / (gas + stars + dm)
    end

"""    clump_mass_fraction(; label="clump_mass_fraction")

Cross-datatype card: total clump mass / total gas mass, reading clumps + hydro.

Returns a `CombinedCard`, to pass to [`report`](@ref).
"""
clump_mass_fraction(; label::String="clump_mass_fraction") =
    CombinedCard([:clumps, :hydro], unit=:fraction, label=label) do d
        sum(getvar(d[:clumps], :mass, :Msol)) / sum(getvar(d[:hydro], :mass, :Msol))
    end

# ---- traits the engine/renderers dispatch on -------------------------------------------
card_datatype(c::ReportCard) = _norm_dt(c.kind)       # what has to be read
card_datatype(::CombinedCard) = :combined
card_result_kind(::ProjectionCard) = :map
card_result_kind(::PhaseCard)      = :phase
card_result_kind(::ProfileCard)    = :profile
card_result_kind(::ScalarCard)     = :scalar
card_result_kind(::SFRCard)        = :sfr
card_result_kind(::CombinedCard)   = :scalar
card_label(c::ReportCard) = c.label

# logical getvar symbols a card needs (fed to getvar_requirements to get the raw read set)
function card_vars(c::ProjectionCard)
    # RT carries no mass: an RT projection auto-falls back to volume weighting (geometry, always
    # present), so don't demand the mass weight for an :rt card — otherwise it is wrongly skipped.
    needs_weight = c.weight isa Symbol && !(c.kind === :rt && c.weight === :mass)
    v = needs_weight ? Symbol[c.var, c.weight] : Symbol[c.var]
    # face-on / edge-on orient the disk by angular momentum → also need the velocities
    (c.direction === :faceon || c.direction === :edgeon) && push!(v, :l)
    return v
end
card_vars(c::PhaseCard)      = c.weight isa Symbol ? [c.xvar, c.yvar, c.weight] : [c.xvar, c.yvar]
card_vars(c::ProfileCard)    = vcat([c.xvar], c.yvar === nothing ? Symbol[] : [c.yvar],
                                    c.weight isa Symbol ? [c.weight] : Symbol[])
card_vars(c::ScalarCard)     = c.relative_to === nothing ? [c.var] : [c.var, c.relative_to]
card_vars(::SFRCard)         = [:mass, :birth]

# which cards are computable for a given datatype. projection() works standalone on hydro, particles
# and RT (an RtDataType projects its photon fields, e.g. :Np1 — mass-weighting auto-falls back to
# volume since RT carries no mass); gravity projection needs hydro pairing and clumps has no projection.
_card_supported(c::ReportCard) = true
_card_supported(c::ProjectionCard) = card_datatype(c) in (:hydro, :particles, :rt)
card_has_mask(c::ReportCard) = false
card_has_mask(c::ScalarCard) = c.mask !== nothing
card_has_mask(c::SFRCard)    = c.mask !== nothing

# =====================================================================================
#  Result objects
# =====================================================================================
"""    ReportResultCard

A computed card inside a [`QuickReport`]: `label`, `kind` (`:map/:phase/:profile/:scalar`),
`datatype`, `func`, the plain-data `data` payload, and a `meta` NamedTuple (units, ranges,
`cost_s`, `sampled`, …)."""
struct ReportResultCard
    label::String; kind::Symbol; datatype::Symbol; func::Symbol; data; meta::NamedTuple
end

"""    QuickReport

The result of [`report`](@ref): `cards` (a vector of [`ReportResultCard`]), `summary` (header
facts), `provenance`, `cost` (timings), and `info`. Render with
[`render`](@ref)`(report, :ascii|:jld2|:file)` or reload with [`loadreport`](@ref)."""
struct QuickReport
    cards::Vector{ReportResultCard}
    summary::NamedTuple
    provenance::NamedTuple
    cost::NamedTuple
    info
end

# =====================================================================================
#  Per-card compute (runs on the already-read data object)
# =====================================================================================
function card_compute(c::ProjectionCard, data)
    # pxsize wins when set; otherwise fall back to the pixel count
    pixels = c.pxsize === nothing ? (res=c.res,) : (pxsize=c.pxsize,)
    weighting = !(data isa PartDataType) ? [c.weight, missing] : c.weight === :mass ? :auto : c.weight
    p = projection(data, c.var, c.unit; pixels..., direction=c.direction, center=c.center,
                   weighting=weighting, range_unit=c.range_unit, verbose=false, show_progress=false)
    z = p.maps[c.var]
    # projection extent is code length → the length unit picked for the run (kpc for a galaxy)
    lu = _display_units(data.info).length
    extent = collect(Float64, p.extent) .* getfield(data.scale, lu[1])
    ReportResultCard(c.label, :map, c.kind, :projection,
                     (z=Float64.(z), extent=extent, pixsize=p.pixsize),
                     (var=c.var, unit=c.unit, weight=c.weight, res=size(z, 1), direction=c.direction,
                      range_unit=c.range_unit, vrange=_finite_extrema(z), length_unit=lu[2]))
end

function card_compute(c::PhaseCard, data)
    h = phase(data, c.xvar, c.yvar; weight=c.weight, nbins=c.nbins, xscale=c.xscale, yscale=c.yscale,
              xunit=c.xunit, yunit=c.yunit)
    ReportResultCard(c.label, :phase, c.kind, :phase,
                     (H=Float64.(h.H), xedges=collect(h.xedges), yedges=collect(h.yedges)),
                     (xvar=c.xvar, yvar=c.yvar, weight=c.weight, nbins=collect(c.nbins),
                      xunit=c.xunit, yunit=c.yunit, xscale=c.xscale, yscale=c.yscale))
end

function card_compute(c::ProfileCard, data)
    res = profile(data, c.xvar, c.yvar; weight=c.weight, nbins=c.nbins, geometry=c.geometry,
                  unit=c.unit, xunit=c.xunit, range_unit=c.range_unit, center=c.center)
    y = haskey(res, :mean) ? res.mean : res.sum
    ReportResultCard(c.label, :profile, c.kind, :profile,
                     (x=collect(res.x), y=collect(y), count=collect(res.count)),
                     (xvar=c.xvar, yvar=c.yvar, weight=c.weight, nbins=c.nbins, geometry=c.geometry,
                      unit=c.unit, xunit=c.xunit, yscale=c.yscale, yrange=_finite_extrema(y)))
end

function card_compute(c::ScalarCard, data)
    vals = getvar(data, c.var, c.unit)
    v = c.mask === nothing ? vals : vals[c.mask(data)]
    reduced = c.reduce === :sum     ? sum(v; init=0.0) :
              c.reduce === :mean    ? Statistics.mean(v) :
              c.reduce === :extrema ? _finite_extrema(v) : length(v)
    if c.fraction
        total = c.reduce === :count       ? length(vals) :
                c.relative_to === nothing ? sum(vals; init=0.0) : sum(getvar(data, c.relative_to, c.unit); init=0.0)
        reduced = reduced / total
    end
    ReportResultCard(c.label, :scalar, c.kind, :scalar, reduced,
                     (var=c.var, reduce=c.reduce, unit=c.fraction ? :fraction : c.unit,
                      fraction=c.fraction))
end

function card_compute(c::SFRCard, data)
    m = c.mask === nothing ? [false] : c.mask(data)
    t, s = sfr(data; tbinsize=c.tbinsize, trange=c.trange, mass=c.mass, mask=m, mode=c.mode)
    ReportResultCard(c.label, :sfr, c.kind, :sfr, (t=collect(t), sfr=collect(s)),
                     (unit=c.mode === :probability ? :fraction : c.unit, tbinsize=c.tbinsize,
                      mode=c.mode, ntimebins=length(t), srange=_finite_extrema(s)))
end

_withcost(rc::ReportResultCard, dt::Float64) =
    ReportResultCard(rc.label, rc.kind, rc.datatype, rc.func, rc.data, merge(rc.meta, (cost_s=dt,)))

# =====================================================================================
#  The plan
# =====================================================================================
"""    ReportPlan(output; path=".", cards=[], lmax=-1, budget=2_000_000)

A declarative, inspectable plan of report cards. Build it, [`preview`](@ref) its cost, then
run it with [`report`](@ref). `cards` is a vector of [`ReportCard`] (or `:default` for the
quicklook figures, the star-formation history, and the ionised-fraction or `|B|` map of an RT or
MHD run). `lmax=-1` picks a budgeted level (coarse if the full output exceeds
`budget` cells), mirroring [`quicklook`](@ref)."""
struct ReportPlan
    output::Int
    path::String
    cards::Vector{ReportCard}
    lmax::Int
    budget::Int
end
function ReportPlan(output::Int; path::String=".", cards=ReportCard[], lmax::Int=-1, budget::Int=2_000_000)
    # the default cards take their units from the run (kpc and M⊙/pc² for a galaxy, cm and g/cm²
    # for a run with RAMSES's default units) and add the maps of an RT or MHD run, so the header
    # is read here
    isdefault = cards === :default || (cards isa AbstractVector && isempty(cards))
    resolved = isdefault ? _default_cards(_plan_info(output, path)) : _resolve_cards(cards)
    ReportPlan(output, path, resolved, lmax, budget)
end

# reads only the info file; a path that cannot be read is reported later, by `report` itself
_plan_info(output, path) = try getinfo(output, path; verbose=false) catch; nothing end

# default card set: the quicklook figures (gas Σ map, ρ–T phase, disk density profile) PLUS the
# star-formation history — so report's default matches the star formation that quicklook headlines in
# its census. The SFR card skips gracefully on an output without star particles. (Stellar/DM masses
# live in the quicklook census; we don't add a particle-mass scalar here because a plain :particles
# sum would conflate stars and dark matter on multi-family runs.)
# An RT run adds a map of its ionised fraction and an MHD run a map of |B|, the maps quicklook
# shows for them. `info` gives the run's display units (see `_display_units`); without it the
# galaxy units are used and no RT or MHD map is added.
function _default_cards(info=nothing)
    u = info === nothing ? nothing : _display_units(info)
    sig, dens, len = u === nothing ? (:Msol_pc2, :nH, :kpc) : (u.sigma[1], u.density[1], u.length[1])
    cards = ReportCard[
        ProjectionCard(:hydro, :sd; unit=sig, res=256, direction=:z, center=[:bc]),
        PhaseCard(:hydro, :rho, :T; weight=:mass, nbins=(80, 80), xscale=:log, yscale=:log,
                  xunit=dens, yunit=:K),
        ProfileCard(:hydro, :r_cylinder, :rho; weight=:mass, geometry=:cylindrical, nbins=40,
                    center=[:bc], range_unit=len, xunit=len, unit=dens, yscale=:log),
        SFRCard(:particles; tbinsize=50.0),
    ]
    info === nothing && return cards
    info.rt && !isempty(_rt_ion_columns(info)) &&
        push!(cards, ProjectionCard(:hydro, :xHII; res=256, direction=:z, center=[:bc]))
    _is_mhd(info) &&
        push!(cards, ProjectionCard(:hydro, :bmag; unit=u.bfield[1], res=256, direction=:z, center=[:bc]))
    return cards
end
_resolve_cards(cards::Symbol) = cards === :default ? _default_cards() :
    throw(ArgumentError("unknown cards preset :$cards (use :default or a Vector of cards)"))
_resolve_cards(cards::AbstractVector) = isempty(cards) ? _default_cards() : collect(ReportCard, cards)

# =====================================================================================
#  The engine: read each datatype once, compute every card, assemble the QuickReport
# =====================================================================================
"""    report(plan::ReportPlan; output=:ascii, budget_s=nothing, verbose=true)
    report(sim_output::Int; path=".", cards=:default, output=:ascii, lmax=-1, budget=2_000_000, budget_s=nothing, verbose=true)

Run a composable first-look [`ReportPlan`] and return a [`QuickReport`]. Each datatype is read
**once** with the minimal variable set unioned across its cards (via [`getvar_requirements`](@ref)).
`output` (the backend) is rendered immediately — `:ascii` prints a dashboard, `:jld2`/`:file`
write the report — and the `QuickReport` is returned for re-rendering / re-analysis.

```julia
report(1; path=sim, output=:ascii, cards=[
    ProjectionCard(:hydro, :sd; unit=:Msol_pc2, res=512),
    PhaseCard(:hydro, :rho, :T; weight=:mass, xunit=:nH, yunit=:K),
    ScalarCard(:hydro, :mass; reduce=:sum, unit=:Msol),
])
```
"""
function report(plan::ReportPlan; output::Symbol=:ascii, budget_s=nothing, verbose::Bool=true)
    budget_s === nothing || (plan = downsample(plan, Float64(budget_s)))   # fit a wall-time target
    t0 = time()
    info = getinfo(plan.output, plan.path, verbose=false)
    luse, sampled = plan.lmax < 0 ? _quicklook_level(info, plan.budget) :
                    (clamp(plan.lmax, info.levelmin, info.levelmax), plan.lmax < info.levelmax)

    singles  = [c for c in plan.cards if !(c isa CombinedCard)]
    combined = [c for c in plan.cards if c isa CombinedCard]

    # datatypes to read: those used by single cards + those any combined card needs
    needed = Symbol[]
    for c in singles;  dt = card_datatype(c); dt in needed || push!(needed, dt); end
    for c in combined, dt in _norm_dt.(c.datatypes); dt in needed || push!(needed, dt); end

    # read each available datatype ONCE (hydro needs-based via its single cards), keep the objects
    datas = Dict{Symbol,Any}(); readtimes = Tuple{Symbol,Float64}[]; ncells = Dict{Symbol,Int}()
    nvars = Dict{Symbol,Int}()
    for dt in needed
        _datatype_available(info, dt) || continue
        grp = [c for c in singles if card_datatype(c) == dt]
        tr = time()
        datas[dt] = _read_for(info, dt, grp, luse)
        push!(readtimes, (dt, time() - tr)); ncells[dt] = length(datas[dt].data)
        nvars[dt] = count(!in((:level, :cx, :cy, :cz, :cpu)), propertynames(getfield(datas[dt], :data).columns))
    end

    # compute every card in plan order
    results = ReportResultCard[]
    for c in plan.cards
        if c isa CombinedCard
            if !all(kind -> haskey(datas, _norm_dt(kind)), c.datatypes)
                push!(results, ReportResultCard(c.label, :scalar, :combined, :skipped, nothing,
                    (note="needs $(c.datatypes) — not all present", cost_s=0.0)))
                continue
            end
            tc = time()
            rc = try
                given = merge(datas, Dict{Symbol,Any}(kind => _of_kind(datas[_norm_dt(kind)], kind) for kind in c.datatypes))
                ReportResultCard(c.label, :scalar, :combined, :combined, c.compute(given),
                                 (unit=c.unit, cost_s=time() - tc))
            catch err
                ReportResultCard(c.label, :scalar, :combined, :error, nothing,
                                 (note="failed: $(sprint(showerror, err))", cost_s=time() - tc))
            end
            push!(results, rc); continue
        end
        dt = card_datatype(c)
        if !_datatype_available(info, dt)
            push!(results, ReportResultCard(card_label(c), card_result_kind(c), dt, :skipped,
                nothing, (note="$dt not present in this output", cost_s=0.0))); continue
        end
        if !_card_supported(c)
            push!(results, ReportResultCard(card_label(c), card_result_kind(c), dt, :skipped,
                nothing, (note="no map of $dt data on its own", cost_s=0.0))); continue
        end
        if c isa SFRCard && haskey(datas, dt) && !(:birth in propertynames(getfield(datas[dt], :data).columns))
            push!(results, ReportResultCard(card_label(c), card_result_kind(c), dt, :skipped,
                nothing, (note="the particles carry no birth times", cost_s=0.0))); continue
        end
        if !_card_var_available(info, c)
            push!(results, ReportResultCard(card_label(c), card_result_kind(c), dt, :skipped,
                nothing, (note="required variables not stored in this output", cost_s=0.0))); continue
        end
        tc = time()
        rc = try
            rc = card_compute(c, _of_kind(datas[dt], c.kind))
            _withcost(rc, time() - tc)
        catch err
            ReportResultCard(card_label(c), card_result_kind(c), dt, :error, nothing,
                             (note="failed: $(sprint(showerror, err))", cost_s=time() - tc))
        end
        push!(results, rc)
    end

    summary = _report_summary(info, luse, sampled, length(results))
    provenance = (mera_version=string(pkgversion(@__MODULE__)), julia_version=string(VERSION),
                  timestamp=string(Dates.now()),
                  cards=[(c.label, card_result_kind(c), card_datatype(c)) for c in plan.cards],
                  budget=plan.budget, sampled=sampled)
    cost = (total_s=time() - t0, reads=readtimes, ncells=ncells,
            per_card=[(r.label, get(r.meta, :cost_s, 0.0)) for r in results])
    rep = QuickReport(results, summary, provenance, cost, info)

    _calibrate_from_run!(readtimes, ncells, nvars, results, info)   # learn cost coefficients from this run
    output === :none || render(rep, output; verbose=verbose)
    return rep
end

report(sim_output::Int; path::String=".", cards=:default, output::Symbol=:ascii,
       lmax::Int=-1, budget::Int=2_000_000, budget_s=nothing, verbose::Bool=true) =
    report(ReportPlan(sim_output; path=path, cards=cards, lmax=lmax, budget=budget);
           output=output, budget_s=budget_s, verbose=verbose)

# read one datatype once with the minimal var set (hydro: needs-based; particles: full in P1)
function _read_for(info, dt::Symbol, cards, luse::Int)
    if dt === :hydro
        raw = _hydro_readset(info, cards)
        # narrowing the read is only an optimisation; a reader that cannot select columns refuses
        # `vars`, so it reads everything (as quicklook does)
        (raw !== nothing && !_can_select_columns(info)) && (raw = nothing)
        return raw === nothing ? gethydro(info; lmax=luse, verbose=false, show_progress=false) :
                                 gethydro(info, raw; lmax=luse, verbose=false, show_progress=false)
    elseif dt === :particles
        return getparticles(info; verbose=false, show_progress=false)
    elseif dt === :gravity
        return getgravity(info; lmax=luse, verbose=false, show_progress=false)
    elseif dt === :rt
        return getrt(info; lmax=luse, verbose=false, show_progress=false)
    elseif dt === :clumps
        return getclumps(info; verbose=false)
    end
    error("report: unsupported datatype :$dt")
end

# variable list stored for a datatype (used to skip cards whose vars aren't in this output)
_datatype_varlist(info, dt::Symbol) =
    dt === :hydro    ? info.variable_list :
    dt === :gravity  ? info.gravity_variable_list :
    dt === :rt       ? info.rt_variable_list :
    dt === :clumps   ? info.clumps_variable_list :
    dt === :particles ? info.particles_variable_list : Symbol[]

# is a card computable on this output? (hydro/gravity/rt: its required raw vars must be stored;
# e.g. an RT-ionization card on :xHII is skipped on a non-RT run). particles/clumps: assume yes.
function _card_var_available(info, c::ReportCard)
    dt = card_datatype(c)
    dt in (:hydro, :gravity, :rt) || return true
    req = getvar_requirements(_regkind(dt), card_vars(c))
    dt === :hydro && (req = _hydro_columns(info, req))
    isempty(setdiff(req, _datatype_varlist(info, dt)))
end

# RAMSES-RT stores the ionisation fractions as passive scalars (:scalar_00, …); the names getvar
# knows them by (:xHII, …) stand for those columns on an RT run
const _RT_ION_NAMES = (:xHI, :xHII, :xHeII, :xHeIII)
function _hydro_columns(info, req)
    any(in(_RT_ION_NAMES), req) || return req
    ions = _rt_ion_columns(info)
    isempty(ions) && return req
    return union(filter(!in(_RT_ION_NAMES), req), ions)
end

function _report_summary(info, luse, sampled, ncards)
    sc = info.scale; cosmo = iscosmological(info)
    (output=info.output, simcode=info.simcode, units=_display_units(info),
     box_kpc=info.boxlen * sc.kpc,
     levelmin=info.levelmin, levelmax=info.levelmax, lmax_used=luse, sampled=sampled,
     # no grid (GADGET, AREPO), no finest cell: 2^-levelmax of the box would be half the box
     finest_cell_pc=(!isdefined(info, :simcode) || supports(info, :hydro)) ?
                    info.boxlen / 2.0^info.levelmax * sc.pc : nothing, ncpu=info.ncpu, ndim=info.ndim,
     nvarh=info.nvarh, time_Myr=gettime(info, unit=:Myr),    # gettime: age-of-universe for cosmological
     redshift=cosmo ? (1.0 / info.aexp - 1.0) : nothing,     # runs (info.time is conformal), else info.time
     ncards=ncards)
end

# Leaf cells that a read down to level `lmax` gives, for the cost model: estimated from the size of the
# files as in quicklook, an eighth for each level left out, and never fewer than the base grid.
function _predicted_cells(info, lmax::Int)
    base = 2.0^(info.ndim * info.levelmin)
    all_levels = something(_quicklook_cells_ondisk(info), base)
    return round(Int, max(base, all_levels / 2.0^(info.ndim * (info.levelmax - lmax))))
end

# minimal hydro read-set a group of cards needs (or `nothing` ⇒ full read); shared by engine & cost
function _hydro_readset(info, cards)
    any(card_has_mask, cards) && return nothing
    logical = unique(reduce(vcat, (card_vars(c) for c in cards); init=Symbol[]))
    raw = _hydro_columns(info, getvar_requirements(:hydro, logical))
    # on an RT run the temperature takes μ from the ionization fractions, so read them as well
    any(in((:T, :Temp, :Temperature, :T_rt, :mu)), logical) && (raw = union(raw, _rt_ion_columns(info)))
    (!isempty(raw) && all(in(info.variable_list), raw)) ? raw : nothing
end
