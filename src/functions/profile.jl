# =====================================================================================
#  Profiles (1D) and phase diagrams (2D): general weighted reductions with per-bin statistics
# -------------------------------------------------------------------------------------
#  Bin by one quantity (profile) or two (phase) and reduce with per-bin statistics. Multipurpose:
#  any quantity vs any other, for 3D data (hydro / gravity / RT / particles / clumps) OR for a
#  projected 2D map (a `projection` result). Arbitrary weighting (:mass, :volume, :none, or any
#  field/map), a physical reference center and range, and per-bin mean / std / median / quantiles
#  / extrema. The typical use is a radial profile (`:r_cylinder`, `:r_sphere`, `:z`, …) about a
#  physical center.
# =====================================================================================

# ---- the bin of every row ----
# The bins are found on all threads. What is added up afterwards is added in the order of the data, so a result does not
# depend on the number of threads, not even in its last digit.

# bin index of value v in `edges` (1..nb); 0 if outside. Top edge inclusive.
@inline function _binindex(edges, v, nb::Int)
    b = searchsortedlast(edges, v)
    b < 1 && return 0
    b > nb && return v <= edges[end] ? nb : 0
    return b
end

# Edges that are evenly spaced, in the values or in their logarithms. There the bin of a value is computed, which is
# much faster than a search. The edges then put the result right, so it is the bin that the search finds.
struct _EvenEdges{F}
    edges::Vector{Float64}
    axis::F                         # identity or log
    start::Float64                  # the first edge on this axis
    rate::Float64                   # bins per unit of this axis
end

@inline function _binindex(even::_EvenEdges, v, nb::Int)
    edges = even.edges
    @inbounds begin
        isless(v, edges[1]) && return 0
        isless(v, edges[nb+1]) || return v <= edges[nb+1] ? nb : 0
        b = clamp(unsafe_trunc(Int, (even.axis(v) - even.start) * even.rate) + 1, 1, nb)
        while isless(v, edges[b]); b -= 1; end
        while !isless(v, edges[b+1]); b += 1; end
        return b
    end
end

# `edges` as _EvenEdges where no edge is more than a bin away from its place in an even spacing, else as they are
function _with_spacing(edges)
    issorted(edges) || return edges
    nb = length(edges) - 1
    for axis in (identity, log)
        axis === log && !(edges[1] > 0) && continue
        start, stop = Float64(axis(edges[1])), Float64(axis(edges[end]))
        rate = nb / (stop - start)
        isfinite(rate) || continue
        is_near(b) = abs((axis(edges[b]) - start) * rate - (b - 1)) <= 1
        all(is_near, eachindex(edges)) && return _EvenEdges(Vector{Float64}(edges), axis, start, rate)
    end
    return edges
end

# The bin of every row, 0 for a row outside, from (values, edges) for each axis. The bins are numbered like the elements
# of an array, the first axis runs fastest.
function _row_bins(axes...)
    nbins = prod(length(edges) - 1 for (_, edges) in axes)
    bins = ones(nbins <= typemax(Int32) ? Int32 : Int, length(axes[1][1]))
    stride = 1
    for (values, edges) in axes
        _add_axis!(bins, values, _with_spacing(edges), length(edges) - 1, stride)
        stride *= length(edges) - 1
    end
    return bins
end

# one more axis: a step along it moves the bin by `stride`
function _add_axis!(bins, values, edges, nb::Int, stride::Int)
    _on_threads(_row_parts(length(bins))) do rows
        @inbounds for i in rows
            b = _binindex(edges, values[i], nb)
            bins[i] = b == 0 || bins[i] == 0 ? 0 : bins[i] + (b - 1) * stride
        end
    end
    return bins
end

# the number of rows in each of `nb` bins
function _bin_counts(bins, nb::Int)
    count = zeros(Int, nb)
    @inbounds for b in bins
        b == 0 || (count[b] += 1)
    end
    return count
end

# the sum of f(row) over the rows of each bin, in an array of the size `dims`
function _bin_sums(f::F, bins, dims) where F
    sums = zeros(dims)
    @inbounds for i in eachindex(bins)
        b = bins[i]
        b == 0 || (sums[b] += f(i))
    end
    return sums
end

# the rows of each bin, in the order of the data
function _bin_members(bins, count::Vector{Int})
    last = cumsum(count)
    filled = last .- count
    rows = Vector{Int}(undef, sum(count))
    @inbounds for i in eachindex(bins)
        b = bins[i]
        b == 0 && continue
        filled[b] += 1
        rows[filled[b]] = i
    end
    return [view(rows, last[b]-count[b]+1:last[b]) for b in eachindex(count)]
end
function _bin_members(x, edges, nb::Int)
    bins = _row_bins((x, edges))
    return _bin_members(bins, _bin_counts(bins, nb))
end

# call f(bin, rows) for every bin that has rows, on all threads, the largest bins first
function _each_bin(f, members)
    bins = sort!(findall(!isempty, members); by=b -> length(members[b]), rev=true)
    _on_threads(b -> f(b, members[b]), bins)
end

# the rows that the mask of a call selects; `:` for all of them
_chosen_rows(dataobject, mask) = check_mask(dataobject, mask, false) ? Colon() : Bool.(mask)

# a quantity as Float64 for these rows, without a copy where none is needed
_binned_values(values, ::Colon) = convert(Vector{Float64}, values)
_binned_values(values, rows) = convert(Vector{Float64}, values[rows])

# build edges from a fixed step Δ over [lo,hi], keeping `hi` exact (the final bin may be short).
function _edges_by_step(lo::Float64, hi::Float64, Δ::Float64)
    Δ > 0 || throw(ArgumentError("binsize must be > 0 (got $Δ)"))
    # require a strictly increasing range: a reversed range (lo>hi) used to return a DECREASING edge
    # vector ([lo,hi]) that silently mis-binned every point; lo==hi gives a degenerate zero-width bin.
    lo < hi || throw(ArgumentError("binning range requires lo < hi (got lo=$lo, hi=$hi)"))
    e = collect(lo:Δ:hi)
    (isempty(e) || (hi - e[end]) > 1e-9 * max(abs(hi), abs(lo), 1.0)) && push!(e, hi)
    length(e) < 2 ? [lo, hi] : e
end

# A range for data that hold one value: about `width` wide, with the value in the middle of a bin, so
# that rounding noise does not spread it over two.
function _range_around(value, width, n::Int, binsize)
    step, bins = binsize === nothing ? (width / n, n) : (Float64(binsize), ceil(Int, width / binsize))
    lo = value - (cld(bins, 2) - 0.5) * step
    return lo, lo + bins * step
end

# bin edges: linear, :log (low edge clamped to smallest positive), or :equal (quantile-spaced, so
# every bin holds ~the same number of points). `binsize` (opt-in) sets a fixed bin WIDTH instead of a
# count: in xunit for linear, a dex (log10) step for :log, and disallowed for :equal.
# scale=:log has no bin for a value at or below zero, so such values are left out. Say how many, for
# which quantity, at every call: a share that is reported once per session and then never again
# hides a 39 % loss in the second profile. verbose(false), or phase's verbose=false, silences it.
function _log_drop_note(v, name, verbose::Bool)
    verbose || return nothing
    n = length(v)
    k = count(x -> isfinite(x) && x <= 0, v)
    k == 0 && return nothing
    what = name === nothing ? "the values" : ":$name"
    @warn "scale=:log: $k of $n values of $what are not positive and are left out " *
          "($(round(100k / n, digits=1)) %)."
    return nothing
end

# Empty data have nothing to bin. Said here in words, instead of "no finite values to bin" from deep
# inside the binning.
function _check_binning_not_empty(dataobject, fname::AbstractString)
    hasproperty(dataobject, :data) && isempty(dataobject.data) && throw(ArgumentError(
        "$fname: the data hold no cells or particles, so there is nothing to bin.\n" *
        "  A region or a filter left nothing over. In a loop over outputs, skip such a case\n" *
        "  first: `isempty(data.data) && continue`."))
    return nothing
end

# the smallest and the largest finite value; `nothing` if there is none
function _finite_range(v)
    parts = _row_parts(length(v))
    ends = Vector{NTuple{2,eltype(v)}}(undef, length(parts))
    _on_threads(k -> ends[k] = _finite_range(v, parts[k]), eachindex(parts))
    lo, hi = minimum(first, ends; init=typemax(eltype(v))), maximum(last, ends; init=typemin(eltype(v)))
    return lo <= hi ? (lo, hi) : nothing
end
function _finite_range(v, rows)
    lo, hi = typemax(eltype(v)), typemin(eltype(v))
    @inbounds for i in rows
        isfinite(v[i]) || continue
        lo, hi = min(lo, v[i]), max(hi, v[i])
    end
    return lo, hi
end

function _bin_edges(v, rng, scale::Symbol, n::Int; binsize=nothing, name=nothing, verbose::Bool=true)
    # range from the data extrema (auto) or an explicit user range. Non-finite (NaN/Inf) values must
    # not reach extrema/quantile/range: extrema throws on NaN, and Inf produces non-finite edges that
    # corrupt bin assignment. Drop them once here (auto), and reject a non-finite explicit range.
    if rng === nothing
        found = _finite_range(v)
        found === nothing && throw(ArgumentError(isempty(v) ?
            "binning: no finite values to bin, because there are no values: the mask selects no " *
            "cells or particles" :
            "binning: no finite values to bin: all $(length(v)) values are NaN or Inf"))
        lo, hi = found
    else
        lo, hi = Float64(rng[1]), Float64(rng[2])
        (isfinite(lo) && isfinite(hi)) || throw(ArgumentError("binning range must be finite (got lo=$lo, hi=$hi)"))
    end
    # One value everywhere up to rounding (uniform density, isothermal gas) gets a range around it, not
    # bins that divide the rounding noise. A wave with an amplitude of 1e-6 keeps its own range.
    one_value(lo, hi) = rng === nothing && hi - lo <= 1e-10 * max(abs(lo), abs(hi))
    if scale === :log
        if lo <= 0                                   # clamp low edge to the smallest positive value
            pos = filter(x -> isfinite(x) && x > 0, v)
            isempty(pos) && throw(ArgumentError("log scale requires positive values, but none are positive"))
            lo = minimum(pos)
            _log_drop_note(v, name, verbose)
        end
        hi <= 0 && throw(ArgumentError("log-scale upper bound must be positive (got $hi)"))
        one_value(lo, hi) && ((lo, hi) = 10.0 .^ _range_around(log10(lo), 1.0, n, binsize))
        hi <= lo && throw(ArgumentError("log-scale range is empty: lo=$lo ≥ hi=$hi"))
        e = binsize === nothing ? collect(10.0 .^ range(log10(lo), log10(hi), length=n+1)) :
                                  10.0 .^ _edges_by_step(log10(lo), log10(hi), Float64(binsize))   # binsize = dex step
        # 10^log10(v) is not always v: a first edge that rounds above the minimum drops the smallest
        # value from every bin. Pin the outer edges to the exact range.
        e[1] = lo; e[end] = hi
        return e
    elseif scale === :equal
        binsize === nothing ||
            throw(ArgumentError("binsize is incompatible with scale=:equal (quantile bins have no fixed width); use nbins"))
        vv = rng === nothing ? collect(float.(filter(isfinite, v))) : [Float64(x) for x in v if isfinite(x) && lo <= x <= hi]
        isempty(vv) && throw(ArgumentError("equal-count binning (scale=:equal): no data in range"))
        e = collect(quantile(vv, range(0.0, 1.0, length=n+1)))   # equal-population (quantile) edges
        adj = false                                              # ties → nudge to keep edges strictly increasing
        @inbounds for i in 2:length(e)
            if e[i] <= e[i-1]; e[i] = nextfloat(e[i-1]); adj = true; end
        end
        adj && @warn "scale=:equal: repeated values forced some near-empty bins (too many bins for the distinct data?)" maxlog=1
        return e
    end
    scale in (:linear,) || throw(ArgumentError("scale must be :linear, :log or :equal (got :$scale)"))
    # strictly-increasing range (the :log branch guards its own at line 41); a reversed/degenerate
    # linear range would otherwise build collapsed or decreasing edges and silently mis-bin.
    one_value(lo, hi) && ((lo, hi) = _range_around(lo, lo == 0 ? 1.0 : abs(lo), n, binsize))
    hi > lo || throw(ArgumentError("binning range requires lo < hi (got lo=$lo, hi=$hi)"))
    binsize === nothing && return collect(range(lo, hi, length=n+1))
    return _edges_by_step(lo, hi, Float64(binsize))             # binsize = width in xunit
end

# resolve a `binsize` that may be a scalar (in the axis unit) or a self-describing (value, :unit)
# tuple into a scalar width in the unit `axunit` of the quantity `axis`. A (value,:unit) tuple is invalid
# for :log (a dex step is dimensionless). Returns `nothing` when no binsize was given.
function _resolve_binsize(bs, info, axis::Symbol, axunit::Symbol, scale::Symbol)
    bs === nothing && return nothing
    if (bs isa Tuple || bs isa AbstractVector) && length(bs) == 2 && !(bs[2] isa Real)
        scale === :log && throw(ArgumentError("a :log binsize is a dimensionless dex step: pass a number, not a (value, :unit) tuple"))
        Float64(bs[1]) > 0 || throw(ArgumentError("binsize must be > 0 (got $(bs[1]))"))
        return Float64(bs[1]) * getunit(info, axis, axunit) / getunit(info, axis, Symbol(bs[2]))
    end
    Float64(bs) > 0 || throw(ArgumentError("binsize must be > 0 (got $bs)"))
    return Float64(bs)
end

# weighted quantile (lower convention): value where the cumulative weight first reaches q·Σw.
# Non-finite values (and their weights) are dropped so a NaN can't poison the upper quantiles.
function _wquantile(y::AbstractVector, w::AbstractVector, q::Real)
    fin = isfinite.(y) .& isfinite.(w)
    all(fin) || (y = y[fin]; w = w[fin])
    n = length(y); n == 0 && return NaN
    n == 1 && return Float64(y[1])
    p = sortperm(y); ys = @view y[p]; ws = @view w[p]
    cw = cumsum(ws); tot = cw[end]
    tot <= 0 && return Float64(ys[1])
    k = clamp(searchsortedfirst(cw, q * tot), 1, n)
    return Float64(ys[k])
end

# apply a user statistic per bin: f(yview, wview) if it accepts weights, else f(yview). We try the
# weighted 2-arg form first and fall back on a MethodError: `applicable` mis-reports stdlib reducers
# (sum/mean/maximum/…) as 2-arg-capable (they have an f(mapfunc, itr) method), which then crashes.
function _apply_stat(f, yb, wb)
    try
        return Float64(f(yb, wb))
    catch e
        # Fall back to f(yview) only when the 2-arg call failed because `f` itself has no 2-arg method
        # (e.f === f), OR because a stdlib reducer's `f(mapfunc, itr)` tried to call a NON-function
        # value (e.g. sum(yb,wb) calls the data vector yb → MethodError with e.f === yb). Do NOT
        # swallow an unrelated internal MethodError from a *function* inside a user 2-arg statistic.
        (e isa MethodError && (e.f === f || !(e.f isa Function))) || rethrow()
        return Float64(f(yb))
    end
end

# --- standard-normal CDF / inverse-CDF (self-contained, no extra deps), used only by the BCa
# bootstrap interval. erf: Abramowitz–Stegun 7.1.26 (|err| ≤ 1.5e-7); invcdf: Acklam (|err| ≲ 1.2e-9).
function _erf(x::Float64)
    s = sign(x); ax = abs(x); t = 1.0 / (1.0 + 0.3275911ax)
    y = 1.0 - (((((1.061405429t - 1.453152027)t + 1.421413741)t - 0.284496736)t + 0.254829592)t) * exp(-ax*ax)
    return s * y
end
_normcdf(x::Float64) = 0.5 * (1.0 + _erf(x / sqrt(2.0)))
function _norminvcdf(p::Float64)
    p <= 0.0 && return -Inf
    p >= 1.0 && return  Inf
    a = (-3.969683028665376e1, 2.209460984245205e2, -2.759285104469687e2, 1.383577518672690e2, -3.066479806614716e1, 2.506628277459239e0)
    b = (-5.447609879822406e1, 1.615858368580409e2, -1.556989798598866e2, 6.680131188771972e1, -1.328068155288572e1)
    c = (-7.784894002430293e-3, -3.223964580411365e-1, -2.400758277161838e0, -2.549732539343734e0, 4.374664141464968e0, 2.938163982698783e0)
    d = (7.784695709041462e-3, 3.224671290700398e-1, 2.445134137142996e0, 3.754408661907416e0)
    plow = 0.02425; phigh = 1 - plow
    if p < plow
        q = sqrt(-2log(p))
        return (((((c[1]q + c[2])q + c[3])q + c[4])q + c[5])q + c[6]) / ((((d[1]q + d[2])q + d[3])q + d[4])q + 1)
    elseif p <= phigh
        q = p - 0.5; r = q*q
        return (((((a[1]r + a[2])r + a[3])r + a[4])r + a[5])r + a[6])q / (((((b[1]r + b[2])r + b[3])r + b[4])r + b[5])r + 1)
    else
        q = sqrt(-2log(1 - p))
        return -(((((c[1]q + c[2])q + c[3])q + c[4])q + c[5])q + c[6]) / ((((d[1]q + d[2])q + d[3])q + d[4])q + 1)
    end
end

# Bootstrap confidence interval (+ bootstrap SE) for a weighted statistic θ=θfun(y,w) over one bin.
# `method` ∈ (:percentile, :basic, :bca). Resamples (y,w) pairs uniformly with replacement `nboot`
# times. NOTE: cost is O(nboot·N) per bin (and :bca adds an O(N²) jackknife), intended for modest
# per-bin counts.
function _bootstrap_ci(y::Vector{Float64}, w::Vector{Float64}, θfun, θhat::Float64,
                       nboot::Int, level::Float64, method::Symbol, rng)
    n = length(y); n < 2 && return (NaN, NaN, NaN)
    boot = Vector{Float64}(undef, nboot); idx = Vector{Int}(undef, n)
    @inbounds for bi in 1:nboot
        rand!(rng, idx, 1:n)
        boot[bi] = θfun(y[idx], w[idx])
    end
    sort!(boot)
    α = 1 - level; se = std(boot)
    qp(p) = quantile(boot, clamp(p, 0.0, 1.0); sorted=true)
    if method === :basic
        lo = 2θhat - qp(1 - α/2); hi = 2θhat - qp(α/2)
    elseif method === :bca
        z0 = _norminvcdf(clamp(count(<(θhat), boot) / nboot, 1e-6, 1 - 1e-6))     # bias correction
        jk = Vector{Float64}(undef, n)                                           # jackknife acceleration
        @inbounds for i in 1:n
            jk[i] = θfun(vcat(y[1:i-1], y[i+1:n]), vcat(w[1:i-1], w[i+1:n]))
        end
        dd = Statistics.mean(jk) .- jk; den = 6 * (sum(abs2, dd))^1.5
        acc = den == 0.0 ? 0.0 : sum(dd .^ 3) / den
        z1 = _norminvcdf(α/2); z2 = _norminvcdf(1 - α/2)
        lo = qp(_normcdf(z0 + (z0 + z1) / (1 - acc*(z0 + z1))))
        hi = qp(_normcdf(z0 + (z0 + z2) / (1 - acc*(z0 + z2))))
    else                                                                         # :percentile (default)
        lo = qp(α/2); hi = qp(1 - α/2)
    end
    return (lo, hi, se)
end

# per-bin shell volume (:spherical) / annulus area (:cylindrical) from the bin edges, in xunit^d.
function _shell_volume(edges, geometry::Symbol)
    nb = length(edges) - 1
    geometry === :spherical   && return [(4/3)*pi*(edges[b+1]^3 - edges[b]^3) for b in 1:nb]
    geometry === :cylindrical && return [pi*(edges[b+1]^2 - edges[b]^2) for b in 1:nb]
    throw(ArgumentError("geometry must be :none, :spherical or :cylindrical (got :$geometry)"))
end

# cumulative (running) sum of a per-bin vector, forward (low→high) or :reverse (high→low).
_cumulate(v, dir::Symbol) = dir === :reverse ? reverse(cumsum(reverse(v))) : cumsum(v)

# geometry / cumulative / normalize fields that depend only on (edges, count, summed weight).
function _profile_extra(edges, count, sumw, geometry::Symbol, cumulative::Symbol, normalize::Symbol)
    normalize in (:none, :sum, :pdf) ||
        throw(ArgumentError("normalize must be :none, :sum or :pdf (got :$normalize)"))
    extra = NamedTuple()
    if geometry !== :none
        vol = _shell_volume(edges, geometry)
        extra = merge(extra, (shell_volume=vol, density=sumw ./ vol))
    end
    if cumulative !== :none
        cumulative in (:forward, :reverse) ||
            throw(ArgumentError("cumulative must be :none, :forward or :reverse (got :$cumulative)"))
        extra = merge(extra, (cumsum=_cumulate(sumw, cumulative), cumcount=_cumulate(count, cumulative)))
    end
    if normalize !== :none
        tot = sum(sumw); frac = tot > 0 ? sumw ./ tot : fill(NaN, length(sumw))
        extra = merge(extra, (fraction=frac,))
        normalize === :pdf && (extra = merge(extra, (pdf = frac ./ diff(edges),)))
    end
    return extra
end

# median + the requested weighted quantiles of one bin, from a SINGLE sort of its (value, weight) `pairs` (lower
# convention, non-finite dropped). Identical result to calling `_wquantile` per level. Changes `pairs`.
function _pair_quantiles!(pairs, qs)
    filter!(((y, w),) -> isfinite(y) && isfinite(w), pairs)
    isempty(pairs) && return (NaN, fill(NaN, length(qs)))
    tot = foldl((sum, (_, w)) -> sum + w, pairs; init=0.0)
    sort!(pairs; by=first)
    tot <= 0 && return (first(pairs[1]), fill(first(pairs[1]), length(qs)))
    reached = 0.0
    @inbounds for i in eachindex(pairs)                          # from here on (value, cumulative weight)
        y, w = pairs[i]
        reached += w
        pairs[i] = (y, reached)
    end
    at(q) = first(pairs[clamp(searchsortedfirst(pairs, (0.0, q * tot); by=last), 1, length(pairs))])
    return (at(0.5), [at(q) for q in qs])
end

# per-bin weighted statistics of ONE value field over precomputed bin members. Always returns the
# weighted mean/std/sem/min/max/median/quantiles plus the weighted shape moments skewness & (excess)
# kurtosis. With `nboot>0` also returns bootstrap confidence intervals (`mean_ci`/`median_ci`, each
# nb×2) and the bootstrap median standard error (`median_se`).
function _reduce_one(members, nb::Int, y, w, sumw, sumw2, qs, statistic;
                     nboot::Int=0, ci_level::Float64=0.95, ci_method::Symbol=:percentile, rng=nothing)
    mean = fill(NaN, nb); std = fill(NaN, nb); mn = fill(NaN, nb); mx = fill(NaN, nb)
    med  = fill(NaN, nb); qa = fill(NaN, nb, length(qs)); sem = fill(NaN, nb); neff = zeros(nb)
    skew = fill(NaN, nb); kurt = fill(NaN, nb)
    _each_bin(members) do b, rows
        pairs = [(Float64(y[i]), Float64(w[i])) for i in rows]
        mn[b] = minimum(first, pairs); mx[b] = maximum(first, pairs)   # weight-independent → any non-empty bin
        sw = sumw[b]
        sw > 0 || return
        s1 = 0.0
        for (yi, wi) in pairs; s1 += wi * yi; end                      # weighted mean
        mu = s1 / sw; mean[b] = mu
        m2 = 0.0; m3 = 0.0; m4 = 0.0                                   # central moments, one fused pass
        for (yi, wi) in pairs
            d = yi - mu; d2 = d * d
            m2 += wi * d2; m3 += wi * d2 * d; m4 += wi * d2 * d2
        end
        sd = sqrt(max(m2 / sw, 0.0)); std[b] = sd
        neff[b] = sumw2[b] > 0 ? sw^2 / sumw2[b] : 0.0                 # Kish effective sample size
        neff[b] > 0 && (sem[b] = sd / sqrt(neff[b]))                   # standard error on the weighted mean
        if sd > 0                                                      # weighted shape moments
            skew[b] = (m3 / sw) / sd^3
            kurt[b] = (m4 / sw) / sd^4 - 3.0                           # excess kurtosis (0 for a Gaussian)
        end
        med[b], qa[b, :] = _pair_quantiles!(pairs, qs)
    end
    base = (mean=mean, std=std, var=std.^2, sem=sem, neff=neff, min=mn, max=mx, median=med,
            quantiles=qa, qlevels=qs, skewness=skew, kurtosis=kurt)

    # What follows takes one bin after the other: a function of the user need not be ready for threads, and the
    # bootstrap draws from one generator. Both use the weights, so like the mean they need a positive sum of them.
    if statistic !== nothing
        base = merge(base, (custom=_custom_stats(statistic, members, y, w, sumw),))
    end
    if nboot > 0
        mean_ci = fill(NaN, nb, 2); med_ci = fill(NaN, nb, 2); med_se = fill(NaN, nb)
        wmean = (yy, ww) -> sum(ww .* yy) / sum(ww)
        wmed  = (yy, ww) -> _wquantile(yy, ww, 0.5)
        ci(θfun, θ, yb, wb) = _bootstrap_ci(yb, wb, θfun, θ, nboot, ci_level, ci_method, rng)
        for b in 1:nb
            sumw[b] > 0 && length(members[b]) > 1 || continue
            yb = Float64[y[i] for i in members[b]]; wb = Float64[w[i] for i in members[b]]
            mean_ci[b,1], mean_ci[b,2], _         = ci(wmean, mean[b], yb, wb)
            med_ci[b,1],  med_ci[b,2],  med_se[b] = ci(wmed, med[b], yb, wb)
        end
        base = merge(base, (mean_ci=mean_ci, median_ci=med_ci, median_se=med_se,
                            ci_level=ci_level, ci_method=ci_method, nboot=nboot))
    end
    return base
end

# ---- the error of a mean, from parts of the region ----
# Neighbouring cells hold almost the same gas, so a bin has far fewer independent measurements than cells. std/√neff also
# takes the weight as unrelated to the value, which a temperature by mass is not: hot gas is thin. Large parts of the
# region are nearly independent of each other. How much the mean of a bin changes when one part is left out gives an
# error that needs neither assumption.

# How the region is divided: the number of parts along each axis, and where the rows are.
struct _Parts{N,P,H}
    number::NTuple{N,Int}
    position::P                     # position(axis): the place of every row on this axis
    half_size::H                    # half_size(i): from the middle of row i, a cell or a pixel, to its side
end

const _MIN_PARTS = 4                # a bin along an axis of the box lies in 4 of 2 x 2 x 2 parts
const _MAX_PARTS = 10^6

# the keyword `parts` as one number for each axis, or `nothing` where it is switched off
function _parts_per_axis(parts, naxes::Int, yvar)
    parts == 0 && return nothing
    yvar === nothing && throw(ArgumentError(
        "parts=$parts gives the error of a mean, so it needs a yvar, e.g. profile(gas, :r_sphere, :rho; parts=2)"))
    number = parts isa Integer ? ntuple(_ -> parts, naxes) : parts
    number isa Union{Tuple,AbstractVector} && length(number) == naxes && all(n -> n isa Integer && n > 0, number) ||
        throw(ArgumentError("parts=$(repr(parts)): give one whole number for all axes, e.g. parts=2, or one for each " *
                            "of the $naxes axes, e.g. parts=$(naxes == 3 ? "(4, 4, 1)" : "(4, 2)")"))
    prod(number) == 1 && throw(ArgumentError(
        "parts=$parts leaves the region in one piece, which gives no error. Use parts=2 or more, or parts=0 for none"))
    prod(float, number) > _MAX_PARTS && throw(ArgumentError(
        "parts=$parts makes more than a million parts. The error from parts as small as cells is far too small"))
    return Tuple(Int.(number))
end

# the parts of the chosen rows of the data
function _parts_of_data(dataobject, number, rows)
    position(axis) = _binned_values(getvar(dataobject, (:x, :y, :z)[axis]), rows)
    dataobject isa _CellData || return _Parts(number, position, _ -> 0.0)      # particles and clumps are points
    size = _binned_values(getvar(dataobject, :cellsize), rows)
    return _Parts(number, position, i -> size[i] / 2)
end

# the parts of the chosen pixels of a map, with lengths in pixels
function _parts_of_map(A, number, chosen)
    pixels = CartesianIndices(A)
    return _Parts(number, axis -> Float64[pixels[i][axis] for i in findall(chosen)], _ -> 0.5)
end

# the smallest and the largest place that the rows of all bins reach on one axis, (Inf, -Inf) if no row has a place
function _extent(position, half_size::F, bins) where F
    ends = _map_parts(length(bins)) do rows
        lo, hi = Inf, -Inf
        @inbounds for i in rows
            bins[i] != 0 && isfinite(position[i]) || continue
            lo, hi = min(lo, position[i] - half_size(i)), max(hi, position[i] + half_size(i))
        end
        (lo, hi)
    end
    return minimum(first, ends), maximum(last, ends)
end

# The number of the part that each row lies in. What is divided is the extent of the rows that count in a bin. A cell
# belongs to the part that holds its middle. A row without a place gets 0.
function _part_of_rows(parts::_Parts, bins)
    part = ones(Int32, length(bins))
    stride = 1
    for (axis, n) in enumerate(parts.number)
        n == 1 && continue
        position = parts.position(axis)
        lo, hi = _extent(position, parts.half_size, bins)
        lo <= hi || return fill!(part, 0)
        planes = collect(range(lo, hi, length=n + 1))
        planes[1], planes[end] = lo, hi                                # not rounded: every row lies between them
        _add_axis!(part, position, _with_spacing(planes), n, stride)
        stride *= n
    end
    return part
end

# `mean_err` and `nparts` of every bin
function _errors_from_parts(members, parts::_Parts, part, y, w)
    err, used = fill(NaN, length(members)), zeros(Int, length(members))
    _each_bin(members) do b, rows
        W, S = zeros(prod(parts.number)), zeros(prod(parts.number))    # of each part: the sums of w and of w*y
        @inbounds for i in rows
            j = part[i]
            j == 0 && continue
            W[j] += w[i]
            S[j] += w[i] * y[i]
        end
        used[b] = count(>(0), W)
        used[b] >= _MIN_PARTS && all(>=(0), W) && (err[b] = _mean_error(W, S))
    end
    return (mean_err=err, nparts=used, parts=parts.number)
end

# The error of the mean m = ΣS/ΣW of parts with the weights W and the sums S. Its square is
#     Σ (S[j] - m W[j])² / ((ΣW)² - ΣW[j]²),
# the formula of Cochran (1977) for a weighted mean, with Kish's effective number of parts for their number.
# - For parts of equal weight it is the delete-one jackknife, which is then the scatter of their means over √parts.
# - It is right on average for parts that hold different numbers of independent measurements.
# - It also holds where the weight belongs to the value. In a density weighted by mass, a part is heavy because it holds
#   a dense clump, which also decides the mean. The jackknife for unequal parts (Busing et al. 1999) takes a heavy part
#   for one with many measurements, and gives an error that is too small there.
function _mean_error(W, S)
    total = sum(W)
    mean = sum(S) / total
    moved = sum(abs2((S[j] - mean * W[j]) / total) for j in eachindex(W))
    return sqrt(moved / sum(share -> share * (1 - share), W ./ total))
end

# the function `f` of the user for every bin with a positive sum of weights, NaN for the others
_custom_stats(f, members, y, w, sumw) =
    Float64[sumw[b] > 0 ? _apply_stat(f, (@view y[members[b]]), @view w[members[b]]) : NaN for b in eachindex(members)]

# bin x and the summed weight, plus the geometry/cumulative/normalize extras (shared by 1d & Nd).
function _profile_base(x, w, nbins::Int, xrange, scale::Symbol, edges, geometry, cumulative, normalize;
                       binsize=nothing, xname=nothing, verbose::Bool=true)
    edges = edges === nothing ? _bin_edges(x, xrange, scale, nbins; binsize=binsize, name=xname, verbose=verbose) :
                                collect(float.(edges))
    nb = length(edges) - 1
    centres = (edges[1:end-1] .+ edges[2:end]) ./ 2
    bins  = _row_bins((x, edges))
    count = _bin_counts(bins, nb)
    sumw  = _bin_sums(i -> w[i], bins, nb)
    sumw2 = _bin_sums(i -> abs2(w[i]), bins, nb)
    extra = _profile_extra(edges, count, sumw, geometry, cumulative, normalize)
    head  = (x=centres, edges=edges, count=count, sum=sumw, sumw2=sumw2)
    return nb, bins, sumw, sumw2, head, extra
end

# core 1D reduction over vectors: bin x, reduce weight (and optionally yvar) with per-bin stats.
# Optional: explicit `edges`, shell-volume `density` (geometry), `cumulative`, custom `statistic`, `normalize`.
function _profile1d(x, w, y, nbins::Int, xrange, scale::Symbol, quantiles;
        edges=nothing, geometry::Symbol=:none, cumulative::Symbol=:none, statistic=nothing, normalize::Symbol=:none,
        binsize=nothing, nboot::Int=0, ci_level::Float64=0.95, ci_method::Symbol=:percentile, rng=nothing,
        parts::Union{Nothing,_Parts}=nothing, xname=nothing, verbose::Bool=true)
    nb, bins, sumw, sumw2, head, extra =
        _profile_base(x, w, nbins, xrange, scale, edges, geometry, cumulative, normalize;
                      binsize=binsize, xname=xname, verbose=verbose)
    y === nothing && return merge(head, extra)
    members = _bin_members(bins, head.count)
    r = _reduce_one(members, nb, y, w, sumw, sumw2, collect(float.(quantiles)), statistic;
                    nboot=nboot, ci_level=ci_level, ci_method=ci_method, rng=rng)
    parts === nothing || (r = merge(r, _errors_from_parts(members, parts, _part_of_rows(parts, bins), y, w)))
    return merge(head, r, extra)
end

# multi-field reduction: bin x ONCE, reduce every value field → `fields` keyed by field name.
function _profileNd(x, w, ys, yvars, nbins::Int, xrange, scale::Symbol, quantiles;
        edges=nothing, geometry::Symbol=:none, cumulative::Symbol=:none, statistic=nothing, normalize::Symbol=:none,
        binsize=nothing, nboot::Int=0, ci_level::Float64=0.95, ci_method::Symbol=:percentile, rng=nothing,
        parts::Union{Nothing,_Parts}=nothing, xname=nothing, verbose::Bool=true)
    nb, bins, sumw, sumw2, head, extra =
        _profile_base(x, w, nbins, xrange, scale, edges, geometry, cumulative, normalize;
                      binsize=binsize, xname=xname, verbose=verbose)
    members = _bin_members(bins, head.count)
    qs = collect(float.(quantiles))
    part = parts === nothing ? nothing : _part_of_rows(parts, bins)
    stats = map(ys) do y
        r = _reduce_one(members, nb, y, w, sumw, sumw2, qs, statistic;
                        nboot=nboot, ci_level=ci_level, ci_method=ci_method, rng=rng)
        parts === nothing ? r : merge(r, _errors_from_parts(members, parts, part, y, w))
    end
    fld = NamedTuple{Tuple(Symbol.(yvars))}(Tuple(stats))
    return merge(head, (fields=fld, yvars=collect(Symbol.(yvars))), extra)
end

# `unit` defaults to :standard = CODE UNITS, which is what this always did. Passing e.g. :Msol
# makes the accumulated histogram come back in that unit instead; without it, phase(weight=:mass)
# returns H in code mass (1e10 Msol/h on a TNG-style run), which is a colour bar mislabelled by
# ~10 dex if you assume Msol.
_weights(dataobject, weight::Symbol, n, unit::Symbol=:standard) =
    weight === :none ? ones(Float64, n) : getvar(dataobject, weight, unit)
# a raw per-cell weight vector (length-checked against the full data length, before masking)
_weights(dataobject, weight::AbstractVector, n, unit::Symbol=:standard) =
    length(weight) == n ? Float64.(weight) :
    throw(ArgumentError("weight vector length $(length(weight)) ≠ data length $n"))
# The unit of the summed weight. A count and a vector of the caller have none.
_weight_unit(weight, unit::Symbol) = weight isa Symbol && weight !== :none ? _unit_name(weight, unit) : unit
# The unit of the sum in a profile without a yvar, where the sum is the result. A `unit` that does not fit the
# weight (:nH for a mass, meant for the axis or shared with other calls) has nothing to act on.
function _sum_unit(weight, unit::Symbol)
    (unit === :standard || weight === :none || !(weight isa Symbol)) && return :standard
    try
        _check_unit_dimension(weight, unit)
        return unit
    catch e
        e isa ArgumentError || rethrow()
    end
    hint(:profile_unit, "a profile without a yvar sums :$weight, and unit=:$unit is no unit of it.",
         "The sum is in code units. For the axis use xunit=:$unit; weight_unit is the unit of the sum.")
    return :standard
end
# provenance label for the returned `weight` field (don't embed a whole weight vector)
_wprov(weight) = weight isa AbstractVector ? :vector : weight

"""
    profile(dataobject, xvar [, yvar]; weight=:mass, nbins=50, xrange=nothing, scale=:linear,
            edges=nothing, geometry=:none, cumulative=:none, normalize=:none, statistic=nothing,
            xunit=:standard, unit=:standard, weight_unit=:standard, center=[:bc], range_unit=:standard,
            quantiles=[0.16, 0.5, 0.84], mask=[false], parts=0,
            bootstrap=0, ci=:percentile, confidence_level=0.95, bootstrap_seed=20240601,
            max_threads=Threads.nthreads()) -> NamedTuple

**1D profile from 3D data.** Bin by `xvar` and reduce `yvar` (or the weight itself) per bin. Any
`getvar` fields, for hydro / gravity / RT / particle data; the classic use is a radial profile with
`xvar` a length (`:r_cylinder`, `:r_sphere`, `:z`, …) about a physical `center`. (Clumps expose only
their own catalogue columns (they have no `:mass`/`:rho`/`:r_sphere` getvar field), so radial/mass
profiles are not available for clump data.)

* `weight`: `:mass`, `:volume`, `:none` (equal weights), or any field; should be **non-negative**
  (negative summed weights make the weighted mean/std/quantiles ill-defined → `NaN`). Mass/volume
  weighting works for any data type that has that field (`:volume` is grid-only; particles use `:mass`).
* `center`/`center_unit`: reference point and its unit (e.g. `center=[24,24,24], center_unit=:kpc`).
  `range_unit` is accepted as a back-compat alias of `center_unit`.
* `xrange=(lo,hi)` (end point) in **`xunit`** (the binning axis can be *any* quantity, so its unit is
  `xunit`, **not** `center_unit`/`range_unit`, unlike the spatial `xrange` of `projection`). `xunit`/`unit`
  set the x-axis / `yvar` field units. With several fields, `unit` applies to all; `:SI` and `:cgs` give
  each its own, and `unit` in the result is then a list in the order of the fields.
* `weight_unit`: the unit the weight is summed in, for `sum`, `cumsum` and `density`, code units by
  default, e.g. `weight_unit=:Msol` for the mass per bin. Without a `yvar` the sum is the result, and
  `unit` does the same.
* `scale`: `:linear` (default), `:log`, or **`:equal`** (quantile-spaced *adaptive* bins so every
  bin holds ~the same number of points, robust for sparse outer radii / noisy data). **`:log` is
  base 10**: the edges are `10 .^ range(log10(lo), log10(hi), length=nbins+1)`, the low edge is
  clamped to the smallest positive value, and non-positive values are dropped with a warning
  (they have no log bin). Under `:log`, `binsize` is therefore a **dex** step (a dimensionless
  number, 0.1 = ten bins per decade), not a width in `xunit`.
* `parts=2`: also return `mean_err`, an **error of the mean that is realistic for cells** (default off).
  `sem` and `bootstrap` take every row as an independent measurement. That is fine for clumps, but
  neighbouring cells hold almost the same gas, so for cells both are mostly far too small, often ten times.
  `sem` also takes the weight as unrelated to the value. It can therefore be too large as well, as for a
  temperature by mass where the hot gas is thin. `parts=2` divides the region into 2 x 2 x 2 parts, and
  `mean_err` follows from how much the mean of a bin differs between them (for parts of equal weight it is
  the jackknife that leaves out one part after the other). `parts=(4, 4, 1)` sets the number for each axis,
  e.g. for a disc, so that every part holds both of its sides. Divided is the extent of the rows that count
  in a bin, after `mask` and `xrange`; a cell belongs to the part that holds its middle. The parts should be
  larger than the structures in the data: from smaller ones `mean_err` is too small. With 8 parts the error
  itself is known only to about a quarter, with 4 parts to 40 %. `nparts` says how many parts have data in a
  bin; with fewer than 4, `mean_err` is `NaN`. There is no error of the median.
* `bootstrap=N` (>0): also return **bootstrap confidence intervals** for the per-bin mean and median
  by resampling the rows of each bin `N` times (default off). They hold for independent rows, not for
  cells: see `parts`. `ci` selects the interval: `:percentile` (default),
  `:basic`, or `:bca` (bias-corrected & accelerated). `confidence_level` (default 0.95) and a fixed
  `bootstrap_seed` (deterministic). Adds `mean_ci`/`median_ci` (`nbins×2`: lower, upper) + `median_se`.
  Cost is `O(bootstrap·N_bin)` per bin (`:bca` adds an `O(N_bin²)` jackknife), meant for modest counts.
* `quantiles`: percentile levels for the per-bin weighted quantiles (default 16/50/84%).
* `edges`: an explicit vector of bin edges (overrides `nbins`/`xrange`/`scale`); given in `xunit`.
* `geometry`: `:spherical` (shell volume `4/3·π·(r₂³ − r₁³)`) or `:cylindrical` (annulus area `π·(r₂² − r₁²)`)
  adds `shell_volume` and a `density = sum / shell_volume` (e.g. a radial ρ(r) or surface density),
  in `weight`-unit per `xunit`³ (`xunit`²). Pair with `xvar=:r_sphere`/`:r_cylinder`.
* `cumulative`: `:forward` (low→high) or `:reverse` adds `cumsum`/`cumcount` (e.g. enclosed mass M(<r)).
* `normalize`: `:sum` adds `fraction = sum/Σsum` (bins sum to 1); `:pdf` also adds `pdf = fraction/Δedge`
  (integral = 1).
* `statistic`: a function applied per bin (called as `f(yview, wview)` if it accepts weights, else
  `f(yview)`) returning a scalar; result in `custom`. Needs `yvar`. It is called for one bin after the
  other, so it need not be written for threads.

`yvar` may be a **vector of fields** (`[:T, :rho]`): the data is binned once and each field is reduced
in the same pass: the per-field statistics are returned under `fields` (e.g. `p.fields[:T].mean`)
with the order in `yvars`.

Returns `x` (centres), `edges`, `count`, `sum` (Σ weight), `sumw2` (Σ weight²); **with a single
`yvar`** also weighted `mean`, `std`, `sem` (standard error on the mean via Kish `neff`, for independent
rows: see `parts`), `min`, `max`, `median`, a `quantiles` matrix (`nbins × length(qlevels)`), and the weighted shape
moments `skewness` and `kurtosis` (**excess** kurtosis, 0 for a Gaussian). (`parts` adds `mean_err`,
`nparts` and the setting `parts`, `bootstrap` the CI fields.)
Every result also carries the names and units it was made with (`xvar`, `yvar`, `xunit`, `unit`,
`weight`, `weight_unit`, where `:count` means that `sum` counts rows and `:unknown` that the weights
were a vector of yours) and the snapshot's `info`, so [`provenance`](@ref) and [`exportdata`](@ref) work on it.

The work is shared by all threads of Julia, and [`show_threading_info`](@ref) says how to get more of them. `max_threads`
is the most threads that this call may use. The result is the same with any number of them, bit for bit.
"""
function profile(dataobject, xvar::Symbol, yvar=nothing;
        weight::Union{Symbol,AbstractVector}=:mass, nbins::Int=50, xrange=nothing, scale::Symbol=:linear,
        edges=nothing, geometry::Symbol=:none, cumulative::Symbol=:none, normalize::Symbol=:none, statistic=nothing,
        xunit::Symbol=:standard, unit::Symbol=:standard, weight_unit::Symbol=:standard, center=[:bc],
        range_unit::Symbol=:standard, center_unit=nothing, quantiles=[0.16, 0.5, 0.84], mask=[false], binsize=nothing,
        parts=0,
        bootstrap::Int=0, ci::Symbol=:percentile, confidence_level::Float64=0.95, bootstrap_seed::Int=20240601,
        max_threads::Int=Threads.nthreads())
    _check_binning_not_empty(dataobject, "profile")
    xunit, weight_unit = _unit_name(xvar, xunit), _weight_unit(weight, weight_unit)
    if yvar === nothing                                      # the sum is the result, and `unit` its unit
        unit = weight_unit = weight_unit === :standard ? _sum_unit(weight, _weight_unit(weight, unit)) : weight_unit
    end
    cu  = center_unit === nothing ? range_unit : center_unit  # `center_unit` is the clearer alias of `range_unit`
    rng = _bootstrap_rng(bootstrap, ci, bootstrap_seed)
    bsz = _resolve_binsize(binsize, dataobject.info, xvar, xunit, scale)   # physical bin width → xunit scalar (overrides nbins)
    @with_threads max_threads begin
        rows = _chosen_rows(dataobject, mask)
        quantity(name, u) = _binned_values(getvar(dataobject, name, u, center=center, center_unit=cu), rows)
        x = quantity(xvar, xunit)
        w = _binned_values(_weights(dataobject, weight, length(dataobject.data), weight_unit), rows)
        weight_unit = weight isa AbstractVector ? :unknown : weight === :none ? :count : weight_unit
        parts = _parts_per_axis(parts, 3, yvar)
        parts === nothing || (parts = _parts_of_data(dataobject, parts, rows))
        if yvar isa AbstractVector || yvar isa Tuple             # multiple value fields in one pass
            yvars = Symbol.(collect(yvar))
            units = [_unit_name(yv, unit) for yv in yvars]       # :SI and :cgs are a unit of its own for each field
            ys = [quantity(yv, u) for (yv, u) in zip(yvars, units)]
            res = _profileNd(x, w, ys, yvars, nbins, xrange, scale, quantiles;
                             edges=edges, geometry=geometry, cumulative=cumulative, statistic=statistic, normalize=normalize,
                             binsize=bsz, nboot=bootstrap, ci_level=confidence_level, ci_method=ci, rng=rng, parts=parts,
                             xname=xvar, verbose=checkverbose(true))
            return merge(res, (weight=_wprov(weight), weight_unit=weight_unit, xvar=xvar, yvar=yvars, xunit=xunit,
                               unit=allequal(units) ? first(units) : units, source=:data, info=dataobject.info))
        end
        yvar === nothing || (unit = _unit_name(yvar, unit))
        y = yvar === nothing ? nothing : quantity(yvar, unit)
        res = _profile1d(x, w, y, nbins, xrange, scale, quantiles;
                         edges=edges, geometry=geometry, cumulative=cumulative, statistic=statistic, normalize=normalize,
                         binsize=bsz, nboot=bootstrap, ci_level=confidence_level, ci_method=ci, rng=rng, parts=parts,
                         xname=xvar, verbose=checkverbose(true))
        return merge(res, (weight=_wprov(weight), weight_unit=weight_unit, xvar=xvar, yvar=yvar, xunit=xunit,
                           unit=unit, source=:data, info=dataobject.info))
    end
end

# validate the bootstrap request and build a seeded RNG (deterministic), or `nothing` when off.
function _bootstrap_rng(nboot::Int, ci::Symbol, seed::Int)
    nboot <= 0 && return nothing
    ci in (:percentile, :basic, :bca) ||
        throw(ArgumentError("ci must be :percentile, :basic or :bca (got :$ci)"))
    return MersenneTwister(seed)
end

# The unit of a map as `projection` recorded it
_unit_of_map(m::DataMapsType, var::Symbol) = isdefined(m, :maps_unit) ? get(m.maps_unit, var, :standard) : :standard

"""
    profile(m::DataMapsType, var; xvar=:r, weight=:none, nbins=50, xrange=nothing, scale=:linear,
            edges=nothing, geometry=:none, cumulative=:none, statistic=nothing,
            xunit=:standard, center=nothing, range_unit=:standard, quantiles=[0.16,0.5,0.84], parts=0,
            max_threads=Threads.nthreads()) -> NamedTuple

**1D profile from a projected 2D map** (a [`projection`](@ref) result). Bin the pixels of `m.maps[var]`
by `xvar` and reduce per bin with the same statistics as the data method. `xvar` is

* `:r`: image-plane radius from `center` (a surface-brightness / Σ(R) profile),
* `:x` / `:y`: an image-plane coordinate, or
* another map key: bin one map against another (any map vs any map).

`weight` is `:none`/`:area` (equal pixels) or another map key (e.g. `weight=:sd` for a column-weighted
profile of `:vlos`). For the `:r`/`:x`/`:y` cases `center` (default: the map centre) is in `center_unit`
(`range_unit` accepted as an alias) while `xrange` is in `xunit` (the radius is converted from code units
via the map's `scale`). `edges`, `geometry`
(`:cylindrical` annulus area for a 2-D map), `cumulative` and `statistic` work as in the data method.
So does `parts`, which divides the image: `parts=4` into 4 x 4 parts, `parts=(4, 2)` into 4 along x and 2
along y. Neighbouring pixels are not independent either, so `mean_err` is their realistic error and `sem` is not.
`max_threads` is the most threads to use, as in the data method.

# Returns
The same per-bin statistic fields as the data [`profile`](@ref) method, plus `var` (the binned map
variable), `xvar`, `weight`, `xunit`, `unit` (the mapped variable's unit, from the projection),
`source=:map`, and the map's `info`.
"""
function profile(m::DataMapsType, var::Symbol; xvar::Symbol=:r, weight::Union{Symbol,AbstractVector}=:none,
        nbins::Int=50, xrange=nothing, scale::Symbol=:linear,
        edges=nothing, geometry::Symbol=:none, cumulative::Symbol=:none, normalize::Symbol=:none, statistic=nothing,
        xunit::Symbol=:standard, center=nothing, range_unit::Symbol=:standard, center_unit=nothing,
        quantiles=[0.16, 0.5, 0.84], binsize=nothing, parts=0,
        bootstrap::Int=0, ci::Symbol=:percentile, confidence_level::Float64=0.95, bootstrap_seed::Int=20240601,
        max_threads::Int=Threads.nthreads())
    ru  = center_unit === nothing ? range_unit : center_unit  # `center_unit` is the clearer alias of `range_unit`
    rng = _bootstrap_rng(bootstrap, ci, bootstrap_seed)
    haskey(m.maps, var) || throw(ArgumentError("map has no variable :$var (have $(collect(keys(m.maps))))"))
    axis = xvar in (:r, :x, :y) ? :length : xvar
    xunit = axis === :length ? _unit_name(:length, xunit) : _unit_of_map(m, xvar)     # a map has its unit already
    bsz = _resolve_binsize(binsize, m.info, axis, xunit, scale)
    A = m.maps[var]; nx, ny = size(A); yv = vec(Float64.(A))
    if xvar in (:r, :x, :y)
        # Use the OBJECT-centred frame `cextent`, measured from the `center` of the map. The reference
        # centre then defaults to the object centre [0,0], NOT the FOV midpoint, which is the object
        # centre only for a symmetric FOV.
        px = m.pixsize; ce = m.cextent; x0 = ce[1]; y0 = ce[3]
        cu = getunit(m.info, :length, ru)
        cc = center === nothing ? nothing : _as_center(center)
        cx, cy = cc === nothing ? (0.0, 0.0) : (cc[1]/cu, cc[2]/cu)
        xs = [x0 + (i-0.5)*px for i in 1:nx]; ys = [y0 + (j-0.5)*px for j in 1:ny]
        f = getunit(m.info, :length, xunit)               # code-length → xunit
        xv = xvar === :r ? [sqrt((xs[i]-cx)^2 + (ys[j]-cy)^2)*f for j in 1:ny for i in 1:nx] :
             xvar === :x ? [(xs[i]-cx)*f for j in 1:ny for i in 1:nx] :
                           [(ys[j]-cy)*f for j in 1:ny for i in 1:nx]
    else
        haskey(m.maps, xvar) || throw(ArgumentError("map has no variable :$xvar"))
        xv = vec(Float64.(m.maps[xvar]))
    end
    wv = weight isa AbstractVector ?
            (length(weight) == length(yv) ? Float64.(collect(weight)) :
             throw(ArgumentError("weight vector length $(length(weight)) ≠ pixel count $(length(yv))"))) :
         (weight === :none || weight === :area) ? ones(length(yv)) :
         (haskey(m.maps, weight) ? vec(Float64.(m.maps[weight])) :
          throw(ArgumentError("weight :$weight is not a map variable")))
    fin = isfinite.(xv) .& isfinite.(yv) .& isfinite.(wv)
    parts = _parts_per_axis(parts, 2, var)
    parts === nothing || (parts = _parts_of_map(A, parts, fin))
    res = @with_threads max_threads _profile1d(xv[fin], wv[fin], yv[fin], nbins, xrange, scale, quantiles;
        edges=edges, geometry=geometry, cumulative=cumulative, statistic=statistic, normalize=normalize,
        binsize=bsz, nboot=bootstrap, ci_level=confidence_level, ci_method=ci, rng=rng, parts=parts,
        xname=xvar, verbose=checkverbose(true))
    # `unit` is the unit of the map, as the data method reports that of its yvar
    return merge(res, (var=var, xvar=xvar, weight=_wprov(weight), xunit=xunit, unit=_unit_of_map(m, var), source=:map,
                       info=m.info))
end

"""
    phase(dataobject, xvar, yvar [, cvar]; weight=:mass, nbins=(100,100), xrange=nothing,
          yrange=nothing, xscale=:linear, yscale=:linear, xunit=:standard, yunit=:standard,
          cunit=:standard, weight_unit=:standard, center=[:bc], range_unit=:standard,
          mask=[false], verbose=true, max_threads=Threads.nthreads()) -> NamedTuple

**2D phase diagram**: the summed `weight` in bins of (`xvar`, `yvar`) (e.g. a mass-weighted
density–temperature diagram, `phase(gas, :rho, :T; xscale=:log, yscale=:log)`). With a third field
`cvar`, also returns the per-bin weighted **mean** of `cvar`. `H[i,j]` is the total weight in
x-bin `i`, y-bin `j`. Each axis scale is `:linear` or `:log`, and **`:log` is base 10** (edges
`10 .^ range(log10(lo), log10(hi), …)`, so an `xbinsize`/`ybinsize` under `:log` is a **dex** step);
non-positive values have no log bin and are dropped with a warning.
`normalize=:sum`/`:pdf` adds `fraction`/`pdf` (2-D). With `cvar`, `cstat` selects a richer per-bin
reduction of `cvar` in addition to `mean`: `:std`, `:median`, `:min`, `:max`, `:full` (all four),
or a function `f(cview, wview)` (→ `custom`). Any non-`:mean` `cstat`
also returns a per-bin weighted `quantiles` array (`nbx × nby × length(quantiles)`) at the
`quantiles` levels (with `qlevels`).

!!! warning "`H` is in `weight_unit`, which defaults to CODE UNITS"
    `weight_unit` is the unit the weight is summed in, and like every other `*unit` it defaults
    to `:standard` = code units. On a simulation whose code mass is not solar (e.g. 10¹⁰ M⊙/h)
    a `weight=:mass` colour bar labelled "M⊙" is then wrong by that factor, 10.17 dex in one
    reported case. Pass the unit you want to plot in, and read it back from `.weight_unit`:
    ```julia
    ph = phase(gas, :rho, :T; xscale=:log, yscale=:log, weight_unit=:Msol)
    ph.weight, ph.weight_unit          # (:mass, :Msol)  -> label the colour bar from these
    ```
    With `weight=:none` the returned `weight_unit` is `:count` (`H` counts cells), and with a
    caller-supplied weight vector it is `:unknown` (the unit is whatever you passed in).

`xunit`, `yunit`, `cunit` and `weight_unit` take the name of a unit, or `:SI` or `:cgs` for the unit of
each quantity in that system.

# Returns
A `NamedTuple` with `xedges`, `yedges` (bin edges), `H` (the `nbx × nby` summed-weight grid),
`xvar`/`yvar`, `weight`, `weight_unit`, `xunit`/`yunit`, and `source=:data`. With `normalize`, also
`fraction`/`pdf`. With a `cvar`: `mean` (and, for a non-`:mean` `cstat`, the corresponding
`std`/`median`/`min`/`max`/`quantiles`/`custom` grids), plus `cvar`/`cunit`. The snapshot's
`info` comes along, so [`provenance`](@ref) and [`exportdata`](@ref) work on the result.

`range_unit` and `center_unit` are two names for the unit of `center` (`:standard` means
fractions of the box); when both are given, `center_unit` is used.

The work is shared by all threads of Julia, and [`show_threading_info`](@ref) says how to get more of them. `max_threads`
is the most threads that this call may use. The result is the same with any number of them, bit for bit.
"""
function phase(dataobject, xvar::Symbol, yvar::Symbol, cvar=nothing; weight::Union{Symbol,AbstractVector}=:mass,
        nbins=(100,100), xrange=nothing, yrange=nothing, xscale::Symbol=:linear, yscale::Symbol=:linear,
        xedges=nothing, yedges=nothing, normalize::Symbol=:none, cstat=:mean, quantiles=[0.16,0.5,0.84],
        xunit::Symbol=:standard, yunit::Symbol=:standard, cunit::Symbol=:standard,
        center=[:bc], range_unit::Symbol=:standard, center_unit=nothing, mask=[false],
        xbinsize=nothing, ybinsize=nothing, weight_unit::Symbol=:standard,
        verbose::Bool=true,    # nothing to print, accepted as in the other Mera functions
        max_threads::Int=Threads.nthreads())
    _check_binning_not_empty(dataobject, "phase")
    cu = center_unit === nothing ? range_unit : center_unit  # `center_unit` is the clearer alias of `range_unit`
    xunit, yunit, weight_unit = _unit_name(xvar, xunit), _unit_name(yvar, yunit), _weight_unit(weight, weight_unit)
    cvar === nothing || (cunit = _unit_name(cvar, cunit))
    xbsz = _resolve_binsize(xbinsize, dataobject.info, xvar, xunit, xscale)   # physical bin widths → axis units
    ybsz = _resolve_binsize(ybinsize, dataobject.info, yvar, yunit, yscale)
    nbx, nby = nbins isa Tuple ? (nbins[1], nbins[2]) : (nbins, nbins)
    @with_threads max_threads begin
        rows = _chosen_rows(dataobject, mask)
        quantity(name, u) = _binned_values(getvar(dataobject, name, u, center=center, center_unit=cu), rows)
        x, y = quantity(xvar, xunit), quantity(yvar, yunit)
        w = _binned_values(_weights(dataobject, weight, length(dataobject.data), weight_unit), rows)
        cv = cvar === nothing ? nothing : quantity(cvar, cunit)
        res = _phase2d(x, y, w, cv, nbx, nby, xrange, yrange, xscale, yscale;
                       xedges=xedges, yedges=yedges, normalize=normalize, cstat=cstat, quantiles=quantiles,
                       xbinsize=xbsz, ybinsize=ybsz,
                       weight=_wprov(weight), weight_unit=weight_unit,
                       xname=xvar, yname=yvar, verbose=checkverbose(verbose))
        return merge(res, (xvar=xvar, yvar=yvar, cvar=cvar, xunit=xunit, yunit=yunit, cunit=cunit,
                           source=:data, info=dataobject.info))
    end
end

"""
    phase(m::DataMapsType, xvar, yvar [, cvar]; weight=:none, nbins=(100,100), …) -> NamedTuple

**2D phase diagram from a projected map**: bin two map variables against each other, weighted by
`:none`/`:area` or another map key, optionally colouring by the weighted mean of a third map `cvar`.
`max_threads` is the most threads to use, as in the data method.

# Returns
The same fields as the data [`phase`](@ref) method (`xedges`, `yedges`, `H`, the `cstat` grids when
a `cvar` is given, and `fraction`/`pdf` when normalized), with `xvar`, `yvar`, `cvar`, the map's
`info` and `source=:map`. `weight_unit` is
`:count` for `:none`/`:area` (`H` counts pixels) and `:unknown` for a map key, whose unit the map
does not record.
"""
function phase(m::DataMapsType, xvar::Symbol, yvar::Symbol, cvar=nothing; weight::Union{Symbol,AbstractVector}=:none,
        nbins=(100,100), xrange=nothing, yrange=nothing, xscale::Symbol=:linear, yscale::Symbol=:linear,
        xedges=nothing, yedges=nothing, normalize::Symbol=:none, cstat=:mean, quantiles=[0.16,0.5,0.84],
        xbinsize=nothing, ybinsize=nothing, max_threads::Int=Threads.nthreads())
    # map-phase axes are map variables in their own units → binsize is a plain scalar (no unit tuple)
    _mapbs(b) = b === nothing ? nothing :
        ((b isa Tuple || b isa AbstractVector) ? throw(ArgumentError("map-phase binsize must be a scalar in the map variable's unit (no (value,:unit) tuple)")) : Float64(b))
    nbx, nby = nbins isa Tuple ? (nbins[1], nbins[2]) : (nbins, nbins)
    mapvec(k) = (haskey(m.maps,k) || throw(ArgumentError("map has no variable :$k")); vec(Float64.(m.maps[k])))
    x = mapvec(xvar); y = mapvec(yvar)
    w = weight isa AbstractVector ?
            (length(weight) == length(x) ? Float64.(collect(weight)) :
             throw(ArgumentError("weight vector length $(length(weight)) ≠ pixel count $(length(x))"))) :
        (weight === :none || weight === :area) ? ones(length(x)) : mapvec(weight)
    cv = cvar === nothing ? nothing : mapvec(cvar)
    fin = isfinite.(x) .& isfinite.(y) .& isfinite.(w)
    cv === nothing || (fin = fin .& isfinite.(cv))
    # `:area` weights pixels equally, exactly like `:none` → H is a pixel count. Any other map key
    # carries the map's own unit, which the map does not record → :unknown rather than a wrong guess.
    wu = (weight === :none || weight === :area) ? :count : :unknown
    res = @with_threads max_threads _phase2d(x[fin], y[fin], w[fin], cv === nothing ? nothing : cv[fin],
        nbx, nby, xrange, yrange, xscale, yscale;
        xedges=xedges, yedges=yedges, normalize=normalize, cstat=cstat, quantiles=quantiles,
        xbinsize=_mapbs(xbinsize), ybinsize=_mapbs(ybinsize),
        weight=_wprov(weight), weight_unit=wu,
        xname=xvar, yname=yvar, verbose=checkverbose(true))
    return merge(res, (xvar=xvar, yvar=yvar, cvar=cvar, source=:map, info=m.info))
end

# the weighted mean of the field `cv` in each bin, from the summed weights `H`; NaN where these are not positive
function _bin_means(cv, w, bins, H)
    sums = _bin_sums(i -> cv[i] * w[i], bins, size(H))
    return map((sum, weight) -> weight > 0 ? sum / weight : NaN, sums, H)
end

# per-bin statistics of a colour field `cv` over precomputed FLAT member-index lists, dimension-
# agnostic (shared by phase 2-D and profile3d). `Hflat` is the summed weight per bin (linear order,
# matching `members`). Used when cstat ≠ :mean. min/max/custom follow the 1-D contract (computed for
# any non-empty bin; weight-dependent stats are NaN where the summed weight is non-positive).
function _cv_stats(members, cv, w, Hflat, cstat, qs)
    isfunc = !(cstat isa Symbol)
    isfunc || cstat in (:std, :median, :min, :max, :full, :quantiles) ||
        throw(ArgumentError("cstat must be :mean, :std, :median, :min, :max, :full, :quantiles or a Function (got :$cstat)"))
    n = length(members); nq = length(qs)
    std = fill(NaN, n); mn = fill(NaN, n); mx = fill(NaN, n); med = fill(NaN, n); qa = fill(NaN, n, nq)
    _each_bin(members) do k, rows
        cvb = cv[rows]; wb = w[rows]; sw = Hflat[k]
        mn[k] = minimum(cvb); mx[k] = maximum(cvb)   # min/max weight-independent → any non-empty bin
        sw > 0 || return
        mu = sum(wb .* cvb) / sw
        std[k] = sqrt(max(sum(wb .* (cvb .- mu) .^ 2) / sw, 0.0))
        med[k], qa[k, :] = _pair_quantiles!(collect(zip(cvb, wb)), qs)
    end
    cust = isfunc ? _custom_stats(cstat, members, cv, w, Hflat) : nothing
    return (std=std, min=mn, max=mx, median=med, quantiles=qa, custom=cust, isfunc=isfunc)
end

# select the requested-cstat fields from `_cv_stats` output and reshape to the bin grid `shp`.
function _cv_pack(f, cstat, qs, shp)
    rs(a)  = reshape(a, shp)
    rsq(a) = reshape(a, (shp..., length(qs)))
    quant = (quantiles=rsq(f.quantiles), qlevels=qs)          # per-bin weighted quantiles
    f.isfunc             && return merge((custom=rs(f.custom),), quant)
    cstat === :std       && return merge((std=rs(f.std),), quant)
    cstat === :min       && return merge((min=rs(f.min),), quant)
    cstat === :max       && return merge((max=rs(f.max),), quant)
    cstat === :median    && return merge((median=rs(f.median),), quant)
    cstat === :quantiles && return quant
    return merge((std=rs(f.std), min=rs(f.min), max=rs(f.max), median=rs(f.median)), quant)  # :full
end

function _phase2d(x, y, w, cv, nbx, nby, xrange, yrange, xscale, yscale;
        xedges=nothing, yedges=nothing, normalize::Symbol=:none, cstat=:mean, quantiles=[0.16,0.5,0.84],
        xbinsize=nothing, ybinsize=nothing, weight=nothing, weight_unit=:standard,
        xname=nothing, yname=nothing, verbose::Bool=true)
    normalize in (:none, :sum, :pdf) ||
        throw(ArgumentError("normalize must be :none, :sum or :pdf (got :$normalize)"))
    xe = xedges === nothing ? _bin_edges(x, xrange, xscale, nbx; binsize=xbinsize, name=xname, verbose=verbose) :
                              collect(float.(xedges))
    ye = yedges === nothing ? _bin_edges(y, yrange, yscale, nby; binsize=ybinsize, name=yname, verbose=verbose) :
                              collect(float.(yedges))
    nbx = length(xe) - 1; nby = length(ye) - 1
    bins = _row_bins((x, xe), (y, ye))
    H = _bin_sums(i -> w[i], bins, (nbx, nby))
    # What IS `H`? Without this the caller cannot label a colour bar: with weight=:mass it is a
    # mass in `weight_unit` (:standard = code units), with weight=:none it is a cell count.
    extra = (weight = weight,
             weight_unit = weight === :none  ? :count :      # equal weights -> H counts cells
                           weight === :vector ? :unknown :   # caller-supplied vector, unit is theirs
                           weight_unit)
    if normalize !== :none
        tot = sum(H); frac = tot > 0 ? H ./ tot : fill(NaN, size(H))
        extra = merge(extra, (fraction=frac,))
        normalize === :pdf && (extra = merge(extra, (pdf = frac ./ (diff(xe) * diff(ye)'),)))
    end
    cv === nothing && return merge((xedges=xe, yedges=ye, H=H), extra)
    Cmean = _bin_means(cv, w, bins, H)
    cstat === :mean && return merge((xedges=xe, yedges=ye, H=H, mean=Cmean), extra)
    members = _bin_members(bins, _bin_counts(bins, length(H)))
    qs = collect(float.(quantiles))
    cs = _cv_pack(_cv_stats(members, cv, w, vec(H), cstat, qs), cstat, qs, (nbx, nby))
    return merge((xedges=xe, yedges=ye, H=H, mean=Cmean), cs, extra)
end

"""
    velocitydispersion(dataobject; rvar=:r_cylinder, components=(:vr_cylinder,:vϕ_cylinder,:vz),
                       weight=:mass, vunit=:km_s, nbins=50, xrange=nothing, scale=:linear, binsize=nothing,
                       center=[:bc], range_unit=:standard, xunit=:kpc, mask=[false],
                       thermal=false, mu=:auto, Tvar=:T_rt) -> NamedTuple

**Radial velocity-dispersion profile.** Bins by `rvar` and returns the per-bin weighted standard
deviation of each velocity `component`, the *rest-frame* dispersion (about the per-bin mean, so net
rotation/streaming does NOT inflate it), plus the total σ = √(σ₁²+σ₂²+σ₃²) and each component's mean.
The default cylindrical triplet gives `σ_R`, `σ_ϕ` and `σ_z` (use `(:vr_sphere,:vθ_sphere,:vϕ_sphere)` for
the spherical decomposition). Each σ is exactly the `std` of [`profile`](@ref) on that component. This is a
convenience wrapper; see the profiles tutorial for the manual recipe.

Returns `x` (bin centres), `edges`, `count`, `sigma` (total), `sigma_components` (`nbins × n`) and
`mean_components` (`nbins × n`) with the `components` order, and `neff` (Kish, small ⇒ noisy σ).

**Orbital anisotropy.** Pass the spherical triad (exactly
`(:vr_sphere, :vθ_sphere, :vϕ_sphere)`, with Greek letters, though the ASCII spellings
`:vtheta_sphere` / `:vphi_sphere` are accepted), and the result also carries `sigma_r`,
`sigma_t = √(σ_θ² + σ_φ²)` and the anisotropy parameter `beta`:

```julia
vd = velocitydispersion(part; components=(:vr_sphere, :vθ_sphere, :vϕ_sphere),
                        rvar=:r_sphere, center=cen)
vd.beta            # 1 − σ_t²/(2σ_r²):  0 isotropic, →1 radial, <0 tangential
```

`sigma` alone is direction-averaged and hides this. The fields appear **only** for the spherical
triad: β is defined against the spherical radius, and computing it from the cylindrical `R`
would give a different quantity that still looks like a plausible β.

!!! warning "β is blind to sign"
    It is built from variances, so it says *how anisotropic*, never *which way*. Inner-halo
    radial bias is feedback-driven outflow just as readily as it is infall. Read `beta`
    together with the mean radial velocity in `mean_components`: that is what carries the sign.

!!! warning "β depends on the aperture, and can change sign with it"
    The dispersion is taken about the mean of whatever region you bin over, so the **smoothing
    scale is part of the measurement**. Measured on the same halo, same snapshot:

    | aperture | σ_r | σ_t | β (r < 0.5 R200c) | β (1–2 R200c) |
    |---|---|---|---|---|
    | radial shells (this function) | 193.8 | 257.9 | **−0.190** | **−0.620** |
    | 13.7 ckpc/h cells, about each cell's own mean | ~39 | | **+0.438** | **+0.100** |

    Opposite signs, both correct. A shell contains the full spread of large-scale motion
    (orbiting substructure, rotation), which is tangentially biased; a small cell sees only
    local turbulence, which is radially biased because it is compressive. Use
    [`localdispersion`](@ref) for the small-scale variant.

    The actionable form is stronger than "match the aperture before comparing": **β has no
    meaning at all unless the aperture is stated.** A paper reporting "β = 0.3 at R200c" is
    incomplete until it says over what volume the dispersion was taken. State yours.

!!! note "Dispersions need no rest frame; the means do"
    Subtracting a constant boost leaves a standard deviation unchanged, so `sigma`,
    `sigma_components` and `beta` are the same in any frame: no `vcenter` is needed or
    accepted here. `mean_components` is *not*: for an object with bulk motion those means are
    box-frame. Get the frame from `bulk_velocity` and subtract it, or compute the means through
    [`getvar`](@ref) with `vcenter=`.

**Thermal & total dispersion (`thermal=true`).** The kinematic σ above is *turbulent* (bulk) motion
only. Set `thermal=true` to also fold in the gas thermal motion and report the quantity an observer
measures as a line width. It adds, per bin:

* `sigma_turb_1d = √(Σσ_i²/n)`: the **1-D** turbulent dispersion (the `sigma` field is the 3-D √(Σσ_i²));
* `sigma_thermal = √(k_B⟨T⟩/(μ m_H))`: the 1-D thermal speed at mean molecular weight `mu`, from the
  mass-weighted ⟨T⟩. `mu=:auto` (default) follows `getvar(:mu)`: the per-cell value from the
  ionization state on an RT run, mass-weighted per bin, and the constant Mera's temperature scaling
  assumes on a run without RT. Give a number when the thermal speed should be that of an *observed
  tracer* rather than of the mean gas (`2.33` molecular, `1.0` atomic H, `0.6` ionized);
* `sigma_total = √(sigma_turb_1d² + sigma_thermal²)`: the total (turbulent ⊕ thermal) 1-D dispersion;
* `mach = sigma_turb_1d / ⟨c_s⟩`: the turbulent Mach number (⟨c_s⟩ the mass-weighted sound speed);
* `cs`, `T`, `mu`: the per-bin mass-weighted sound speed / temperature and the `mu` used.

`Tvar` selects the temperature field. The default `:T_rt` is the temperature computed with the local
μ, which is the right one in ionized gas and is equal to `:T` to machine precision on a run without
RT, so it is safe either way; pass `Tvar=:T` for the constant-μ temperature. For a **local, patch-de-streamed** turbulent ⊕
thermal dispersion (TIGRESS/SILCC-style, removing bulk flow on a chosen length scale rather than
per-radial-bin), see [`localdispersion`](@ref).

!!! note "What kind of dispersion this is (3-D, per-annulus)"
    This is the **3-D, per-bin** dispersion: all cells in a radial bin, variance of the velocity
    *component* about the **single per-bin mean**. The bin-mean rotation/streaming is removed, but a
    velocity **gradient across the bin** (e.g. the rotation curve varying over the annulus width, a
    warp, or vertical structure binned only in radius) is *not*: by the law of total variance
    `σ²_bin = ⟨σ²_local⟩ + Var[⟨v⟩_local]`, this σ also carries the intra-bin shear term, so it is an
    **upper bound** on the local random dispersion. Shrink the bins, or bin in 2-D/3-D
    ([`profile3d`](@ref)/[`phase`](@ref) in R and z or azimuth), to localise it.

    For a **local, per-pixel** dispersion of the *line-of-sight* velocity instead, use the projected
    map `projection(obj, :σlos)` and profile it (`profile(proj, :σlos; xvar=:r, weight=:sd)`). There σ = √(⟨v²⟩−⟨v⟩²) is taken about
    **each pixel's own mean** (the local bulk/rotation velocity is removed per pixel), so it is locally
    rest-frame; it still includes sub-pixel / along-the-line-of-sight ordered motion (beam smearing).
    Note these two are also physically different quantities: a 3-D velocity *component* vs a projected
    line-of-sight dispersion.

`range_unit` and `center_unit` are two names for the unit of `center` (`:standard` means
fractions of the box); when both are given, `center_unit` is used.
"""
function velocitydispersion(dataobject; rvar::Symbol=:r_cylinder,
        components=(:vr_cylinder, :vϕ_cylinder, :vz), weight::Union{Symbol,AbstractVector}=:mass,
        vunit::Symbol=:km_s, nbins::Int=50, xrange=nothing, scale::Symbol=:linear, binsize=nothing,
        center=[:bc], range_unit::Symbol=:standard, center_unit=nothing, xunit::Symbol=:kpc, mask=[false],
        thermal::Bool=false, mu::Union{Real,Symbol}=:auto, Tvar::Symbol=:T_rt)
    comps = Symbol.(collect(components))
    length(comps) >= 1 || throw(ArgumentError("need at least one velocity component"))
    vunit, xunit = _unit_name(:velocity, vunit), _unit_name(rvar, xunit)
    p = profile(dataobject, rvar, comps; weight=weight, unit=vunit, nbins=nbins, xrange=xrange,
                scale=scale, binsize=binsize, center=center, range_unit=range_unit,
                center_unit=center_unit, xunit=xunit, mask=mask)
    σmat = reduce(hcat, [p.fields[c].std  for c in comps])      # nbins × ncomp (rest-frame dispersions)
    μmat = reduce(hcat, [p.fields[c].mean for c in comps])
    σtot = sqrt.(sum(σmat .^ 2, dims=2)[:])                     # 3-D kinematic dispersion √(Σσ_i²)
    base = (x=p.x, edges=p.edges, count=p.count, neff=p.fields[comps[1]].neff,
            sigma=σtot, sigma_components=σmat, mean_components=μmat, components=comps,
            weight=_wprov(weight), rvar=rvar, vunit=vunit, xunit=xunit, source=:data)
    base = merge(base, _anisotropy(comps, σmat))
    thermal || return base
    # ---- thermal + total dispersion (σ_total = √(σ_turb,1D² + σ_th²)) and the Mach number ----
    # σ_turb here is the 1-D turbulent dispersion √(Σσ_i²/n); combined with the 1-D thermal speed
    # √(k_B⟨T⟩/(μ m_H)) it gives the per-bin line-of-sight line width an observer would measure.
    ncomp  = length(comps)
    σt1d   = sqrt.(sum(σmat .^ 2, dims=2)[:] ./ ncomp)
    pT  = profile(dataobject, rvar, Tvar; weight=weight, unit=:K, edges=p.edges,
                  center=center, range_unit=range_unit, center_unit=center_unit, xunit=xunit, mask=mask)
    # `:mu` is RT-aware where the run tracks ionization and the assumed constant where it does not,
    # so binning it costs nothing on a non-RT run and is the difference between right and wrong on
    # an RT one, where μ runs from about 1.3 (neutral) to 0.5 (ionized).
    muv = _mu_is_auto(mu) ?
          profile(dataobject, rvar, :mu; weight=weight, edges=p.edges, center=center,
                  range_unit=range_unit, center_unit=center_unit, xunit=xunit, mask=mask).mean :
          mu
    σth = _thermal_sigma(dataobject.info, pT.mean, muv, vunit)
    σtotal = sqrt.(σt1d .^ 2 .+ σth .^ 2)
    pcs = profile(dataobject, rvar, :cs; weight=weight, unit=vunit, edges=p.edges,
                  center=center, range_unit=range_unit, center_unit=center_unit, xunit=xunit, mask=mask)
    mach = σt1d ./ pcs.mean
    return merge(base, (sigma_turb_1d=σt1d, sigma_thermal=σth, sigma_total=σtotal,
                        mach=mach, cs=pcs.mean, T=pT.mean, mu=muv, Tvar=Tvar))
end

# Orbital anisotropy β = 1 − σ_t²/(2σ_r²), from the per-component dispersions already computed.
#
# No second-moment tensor is needed: σ_r² = r̂ᵀCr̂ IS the variance of v_r, and
# tr(C) − σ_r² = σ_θ² + σ_φ². So the spherical triad gives β directly.
#
# Only the SPHERICAL triad qualifies. β is defined against the spherical radius; substituting
# the cylindrical R gives a different quantity that would still look like a plausible β, so the
# fields are simply absent for other component sets rather than being computed wrongly.
function _anisotropy(comps, σmat)
    ir = findfirst(==(:vr_sphere), comps)
    iθ = findfirst(==(:vθ_sphere), comps)
    iφ = findfirst(==(:vϕ_sphere), comps)
    (ir === nothing || iθ === nothing || iφ === nothing) && return NamedTuple()
    σr = σmat[:, ir]
    σt = sqrt.(σmat[:, iθ] .^ 2 .+ σmat[:, iφ] .^ 2)
    # purely tangential orbits drive σ_r → 0 and β → −∞; return that rather than a NaN or a
    # clamped number, so an unphysically empty radial channel is visible instead of plausible
    β  = [ r > 0 ? 1 - (t^2) / (2r^2) : (t > 0 ? -Inf : NaN) for (r, t) in zip(σr, σt) ]
    return (sigma_r = σr, sigma_t = σt, beta = β)
end

# 1-D thermal velocity dispersion √(k_B T / (μ m_H)) of a tracer of mean molecular weight `mu`
# (in units of the H-atom mass), for a temperature (vector) in K, returned in velocity unit `vunit`.
# Returns NaN where T is non-finite/negative (e.g. empty bins).
# `mu` is either a scalar (one tracer everywhere) or one value per bin, which is what
# `mu=:auto` produces: the mass-weighted mean molecular weight of the gas in that bin.
function _thermal_sigma(info, T_K, mu, vunit::Symbol)
    kB = info.constants.kB; mH = info.constants.mH          # erg/K, g
    cms_to_vunit = vunit === :standard ? 1.0 :
                   getunit(info, :velocity, vunit) / getunit(info, :cm_s)   # physical cm/s → vunit
    muv = mu isa Real ? fill(Float64(mu), length(T_K)) : collect(Float64, mu)
    return [ (isfinite(T_K[i]) && T_K[i] > 0 && isfinite(muv[i]) && muv[i] > 0) ?
             sqrt(kB * T_K[i] / (muv[i] * mH)) * cms_to_vunit : NaN for i in eachindex(T_K) ]
end

# The mean molecular weight for the thermal term. `:auto` follows `getvar(:mu)`: on an RT run that
# is the per-cell value from the ionization state, on a run without RT the constant Mera's
# temperature scaling assumes. A number overrides it, which is what you want when the thermal speed
# should be that of an observed tracer (2.33 molecular, 1.0 atomic H, 0.6 ionized) rather than of
# the mean gas.
_mu_is_auto(mu) = mu === :auto

# Numbers 1, 2, 3, … for the different values in `ids`, in the order they appear, and how many there are
function _numbered(ids)
    number = Dict{Int,Int}()
    return [get!(number, id, length(number) + 1) for id in ids], length(number)
end

# The sum of q·w over the cells of each patch
function _patch_sums(q, w, patch, npatches::Int)
    sums = zeros(npatches)
    @inbounds for i in eachindex(q, w, patch)
        sums[patch[i]] += q[i] * w[i]
    end
    return sums
end

"""
    localdispersion(dataobject; patchsize=[500,:pc], components=(:vr_cylinder,:vϕ_cylinder,:vz),
                    weight=:mass, vunit=:km_s, thermal=true, mu=:auto, Tvar=:T_rt,
                    center=[:bc], range_unit=:standard, mask=[false], min_cells_per_patch=20,
                    quantiles=[0.16,0.5,0.84]) -> NamedTuple

**Local (patch-de-streamed) velocity dispersion, turbulent ⊕ thermal.** The TIGRESS/SILCC-style
turbulence measure: the field of view is tiled into square `patchsize` patches in the (x, y) plane,
the **per-patch mass-weighted mean velocity is subtracted** from every cell (so bulk rotation, shear
and spiral streaming on scales larger than `patchsize` are removed), and the residual dispersion is
the genuine small-scale turbulence below `patchsize`.

This differs from [`velocitydispersion`](@ref), which removes the mean per *radial bin*: here the
de-streaming is on a *spatial grid*, so it does not absorb non-circular streaming into "turbulence".
Restrict the input first (e.g. [`shellregion`](@ref) to a solar annulus, and/or a midplane `mask`):
this returns **aggregate scalars over the whole supplied region**, not a radial profile.

Per the supplied region it returns the mass-weighted aggregate:
* `sigma_r`,`sigma_phi`,`sigma_z` (the `components` order), `sigma_turb_3d = √(Σσ_i²)`,
  `sigma_turb_1d = √(Σσ_i²/n)`;
* with `thermal=true`: `sigma_thermal = √(k_B⟨T⟩/(μ m_H))`, `sigma_total = √(sigma_turb_1d²+sigma_thermal²)`;
* `mach = sigma_turb_1d/⟨c_s⟩`, `anisotropy = sigma_z/σ_in-plane` (for a 3-component triplet, z last);
* `n_cell`, `n_eff` (Kish), `n_patch`, and the patch-to-patch weighted percentiles of `sigma_total`, `mach` and
  `anisotropy` at `quantiles` (`sigma_total_q`, `mach_q`, `anisotropy_q`): the physical region-to-region
  scatter, suitable as error bars. Only patches with ≥ `min_cells_per_patch` cells enter the percentiles.

`mu` is the tracer mean molecular weight in H-atom masses (`2.33` molecular, `1.0` atomic, `0.6` ionized).

`range_unit` and `center_unit` are two names for the unit of `center` (`:standard` means
fractions of the box); when both are given, `center_unit` is used.
"""
function localdispersion(dataobject; patchsize=[500.0, :pc],
        components=(:vr_cylinder, :vϕ_cylinder, :vz), weight::Union{Symbol,AbstractVector}=:mass,
        vunit::Symbol=:km_s, thermal::Bool=true, mu::Union{Real,Symbol}=:auto, Tvar::Symbol=:T_rt,
        center=[:bc], range_unit::Symbol=:standard, center_unit=nothing, mask=[false],
        min_cells_per_patch::Int=20, quantiles=[0.16, 0.5, 0.84])
    cu    = center_unit === nothing ? range_unit : center_unit
    comps = Symbol.(collect(components))
    info  = dataobject.info
    vunit = _unit_name(:velocity, vunit)
    # patch size as a scalar in code length units (accept [value,:unit] or a plain code-unit scalar)
    plen = (patchsize isa Tuple || patchsize isa AbstractVector) && length(patchsize) == 2 ?
           Float64(patchsize[1]) / getunit(info, :length, Symbol(patchsize[2])) :
           Float64(patchsize)
    plen > 0 || throw(ArgumentError("patchsize must be > 0"))

    vs = [Float64.(getvar(dataobject, c, vunit, center=center, center_unit=cu)) for c in comps]
    xc = Float64.(getvar(dataobject, :x, center=center, center_unit=cu))   # code length, centred
    yc = Float64.(getvar(dataobject, :y, center=center, center_unit=cu))
    Tc = Float64.(getvar(dataobject, Tvar, :K))
    cs = Float64.(getvar(dataobject, :cs, vunit))
    # per-cell μ only when it is actually needed, so a fixed μ costs no extra pass
    muc = _mu_is_auto(mu) ? Float64.(getvar(dataobject, :mu)) : Float64[]
    weights = _weights(dataobject, weight, length(xc))
    skip = check_mask(dataobject, mask, false)
    sel  = skip ? trues(length(xc)) : collect(Bool.(mask))
    keep = sel .& (weights .> 0) .& isfinite.(cs) .& (cs .> 0)
    for v in vs; keep .&= isfinite.(v); end
    n_cell = count(keep)
    n_cell == 0 && throw(ArgumentError("localdispersion: no cells pass the selection"))
    vs = [v[keep] for v in vs]; xc = xc[keep]; yc = yc[keep]
    Tc = Tc[keep]; cs = cs[keep]; w = weights[keep]
    isempty(muc) || (muc = muc[keep])
    W = sum(w); n_eff = W^2 / sum(w .^ 2)

    # patches on the (x,y) grid; 100003 is a prime stride to avoid id collisions between rows
    patch, npatches = _numbered(floor.(Int, xc ./ plen) .* 100003 .+ floor.(Int, yc ./ plen))
    in_patches(q) = _patch_sums(q, w, patch, npatches)
    accW = in_patches(ones(length(w)))
    res  = [v .- (in_patches(v) ./ accW)[patch] for v in vs]       # de-streamed residual per component
    σ2  = [sum(w .* r .^ 2) / W for r in res]                      # mass-weighted residual variances
    σcomp = sqrt.(max.(σ2, 0.0))
    ncomp = length(comps)
    σ3d = sqrt(sum(σ2)); σ1d = sqrt(sum(σ2) / ncomp)
    σip = ncomp >= 2 ? sqrt(max(sum(σ2[1:end-1]) / (ncomp - 1), 0.0)) : NaN
    aniso = (ncomp >= 2 && σip > 0) ? σcomp[end] / σip : NaN
    Tw  = sum(w .* Tc) / W; csw = sum(w .* cs) / W
    muw = _mu_is_auto(mu) ? sum(w .* muc) / W : Float64(mu)   # mass-weighted μ over the same cells
    σth = thermal ? _thermal_sigma(info, [Tw], muw, vunit)[1] : 0.0
    σtot = sqrt(σ1d^2 + σth^2)
    mach = csw > 0 ? σ1d / csw : NaN

    # per-patch dispersions → region-to-region percentile spread (error bars)
    cells  = zeros(Int, npatches); foreach(p -> cells[p] += 1, patch)
    acc_v2 = [in_patches(r .^ 2) for r in res]
    accT, acccs = in_patches(Tc), in_patches(cs)
    accmu  = isempty(muc) ? muc : in_patches(muc)
    pσ = Float64[]; pM = Float64[]; pA = Float64[]; pw = Float64[]
    for k in 1:npatches
        cells[k] >= min_cells_per_patch || continue
        Wk = accW[k]
        s1d = sqrt(max(sum(a[k] for a in acc_v2)/Wk/ncomp, 0.0))
        szk = sqrt(max(acc_v2[end][k]/Wk, 0.0))
        sipk = ncomp >= 2 ? sqrt(max(sum(a[k] for a in acc_v2[1:end-1])/Wk/(ncomp-1), 0.0)) : NaN
        Tk = accT[k]/Wk; csk = acccs[k]/Wk
        muk = isempty(muc) ? muw : accmu[k]/Wk
        sthk = thermal ? _thermal_sigma(info, [Tk], muk, vunit)[1] : 0.0
        push!(pσ, sqrt(s1d^2 + sthk^2))
        push!(pM, csk > 0 ? s1d/csk : NaN)
        push!(pA, (sipk isa Float64 && sipk > 0) ? szk/sipk : NaN)
        push!(pw, Wk)
    end
    qs = collect(float.(quantiles))
    wq(v) = [ _wquantile(v, pw, q) for q in qs ]
    return (sigma_components=σcomp, components=comps,
            sigma_turb_3d=σ3d, sigma_turb_1d=σ1d, sigma_thermal=σth, sigma_total=σtot,
            mach=mach, anisotropy=aniso, cs=csw, T=Tw, mu=muw, Tvar=Tvar,
            n_cell=n_cell, n_eff=n_eff, n_patch=length(pσ),
            sigma_total_q=wq(pσ), mach_q=wq(pM), anisotropy_q=wq(pA), qlevels=qs,
            patchsize=plen, weight=_wprov(weight), vunit=vunit, source=:data)
end

"""
    profiletimeseries(loadfn, outputs, xvar [, yvar]; field=nothing, time_unit=:Myr, kwargs...)
        -> NamedTuple

**Stack a profile across snapshots** into a (`nbins` × `n_snapshots`) matrix, a radius-vs-time map
(e.g. the evolution of a rotation/density/temperature profile). `loadfn(output)` returns a loaded
data object for that snapshot, e.g. `out -> gethydro(getinfo(out, path), verbose=false)`. For each
output, `profile(loadfn(output), xvar, yvar; kwargs...)` is computed and the field `field` (default
`:mean` with a `yvar`, else `:sum`) is stacked as a column; the snapshot time comes from
[`gettime`](@ref) in `time_unit`.

For a **vector `yvar`** (`[:rho, :T]`) the per-field statistics live under `pr.fields[field]`, so
pass `field=(:fieldname, :stat)` (e.g. `field=(:rho, :mean)`) to pick which field/statistic to stack;
the default is the first field's `:mean`.

Pass a **fixed radius axis** (`xrange`+`nbins` or explicit `edges`) so the columns align, otherwise
the per-snapshot bin counts differ and an error is raised. Extra `kwargs` are forwarded to `profile`.

Returns `x` (bin centres), `edges`, `t` (times in `time_unit`), `outputs`, `M` (`nbins` × `n_snap`
matrix of `field`) and `field`.
"""
function profiletimeseries(loadfn, outputs, xvar::Symbol, yvar=nothing;
        field=nothing, time_unit::Symbol=:Myr, kwargs...)
    isvec = yvar isa AbstractVector || yvar isa Tuple
    if isvec                                                          # stats are nested under pr.fields[fname]
        sel = field === nothing ? (Symbol(first(yvar)), :mean) :
              field isa Pair    ? (Symbol(field.first), Symbol(field.second)) :
              (field isa Tuple || field isa AbstractVector) && length(field) == 2 ?
                                  (Symbol(field[1]), Symbol(field[2])) :
              throw(ArgumentError("for a vector yvar, pass field=(:fieldname, :stat), e.g. field=(:rho, :mean)"))
        getcol = pr -> Float64.(getproperty(getproperty(pr, :fields)[sel[1]], sel[2]))
        fldname = sel
    else
        fld = field === nothing ? (yvar === nothing ? :sum : :mean) : field
        getcol = pr -> Float64.(getproperty(pr, fld))
        fldname = fld
    end
    cols = Vector{Vector{Float64}}(); times = Float64[]
    x = nothing; edges = nothing
    for out in outputs
        obj = loadfn(out)
        pr  = profile(obj, xvar, yvar; kwargs...)
        push!(cols, getcol(pr))
        if x === nothing; x = pr.x; edges = pr.edges; end
        push!(times, Float64(gettime(obj, unit=time_unit)))
    end
    n = length(x)
    all(length(c) == n for c in cols) || throw(ArgumentError(
        "profiles have differing bin counts across snapshots. Fix the radius axis: pass xrange and nbins, or edges"))
    return (x=x, edges=edges, t=times, outputs=collect(outputs),
            M=reduce(hcat, cols), field=fldname, xvar=xvar, yvar=yvar)
end

# core 3D binning: summed weight in bins of (x,y,z), optional weighted mean of cv, + normalization.
function _phase3d(x, y, z, w, cv, nbx, nby, nbz, xrange, yrange, zrange, xscale, yscale, zscale;
        weight=nothing, weight_unit::Symbol=:standard,
        xbinsize=nothing, ybinsize=nothing, zbinsize=nothing,
        xedges=nothing, yedges=nothing, zedges=nothing, normalize::Symbol=:none,
        cstat=:mean, quantiles=[0.16,0.5,0.84], xname=nothing, yname=nothing, zname=nothing,
        verbose::Bool=true)
    normalize in (:none, :sum, :pdf) ||
        throw(ArgumentError("normalize must be :none, :sum or :pdf (got :$normalize)"))
    xe = xedges === nothing ? _bin_edges(x, xrange, xscale, nbx; binsize=xbinsize, name=xname, verbose=verbose) :
                              collect(float.(xedges))
    ye = yedges === nothing ? _bin_edges(y, yrange, yscale, nby; binsize=ybinsize, name=yname, verbose=verbose) :
                              collect(float.(yedges))
    ze = zedges === nothing ? _bin_edges(z, zrange, zscale, nbz; binsize=zbinsize, name=zname, verbose=verbose) :
                              collect(float.(zedges))
    nbx = length(xe) - 1; nby = length(ye) - 1; nbz = length(ze) - 1
    bins = _row_bins((x, xe), (y, ye), (z, ze))
    H = _bin_sums(i -> w[i], bins, (nbx, nby, nbz))
    # What IS `H`? Without this the caller cannot label a colour bar: with weight=:mass it is a
    # mass in `weight_unit` (:standard = code units), with weight=:none it is a cell count.
    extra = (weight = weight,
             weight_unit = weight === :none  ? :count :      # equal weights -> H counts cells
                           weight === :vector ? :unknown :   # caller-supplied vector, unit is theirs
                           weight_unit)
    if normalize !== :none
        tot = sum(H); frac = tot > 0 ? H ./ tot : fill(NaN, size(H))
        extra = merge(extra, (fraction=frac,))
        if normalize === :pdf
            V = reshape(diff(xe), :, 1, 1) .* reshape(diff(ye), 1, :, 1) .* reshape(diff(ze), 1, 1, :)
            extra = merge(extra, (pdf = frac ./ V,))
        end
    end
    cv === nothing && return merge((xedges=xe, yedges=ye, zedges=ze, H=H), extra)
    Cmean = _bin_means(cv, w, bins, H)
    cstat === :mean && return merge((xedges=xe, yedges=ye, zedges=ze, H=H, mean=Cmean), extra)
    members = _bin_members(bins, _bin_counts(bins, length(H)))   # memory-heavy in 3-D → only when asked
    qs = collect(float.(quantiles))
    cs = _cv_pack(_cv_stats(members, cv, w, vec(H), cstat, qs), cstat, qs, (nbx, nby, nbz))
    return merge((xedges=xe, yedges=ye, zedges=ze, H=H, mean=Cmean), cs, extra)
end

"""
    profile3d(dataobject, xvar, yvar, zvar [, cvar]; weight=:mass, nbins=(50,50,50),
              xrange=nothing, yrange=nothing, zrange=nothing, xscale=:linear, yscale=:linear,
              zscale=:linear, xunit=:standard, yunit=:standard, zunit=:standard, cunit=:standard,
              center=[:bc], range_unit=:standard, normalize=:none, mask=[false]) -> NamedTuple

**3D profile**: the summed `weight` in bins of three fields (`xvar`, `yvar`, `zvar`), the 3-D
generalization of [`phase`](@ref). `H[i,j,k]` is the total weight in the (i,j,k) cell, and
`sum(H)` is the total weight (e.g. a ρ–T–Z mass cube). With a fourth field `cvar`, also returns
the per-bin weighted **mean** of `cvar`. `normalize=:sum` adds `fraction = H/ΣH`; `:pdf` also adds
`pdf` (÷ the 3-D cell volume, so the integral is 1). Each axis takes its own `range`/`scale`/`unit`,
and `nbins` is an integer or a 3-tuple. As in [`phase`](@ref), a `:log` axis is **base 10** and its
`binsize` is a **dex** step. Marginalizing one axis (`sum(H; dims=3)`) recovers the
corresponding [`phase`](@ref).

Returns `xedges`, `yedges`, `zedges`, `H` (and `mean` with `cvar`; `fraction`/`pdf` if normalized),
plus `weight`/`weight_unit`. As in [`phase`](@ref), `H` is the summed weight in `weight_unit`,
which defaults to `:standard` = **code units**. Pass e.g. `weight_unit=:Msol` to sum in solar
masses instead of relabelling afterwards.

`xbinsize`, `ybinsize`, `zbinsize` set a bin width instead of a number of bins, in the axis unit
or as `[value, unit]`; on a `:log` axis a plain number of dex. With `cvar`, `cstat` (`:mean` by
default; `:std`, `:median`, `:min`, `:max`, `:quantiles`, `:full` or a function `f(values,
weights)`) adds per-bin statistics, and `quantiles` sets the levels returned with them.
`range_unit` and `center_unit` are two names for the unit of `center` (`:standard` means
fractions of the box); when both are given, `center_unit` is used.

The work is shared by all threads of Julia, and [`show_threading_info`](@ref) says how to get more of them. The result is
the same with any number of threads, bit for bit.
"""
function profile3d(dataobject, xvar::Symbol, yvar::Symbol, zvar::Symbol, cvar=nothing;
        weight::Union{Symbol,AbstractVector}=:mass, nbins=(50,50,50),
        xrange=nothing, yrange=nothing, zrange=nothing,
        xscale::Symbol=:linear, yscale::Symbol=:linear, zscale::Symbol=:linear,
        xunit::Symbol=:standard, yunit::Symbol=:standard, zunit::Symbol=:standard, cunit::Symbol=:standard,
        center=[:bc], range_unit::Symbol=:standard, center_unit=nothing, normalize::Symbol=:none, mask=[false],
        xbinsize=nothing, ybinsize=nothing, zbinsize=nothing, cstat=:mean, quantiles=[0.16,0.5,0.84],
        weight_unit::Symbol=:standard)
    _check_binning_not_empty(dataobject, "profile3d")
    cu = center_unit === nothing ? range_unit : center_unit  # `center_unit` is the clearer alias of `range_unit`
    weight_unit = _weight_unit(weight, weight_unit)
    xbsz = _resolve_binsize(xbinsize, dataobject.info, xvar, xunit, xscale)
    ybsz = _resolve_binsize(ybinsize, dataobject.info, yvar, yunit, yscale)
    zbsz = _resolve_binsize(zbinsize, dataobject.info, zvar, zunit, zscale)
    nb = nbins isa Tuple ? (nbins[1], nbins[2], nbins[3]) : (nbins, nbins, nbins)
    rows = _chosen_rows(dataobject, mask)
    quantity(name, u) = _binned_values(getvar(dataobject, name, u, center=center, center_unit=cu), rows)
    x, y, z = quantity(xvar, xunit), quantity(yvar, yunit), quantity(zvar, zunit)
    w = _binned_values(_weights(dataobject, weight, length(dataobject.data), weight_unit), rows)
    cv = cvar === nothing ? nothing : quantity(cvar, cunit)
    return _phase3d(x, y, z, w, cv, nb[1], nb[2], nb[3],
                    xrange, yrange, zrange, xscale, yscale, zscale; normalize=normalize,
                    xbinsize=xbsz, ybinsize=ybsz, zbinsize=zbsz, cstat=cstat, quantiles=quantiles,
                    weight=_wprov(weight), weight_unit=weight_unit,
                    xname=xvar, yname=yvar, zname=zvar, verbose=checkverbose(true))
end
