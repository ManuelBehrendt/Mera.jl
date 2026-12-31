# Numbers for a whole object or selection: total mass, centre of mass, mean velocity, statistics

"""
    msum(data, unit::Symbol=:standard; mask=[false]) -> Float64

Return the total mass of the cells, particles, clumps or sinks in `data`.

The sum of `getvar(data, :mass)`, so it counts only the part of each cell inside a region: a
selection made with a region value, `subregion(gas, sphere(10))`, stores the fraction of each
boundary cell that lies inside, and the mass uses it. Neighbouring regions therefore add up
exactly. Selections by the loaders' ranges or the older `subregion(gas, :sphere; ...)` keep whole
cells, and particles, clumps and sinks are points.

# Arguments
- `data`: any Mera object with masses, e.g. from [`gethydro`](@ref) or [`getparticles`](@ref),
  or a selection.
- `unit::Symbol = :standard`: the unit of the result, e.g. `:Msol`, or `:SI` for kg; `:standard`
  means code units. It can also be given as the keyword `unit`.

# Keywords
- `mask`: a `Bool` vector with one entry per row; only rows marked `true` are counted.

# Examples
```julia
julia> msum(gas, :Msol)                               # all the gas

julia> msum(subregion(gas, sphere(10; center=[:bc])), :Msol)   # inside 10 kpc

julia> msum(gas, :Msol; mask=getvar(gas, :T, :K) .< 1e4)       # the cold gas
```

See also [`center_of_mass`](@ref), [`subregion`](@ref), [`getvar`](@ref).
"""
function msum(dataobject::ContainMassDataSetType; unit::Symbol=:standard, mask::MaskType=[false])
    return sum(getvar(dataobject, :mass; mask)) * getunit(dataobject.info, :mass, unit)
end

msum(dataobject::ContainMassDataSetType, unit::Symbol; mask::MaskType=[false]) = msum(dataobject; unit, mask)


# --- periodic centre of mass ------------------------------------------------
#
# A plain mass-weighted mean assumes the box has an inside and an outside. On a
# periodic axis it does not: a structure sitting on the boundary has half its
# mass near 0 and half near L, and the mean lands in the middle of the box,
# maximally far from the truth and entirely plausible-looking.
#
# The fix is the circular mean (Bai & Breen 2008): map each coordinate onto a
# circle, average there, map back. The answer no longer depends on where the box
# happens to be cut.

function _com_circular(x::AbstractVector, m::AbstractVector, L::Real, total_mass::Real)
    k = 2pi / L
    xi   = sum(m .* cos.(k .* x)) / total_mass
    zeta = sum(m .* sin.(k .* x)) / total_mass
    # atan(-zeta, -xi) + pi maps back to [0, 2pi) rather than (-pi, pi]
    return L * (atan(-zeta, -xi) + pi) / (2pi)
end

# `periodic` may be a Bool for every axis, or per axis as (x=..., y=..., z=...)
# or a 3-tuple, because a RAMSES run can wrap in some directions only.
_periodic_flags(p::Bool) = (p, p, p)
_periodic_flags(p::NTuple{3,Bool}) = p
_periodic_flags(p::NamedTuple) = (get(p, :x, false), get(p, :y, false), get(p, :z, false))
_periodic_flags(p) = error("periodic: expected a Bool, a 3-tuple of Bool, or (x=, y=, z=); got $(typeof(p))")

"""
    center_of_mass(data, unit::Symbol=:standard; mask=[false], periodic=false) -> (x, y, z)
    center_of_mass([gas, stars, dm], unit::Symbol=:standard; mask=nothing) -> (x, y, z)

Return the mass-weighted mean position of the cells, particles, clumps or sinks in `data`, measured
from the box corner. `com` is a short name for it.

Given a vector of objects, e.g. gas, stars and dark matter, it returns their joint centre of mass.

# Arguments
- `data`: any Mera object with masses, or a vector of them.
- `unit::Symbol = :standard`: the unit of the result, e.g. `:kpc`, or `:SI` for metres;
  `:standard` means code length. It can also be given as the keyword `unit`.

# Keywords
- `mask`: a `Bool` vector with one entry per row; only rows marked `true` count. For a vector of
  objects, a vector with one mask per object, `[false]` for all rows of an object.
- `periodic = false`: average on a periodic box, with the circular mean (Bai & Breen 2008), so a
  structure that crosses a face of the box is not averaged to the middle of the box. `true` for
  all three axes, or per axis as `(x=true, y=true, z=false)` or a 3-tuple. `getinfo` reports
  whether a run is periodic (`info.boundaries`). Single objects only.

!!! note "As the centre of a region, name the unit"
    `:standard` means code length here, but fractions of the box in the `range_unit` of a region. With the name of a
    unit in both places the numbers fit: `sphere(5; center=center_of_mass(gas, :kpc), range_unit=:kpc)`. The functions
    that take `center` themselves need a vector: `center=collect(center_of_mass(gas, :kpc))`.

# Examples
```julia
julia> center_of_mass(gas, :kpc)

julia> center_of_mass([gas, part], :kpc)              # gas and particles together

julia> center_of_mass(clump, :kpc; periodic=true)     # an object on the box boundary

julia> ball = subregion(gas, sphere(5; center=center_of_mass(gas, :kpc), range_unit=:kpc));   # 5 kpc about it
```

See also [`bulk_velocity`](@ref), [`msum`](@ref), [`center_of`](@ref).
"""
function center_of_mass(dataobject::ContainMassDataSetType; unit::Symbol=:standard, mask::MaskType=[false],
                        periodic=false)
    data = getvar(dataobject, [:mass, :x, :y, :z]; mask)
    m = data[:mass]; total_mass = sum(m)
    total_mass > 0 || error("center_of_mass: total mass is zero (empty selection or all-zero masses)")
    factor = getunit(dataobject.info, :length, unit)
    return map((:x, :y, :z), _periodic_flags(periodic)) do axis, wraps
        x = data[axis]
        mean_x = wraps ? _com_circular(x, m, dataobject.boxlen, total_mass) : sum(x .* m) / total_mass
        mean_x * factor
    end
end

function center_of_mass(dataobjects::AbstractVector{<:ContainMassDataSetType}; unit::Symbol=:standard, mask=nothing)
    isempty(dataobjects) && error("center_of_mass: the list of objects is empty")
    masks = mask === nothing ? fill([false], length(dataobjects)) : mask
    length(masks) == length(dataobjects) || error(
        "center_of_mass: $(length(dataobjects)) objects but $(length(masks)) masks. Give one for each, [false] for all rows.")
    total_mass = 0.0
    moment = (0.0, 0.0, 0.0)                                    # the sum of mass times position
    for (dataobject, own_mask) in zip(dataobjects, masks)
        data = getvar(dataobject, [:mass, :x, :y, :z]; mask=own_mask)
        total_mass += sum(data[:mass])
        moment = moment .+ map(axis -> sum(data[axis] .* data[:mass]), (:x, :y, :z))
    end
    total_mass > 0 || error("center_of_mass: total mass is zero (empty selection or all-zero masses)")
    return moment ./ total_mass .* getunit(first(dataobjects).info, :length, unit)
end

center_of_mass(dataobject::ContainMassDataSetType, unit::Symbol; mask::MaskType=[false], periodic=false) =
    center_of_mass(dataobject; unit, mask, periodic)
center_of_mass(dataobjects::AbstractVector{<:ContainMassDataSetType}, unit::Symbol; mask=nothing) =
    center_of_mass(dataobjects; unit, mask)

"""
    com(data, unit::Symbol=:standard; kwargs...) -> (x, y, z)

A short name for [`center_of_mass`](@ref), with the same arguments and keywords (`mask`,
`periodic`).
"""
com(dataobject::Union{ContainMassDataSetType, AbstractVector{<:ContainMassDataSetType}}, args...; kwargs...) =
    center_of_mass(dataobject, args...; kwargs...)


"""
    average_mweighted(dataobject, var::Symbol; mask=[false]) -> Float64

Mass-weighted mean of `var` over the cells or particles in `dataobject`:
``\\langle q \\rangle_m = \\sum m_i q_i / \\sum m_i``.

The mass weight is the natural one for intensive quantities: it follows the dense gas, whereas
a volume weight follows the diffuse. Use [`wstat`](@ref) when you also want the median, spread or
higher moments, or to weight by something other than mass.

```julia
average_mweighted(gas, :T)              # mass-weighted mean temperature, code units
average_mweighted(gas, :T, mask=hot)    # over a subset only
```

See also [`wstat`](@ref), [`center_of_mass`](@ref), [`bulk_velocity`](@ref).
"""
function average_mweighted(dataobject::ContainMassDataSetType, var::Symbol; mask::MaskType=[false])
    m = getvar(dataobject, :mass; mask)
    return sum(getvar(dataobject, var; mask) .* m) / sum(m)
end


"""
    bulk_velocity(data, unit::Symbol=:standard; weighting=:mass, mask=[false]) -> (vx, vy, vz)

Return the mean velocity of the cells, particles or sinks in `data`, weighted by mass by default.

This is the velocity of the frame that `getvar(...; vcenter=:auto)` subtracts. `average_velocity`
is another name for it.

# Arguments
- `data`: any Mera object with masses and velocities, or a selection.
- `unit::Symbol = :standard`: the unit of the result, e.g. `:km_s`, or `:SI` for m/s; `:standard`
  means code units. It can also be given as the keyword `unit`.

# Keywords
- `weighting::Symbol = :mass`: `:mass`, `:volume` (cells only) or `:no` for a plain mean. Any
  other value raises an error.
- `mask`: a `Bool` vector with one entry per row; only rows marked `true` count.

# Examples
```julia
julia> bulk_velocity(gas, :km_s)

julia> v0 = bulk_velocity(stars, :km_s; mask=getvar(stars, :r_sphere, :kpc; center=[:bc]) .< 10);

julia> getvar(stars, :vϕ_cylinder, :km_s; center=[:bc], vcenter=v0, vunit=:km_s)
```

See also [`center_of_mass`](@ref), [`getvar`](@ref).
"""
function bulk_velocity(dataobject::ContainMassDataSetType; unit::Symbol=:standard, weighting::Symbol=:mass,
                       mask::MaskType=[false])
    weighting in (:mass, :volume, :no) || error("bulk_velocity: weighting=:$weighting is not recognised. " *
        "Use :mass (default), :volume (cells only) or :no for an unweighted mean.")
    components = (:vx, :vy, :vz)
    factor = getunit(dataobject.info, :velocity, unit)
    # one getvar for all quantities: a mask then selects the rows of the table once, not four times
    data = getvar(dataobject, weighting === :no ? [components...] : [weighting, components...]; mask)
    weighting === :no && return map(v -> mean(data[v]) * factor, components)
    w = data[weighting]; total = sum(w)
    total > 0 || error("bulk_velocity: total $weighting is zero (empty selection or all-zero masses)")
    return map(v -> sum(data[v] .* w) / total * factor, components)
end

bulk_velocity(dataobject::ContainMassDataSetType, unit::Symbol; weighting::Symbol=:mass, mask::MaskType=[false]) =
    bulk_velocity(dataobject; unit, weighting, mask)

"""
    average_velocity(data, unit::Symbol=:standard; weighting=:mass, mask=[false]) -> (vx, vy, vz)

Another name for [`bulk_velocity`](@ref), with the same arguments and keywords (`weighting`,
`mask`).
"""
average_velocity(dataobject::ContainMassDataSetType, args...; kwargs...) = bulk_velocity(dataobject, args...; kwargs...)


"""
    wstat(values::Vector{<:Real}, weight::Vector{<:Real}=[1.0]; mask=[false]) -> WStatType

Return summary statistics of `values`, optionally weighted.

With weights, the mean, median and standard deviation are weighted; the skewness and kurtosis are
computed about the weighted mean without weights. The standard deviation is the population value
(divided by N, not N - 1), and the kurtosis is the excess kurtosis, 0 for a Gaussian.

# Arguments
- `values`: the numbers, e.g. from [`getvar`](@ref).
- `weight`: one weight per value, e.g. the cell masses. It can also be given as the keyword
  `weight`; without it all values count equally.

# Keywords
- `mask`: a `Bool` vector with one entry per value; only values marked `true` count.

# Returns
A `WStatType` with the fields `mean`, `median`, `std`, `skewness`, `kurtosis`, `min` and `max`.

# Examples
```julia
julia> s = wstat(getvar(gas, :T, :K), getvar(gas, :mass));   # mass-weighted temperature

julia> s.mean, s.median, s.std
```

# Quantiles and the error of the mean
`wstat` gets numbers and not their places, so it cannot give a realistic error of the mean: neighbouring
cells are not independent. [`profile`](@ref) with one bin gives it, with weighted quantiles as well. Any
quantity can be the first one, since all cells fall into the one bin:

```julia
julia> p = profile(gas, :rho, :T; nbins=1, weight=:mass, unit=:K, parts=2, quantiles=[0.1, 0.9]);

julia> p.mean[1], p.mean_err[1], p.quantiles[1, :]
```

The two agree in the mean, the standard deviation and the extremes, up to rounding. They define two things
differently. The median of `profile` is the first value at which half of the weight is reached, so it occurs in
the data; `wstat` interpolates between neighbouring values, so that equal weights give the ordinary median.
And `profile` computes skewness and kurtosis with the weights.

See also [`average_mweighted`](@ref), [`getvar`](@ref), [`profile`](@ref).
"""
function wstat(array::Array{<:Real,1}; weight::Array{<:Real,1}=[1.], mask::MaskType=[false])
    weighted = length(weight) > 1                               # the default stands for equal weights
    if length(mask) > 1
        array = array[mask]
        weighted && (weight = weight[mask])
    end

    if weighted
        total = sum(weight)
        total > 0 || error("wstat: sum of weights is zero (empty selection or all-zero weights)")
        average = sum(array .* weight) / total
        middle  = median(array, Weights(weight))
        spread  = std(array, Weights(weight), mean=average, corrected=false)
    else
        average = mean(array)
        middle  = median(array)
        spread  = std(array, mean=average, corrected=false)     # divided by N, as with weights
    end
    return WStatType(average, middle, spread, skewness(array, average), kurtosis(array, average),
                     minimum(array), maximum(array))
end

wstat(array::Array{<:Real,1}, weight::Array{<:Real,1}; mask::MaskType=[false]) = wstat(array; weight, mask)
