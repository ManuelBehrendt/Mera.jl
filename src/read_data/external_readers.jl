# ====================================================================================
# Shared by the frontends of codes other than RAMSES
#
# Every such reader builds the same Mera structs the RAMSES reader builds, so it needs the same
# few pieces: an InfoType with no undefined fields, an empty descriptor, the load-time window
# in box units, the files of one output, the place of the domain in Mera's box, and a way to tell
# a RAMSES run from its own outputs.
# ====================================================================================

# The files of output `output` among `files`; `number` reads the output number from a name and gives
# `nothing` when there is none. A folder with one single file and no number in its name holds that
# output, whatever was asked for. In every other case the number must be there: any other file
# would be another snapshot, handed out without a word. `hint` ends the message about a missing one.
function _files_of_output(code::AbstractString, output::Integer, path::AbstractString, files, number;
                          hint::AbstractString="")
    isempty(files) && error("$code: no snapshot file in $path.")
    hits = [f for f in files if number(f) == output]
    isempty(hits) || return hits
    nums = _numbers_in(files, number)
    isempty(nums) && length(files) == 1 && return collect(files)
    isempty(nums) && error("$code: the file names in $path hold no output number. Give the path of " *
                           "one file instead of the folder.")
    error("$code: no output $output in $path; it holds " * (length(nums) > 12 ?
          "$(length(nums)) outputs, $(first(nums)) to $(last(nums))." : "output(s) $(join(nums, ", ")).") *
          (isempty(hint) ? "" : " " * hint))
end

# The output numbers in the names `files`, sorted.
_numbers_in(files, number) = sort!(unique!(Int[n for n in map(number, files) if n !== nothing]))

# Several files with the number of one output: say which one is read, and how to read another.
function _several_files_notice(code::AbstractString, output::Integer, hits, verbose::Bool)
    verbose && length(hits) > 1 &&
        println("[Mera]: $code output $output has $(length(hits)) files: $(join(hits, ", ")). Reading " *
                "$(first(hits)); give the path of another one to getinfo to read that.")
    return nothing
end

# Mera's box is a cube with 2^L cells per side on level L. A domain of n[1] × n[2] × n[3] cells of
# size dx sits in the smallest such cube that holds it, from the lower corner on; the rest of the
# cube holds no cells. Returns the level of these cells and the side of the cube.
function _enclosing_cube(n, dx::Real)
    level = 0
    while 2^level < maximum(n); level += 1; end
    return level, 2.0^level * dx
end

# The size of a cell, which must be the same on every axis: Mera's cells are cubes.
function _cubic_cell(code::AbstractString, dx)
    all(d -> isapprox(d, dx[1]; rtol=1e-5), dx) || error("$code reader: the cells must be cubes; " *
        "this run has cells of $(join(Float64.(dx), " × ")).")
    return Float64(dx[1])
end

# Turn conserved columns into the quantities Mera works with, in place. `stored` says what a column
# holds right now: `:mom` a momentum density, divided by the density to get the velocity; `:energy`
# the total energy density E, from which the pressure follows, p = (γ-1)(E - ½ρv² - ½B²).
function _conserved_to_primitive!(cols::AbstractDict{Symbol,Vector{Float64}}, stored::AbstractDict{Symbol,Symbol},
                                  gamma::Real, file::AbstractString)
    any(kind -> kind === :mom || kind === :energy, values(stored)) || return nothing
    haskey(cols, :rho) || error("[Mera]: $(basename(file)) holds momentum or energy densities but no " *
                                "density to turn them into velocities and a pressure.")
    rho = cols[:rho]
    for s in (:vx, :vy, :vz)
        get(stored, s, :direct) === :mom && (cols[s] ./= rho)
    end
    if get(stored, :p, :direct) === :energy
        square(names) = sum(cols[s] .^ 2 for s in names if haskey(cols, s); init=zeros(length(rho)))
        cols[:p] .= (gamma - 1) .* (cols[:p] .- 0.5 .* rho .* square((:vx, :vy, :vz)) .-
                                    0.5 .* square((:bx, :by, :bz)))
    end
    return nothing
end

# Where the domain of a run sits in Mera's box, when that is not simply [0, boxlen] on every axis:
# `n` cells per axis on level `level`, and the run's own coordinates of its lower corner.
function _domain_notice(n, level::Integer, corner)
    all(==(2^level), n) ||
        println("the domain fills [0, ", join(round.(n ./ 2.0^level, digits=4), "] × [0, "),
                "] of the box, from its lower corner on; the rest holds no cells")
    all(iszero, corner) ||
        println("positions are measured from the lower corner of the domain, which is at (",
                join(corner, ", "), ") in the run's own coordinates")
    return nothing
end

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
# `new()` undefined refs) so downstream code, e.g. savedata's `check_datasource`, can read them.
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

# What the columns of these codes measure, for the check of the units and for :SI and :cgs. Names that stand for
# different things are left out: :eint is per mass in FLASH and per volume in Quokka.
merge!(_QTY_REF_UNIT, Dict(quantity => unit for (unit, quantities) in (
    :cm    => (:hsml, :subfind_hsml),
    :g     => (:minit, :highresgasmass),
    :g_cm3 => (:subfind_density, :subfind_dmdensity),
    :cm_s  => (:subfind_veldisp,),
    :erg_g => (:u, :gpot),
) for quantity in quantities))
union!(_QTY_DIMENSIONLESS, (:ne, :nh, :aform, :xe, :xH2II, :xH3II, :xHeII, :xCII, :xCO, :xCHx, :xOHx, :xHCOII, :xOII, :xSiII))

# The temperature that a code writes, :temp (FLASH, the GADGET family) or :temperature (AMReX), is a column in K
foreach(name -> _QTY_PHYSICAL[name] = _QTY_PHYSICAL[:T_rt], (:temp, :temperature))
_is_stored_in_kelvin(info::InfoType, quantity::Symbol) = quantity in (:temp, :temperature) && info.simcode != "RAMSES"
