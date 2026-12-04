# ====================================================================================
# Shared by the frontends of codes other than RAMSES
#
# Every such reader builds the same Mera structs the RAMSES reader builds, so it needs the same
# few pieces: an InfoType with no undefined fields, an empty descriptor, the load-time window
# in box units, and a way to tell a RAMSES run from its own outputs.
# ====================================================================================

# A RAMSES run folder: some output_NNNNN/ holds info_NNNNN.txt, directly or in group_00001/
# (IO groups).
function _is_ramses_run(path::String)
    isdir(path) || return false
    for d in readdir(path)
        m = match(r"^output_(\d+)$", d)
        m === nothing && continue
        isfile(joinpath(_iogroup_dir(joinpath(path, d), "info_$(m[1]).txt"), "info_$(m[1]).txt")) &&
            return true
    end
    return false
end

# Fill any UNDEFINED fields of a mutable struct with type-appropriate empties (recursing into
# nested structs). The external readers don't populate the RAMSES-only InfoType fields (`fnames`,
# `grid_info`, `part_info`, `compilation`, …); leaving them as `new()` undefined refs breaks
# serialization (savedata/JLD2). This defines them without clobbering anything already set.
_blankval(::Type{<:AbstractString}) = ""
_blankval(::Type{T}) where {T<:Integer} = zero(T)
_blankval(::Type{T}) where {T<:AbstractFloat} = zero(T)
_blankval(::Type{Array{S,N}}) where {S,N} = Array{S,N}(undef, ntuple(_ -> 0, N)...)
_blankval(::Type{Dict{K,V}}) where {K,V} = Dict{K,V}()
# A nested mutable struct made by its own `new()`: its references are undefined, but its plain
# fields (Int, Float64, Bool) are already "defined" and hold whatever was in memory, which showed
# up as a sink count of 4.8e11 and an eta_sn of 1.9e-319 on GADGET runs. Blank every field.
function _blankval(::Type{T}) where {T}
    x = T()
    for f in fieldnames(T)
        setfield!(x, f, _blankval(fieldtype(T, f)))
    end
    return x
end
function _fill_undefined!(x)
    for f in fieldnames(typeof(x))
        isdefined(x, f) || setfield!(x, f, _blankval(fieldtype(typeof(x), f)))
    end
    return x
end

# A fully-initialised, empty DescriptorType for the external readers. RAMSES fills the descriptor
# from its files; the non-RAMSES codes have none, but the fields must still be DEFINED (not left as
# `new()` undefined refs) so downstream code — e.g. savedata's `check_datasource` — can read them.
# A code that writes no physical units into its output (PLUTO, Athena++, a bare AMReX plotfile):
# say so at getinfo, as the reader does when it has to assume γ, instead of computing quietly in
# code units. Silent when the user passed any unit, or with verbose=false.
function _code_units_notice(code::AbstractString, units...; verbose::Bool=true)
    (verbose && all(==(1), units)) || return nothing
    println("[Mera]: $code does not store physical units in its output, so the data stay in code ",
            "units. Pass unit_length=, unit_density= and unit_velocity= (CGS) to getinfo for ",
            "physical units.")
    return nothing
end

function _external_descriptor()
    d = DescriptorType()
    d.hversion = 0; d.hydro = Symbol[]; d.htypes = String[]; d.usehydro = false; d.hydrofile = false
    d.pversion = 0; d.particles = Symbol[]; d.ptypes = String[]; d.useparticles = false; d.particlesfile = false
    d.gravity = Symbol[]; d.usegravity = false; d.gravityfile = false
    d.rtversion = 0; d.rt = Dict{Any,Any}(); d.rtPhotonGroups = Dict{Any,Any}(); d.usert = false; d.rtfile = false
    d.clumps = Symbol[]; d.useclumps = false; d.clumpsfile = false
    d.sinks = Symbol[]; d.usesinks = false; d.sinksfile = false
    return d
end

# Shared load-time spatial selection for the external (non-RAMSES) frontends.
#
# The native readers select a window, not the whole box: yt's region selectors
# (`ds.box`/`ds.sphere`/`ds.r[...]`) read only intersecting chunks, and Athena++'s own
# `athdf(x1_min=…, x1_max=…)` reads a sub-volume. The same `xrange`/`yrange`/`zrange` +
# `center` + `range_unit` arguments the RAMSES `gethydro` takes are honoured here. We work on
# the **leaf-cell** list, so a spatial window is an exact, hole-free filter: a cell is kept
# when its Mera cell centre `(cx-0.5)/2^level` (= `getvar(:x)/boxlen`, so the selection matches
# [`subregion`](@ref)) lies inside the prepranges-normalised box. Returns `(keep, ranges)`.

# box-normalised (0..1) selection ranges + whether they cover the whole box
function _external_ranges(info::InfoType, xrange, yrange, zrange, center, range_unit::Symbol)
    ranges = prepranges(info, range_unit, false, collect(xrange), collect(yrange),
                        collect(zrange), collect(center))
    fullbox = ranges[1] <= 0.0 && ranges[2] >= 1.0 && ranges[3] <= 0.0 &&
              ranges[4] >= 1.0 && ranges[5] <= 0.0 && ranges[6] >= 1.0
    return ranges, fullbox
end

# per-cell keep mask: a leaf cell is kept when its centre `(cx-0.5)/2^level` lies in the box
# (matches getvar(:x)/boxlen, so a load-time window equals the post-load position filter)
function _external_keep(ranges, lvl::AbstractVector, cx::AbstractVector, cy::AbstractVector, cz::AbstractVector)
    keep = BitVector(undef, length(cx))
    @inbounds for k in eachindex(cx)
        s = 1.0 / 2.0^Int(lvl[k])                       # cell centre fraction = (cx-0.5)/2^level
        keep[k] = (ranges[1] <= (cx[k]-0.5)*s <= ranges[2]) &
                  (ranges[3] <= (cy[k]-0.5)*s <= ranges[4]) &
                  (ranges[5] <= (cz[k]-0.5)*s <= ranges[6])
    end
    return keep
end

# combined: ranges + per-cell keep (used by the readers that assemble all cells first)
function _external_select(info::InfoType, xrange, yrange, zrange, center, range_unit::Symbol,
                          verbose::Bool, lvl::AbstractVector, cx::AbstractVector,
                          cy::AbstractVector, cz::AbstractVector)
    ranges, fullbox = _external_ranges(info, xrange, yrange, zrange, center, range_unit)
    fullbox && return trues(length(cx)), ranges
    keep = _external_keep(ranges, lvl, cx, cy, cz)
    verbose && println("[Mera]: load-time range selection (box-normalised) ",
        "x=", round.((ranges[1], ranges[2]), digits=4), " y=", round.((ranges[3], ranges[4]), digits=4),
        " z=", round.((ranges[5], ranges[6]), digits=4), " → ", count(keep), "/", length(cx), " leaf cells")
    return keep, ranges
end

# apply a keep-mask to a list of equal-length columns
_select_cols(cols::AbstractVector, keep::BitVector) = Any[c[keep] for c in cols]
