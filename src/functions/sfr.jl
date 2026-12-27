# =====================================================================================
#  sfr — star-formation history of a particle dataset
# -------------------------------------------------------------------------------------
#  Histogram stellar mass (birth > 0) by formation time, divided by the bin width, to give
#  SFR(t). A small, public building block (used directly and by the report `SFRCard`).
# =====================================================================================

# Star-formation rate should integrate the INITIAL (birth) mass of star particles — their
# current `:mass` is reduced by stellar mass loss / feedback. RAMSES outputs that store the
# initial mass expose it under a descriptor name; we auto-detect common spellings, else fall
# back to :mass. Pass `mass=` explicitly to force a field.
const _INITMASS_CANDIDATES = (:minit, :mass_init, :massini, :mass_initial, :initial_mass,
                              :imass, :mass0, :mp0, :m0, :birth_mass)

# Which particles are stars, and when did they form — for either stellar-time convention.
#
# RAMSES stores a super-conformal birth time in `:birth`, with 0 marking a non-star.
# GADGET/AREPO stores the formation SCALE FACTOR in `:aform` (GFM_StellarFormationTime) and has
# no `:birth` at all, so `getvar(p, :birth)` throws — correctly, since the two are different
# quantities. That made `sfr` and `sfr_snapshot` unusable on AREPO even though everything else
# they need (`:age`, `:zform`) is derived from `:aform` exactly.
#
# On the AREPO side `:aform > 0` is also STRICTLY better than a non-zero test: IllustrisTNG marks
# WIND particles with a negative formation time, and they are not stars. On one R200c cube that
# is 630 504 of 8 044 495 PartType4 entries — 7.8 % that a `!= 0` test would count as stellar.
function _sfr_star_mask(p::PartDataType)
    cols = propertynames(p.data.columns)
    if :birth in cols
        return getvar(p, :birth) .!= 0.0            # RAMSES sentinel: non-stars have birth == 0
    elseif :aform in cols
        return getvar(p, :aform) .> 0.0             # AREPO: excludes wind (aform < 0) as well
    end
    error("sfr: this particle object has neither :birth (RAMSES) nor :aform (GADGET/AREPO), so " *
          "star particles cannot be identified. Load a snapshot that carries stellar formation " *
          "times, e.g. getparticles(info; families=[4]) on a run with star formation.")
end

# Do these particles say when they formed? `:aform` is a scale factor in cosmological runs only.
function _has_formation_times(p::PartDataType)
    cols = propertynames(p.data.columns)
    return :birth in cols || (:aform in cols && iscosmological(p.info))
end

# Physical cosmic formation time [Myr], for the star-history binning.
function _sfr_formation_time_Myr(p::PartDataType)
    cols = propertynames(p.data.columns)
    if :birth in cols
        return iscosmological(p.info) ? getvar(p, :formation_time, :Myr) : getvar(p, :birth, :Myr)
    end
    # AREPO: `:formation_time` is a :birth-derived quantity and throws here, but `:age` is exact
    # from `:aform`, so formation time is simply (age of the universe now) − (age of the star).
    age_now_Myr = cosmology(p.info).age_Gyr * 1000.0
    return age_now_Myr .- getvar(p, :age, :Myr)
end

function _sfr_mass_field(p::PartDataType, mass::Symbol)
    mass === :auto || return mass
    cols = propertynames(p.data.columns)
    for c in _INITMASS_CANDIDATES
        c in cols && return c
    end
    return :mass
end

# Resolve `t_sn_delay=:auto` to the age, in Myr, at which the stars of the run lose the mass `eta_sn`.
# RAMSES takes it from a star particle at once, when the star is `t_sne` old (10 Myr if the namelist does
# not say), or at its birth in a run with mass loading (`f_w` > 0). Read from the namelist, not from
# `part_info`: mera files of older versions ignored `t_sne` there.
function _sfr_sn_delay(info::InfoType, t_sn_delay)
    t_sn_delay isa Real && return Float64(t_sn_delay)
    t_sn_delay === :auto || throw(ArgumentError("sfr: t_sn_delay must be a time in Myr or :auto (got :$t_sn_delay)"))
    namelist = isdefined(info, :namelist_content) ? info.namelist_content : Dict()
    something(_namelist_float(namelist, "f_w"), 0.0) > 0 && return 0.0
    return something(_namelist_float(namelist, "t_sne"), 10.0)
end

# Resolve `eta_sn=:auto` to the value the run itself recorded. RAMSES writes `eta_sn` in
# &FEEDBACK_PARAMS and `getinfo` parses it into `info.part_info.eta_sn`, so the correction can use
# the run's own feedback fraction instead of asking the user to look it up. Only meaningful when
# integrating the current `:mass`: an initial-mass column is already the birth mass. Says so on
# screen, because it changes the numbers.
function _sfr_resolve_eta(p::PartDataType, eta_sn, mfield::Symbol, delay::Real, fname::String)
    eta_sn === :auto || return eta_sn
    mfield === :mass || return 0.0                       # initial-mass column: nothing to reconstruct
    eta = 0.0
    if hasproperty(p.info, :part_info) && hasproperty(p.info.part_info, :eta_sn)
        eta = Float64(p.info.part_info.eta_sn)
    end
    (0.0 < eta < 1.0) || return 0.0                      # not recorded (or nonsense): stay a no-op
    @info "$fname: using eta_sn=$eta from the run's namelist to rebuild birth masses from the " *
          "current :mass. " * (delay > 0 ? "Stars older than $delay Myr" : "All stars formed in the run") *
          " are scaled by 1/(1-eta_sn), which RAISES the rate. Pass eta_sn=0 to switch this off, or " *
          "eta_sn=<value> to set it." maxlog=1
    return eta
end

# Reconstruct the INITIAL stellar mass from the current mass when no initial-mass column is stored:
# a star that reached the age `delay` [Myr] during the run has shed a fraction `eta_sn` of its birth mass,
# so m_birth = m_current / (1 - eta_sn). Younger stars have not yet had SNe → unchanged, and neither have
# stars of the initial conditions that were older from the start. Applied only when integrating the
# *current* `:mass` (an initial-mass column is already the birth mass — leaving it untouched, with a
# warning, avoids a double correction). `eta_sn ≤ 0` is a no-op (backward compatible).
function _sn_correct_mass!(p::PartDataType, massv::AbstractVector, mfield::Symbol, eta_sn::Real, delay::Real)
    eta_sn > 0.0 || return massv
    0.0 < eta_sn < 1.0 || error("sfr: eta_sn must be in (0,1) (got $eta_sn)")
    if mfield !== :mass
        @warn "sfr: eta_sn ignored, because an initial-mass field ($mfield) is already the birth mass" maxlog=1
        return massv
    end
    age = getvar(p, :age, :Myr)                            # age since formation, cosmology-correct
    oldest = (iscosmological(p.info) ? Inf : gettime(p.info, :Myr)) + delay
    f = 1.0 / (1.0 - eta_sn)
    lost(a) = (a > delay || delay == 0) && a < oldest
    return [ lost(age[i]) ? massv[i]*f : massv[i] for i in eachindex(massv) ]
end

# Pure, data-free binning kernel: histogram formation times [Myr] weighted by mass [M⊙] into
# fixed-width bins and divide by the bin width → SFR [M⊙/yr] (or a normalised SFH fraction).
# `tform`/`massv` are already restricted to star particles. Testable without simulation data.
function _sfr_history(tform::AbstractVector, massv::AbstractVector, t0::Real, t1::Real,
                      tbinsize::Real, mode::Symbol, closed::Symbol)
    # nothing to bin (e.g. DM-only) → empty SFH; stars that all formed at once still fill one bin
    t1 > t0 || (t1 == t0 && t0 in tform) || return Float64[], Float64[]
    # The bin count must ROUND UP, or the youngest stars are dropped: a plain `t0:tbinsize:t1`
    # stops at or before t1, so a span that is not a whole number of bins loses its remainder.
    # With 50 Myr bins on this 444 Myr history that silently discarded 11.6 % of the stellar
    # mass, all of it from the most recent 44 Myr, the part of an SFH one actually looks at.
    # Rounding up makes the integral independent of `tbinsize`, which is what a rate histogram
    # has to promise.
    nb    = max(1, ceil(Int, (Float64(t1) - Float64(t0)) / Float64(tbinsize)))
    edges = range(Float64(t0); step=Float64(tbinsize), length=nb + 1)
    # Both ends belong to the range, as in NumPy and R. A bin contains only one of its two edges, so
    # stars at t1 were lost whenever the last bin ended there. That is not one star: all stars of a
    # time step share one birth time.
    inside(t) = t0 <= t <= t1 ? clamp(t, nextfloat(first(edges)), prevfloat(last(edges))) : t
    h = StatsBase.fit(StatsBase.Histogram, inside.(collect(Float64, tform)),
                      StatsBase.weights(collect(Float64, massv)), edges; closed=closed)
    h = StatsBase.normalize(h; mode=mode)
    t = collect(h.edges[1])[1:end-1]
    step = Float64(edges[2] - edges[1])
    return t, h.weights ./ 1e6 ./ step                   # [Myr], [M⊙/yr]  (mode=:probability ⇒ fraction)
end

"""
    sfr(p::PartDataType; tbinsize=10.0, trange=[missing, missing], mass=:auto, mask=[false],
        mode=:none, closed=:left, eta_sn=:auto, t_sn_delay=:auto) -> (t_Myr, sfr)

Star-formation history from the star particles: `t_Myr` are the left bin edges [Myr] and `sfr`
is the star-formation rate per bin [M⊙/yr] (mass formed ÷ bin width).

Star particles are selected by the universal RAMSES sentinel **`birth ≠ 0`** (non-star particles
have `birth == 0`); the sign/scale of the stored birth time varies between runs, so a `birth > 0`
test is *not* reliable. The **formation-time axis is physical** and RAMSES-version aware:

* **non-cosmological** runs: the proper birth time `getvar(:birth, :Myr)` (formation time in the
  run's own time coordinate; it may be negative, the origin is arbitrary and does not affect the
  SFH shape).
* **cosmological** runs: `:birth` is a *super-conformal* time (≤ 0 at a = 1), **not** a physical
  time, so `sfr` bins the physical `getvar(:formation_time, :Myr)` (cosmic time of formation, from
  the Friedmann table) instead.

* `tbinsize`: bin width in Myr.
* `trange`: `[t0, t1]` in Myr; each entry defaults to `missing` ⇒ the earliest / latest stellar
  formation time, so the bins span exactly the star-formation history. Stars at both ends count.
* `mass`: mass field to integrate; `:auto` (default) prefers a stored **initial-mass** column
  (`:minit`, `:mass_init`, …) and falls back to current `:mass`. SFR should use the *initial*
  stellar mass; current mass underestimates it by post-formation mass loss.
* `mask`: a Bool vector over the particles (length == number of particles) to subselect.
* `mode`: `:none` (M⊙/yr) or `:probability` (normalised SFH fraction).
* `closed`: which edge belongs to a bin, `:left` or `:right`.
* `eta_sn`, `t_sn_delay`: **SN mass-loss correction** for runs that store only the *current* mass:
  a star older than `t_sn_delay` Myr has shed a fraction `eta_sn` of its birth mass, so its mass is
  rescaled by `1/(1-eta_sn)` to recover the initial mass. The default `:auto` takes both from the
  namelist of the run: the fraction `eta_sn`, and the age `t_sne` at which RAMSES lets a star explode
  (10 Myr if not given; with mass loading, `f_w` > 0, a star loses the mass at its birth, which is a
  delay of 0). It says so on screen, because it changes the numbers. `eta_sn=0` switches it off, a
  number sets it by hand. Stars of the initial conditions that were older than the delay from the
  start keep their mass. Ignored (with a warning) when an initial-mass field is used, which is already
  the birth mass, and a no-op when the run records no `eta_sn`.

```julia
t, s = sfr(parts; tbinsize=50.0)            # SFR [M⊙/yr] vs t [Myr]
t, s = sfr(parts; mass=:minit)              # force a specific initial-mass field
t, s = sfr(parts; eta_sn=0.2)               # set the SN mass-loss fraction by hand
t, s = sfr(parts; eta_sn=0)                 # switch the correction off (current mass as stored)
```

See also [`sfr_snapshot`](@ref) for the current SFR from a single snapshot.
"""
function sfr(p::PartDataType; tbinsize::Real=10.0, trange=[missing, missing], mass::Symbol=:auto,
             mask=[false], mode::Symbol=:none, closed::Symbol=:left,
             eta_sn::Union{Real,Symbol}=:auto, t_sn_delay::Union{Real,Symbol}=:auto)
    mfield = _sfr_mass_field(p, mass)
    delay  = _sfr_sn_delay(p.info, t_sn_delay)
    eta    = _sfr_resolve_eta(p, eta_sn, mfield, delay, "sfr")
    massv  = getvar(p, mfield, :Msol)                     # initial (preferred) or current mass [M⊙]
    massv  = _sn_correct_mass!(p, massv, mfield, eta, delay)  # reconstruct birth mass
    isstar = _sfr_star_mask(p)                            # :birth != 0 (RAMSES) or :aform > 0 (AREPO)
    tform  = _sfr_formation_time_Myr(p)                   # physical cosmic formation time [Myr]
    if length(mask) > 1
        length(mask) == length(tform) ||
            error("sfr: mask length $(length(mask)) ≠ number of particles $(length(tform))")
        isstar = isstar .& mask
    end
    tform_s = tform[isstar]; mass_s = massv[isstar]       # star particles only (non-star formation_time=0 excluded)
    t0 = trange[1] === missing ? (isempty(tform_s) ? 0.0 : minimum(tform_s)) : Float64(trange[1])
    t1 = trange[2] === missing ? (isempty(tform_s) ? 0.0 : maximum(tform_s)) : Float64(trange[2])
    return _sfr_history(tform_s, mass_s, t0, t1, tbinsize, mode, closed)
end

"""
    sfr_snapshot(p::PartDataType; windows=[5.0, 10.0, 100.0], time_unit=:Myr, mass=:auto,
                 mask=[false], eta_sn=:auto, t_sn_delay=:auto) -> NamedTuple

Star-formation rate from a **single snapshot**, from the star particles (`birth ≠ 0`;
cosmological birth times are converted to ages via `stellar_age`). Two complementary measures:

* **Instantaneous (recent window).** For each look-back window `Δt` in `windows`,
  `SFR(Δt) = M_*(age ≤ Δt) / Δt`, the standard observational "current SFR" (Hα ≈ 5–10 Myr,
  FUV ≈ 100 Myr). Returned in M⊙/yr.
* **Lifetime mean.** total stellar mass / age of the oldest star, in M⊙/yr.

`mass` selects the mass field; `:auto` (default) prefers a stored **initial-mass** column and
falls back to current `:mass`. SFR should use the initial stellar mass (current mass is reduced
by post-formation mass loss). Returns
`(; windows, time_unit, sfr, sfr_mean, n_stars, stellar_mass_Msol, oldest_age, mass_field, eta_sn)`
where `sfr` is the per-window vector aligned to `windows`. With no star particles every rate is `0.0`.

`eta_sn`, `t_sn_delay` (in Myr, whatever `time_unit` is) work exactly as in [`sfr`](@ref): when only the
current `:mass` is stored, the default `:auto` rebuilds birth masses with the settings the run
recorded, and the returned `eta_sn` says which value was applied (`0.0` when nothing was). Windows
shorter than `t_sn_delay` are unaffected; the 100 Myr window and the lifetime mean move the most.

```julia
s = sfr_snapshot(parts)            # default 5/10/100 Myr windows + mean (auto initial-mass)
s.sfr                              # [SFR(5 Myr), SFR(10 Myr), SFR(100 Myr)]  M⊙/yr
s.sfr_mean                         # lifetime-averaged SFR  M⊙/yr
s.mass_field                       # which mass field was used (e.g. :minit or :mass)
s.eta_sn                           # the SN mass-loss fraction applied (0.0 if none)
```

!!! note "Switching to an initial-mass column moves the old bins far more than the young ones"
    Stellar mass loss has barely begun at 10 Myr and is substantial over a stellar lifetime, so
    changing `mass_field` from `:mass` to a stored initial mass is **strongly age-dependent**.
    Measured on an AREPO run (7.4 M star particles):

    | quantity | `:minit` vs `:mass` |
    |---|---:|
    | SFR(< 10 Myr) | **+4.2 %** |
    | Σ mass over all stars (the lifetime mean) | **+30.6 %** |

    So a history recomputed with `:minit` shifts a little at the young end and a lot at the old
    end. That is physics, not a bug: `:mass` is the *present* mass, already reduced by
    feedback and winds, and SFR is defined from the mass that actually formed.

    This became visible on GADGET/AREPO only once `GFM_InitialMass` was mapped to `:minit`;
    before that `:auto` was forced to fall back to `:mass`. `mass_field` in the returned
    NamedTuple always says which was used, and `mass=:mass` reproduces the old numbers exactly.

See also [`sfr`](@ref) for the full star-formation history SFR(t).
"""
function sfr_snapshot(p::PartDataType; windows=[5.0, 10.0, 100.0], time_unit::Symbol=:Myr,
                      mass::Symbol=:auto, mask=[false],
                      eta_sn::Union{Real,Symbol}=:auto, t_sn_delay::Union{Real,Symbol}=:auto)
    time_unit = _unit_name(:time, time_unit)
    mfield = _sfr_mass_field(p, mass)
    delay = _sfr_sn_delay(p.info, t_sn_delay)
    eta   = _sfr_resolve_eta(p, eta_sn, mfield, delay, "sfr_snapshot")
    age  = getvar(p, :age, time_unit)                    # age since formation (cosmological-correct)
    massv = getvar(p, mfield, :Msol)                     # initial (preferred) or current mass [M⊙]
    massv = _sn_correct_mass!(p, massv, mfield, eta, delay)  # birth-mass reconstruction
    star = _sfr_star_mask(p)                             # :birth != 0 (RAMSES) or :aform > 0 (AREPO)
    if length(mask) > 1
        length(mask) == length(age) ||
            error("sfr_snapshot: mask length $(length(mask)) ≠ number of particles $(length(age))")
        star = star .& mask
    end
    yr_per_unit = getunit(p.info, :yr) / getunit(p.info, time_unit)   # window·this → yr
    ws = windows isa Real ? [Float64(windows)] : Float64.(collect(windows))
    sfrw = [sum(massv[star .& (age .>= 0.0) .& (age .<= w)]) / (w * yr_per_unit) for w in ws]
    Mstar  = sum(massv[star])
    oldest = any(star) ? maximum(age[star]) : 0.0
    sfr_mean = oldest > 0 ? Mstar / (oldest * yr_per_unit) : 0.0
    return (windows=ws, time_unit=time_unit, sfr=sfrw, sfr_mean=sfr_mean,
            n_stars=count(star), stellar_mass_Msol=Mstar, oldest_age=oldest, mass_field=mfield,
            eta_sn=eta)
end

"""
    depletion_time(dataobject, sfr_Msol_yr; mass=:mass, mask=[false]) -> NamedTuple

**Gas depletion time and star-formation efficiency per free-fall time.** Given a gas region and its
star-formation rate `sfr_Msol_yr` [M⊙/yr], returns

* `t_depl_Gyr = M_gas / SFR`: how long the present SFR would take to consume the gas;
* `t_ff_mw_Myr`: the **mass-weighted mean free-fall time** `⟨√(3π/32Gρ)⟩` (per-cell `:freefall_time`);
* `eps_ff = SFR · ⟨t_ff⟩ / M_gas`: the dimensionless star-formation efficiency *per free-fall time*
  (Krumholz–McKee), typically ~0.01–0.1;
* `M_gas_Msol`, `sfr`.

Use a `mask` (e.g. dense star-forming gas `getvar(gas,:rho,:nH) .> 27`) to measure the efficiency of
the gas actually forming stars. Works on any grid data with `:mass` and `:freefall_time`.

```julia
sfr = sfr_snapshot(stars; windows=10.0).sfr[1]                  # M⊙/yr, from the stars of the last 10 Myr
d = depletion_time(gas, sfr; mask = getvar(gas,:rho,:nH) .> 27)
d.t_depl_Gyr, d.eps_ff
```
"""
function depletion_time(dataobject, sfr_Msol_yr::Real; mass::Symbol=:mass, mask=[false])
    skip = check_mask(dataobject, mask, false)
    Mg   = getvar(dataobject, mass, :Msol)
    tff  = getvar(dataobject, :freefall_time, :yr)
    if !skip
        sel = collect(Bool.(mask)); Mg = Mg[sel]; tff = tff[sel]
    end
    Mtot = sum(Mg)
    tff_mw = Mtot > 0 ? sum(Mg .* tff) / Mtot : NaN          # mass-weighted ⟨t_ff⟩ [yr]
    t_depl_yr = sfr_Msol_yr > 0 ? Mtot / sfr_Msol_yr : NaN
    eps_ff = (Mtot > 0 && sfr_Msol_yr > 0) ? sfr_Msol_yr * tff_mw / Mtot : NaN
    return (M_gas_Msol=Mtot, sfr=Float64(sfr_Msol_yr), t_depl_Gyr=t_depl_yr/1e9,
            t_ff_mw_Myr=tff_mw/1e6, eps_ff=eps_ff)
end
