
# --- SPH-kernel deposition (for weighting=:sph: smooth Voronoi/SPH gas cells over their footprint) ---

# `weighting=:auto`: gas that carries its own size (:hsml for SPH, :volume for moving-mesh cells)
# is smoothed over it. `:sph` costs about what a point deposit costs and conserves the mass, while
# point deposition leaves such gas speckled. Everything else (stars, dark matter, all RAMSES
# particles) stays a point deposit, so maps of those do not change. `:voronoi` is never chosen
# automatically: it is about ten times slower.
function _auto_particle_weighting(dataobject; verbose::Bool=true)
    cols = propertynames(dataobject.data.columns)
    (:hsml in cols || :volume in cols) || return :mass
    hint(:particle_auto_sph,
         "projection: the gas carries its own size, so it is smoothed (weighting=:sph).",
         "Each cell or SPH particle is spread over its :hsml or :volume; the map keeps the mass.",
         "weighting=:mass deposits each at its position, weighting=:voronoi samples the",
         "moving-mesh cells exactly (about ten times slower).";
         verbose=verbose)
    return :sph
end

# The smallest length the run resolves, for the "Simulation min." line of the projection, in code
# units, with a note on where it comes from. Gas that carries its own size resolves down to its
# smallest smoothing length (:hsml, SPH) or its smallest cell (:volume^⅓, moving mesh). Other
# particles of a grid code take the finest cell. Particle codes have no grid (levelmax 1), and
# their stars and dark matter carry no size, so there is nothing to print: half the box, which
# 2^-levelmax gave there, is no resolution.
function _particle_resolution(dataobject)
    cols = propertynames(dataobject.data.columns)
    if :hsml in cols
        h = filter(x -> isfinite(x) && x > 0, select(dataobject.data, :hsml))
        isempty(h) || return (minimum(h), "  (smallest :hsml)")
    end
    if :volume in cols
        v = filter(x -> isfinite(x) && x > 0, select(dataobject.data, :volume))
        isempty(v) || return (cbrt(minimum(v)), "  (smallest cell, :volume^(1/3))")
    end
    dataobject.lmax > 1 && return (dataobject.boxlen / 2^dataobject.lmax, "")
    return nothing
end

# Smoothing lengths for `weighting=:sph`, in code units, floored at one pixel.
#
# FOUR SOURCES, in order:
#
#   :hsml          SPH gas (GADGET, GIZMO): the smoothing length the simulation itself used.
#                    GADGET's kernel reaches zero at r = h (Springel 2005, eq. 4), Mera's M4
#                    kernel at r = 2h (`_m4kernel(q)` is zero from q = 2), so Mera's h is half
#                    of the stored value. Preferred over :volume, which only estimates it.
#   :volume        gas cells. h = α·(3V/4π)^⅓ resolves each Voronoi cell's own footprint.
#                    α = 2.5 (h = 1.55·V^⅓). A volume gives one size, but a cell can be flat:
#                    the background of ArepoBullet is columns of cells 4–8 times wider than
#                    thick, and with the SPH standard h = 1.2·V^⅓ (Price 2012, α ≈ 1.93) their
#                    map still showed the lattice. On a lattice of 4:1 cells the ripple is 20 %
#                    at α = 1.5, 2.7 % at 1.93 and 0.05 % at 2.5; mass is conserved at any α.
#   :subfind_hsml  COLLISIONLESS particles, which have no volume. SUBFIND already computed a
#                    local smoothing length for its density estimate, and Mera reads it for all
#                    six PartTypes. Used AS IS: it is a smoothing length, not a radius derived
#                    from a volume, so the α that tunes the volume form does not belong on it.
#                    Where it is 0 (particles SUBFIND did not reach) the neighbours decide.
#   neighbours     any other particles (RAMSES dark matter, stars, tracers): h is half the
#                    distance to the 32nd nearest neighbour, so each kernel (support 2h) reaches
#                    about 32 particles. Capped at 16 pixels (4 above a million particles) so an
#                    isolated particle stays cheap.
#
# Deposition is mass-conserving for any h (the kernel is renormalised discretely), so the choice
# of h affects smoothness, never totals.
#
# Particles that still sit near the LATTICE of their initial conditions (a cosmological run at
# high redshift) gave a moiré pattern with nearest-pixel deposition, and with any fixed h of
# about a pixel: an interference between the lattice and the pixel grid. A neighbour-based h
# spans a few lattice spacings and removes it. What smoothing cannot add is meaning: the
# low-resolution boundary particles of a zoom run trace the initial lattice, not structure
# (see the "Zoom Simulations" page).
function _sph_smoothing_lengths(cols, getcol, pixsize::Real; α::Real=2.5, scale::Real=1.0,
                                neighbours::Int=32)
    # A particle file can hold several kinds together (AREPO: gas cells and collisionless
    # particles; GADGET: SPH gas and the rest). Each particle takes the first source that gives it
    # a valid length: GADGET's own :hsml (the kernel support radius, so halved), the gas cell
    # :volume, SUBFIND's :subfind_hsml, then its nearest neighbours. Missing values are NaN, and
    # SUBFIND leaves 0 for the particles it did not reach, all the low-resolution dark matter of a
    # zoom: a source that exists does not yet give every particle a length.
    sources = _sph_length_sources(cols, getcol, pixsize; α=α, neighbours=neighbours)
    isempty(sources) && throw(ArgumentError(
        "projection (particles): weighting=:sph needs a smoothing length: an :hsml or :volume " *
        "column (gas), a :subfind_hsml column, or the positions :x, :y, :z to measure one from " *
        "the nearest neighbours. Without them, use weighting=:mass."))
    h = nothing
    for source in sources
        cand = source.lengths()
        if h === nothing
            h = cand
        else
            bad = .!_valid_length.(h)
            h[bad] .= cand[bad]
        end
        all(_valid_length, h) && break
    end
    return max.(scale .* h, pixsize)          # sph_scale widens or narrows every kernel alike
end

_valid_length(x) = isfinite(x) && x > 0

# The sources of a smoothing length, in the order a particle takes them. Each names the column it
# reads (`nothing`: measured from the positions), says what it is for the projection's printout,
# and computes the lengths when asked.
function _sph_length_sources(cols, getcol, pixsize::Real; α::Real=2.5, neighbours::Int=32)
    sources = NamedTuple{(:column, :label, :lengths), Tuple{Union{Symbol,Nothing}, String, Function}}[]
    :hsml in cols && push!(sources, (column=:hsml, label="the run's own :hsml, halved (GADGET's h is the full kernel support)",
        lengths=() -> 0.5 .* Float64.(getcol(:hsml))))
    :volume in cols && push!(sources, (column=:volume, label="$(α)·(3V/4π)^(1/3), from each cell's :volume",
        lengths=() -> α .* (3.0 .* Float64.(getcol(:volume)) ./ (4 * pi)) .^ (1/3)))
    :subfind_hsml in cols && push!(sources, (column=:subfind_hsml, label="SUBFIND's :subfind_hsml",
        lengths=() -> Float64.(getcol(:subfind_hsml))))
    all(in(cols), (:x, :y, :z)) && push!(sources, (column=nothing,
        label="from the $(neighbours) nearest neighbours (sph_neighbours)",
        lengths=() -> _neighbour_lengths(getcol, pixsize; k=neighbours)))
    return sources
end

# Which source gives how many particles their length: a column source covers the particles it
# holds a valid value for, the neighbour search the rest. For a column source it also says how
# many of its lengths are below one pixel, where the kernel is widened to the pixel and the map
# no longer shows the run's own resolution. The neighbour search is not run for this.
function _sph_length_report(cols, getcol, n::Integer, pixsize::Real; α::Real=2.5,
                            scale::Real=1.0, neighbours::Int=32)
    covered = falses(n)
    report = String[]
    for source in _sph_length_sources(cols, getcol, pixsize; α=α, neighbours=neighbours)
        new = source.column === nothing ? .!covered :
              .!covered .& _valid_length.(getcol(source.column))
        k = count(new)
        if k > 0
            notes = k == n ? String[] : ["$k of $n"]
            if source.column !== nothing
                small = count(<(pixsize), scale .* source.lengths()[new])
                small > 0 && push!(notes, "$(round(Int, 100 * small / k)) % below one pixel")
            end
            push!(report, isempty(notes) ? source.label : "$(source.label)  [$(join(notes, "; "))]")
        end
        covered .|= new
        all(covered) && break
    end
    return report
end

# The projection's printout of the SPH setup: the kernel and why, and where each smoothing length
# comes from. Every length is a particle's own, so the smoothing is adaptive.
function _print_sph_setup(data, kernel, kernel_note::AbstractString, pixsize::Real; α::Real=2.5,
                          scale::Real=1.0, neighbours::Int=32)
    name = something(findfirst(==(kernel), _SPH_KERNEL_NAMES), nameof(typeof(kernel)))
    println("SPH kernel: $name$kernel_note")
    report = _sph_length_report(propertynames(data.columns), s -> select(data, s), length(data),
                                pixsize; α=α, scale=scale, neighbours=neighbours)
    println("Smoothing length h (adaptive, one per particle, at least one pixel):")
    for line in report
        println("    ", line)
    end
    scale == 1 || println("    each multiplied by sph_scale = $scale")
end

# neighbour-based lengths from the positions, clamped to one pixel .. the largest kernel
function _neighbour_lengths(getcol, pixsize; k::Int=32)
    x = Float64.(getcol(:x)); y = Float64.(getcol(:y)); z = Float64.(getcol(:z))
    return clamp.(_knn_smoothing(x, y, z; k=k), pixsize, _max_smoothing_px(length(x)) * pixsize)
end

# The largest kernel, in pixels. A kernel's cost grows with its area, and the sparse particles of a
# large run (the low-resolution dark matter of a zoom) reach the cap: 16 pixels made a quicklook of
# 7 million particles take minutes. With more than a million particles a map holds many per pixel,
# so 4 pixels already removes the noise and the lattice pattern.
_max_smoothing_px(n::Integer) = n > 1_000_000 ? 4 : 16

# NearestNeighbors 1.x searches many points on all Julia threads unless it is told not to, which
# would go past `max_threads`. Version 0.4 uses one thread and does not know the keyword.
const _NN_ONE_THREAD = pkgversion(parentmodule(KDTree)) >= v"1" ? (; parallel=false) : (;)

# Half the distance to the k-th nearest neighbour of every particle (positions in code units).
# Queried in blocks so the neighbour lists of a large run never sit in memory all at once.
# Above `exact_limit` particles the search is too slow for a quick map (minutes for the 7 million
# of a GADGET zoom run), so the density comes from a count in a grid instead (_grid_smoothing).
function _knn_smoothing(x, y, z; k::Int=32, exact_limit::Int=1_000_000)
    n = length(x)
    n <= 1 && return fill(Inf, n)
    n > exact_limit && return _grid_smoothing(x, y, z; k=k)
    kk = min(k, n - 1)
    tree = KDTree(permutedims(hcat(x, y, z)))
    h = Vector{Float64}(undef, n)
    block = 100_000
    for lo in 1:block:n
        hi = min(lo + block - 1, n)
        points = permutedims(hcat(view(x, lo:hi), view(y, lo:hi), view(z, lo:hi)))
        _, d = knn(tree, points, kk + 1; _NN_ONE_THREAD...)
        for (j, dj) in enumerate(d)
            # kk + 1 distances, the particle itself (0) among them, so the largest belongs to the
            # k-th neighbour. Their order depends on the NearestNeighbors version.
            h[lo + j - 1] = maximum(dj) / 2
        end
    end
    return h
end

# The same length from the local density: count the particles in a regular grid of about k per
# cell, and give each particle half the radius that holds k particles at its cell's density. One
# pass over the particles, so it scales to any number of them.
function _grid_smoothing(x::AbstractVector{Float64}, y::AbstractVector{Float64},
                         z::AbstractVector{Float64}; k::Int=32)
    n = length(x)
    m = clamp(round(Int, cbrt(n / k)), 1, 256)                 # cells per axis
    x0, y0, z0 = minimum(x), minimum(y), minimum(z)
    dx = _cellwidth(maximum(x) - x0, m); dy = _cellwidth(maximum(y) - y0, m)
    dz = _cellwidth(maximum(z) - z0, m)
    counts = zeros(Int, m, m, m)
    cells = Vector{Int}(undef, n)                               # each particle's cell, as a linear index
    @inbounds for i in 1:n
        ix = clamp(floor(Int, (x[i] - x0) / dx), 0, m - 1)
        iy = clamp(floor(Int, (y[i] - y0) / dy), 0, m - 1)
        iz = clamp(floor(Int, (z[i] - z0) / dz), 0, m - 1)
        c = 1 + ix + m * (iy + m * iz)
        cells[i] = c
        counts[c] += 1
    end
    hk = 3k * dx * dy * dz / 4π
    h = Vector{Float64}(undef, n)
    @inbounds for i in 1:n
        h[i] = 0.5 * cbrt(hk / counts[cells[i]])
    end
    return h
end
_cellwidth(span::Float64, m::Int) = span > 0 ? span / m : 1.0

# The SPH kernel of the run, for sph_kernel=:auto: what its reader records in the physics record
# (summary → hydro → "kernel"), else :cubic, the kernel of GADGET-2/3. RAMSES has no SPH.
_run_sph_kernel(info) = something(_recorded_sph_kernel(info), :cubic)

# the kernel the run's physics record names, or `nothing` when it names none Mera knows
function _recorded_sph_kernel(info)
    rdr = isdefined(info, :simcode) ? _reader_by_simcode(info.simcode) : nothing
    (rdr === nothing || rdr.code === :ramses || !haskey(rdr.funcs, :physics)) && return nothing
    rec = try
        rdr.funcs[:physics](info)
    catch
        nothing
    end
    summary = rec isa AbstractDict ? get(rec, "summary", nothing) : nothing
    hydro = summary isa AbstractDict ? get(summary, "hydro", nothing) : nothing
    k = hydro isa AbstractDict ? get(hydro, "kernel", nothing) : nothing
    k === nothing && return nothing
    return Symbol(k) in _SPH_KERNELS ? Symbol(k) : nothing
end

# Deposit each point's weight `ws[p]` onto the pixel grid, spread over the column through its
# kernel (see sph_kernels.jl) of size `hs[p]` (code length, support 2h). The kernel is renormalised
# by the DISCRETE summed weight over its *full* footprint (incl. off-grid pixels), and only the
# in-grid pixels receive a share, so a cell fully inside conserves exactly (Σgrid == Σw) while a cell straddling the edge contributes only its
# in-grid fraction (boundary leakage is physical, not corrected away). `edges1/2` are the pixel edges.
# Threaded 2-D weighted histogram. Deliberately delegates to StatsBase `fit` per chunk against the
# SAME edges rather than reimplementing the binning, so bin-edge and `closed` semantics are exactly
# what the serial path produced. Chunks are reduced in a fixed order, so a given thread count gives
# the same answer every run; it differs from the serial sum only by floating-point association.
function _hist2d(a, b, w, e1, e2, closed::Symbol; max_threads::Int=Threads.nthreads())
    np = length(a)
    nt = max(1, min(max_threads, Threads.nthreads(), np))
    nt == 1 && return fit(Histogram, (a, b), weights(w), closed=closed, (e1, e2))
    bnds  = [((t-1)*np) ÷ nt for t in 1:nt+1]
    parts = Vector{Any}(undef, nt)
    Threads.@threads for t in 1:nt
        lo = bnds[t] + 1; hi = bnds[t+1]
        rng = lo <= hi ? (lo:hi) : (1:0)
        parts[t] = fit(Histogram, (view(a, rng), view(b, rng)), weights(view(w, rng)),
                       closed=closed, (e1, e2))
    end
    h = parts[1]
    @inbounds for t in 2:nt
        h.weights .+= parts[t].weights
    end
    return h
end

function _sph_deposit(xs, ys, ws, hs, edges1::AbstractVector, edges2::AbstractVector;
                      max_threads::Int=Threads.nthreads(),
                      kernel::Union{Symbol,SPHKernel}=:cubic)
    tab = _column_table(_sph_kernel(kernel))
    n1 = length(edges1) - 1; n2 = length(edges2) - 1
    lo1 = Float64(first(edges1)); d1 = (Float64(last(edges1)) - lo1) / n1
    lo2 = Float64(first(edges2)); d2 = (Float64(last(edges2)) - lo2) / n2
    np = length(xs)
    nt = max(1, min(max_threads, Threads.nthreads(), np))
    if nt == 1
        grid = zeros(Float64, n1, n2)
        _sph_deposit_chunk!(grid, xs, ys, ws, hs, 1:np, n1, n2, lo1, d1, lo2, d2, tab)
        return grid
    end
    # Particles smear over a footprint, so two threads can hit the same pixel: give each its own
    # accumulator and reduce afterwards. The reduction runs in a FIXED chunk order, so the result
    # is reproducible run to run for a given thread count (it differs from the serial sum only by
    # floating-point association, ~1e-16 relative). The work of a particle grows with the number of
    # pixels under its kernel, so the chunks hold similar work instead of similar numbers.
    bounds = _work_bounds(p -> (4 * Float64(hs[p]) / d1 + 1) * (4 * Float64(hs[p]) / d2 + 1), np, nt)
    parts  = [zeros(Float64, n1, n2) for _ in 1:nt]
    Threads.@threads for t in 1:nt
        _sph_deposit_chunk!(parts[t], xs, ys, ws, hs, bounds[t]:bounds[t+1]-1, n1, n2, lo1, d1, lo2, d2, tab)
    end
    grid = parts[1]
    @inbounds for t in 2:nt
        grid .+= parts[t]
    end
    return grid
end

# Each particle's kernel values are computed ONCE, then reused for the deposit. Only pixels inside
# the 2h support are visited: in each pixel row j the support is a chord of the circle, so its
# i-range follows from sqrt((2h)² - dy²). The inner loop runs along i, the column-major order of
# `grid`. The first version evaluated the whole square footprint twice, once to normalise and once
# to deposit, with the inner loop across columns. Same result, but 1.3x slower at h = 1 pixel and
# 2.9x slower at h = 10 pixels.
function _sph_deposit_chunk!(grid, xs, ys, ws, hs, rng, n1::Int, n2::Int,
                             lo1::Float64, d1::Float64, lo2::Float64, d2::Float64,
                             tab::Vector{Float64}=_column_table(CubicKernel()))
    kbuf = Float64[]                       # kernel values of one particle, row after row
    rows = NTuple{4,Int}[]                 # (j, first i, last i, offset into kbuf) per row
    @inbounds for p in rng
        x = Float64(xs[p]); y = Float64(ys[p]); w = Float64(ws[p]); h = Float64(hs[p])
        (w == 0.0 || !isfinite(w) || h <= 0.0) && continue
        sc = _COLUMN_STEPS / (h * h); r2 = 4.0 * h * h
        j0 = floor(Int, (y - 2h - lo2)/d2) + 1; j1 = floor(Int, (y + 2h - lo2)/d2) + 1
        length(rows) < j1 - j0 + 1 && resize!(rows, j1 - j0 + 1)
        nmax = (j1 - j0 + 1) * (ceil(Int, 4h/d1) + 3)
        length(kbuf) < nmax && resize!(kbuf, nmax)
        # full (unclamped) footprint → normalisation, including the off-grid pixels
        wsum = 0.0; nk = 0; nr = 0
        for j in j0:j1
            dy = lo2 + (j - 0.5) * d2 - y
            rest = r2 - dy * dy
            rest > 0.0 || continue
            half = sqrt(rest)
            i0 = floor(Int, (x - half - lo1)/d1 + 0.5); i1 = ceil(Int, (x + half - lo1)/d1 + 0.5)
            nr += 1; rows[nr] = (j, i0, i1, nk)
            @simd for i in i0:i1
                dx = lo1 + (i - 0.5) * d1 - x
                k = _column_at(tab, (dx * dx + dy * dy) * sc)
                kbuf[nk + i - i0 + 1] = k; wsum += k
            end
            nk += i1 - i0 + 1
        end
        wsum == 0.0 && continue
        f = w / wsum
        # deposit only into the in-grid pixels (clamp); the off-grid share leaks out (physical)
        for r in 1:nr
            j, i0, i1, off = rows[r]
            1 <= j <= n2 || continue
            for i in max(1, i0):min(n1, i1)
                grid[i, j] += f * kbuf[off + i - i0 + 1]
            end
        end
    end
    return grid
end

# How far a sample may lie from its nearest generator and still count, per cell (code length).
#
# Where the cells FILL the region they were read from, the nearest generator owns every point by
# definition, so there is no limit: each sample counts (the box diagonal stands for "anywhere"). A
# limit there only cuts real cell area, and the cut grows with how flat the cells are: the
# background of ArepoBullet, columns of cells 4–8 times wider than thick, lost the corners of every
# cell (38 % ripple on a lattice of 4:1 cells, 85 % at 8:1).
#
# Where they do NOT fill it (a halo cutout from a larger run), the space between the cells is
# empty, and an unlimited nearest generator would paint it: ~6x the mass on a TNG cutout. There
# the limit is √3/2·V^(1/3), the centre-to-corner distance of a cube of the cell's volume. It is NOT
# the radius of a sphere of that volume, (3V/4π)^(1/3) = 0.620·V^(1/3): a cell is not a sphere, and
# that limit cuts its corners. Measured on a space-filling box (ArepoBullet) and on a cutout (TNGHalo):
#   reach / V^(1/3)    ArepoBullet holes, Σm     TNGHalo Σm
#     0.620 (sphere)     3.3 %, 0.733              0.802
#     0.866 (√3/2)       0.0 %, 0.993              1.039   (both best)
#     no limit           0.0 %, 1.018              1.057
# Cells without a volume (stars and dark matter of a moving-mesh file) keep NaN and never count.
function _voronoi_reach(V::AbstractVector, filled::Bool, boxlen::Real)
    anywhere = sqrt(3) * Float64(boxlen)
    return filled ? [_valid_length(v) ? anywhere : NaN for v in V] :
                    (sqrt(3)/2) .* Float64.(V) .^ (1/3)
end

# Whether the gas cells fill the region they were read from: their volumes add up to at least
# 95 % of it. A whole moving-mesh box does (ArepoBullet: 1.0000), and so does any part of it read
# with xrange/yrange/zrange; a halo cutout from a larger run does not.
function _cells_fill_region(dataobject)
    :volume in propertynames(dataobject.data.columns) || return false
    total = 0.0
    for v in select(dataobject.data, :volume)
        _valid_length(v) && (total += v)
    end
    r = dataobject.ranges
    region = (r[2] - r[1]) * (r[4] - r[3]) * (r[6] - r[5]) * Float64(dataobject.boxlen)^3
    return region > 0 && total >= 0.95 * region
end

# --- Voronoi (nearest-generator) projection: respect the actual moving-mesh cells, not an SPH blob ---
# AREPO writes only the mesh-generating points (not the cell faces), so the Voronoi tessellation is
# implicit: any point in space belongs to the cell of its NEAREST generator. We march each pixel's
# line of sight and assign each sample to the nearest generator (KD-tree), the exact piecewise-
# constant Voronoi field, sampled. Returns the density column ∫ρ dl [code surface density] and the
# ρ-weighted column ∫ρ·v dl (for an intensive map ⟨v⟩ = ∫ρv dl / ∫ρ dl). `ea/eb` are the in-plane
# pixel edges (code length); `plos`/`lo`/`hi` the line-of-sight coordinate and its range.
#
# `box` keeps the samples inside the region the cells were read from. It matters off-axis on filled
# data: there the reach is unlimited, and the rotated frame reaches past the corners of the box, so
# without it the outermost cells would paint the empty space around the box (4x the mass on a
# tilted lattice). `box = (c, h, r, u, w)`: the box centre `c` and half-extents `h` in world
# coordinates about the camera pivot, and the camera basis `r, u, w`; `nothing` skips the test.
function _voronoi_los(pa, pb, plos, dens, vals, reff, ea::AbstractVector, eb::AbstractVector,
                      lo::Float64, hi::Float64, nlos::Int; max_threads::Int=Threads.nthreads(),
                      box=nothing)
    pts = Matrix{Float64}(undef, 3, length(pa))
    @inbounds for i in eachindex(pa); pts[1,i]=Float64(pa[i]); pts[2,i]=Float64(pb[i]); pts[3,i]=Float64(plos[i]); end
    tree = KDTree(pts)
    n1 = length(ea)-1; n2 = length(eb)-1
    colρ = zeros(Float64, n1, n2); colρv = zeros(Float64, n1, n2)
    ca = [(Float64(ea[i])+Float64(ea[i+1]))/2 for i in 1:n1]
    cb = [(Float64(eb[j])+Float64(eb[j+1]))/2 for j in 1:n2]
    dl = (hi-lo)/nlos
    # A sample contributes only if it falls within `reff` of some generator, so anything farther
    # than max(reff) from the generators' bounding box is provably empty. Dropping those pixels
    # and those LOS steps removes the KD-tree query outright and cannot change the result. On a
    # zoom or a cutout most of the frame is empty (37 % of pixels on a real off-axis AREPO map).
    isempty(pa) && return colρ, colρv
    rmax = Float64(maximum(reff))
    amin, amax = extrema(pa); bmin, bmax = extrema(pb); zmin, zmax = extrema(plos)
    alo = amin - rmax; ahi = amax + rmax
    blo = bmin - rmax; bhi = bmax + rmax
    live = Int[]
    for j in 1:n2, i in 1:n1
        (ca[i] >= alo && ca[i] <= ahi && cb[j] >= blo && cb[j] <= bhi) || continue
        push!(live, i + (j-1)*n1)
    end
    # z_k = lo + (k-0.5)·dl, so only these steps can reach the data at all
    k0 = max(1,    ceil(Int,  ((zmin - rmax) - lo)/dl + 0.5))
    k1 = min(nlos, floor(Int, ((zmax + rmax) - lo)/dl + 0.5))
    (isempty(live) || k0 > k1) && return colρ, colρv
    npix = length(live)
    # Partition over PIXELS, not over LOS steps. Each ray is independent, so a thread that owns a
    # disjoint set of pixels owns the matching output entries outright: no atomics, no locks, no
    # reduction. It also keeps every pixel's accumulation in k order, so the result is bitwise
    # identical to the serial one at any thread count, not merely equal to a tolerance.
    nt = max(1, min(max_threads, Threads.nthreads(), npix))
    bnds = [((t-1)*npix) ÷ nt for t in 1:nt+1]
    Threads.@threads for t in 1:nt
        p0 = bnds[t] + 1; p1 = bnds[t+1]
        p0 > p1 && continue
        m = p1 - p0 + 1
        Q = Matrix{Float64}(undef, 3, m)            # thread-local; the tree itself is read-only
        @inbounds for k in k0:k1
            z = lo + (k-0.5)*dl
            for c in 1:m
                p = live[p0 + c - 1]
                i = ((p-1) % n1) + 1; j = ((p-1) ÷ n1) + 1
                Q[1,c]=ca[i]; Q[2,c]=cb[j]; Q[3,c]=z
            end
            # nearest generator per LOS sample = its Voronoi cell
            idxs, dists = nn(tree, Q; _NN_ONE_THREAD...)
            for c in 1:m
                p = live[p0 + c - 1]
                i = ((p-1) % n1) + 1; j = ((p-1) ÷ n1) + 1
                ix = idxs[c]
                # By definition the nearest generator OWNS this point, so on a space-filling
                # tessellation no cap is correct. The cap exists only for data that does NOT fill
                # its region (a cutout or zoom), where an unbounded nearest-neighbour would paint
                # empty space and inflate the mass, measured ~6x on a real TNG cutout.
                #
                # It must not be applied to space-filling data: reff = (3V/4π)^(1/3) is the radius
                # of a sphere of the cell's volume, but a cell is not a sphere. For a cube of side
                # s, reff ≈ 0.620·s while the half-diagonal is 0.866·s, so capping discards each
                # cell's own CORNERS. On a quasi-regular mesh those line up into a lattice of holes
                # (3.3 % of pixels on ArepoBullet, which is exactly space-filling, ΣV/boxlen³ = 1).
                dists[c] <= Float64(reff[ix]) || continue
                box === nothing || _in_box(box, ca[i], cb[j], z) || continue
                ρ = Float64(dens[ix])
                colρ[i,j]  += ρ*dl
                colρv[i,j] += ρ*Float64(vals[ix])*dl
            end
        end
    end
    return colρ, colρv
end

# Whether the camera-frame point (a, b, z) lies inside `box` (see `_voronoi_los`).
@inline function _in_box(box, a::Float64, b::Float64, z::Float64)
    c, h, r, u, w = box
    @inbounds for d in 1:3
        abs(a*r[d] + b*u[d] + z*w[d] - c[d]) <= h[d] || return false
    end
    return true
end

# Convert `parttypes` (e.g. [:stars], [:dm]) into a boolean particle selection that is combined with the
# `mask` of the call, for views along a box axis and off-axis. Family-aware:
# the star and DM :family values come from `_family_codes`; legacy outputs fall back to :birth (≠0 ⇒ star,
# ==0 ⇒ DM). Returns `nothing` for [:all] or [:stars,:dm] (no filtering). Errors loudly on an
# unsupported request rather than silently projecting all particles.
function _parttype_select(dataobject::PartDataType, parttypes::Array{Symbol,1})
    (isempty(parttypes) || in(:all, parttypes)) && return nothing
    want_star = in(:stars, parttypes); want_dm = in(:dm, parttypes)
    (want_star || want_dm) || throw(ArgumentError("projection parttypes=$(parttypes) unsupported; use [:all], [:stars], or [:dm]."))
    (want_star && want_dm) && return nothing
    cols = colnames(dataobject.data)
    if in(:family, cols)
        fam = select(dataobject.data, :family)
        fc = _family_codes(dataobject.info)    # the codes' own numbers, not RAMSES's 1 and 2
        return in.(fam, Ref(want_star ? fc.stars : fc.dm))
    elseif in(:birth, cols)
        b = select(dataobject.data, :birth)
        return want_star ? (b .!= 0) : (b .== 0)
    else
        throw(ArgumentError("projection parttypes=$(parttypes) needs a :family or :birth column to separate stars from DM; this dataset has neither."))
    end
end



"""
    projection(part::PartDataType, var::Symbol, unit::Symbol=:standard; kwargs...) -> PartMapsType
    projection(part::PartDataType, vars::Vector{Symbol}, units::Vector{Symbol}; kwargs...)
    projection(part::PartDataType, vars::Vector{Symbol}, unit::Symbol=:standard; kwargs...)

Project particles onto a map, along a box axis or along any line of sight.

The keywords of the grid method above apply, for the map grid, the region, the view, `fov` and
the output, with these differences:

- `binning::Symbol = :cic`: in an off-axis view a particle is shared among the four nearest pixels
  (`:cic`) or counted in one (`:ngp`); `:overlap` and `:exact` fall back to `:cic`. In a view
  along a box axis each particle counts in the pixel it lies in.
- `weighting::Symbol = :auto`: a symbol, not an array. `:auto` smooths gas that carries its own
  size (an `:hsml` or `:volume` column: SPH and moving-mesh codes) with `:sph`, and deposits all
  other particles with `:mass`, so the same call gives a smooth gas map on every code; Mera says
  once per session when it picks `:sph`. `:mass` or `:volume` deposit each particle at its
  position and weight the mean with that column; `:volume` needs particles that have one. For
  gas cells with a `:volume` (moving-mesh and SPH codes), `:sph` smears each over a
  kernel of size `sph_alpha`·(3V/4π)^⅓ (`sph_alpha = 2.5`), and `:voronoi` samples each line of
  sight through the nearest cell, with `nlos` samples. `:sph` also smooths stars, dark matter and
  tracers: over the length in their `:subfind_hsml` column, or else over the distance to their
  neighbours (`sph_neighbours`).
- `sph_kernel = :auto`: the kernel of `:sph`, a name (`:cubic`, the M4 spline of GADGET-2/3,
  `:quintic`, `:wendland2`, `:wendland4`, `:wendland6`) or an [`SPHKernel`](@ref), also one you
  define. `:auto` takes the kernel the run recorded (GADGET-4 writes it in its Config) and
  `:cubic` otherwise. Each particle is spread as the column through its kernel along the line of
  sight. Every kernel has the same support, so a stored smoothing length keeps its meaning, and
  the map keeps the mass with any of them.
- `sph_scale::Real = 1.0`: multiplies every smoothing length, whatever its source (`:hsml`,
  `:volume`, `:subfind_hsml` or the neighbours): above 1 a smoother map, below 1 a sharper one.
- `sph_neighbours::Int = 32`: how many neighbours set the length of particles that carry none.
- `mode::Symbol = :standard`: the weighted mean per pixel; `:sum` adds up the particles, so
  `projection(part, :mass, :Msol; mode=:sum)` is a mass map (not with `:voronoi`).
- `:rho` of particles that carry no density is `:sd` divided by the depth of the region, which `zrange`,
  `thickness` or `fov` set. In a tilted view the depth is the path through the middle of the region.
  Towards the edge of a tilted box the path is shorter, so the density is too low there. A slab with
  `thickness` has the same depth everywhere.
- `parttypes = [:all]`: `[:stars]` or `[:dm]` projects one family, which also sets the
  orientation of `:faceon`/`:edgeon`.
- `thickness`, `thickness_unit`, `offset`, `offset_unit`: project a slab of this depth about
  `center` (without one, about the middle of the box or of the ranges), moved along the line of
  sight by `offset`. Lengths are in `range_unit` unless they get their own unit. Particles have no
  `depth`, `split`, `refine` or `nmax`.
- `ref_time = info.time`: the time from which stellar ages are counted, in code units.

# Returns
A `PartMapsType` with the same fields as the grid result, and `ref_time`.

# Examples
```julia
julia> m = projection(part, :sd, :Msol_pc2; parttypes=[:stars], pxsize=[100, :pc],
                      center=[:bc], range_unit=:kpc);

julia> m = projection(part, :mass, :Msol; mode=:sum, pxsize=[1, :kpc]);   # mass per pixel

julia> m = projection(gas_cells, :sd; weighting=:sph, sph_alpha=4.0);     # smoother kernels
```

The `:sph` and `:voronoi` totals and their dependence on the frame are explained on the
Projections API page.
"""
function projection(   dataobject::PartDataType, vars::Array{Symbol,1};
                            parttypes::Array{Symbol,1}=[:all],
                            units::Array{Symbol,1}=[:standard],
                            lmax::Real=dataobject.lmax,
                            res::Union{Real, Missing}=missing,
                            pxsize::Array{<:Any,1}=[missing, missing],
                            mask=[false],
                            direction::Symbol=:z,
                            los::Union{Array{<:Real,1}, Nothing}=nothing,
                            up::Union{Array{<:Real,1}, Nothing}=nothing,
                            theta::Union{Real, Nothing}=nothing,
                            phi::Union{Real, Nothing}=nothing,
                            inclination::Union{Real, Nothing}=nothing,
                            azimuth::Union{Real, Nothing}=nothing,
                            position_angle::Union{Real, Nothing}=nothing,
                            axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                            angmom_radius=nothing,
                            angle_unit::Symbol=:deg,
                            binning::Symbol=:cic,
                            fov=nothing,
                            fov_unit::Symbol=:standard,
                            thickness=nothing, thickness_unit=nothing,
                            offset=nothing, offset_unit=nothing,
                            aperture::Symbol=:circle,
                            #plane_orientation::Symbol=:perpendicular,
                            weighting::Symbol=:auto,
                            sph_alpha::Real=2.5,
                            sph_kernel::Union{Symbol,SPHKernel}=:auto,
                            sph_scale::Real=1.0,
                            sph_neighbours::Int=32,
                            mode::Symbol=:standard,
                            nlos::Union{Nothing,Int}=nothing,
                            max_threads::Int=Threads.nthreads(),
                            xrange::Array{<:Any,1}=[missing, missing],
                            yrange::Array{<:Any,1}=[missing, missing],
                            zrange::Array{<:Any,1}=[missing, missing],
                            center::CenterType=[0., 0., 0.],
                            range_unit::Symbol=:standard,
                            data_center::CenterType=[missing, missing, missing],
                            data_center_unit::Symbol=:standard,
                            ref_time::Real=dataobject.info.time,
                            verbose::Bool=true,
                            show_progress::Bool=true,
                            myargs::ArgumentsType=ArgumentsType() )

    return   create_projection(   dataobject, vars, units=units,
                                parttypes=parttypes,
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
                                axis=axis, angmom_radius=angmom_radius,
                                angle_unit=angle_unit,
                                binning=binning,
                            fov=fov, fov_unit=fov_unit, aperture=aperture,
                            thickness=thickness, thickness_unit=thickness_unit,
                            offset=offset, offset_unit=offset_unit,
                                #plane_orientation=plane_orientation,
                                weighting=weighting, sph_alpha=sph_alpha, sph_kernel=sph_kernel, sph_scale=sph_scale, sph_neighbours=sph_neighbours, mode=mode,
                                nlos=nlos,
                                max_threads=max_threads,
                                xrange=xrange,
                                yrange=yrange,
                                zrange=zrange,
                                center=center,
                                range_unit=range_unit,
                                data_center=data_center,
                                data_center_unit=data_center_unit,
                                ref_time=ref_time,
                                verbose=verbose,
                                show_progress=show_progress,
                                myargs=myargs)
end


function projection(   dataobject::PartDataType, vars::Array{Symbol,1},
                            units::Array{Symbol,1};
                            parttypes::Array{Symbol,1}=[:all],
                            lmax::Real=dataobject.lmax,
                            res::Union{Real, Missing}=missing,
                            pxsize::Array{<:Any,1}=[missing, missing],
                            mask=[false],
                            direction::Symbol=:z,
                            los::Union{Array{<:Real,1}, Nothing}=nothing,
                            up::Union{Array{<:Real,1}, Nothing}=nothing,
                            theta::Union{Real, Nothing}=nothing,
                            phi::Union{Real, Nothing}=nothing,
                            inclination::Union{Real, Nothing}=nothing,
                            azimuth::Union{Real, Nothing}=nothing,
                            position_angle::Union{Real, Nothing}=nothing,
                            axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                            angmom_radius=nothing,
                            angle_unit::Symbol=:deg,
                            binning::Symbol=:cic,
                            fov=nothing,
                            fov_unit::Symbol=:standard,
                            thickness=nothing, thickness_unit=nothing,
                            offset=nothing, offset_unit=nothing,
                            aperture::Symbol=:circle,
                            #plane_orientation::Symbol=:perpendicular,
                            weighting::Symbol=:auto,
                            sph_alpha::Real=2.5,
                            sph_kernel::Union{Symbol,SPHKernel}=:auto,
                            sph_scale::Real=1.0,
                            sph_neighbours::Int=32,
                            mode::Symbol=:standard,
                            nlos::Union{Nothing,Int}=nothing,
                            max_threads::Int=Threads.nthreads(),
                            xrange::Array{<:Any,1}=[missing, missing],
                            yrange::Array{<:Any,1}=[missing, missing],
                            zrange::Array{<:Any,1}=[missing, missing],
                            center::CenterType=[0., 0., 0.],
                            range_unit::Symbol=:standard,
                            data_center::CenterType=[missing, missing, missing],
                            data_center_unit::Symbol=:standard,
                            ref_time::Real=dataobject.info.time,
                            verbose::Bool=true,
                            show_progress::Bool=true,
                            myargs::ArgumentsType=ArgumentsType() )

    return   create_projection(   dataobject, vars, units=units,
                                parttypes=parttypes,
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
                                axis=axis, angmom_radius=angmom_radius,
                                angle_unit=angle_unit,
                                binning=binning,
                            fov=fov, fov_unit=fov_unit, aperture=aperture,
                            thickness=thickness, thickness_unit=thickness_unit,
                            offset=offset, offset_unit=offset_unit,
                                #plane_orientation=plane_orientation,
                                weighting=weighting, sph_alpha=sph_alpha, sph_kernel=sph_kernel, sph_scale=sph_scale, sph_neighbours=sph_neighbours, mode=mode,
                                nlos=nlos,
                                max_threads=max_threads,
                                xrange=xrange,
                                yrange=yrange,
                                zrange=zrange,
                                center=center,
                                range_unit=range_unit,
                                data_center=data_center,
                                data_center_unit=data_center_unit,
                                ref_time=ref_time,
                                verbose=verbose,
                                show_progress=show_progress,
                                myargs=myargs)
end


function projection(   dataobject::PartDataType, var::Symbol;
                            parttypes::Array{Symbol,1}=[:all],
                            unit::Symbol=:standard,
                            lmax::Real=dataobject.lmax,
                            res::Union{Real, Missing}=missing,
                            pxsize::Array{<:Any,1}=[missing, missing],
                            mask=[false],
                            direction::Symbol=:z,
                            los::Union{Array{<:Real,1}, Nothing}=nothing,
                            up::Union{Array{<:Real,1}, Nothing}=nothing,
                            theta::Union{Real, Nothing}=nothing,
                            phi::Union{Real, Nothing}=nothing,
                            inclination::Union{Real, Nothing}=nothing,
                            azimuth::Union{Real, Nothing}=nothing,
                            position_angle::Union{Real, Nothing}=nothing,
                            axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                            angmom_radius=nothing,
                            angle_unit::Symbol=:deg,
                            binning::Symbol=:cic,
                            fov=nothing,
                            fov_unit::Symbol=:standard,
                            thickness=nothing, thickness_unit=nothing,
                            offset=nothing, offset_unit=nothing,
                            aperture::Symbol=:circle,
                            #plane_orientation::Symbol=:perpendicular,
                            weighting::Symbol=:auto,
                            sph_alpha::Real=2.5,
                            sph_kernel::Union{Symbol,SPHKernel}=:auto,
                            sph_scale::Real=1.0,
                            sph_neighbours::Int=32,
                            mode::Symbol=:standard,
                            nlos::Union{Nothing,Int}=nothing,
                            max_threads::Int=Threads.nthreads(),
                            xrange::Array{<:Any,1}=[missing, missing],
                            yrange::Array{<:Any,1}=[missing, missing],
                            zrange::Array{<:Any,1}=[missing, missing],
                            center::CenterType=[0., 0., 0.],
                            range_unit::Symbol=:standard,
                            data_center::CenterType=[missing, missing, missing],
                            data_center_unit::Symbol=:standard,
                            ref_time::Real=dataobject.info.time,
                            verbose::Bool=true,
                            show_progress::Bool=true,
                            myargs::ArgumentsType=ArgumentsType() )

    return   create_projection(   dataobject, [var], units=[unit],
                                parttypes=parttypes,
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
                                axis=axis, angmom_radius=angmom_radius,
                                angle_unit=angle_unit,
                                binning=binning,
                            fov=fov, fov_unit=fov_unit, aperture=aperture,
                            thickness=thickness, thickness_unit=thickness_unit,
                            offset=offset, offset_unit=offset_unit,
                                #plane_orientation=plane_orientation,
                                weighting=weighting, sph_alpha=sph_alpha, sph_kernel=sph_kernel, sph_scale=sph_scale, sph_neighbours=sph_neighbours, mode=mode,
                                nlos=nlos,
                                max_threads=max_threads,
                                xrange=xrange,
                                yrange=yrange,
                                zrange=zrange,
                                center=center,
                                range_unit=range_unit,
                                data_center=data_center,
                                data_center_unit=data_center_unit,
                                ref_time=ref_time,
                                verbose=verbose,
                                show_progress=show_progress,
                                myargs=myargs)
end



function projection(   dataobject::PartDataType, var::Symbol, unit::Symbol,;
                            parttypes::Array{Symbol,1}=[:all],
                            lmax::Real=dataobject.lmax,
                            res::Union{Real, Missing}=missing,
                            pxsize::Array{<:Any,1}=[missing, missing],
                            mask=[false],
                            direction::Symbol=:z,
                            los::Union{Array{<:Real,1}, Nothing}=nothing,
                            up::Union{Array{<:Real,1}, Nothing}=nothing,
                            theta::Union{Real, Nothing}=nothing,
                            phi::Union{Real, Nothing}=nothing,
                            inclination::Union{Real, Nothing}=nothing,
                            azimuth::Union{Real, Nothing}=nothing,
                            position_angle::Union{Real, Nothing}=nothing,
                            axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                            angmom_radius=nothing,
                            angle_unit::Symbol=:deg,
                            binning::Symbol=:cic,
                            fov=nothing,
                            fov_unit::Symbol=:standard,
                            thickness=nothing, thickness_unit=nothing,
                            offset=nothing, offset_unit=nothing,
                            aperture::Symbol=:circle,
                            #plane_orientation::Symbol=:perpendicular,
                            weighting::Symbol=:auto,
                            sph_alpha::Real=2.5,
                            sph_kernel::Union{Symbol,SPHKernel}=:auto,
                            sph_scale::Real=1.0,
                            sph_neighbours::Int=32,
                            mode::Symbol=:standard,
                            nlos::Union{Nothing,Int}=nothing,
                            max_threads::Int=Threads.nthreads(),
                            xrange::Array{<:Any,1}=[missing, missing],
                            yrange::Array{<:Any,1}=[missing, missing],
                            zrange::Array{<:Any,1}=[missing, missing],
                            center::CenterType=[0., 0., 0.],
                            range_unit::Symbol=:standard,
                            data_center::CenterType=[missing, missing, missing],
                            data_center_unit::Symbol=:standard,
                            ref_time::Real=dataobject.info.time,
                            verbose::Bool=true,
                            show_progress::Bool=true,
                            myargs::ArgumentsType=ArgumentsType() )

    return   create_projection(   dataobject, [var], units=[unit],
                                parttypes=parttypes,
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
                                axis=axis, angmom_radius=angmom_radius,
                                angle_unit=angle_unit,
                                binning=binning,
                            fov=fov, fov_unit=fov_unit, aperture=aperture,
                            thickness=thickness, thickness_unit=thickness_unit,
                            offset=offset, offset_unit=offset_unit,
                                #plane_orientation=plane_orientation,
                                weighting=weighting, sph_alpha=sph_alpha, sph_kernel=sph_kernel, sph_scale=sph_scale, sph_neighbours=sph_neighbours, mode=mode,
                                nlos=nlos,
                                max_threads=max_threads,
                                xrange=xrange,
                                yrange=yrange,
                                zrange=zrange,
                                center=center,
                                range_unit=range_unit,
                                data_center=data_center,
                                data_center_unit=data_center_unit,
                                ref_time=ref_time,
                                verbose=verbose,
                                show_progress=show_progress,
                                myargs=myargs)
end


function projection(   dataobject::PartDataType, vars::Array{Symbol,1}, unit::Symbol;
                            parttypes::Array{Symbol,1}=[:all],
                            lmax::Real=dataobject.lmax,
                            res::Union{Real, Missing}=missing,
                            pxsize::Array{<:Any,1}=[missing, missing],
                            mask=[false],
                            direction::Symbol=:z,
                            los::Union{Array{<:Real,1}, Nothing}=nothing,
                            up::Union{Array{<:Real,1}, Nothing}=nothing,
                            theta::Union{Real, Nothing}=nothing,
                            phi::Union{Real, Nothing}=nothing,
                            inclination::Union{Real, Nothing}=nothing,
                            azimuth::Union{Real, Nothing}=nothing,
                            position_angle::Union{Real, Nothing}=nothing,
                            axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                            angmom_radius=nothing,
                            angle_unit::Symbol=:deg,
                            binning::Symbol=:cic,
                            fov=nothing,
                            fov_unit::Symbol=:standard,
                            thickness=nothing, thickness_unit=nothing,
                            offset=nothing, offset_unit=nothing,
                            aperture::Symbol=:circle,
                            #plane_orientation::Symbol=:perpendicular,
                            weighting::Symbol=:auto,
                            sph_alpha::Real=2.5,
                            sph_kernel::Union{Symbol,SPHKernel}=:auto,
                            sph_scale::Real=1.0,
                            sph_neighbours::Int=32,
                            mode::Symbol=:standard,
                            nlos::Union{Nothing,Int}=nothing,
                            max_threads::Int=Threads.nthreads(),
                            xrange::Array{<:Any,1}=[missing, missing],
                            yrange::Array{<:Any,1}=[missing, missing],
                            zrange::Array{<:Any,1}=[missing, missing],
                            center::CenterType=[0., 0., 0.],
                            range_unit::Symbol=:standard,
                            data_center::CenterType=[missing, missing, missing],
                            data_center_unit::Symbol=:standard,
                            ref_time::Real=dataobject.info.time,
                            verbose::Bool=true,
                            show_progress::Bool=true,
                            myargs::ArgumentsType=ArgumentsType() )

    return   create_projection(   dataobject, vars, units=fill(unit, length(vars)),
                                parttypes=parttypes,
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
                                axis=axis, angmom_radius=angmom_radius,
                                angle_unit=angle_unit,
                                binning=binning,
                            fov=fov, fov_unit=fov_unit, aperture=aperture,
                            thickness=thickness, thickness_unit=thickness_unit,
                            offset=offset, offset_unit=offset_unit,
                                #plane_orientation=plane_orientation,
                                weighting=weighting, sph_alpha=sph_alpha, sph_kernel=sph_kernel, sph_scale=sph_scale, sph_neighbours=sph_neighbours, mode=mode,
                                nlos=nlos,
                                max_threads=max_threads,
                                xrange=xrange,
                                yrange=yrange,
                                zrange=zrange,
                                center=center,
                                range_unit=range_unit,
                                data_center=data_center,
                                data_center_unit=data_center_unit,
                                ref_time=ref_time,
                                verbose=verbose,
                                show_progress=show_progress,
                                myargs=myargs)
end


function create_projection(   dataobject::PartDataType, vars::Array{Symbol,1};
                            parttypes::Array{Symbol,1}=[:all],
                            units::Array{Symbol,1}=[:standard],
                            lmax::Real=dataobject.lmax,
                            res::Union{Real, Missing}=missing,
                            pxsize::Array{<:Any,1}=[missing, missing],
                            mask=[false],
                            direction::Symbol=:z,
                            los::Union{Array{<:Real,1}, Nothing}=nothing,
                            up::Union{Array{<:Real,1}, Nothing}=nothing,
                            theta::Union{Real, Nothing}=nothing,
                            phi::Union{Real, Nothing}=nothing,
                            inclination::Union{Real, Nothing}=nothing,
                            azimuth::Union{Real, Nothing}=nothing,
                            position_angle::Union{Real, Nothing}=nothing,
                            axis::Union{Symbol, Array{<:Real,1}, Nothing}=nothing,
                            angmom_radius=nothing,
                            angle_unit::Symbol=:deg,
                            binning::Symbol=:cic,
                            fov=nothing,
                            fov_unit::Symbol=:standard,
                            thickness=nothing, thickness_unit=nothing,
                            offset=nothing, offset_unit=nothing,
                            aperture::Symbol=:circle,
                            #plane_orientation::Symbol=:perpendicular,
                            weighting::Symbol=:auto,
                            sph_alpha::Real=2.5,
                            sph_kernel::Union{Symbol,SPHKernel}=:auto,
                            sph_scale::Real=1.0,
                            sph_neighbours::Int=32,
                            mode::Symbol=:standard,
                            nlos::Union{Nothing,Int}=nothing,
                            max_threads::Int=Threads.nthreads(),
                            xrange::Array{<:Any,1}=[missing, missing],
                            yrange::Array{<:Any,1}=[missing, missing],
                            zrange::Array{<:Any,1}=[missing, missing],
                            center::CenterType=[0., 0., 0.],
                            range_unit::Symbol=:standard,
                            data_center::CenterType=[missing, missing, missing],
                            data_center_unit::Symbol=:standard,
                            _fov_half=nothing,       # internal: fixed frame half-width from `fov`
                            ref_time::Real=dataobject.info.time,
                            verbose::Bool=true,
                            show_progress::Bool=true,
                            myargs::ArgumentsType=ArgumentsType() )



    # take values from myargs if given
    if !(myargs.pxsize === missing) && isequal(pxsize, [missing, missing]) pxsize = myargs.pxsize end
    if !(myargs.res === missing) && isequal(res, missing) res = myargs.res end
    if !(myargs.lmax === missing) && isequal(lmax, dataobject.lmax) lmax = myargs.lmax end
    if !(myargs.direction === missing) && isequal(direction, :z) direction = myargs.direction end
    if !(myargs.los === missing) && isequal(los, nothing) los = myargs.los end
    if !(myargs.up === missing) && isequal(up, nothing) up = myargs.up end
    if !(myargs.theta === missing) && isequal(theta, nothing) theta = myargs.theta end
    if !(myargs.phi === missing) && isequal(phi, nothing) phi = myargs.phi end
    if !(myargs.angle_unit === missing) && isequal(angle_unit, :deg) angle_unit = myargs.angle_unit end
    if !(myargs.binning === missing) && isequal(binning, :cic) binning = myargs.binning end
    if !(myargs.inclination === missing) && isequal(inclination, nothing) inclination = myargs.inclination end
    if !(myargs.azimuth === missing) && isequal(azimuth, nothing) azimuth = myargs.azimuth end
    if !(myargs.position_angle === missing) && isequal(position_angle, nothing) position_angle = myargs.position_angle end
    if !(myargs.axis === missing) && isequal(axis, nothing) axis = myargs.axis end
    if !(myargs.thickness === missing) && isequal(thickness, nothing) thickness = myargs.thickness end
    if !(myargs.xrange === missing) && isequal(xrange, [missing, missing]) xrange = myargs.xrange end
    if !(myargs.yrange === missing) && isequal(yrange, [missing, missing]) yrange = myargs.yrange end
    if !(myargs.zrange === missing) && isequal(zrange, [missing, missing]) zrange = myargs.zrange end
    if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
    if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
    if !(myargs.data_center === missing) && isequal(data_center, [missing, missing, missing]) data_center = myargs.data_center end
    if !(myargs.data_center_unit === missing) && isequal(data_center_unit, :standard) data_center_unit = myargs.data_center_unit end
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end
    if !(myargs.show_progress === missing) && isequal(show_progress, true) show_progress = myargs.show_progress end

    verbose = Mera.checkverbose(verbose)
    show_progress = Mera.checkprogress(show_progress)

    # A unit of the wrong dimension and empty data fail here, before any work.
    units = _check_projection_units(dataobject, vars, units)
    _check_projection_not_empty(dataobject, "particles")

    # Camera-plane field of view, exactly as for the grid projection: a cubic world-space window
    # is not rotation-invariant, so `fov` selects a SPHERE instead and the frame is fixed at every
    # viewing angle. Points carry no footprint, so only the framing differs here, not the deposit.
    if fov !== nothing
        # a mask applies to the object the caller holds, so filter first and cut the sphere out of
        # the filtered data; passing it to the inner call instead gives it the wrong length
        premasked, inner_mask = _fov_premask(dataobject, mask)
        src, win, fov_code, rsel = _fov_selection(premasked, fov, fov_unit, aperture, center)
        # the frame half-width in code units, so the inner call can hold the frame fixed
        fov_half = rsel / (fov_unit === :standard ? 1.0 / dataobject.boxlen :
                                                    getunit(dataobject.info, :length, fov_unit))
        m = create_projection(src, vars; parttypes=parttypes, units=units, lmax=lmax, res=res,
                              pxsize=pxsize, mask=inner_mask, direction=direction, los=los, up=up,
                              theta=theta, phi=phi, inclination=inclination, azimuth=azimuth,
                              position_angle=position_angle, axis=axis, angle_unit=angle_unit,
                              angmom_radius=angmom_radius,
                              binning=binning, weighting=weighting, sph_alpha=sph_alpha, sph_kernel=sph_kernel, sph_scale=sph_scale, sph_neighbours=sph_neighbours, mode=mode, nlos=nlos,
                              thickness=thickness, thickness_unit=thickness_unit,
                              offset=offset, offset_unit=offset_unit,
                              max_threads=max_threads, xrange=win, yrange=win,
                              zrange=win, center=center, range_unit=fov_unit,
                              data_center=data_center, data_center_unit=data_center_unit,
                              ref_time=ref_time, verbose=verbose, show_progress=show_progress,
                              _fov_half=fov_half)
        aperture === :square && _rotseq_crop_square!(m, fov_code)
        return m
    end

    printtime("", verbose)
    boxlen = dataobject.boxlen
    selected_vars = deepcopy(vars)
    #ranges = [xrange[1],xrange[1],yrange[1],yrange[1],zrange[1],zrange[1]]
    scale = dataobject.scale
    nvarh = dataobject.info.nvarh
    if res === missing res = 2^lmax end
    if !(pxsize[1] === missing)
        px_unit = 1. # :standard
        if length(pxsize) != 1
            if !(pxsize[2] === missing) 
                if pxsize[2] != :standard 
                    px_unit = getunit(dataobject.info, :length, pxsize[2])
                end
            end
        end
        pxsize[1] > 0 || throw(ArgumentError("pxsize must be a positive length, got $(pxsize[1])"))
        px_scale = pxsize[1] / px_unit
        res = boxlen/px_scale
    end
    res = _pixels_along_box(res, dataobject) # be sure to have Integer

    # a dispersion is made from the maps of its velocity and of that velocity squared
    for σ in intersect(vars, _SIGMA_NAMES), v in _SIGMA_TO_V[σ]
        v in selected_vars || push!(selected_vars, v)
    end

    # A hydro cell has a volume, so :mass is an extensive map there and the pixels sum to the total
    # mass. A particle has none, so :mass falls through to the generic branch and returns the
    # mass-weighted mean PARTICLE mass in the pixel. Summing that map gives a number that means
    # nothing and that drifts with the pixel size, which looks like a conservation failure. The
    # conserving map for points is :sd. Say so once, rather than letting the user find out from a
    # broken budget.
    if :mass in selected_vars
        mode === :sum || hint(:particle_mass_not_extensive,
             "projection(particles, :mass) is a mean, not a sum.",
             "On cell data :mass is extensive and the map sums to the total mass.",
             "A particle has no volume, so this map holds the mass-weighted mean particle mass.",
             "For the total mass in each pixel, ask for it:",
             "    projection(part, :mass, :Msol; mode=:sum)      # sums to the total",
             "or use :sd and multiply by the pixel area:",
             "    sum(p.maps[:sd]) * (p.pixsize * p.scale.pc)^2   # Msol, from :Msol_pc2";
             verbose=verbose)
    end
    weighting === :auto && (weighting = _auto_particle_weighting(dataobject; verbose=verbose))
    weighting in (:mass, :volume, :sph, :voronoi) || throw(ArgumentError("projection (particles): unsupported weighting=$(weighting); use :auto (default), :mass, :volume, :sph, or :voronoi."))
    (isfinite(sph_alpha) && sph_alpha > 0) || throw(ArgumentError("projection (particles): sph_alpha must be a positive number, got $(sph_alpha)."))
    (isfinite(sph_scale) && sph_scale > 0) || throw(ArgumentError("projection (particles): sph_scale must be a positive number, got $(sph_scale)."))
    sph_neighbours >= 1 || throw(ArgumentError("projection (particles): sph_neighbours must be at least 1, got $(sph_neighbours)."))
    sph_kernel_note = sph_kernel !== :auto ? "  (sph_kernel=)" :
        _recorded_sph_kernel(dataobject.info) === nothing ?
            "  (the run records none, so Mera uses cubic)" : "  (as the run records it)"
    sph_kernel === :auto && (sph_kernel = _run_sph_kernel(dataobject.info))
    sph_kernel = _sph_kernel(sph_kernel)
    _column_table(sph_kernel)               # a bad kernel fails here, before any work
    mode in (:standard, :sum) || throw(ArgumentError(
        "projection (particles): mode must be :standard (weighted mean) or :sum (per-pixel " *
        "total), got :$mode"))
    (weighting === :voronoi && mode === :sum) && throw(ArgumentError(
        "projection (particles): mode=:sum adds up particles, and weighting=:voronoi samples cells " *
        "along each line of sight instead. Use weighting=:sph or :mass."))
    (weighting === :voronoi && !(:volume in colnames(dataobject.data))) && throw(ArgumentError(
        "projection (particles): weighting=:voronoi needs a :volume column (AREPO/GADGET gas): it gives " *
        "each point to the cell of the nearest generator, and particles without a volume own no cell. " *
        "Use weighting=:mass or :sph."))
    if weighting === :mass
        :mass in colnames(dataobject.data) ||
            error("""[Mera]: For mass weighting variable "mass" is necessary.""")
        # :sd comes along, unless only maps of the pixel's own place are asked for
        !(:sd in selected_vars) && checkformaps(selected_vars, collect(_PIXEL_MAPS)) && push!(selected_vars, :sd)
    end


    # convert given ranges and print overview on screen
    ranges = Mera.prepranges(dataobject.info,range_unit, verbose, xrange, yrange, zrange, center, dataranges=dataobject.ranges)

    data_centerm = Mera.prepdatacenter(dataobject.info, center, range_unit, data_center, data_center_unit)

    # `parttypes` (stars or dark matter) becomes a mask, combined with the one the user gave
    ptsel = _parttype_select(dataobject, parttypes)
    if ptsel !== nothing
        if length(mask) > 1
            length(mask) == length(ptsel) || error("[Mera] ", now(), " : array-mask length: $(length(mask)) does not match with data-table length: $(length(ptsel))")
            mask = collect(Bool, mask) .& ptsel
        else
            mask = ptsel
        end
    end

    slab = _particle_slab(dataobject.info, thickness, thickness_unit, offset, offset_unit, range_unit)
    cut_center = _cut_center(dataobject.info, center, range_unit, ranges)
    if is_offaxis(los=los, theta=theta, phi=phi, inclination=inclination, azimuth=azimuth, axis=axis, position_angle=position_angle, direction=direction)
        return projection_offaxis_particles(dataobject, selected_vars, units, res, weighting,
                                            ranges, data_centerm, range_unit, mask,
                                            los, up, theta, phi, inclination, azimuth, position_angle, axis, angle_unit, binning, direction,
                                            boxlen, dataobject.lmin, lmax, scale, ref_time, verbose, nlos, max_threads;
                                            slab=slab, cut_center=cut_center,
                                            axes_origin=_axes_origin(data_center, data_centerm, cut_center),
                                            angmom_radius=angmom_radius, mode=mode,
                                            fov_half=_fov_half, sph_alpha=sph_alpha, sph_kernel=sph_kernel,
                                            sph_scale=sph_scale, sph_neighbours=sph_neighbours,
                                            sph_kernel_note=sph_kernel_note)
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

    # :npart is filled by the off-axis deposit, which this path does not use. Here it is a column
    # of ones going through the mass-weighted branch, so it came back as a map of ones that looks
    # like a count. The hydro path already refuses :ncell for the same reason; do the same.
    (:npart in selected_vars) && throw(ArgumentError(
        ":npart counts what the OFF-AXIS deposit put in each pixel and is not available on the " *
        "axis-aligned path. Give a view (los=, inclination=, azimuth=, or direction=:faceon/:edgeon) " *
        "to get it."))

    return _particle_maps_along_axis(dataobject, selected_vars, units, res, lmax, direction,
                                     ranges, data_centerm, mask;
                                     slab=slab, cut_center=cut_center, weighting=weighting, mode=mode, nlos=nlos,
                                     sph_alpha=sph_alpha, sph_scale=sph_scale, sph_neighbours=sph_neighbours,
                                     sph_kernel=sph_kernel, sph_kernel_note=sph_kernel_note,
                                     ref_time=ref_time, max_threads=max_threads,
                                     verbose=verbose, show_progress=show_progress)
end

# The slab along the line of sight that `thickness` and `offset` describe: how far its middle lies from
# `center`, and its depth, in code units. A cutting plane through POINT particles catches nothing: a
# particle has no extent, so a plane is empty by construction. The useful analogue is a projection of a
# slab, which `offset` moves the same way as it moves the plane of `slice`.
function _particle_slab(info, thickness, thickness_unit, offset, offset_unit, range_unit::Symbol)
    if thickness === nothing
        offset === nothing || throw(ArgumentError(
            "projection: `offset` moves the slab that `thickness` cuts out of the particles, so it needs `thickness` too."))
        return (offset=0.0, depth=Inf)
    end
    thickness > 0 || throw(ArgumentError(
        "projection: `thickness` must be positive; a slab without a depth through point particles is " *
        "empty by construction. Got $thickness"))
    code(length, unit) = (unit = something(unit, range_unit); unit === :standard ? length * info.boxlen : length / getunit(info, :length, unit))
    return (offset=float(code(something(offset, 0.0), offset_unit)), depth=float(code(thickness, thickness_unit)))
end

# The quantities that a particle map treats in their own way
const _SURFACE_DENSITY = (:sd, :Σ, :surfacedensity)
const _DENSITY         = (:density, :rho, :ρ)

# One view of particles: how they reach its pixels, and how their values are read. Views along a box
# axis and off-axis views fill it in their own way and share everything that follows.
struct _ParticleView{D,C,Q,S,A}
    deposit::D          # a weight per particle -> its sum in each pixel
    cells::C            # a quantity per particle -> (∫ρ dl, ∫ρq dl) through the moving-mesh cells
    quantity::Q         # the name of a quantity -> its value per particle
    column::S           # the name of a stored column -> its value per particle
    divide::A           # two sums per pixel -> their ratio, the mean
    names               # the stored columns
    weighting::Symbol
    mode::Symbol
    area::Float64       # of a pixel, in code units
    depth::Float64      # of the region along the line of sight, in code units
    sums::Dict{Symbol,Matrix{Float64}}      # the mass and the volume in each pixel, once per view
end

_ParticleView(deposit, cells, quantity, column, divide, names, weighting, mode, area, depth) =
    _ParticleView(deposit, cells, quantity, column, divide, names, weighting, mode, area, depth,
                  Dict{Symbol,Matrix{Float64}}())

_deposited(view, name) = get!(() -> view.deposit(_weights(view, name)), view.sums, name)

# The masses or the volumes. Stars and dark matter in a file of a moving mesh have no volume (NaN) and
# do not count in a mean over the volume. Of a cell that a region cuts only the part inside counts.
function _weights(view, name)
    w = view.column(name)
    name === :volume && (w = ifelse.(isnan.(w), 0.0, w))
    return :fraction in view.names ? w .* view.column(:fraction) : w
end

# The word for `maps_mode`
_map_mode(view) = view.weighting === :mass ? :mass_weighted : view.weighting === :volume ? :volume_weighted : view.weighting

# One map in code units, and the word for `maps_mode`: the mass per area, the mass per volume, the sum
# of a quantity, or its weighted mean.
#
# A particle has no volume. Its density is the mass in the pixel over the pixel area and the depth of the
# region. Gas that stores a density and is spread over its own size gives the mean of that density instead.
function _particle_map(view::_ParticleView, v::Symbol)
    smooth = view.weighting === :sph || view.weighting === :voronoi
    if v in _SURFACE_DENSITY
        view.weighting === :voronoi && return first(view.cells(nothing)), :voronoi
        return _deposited(view, :mass) ./ view.area, _map_mode(view)
    elseif v in _DENSITY && !(smooth && :rho in view.names)
        return _deposited(view, :mass) ./ (view.area * view.depth), _map_mode(view)
    elseif view.mode === :sum
        return view.deposit(view.quantity(v)), :sum
    end
    return _particle_mean(view, v, view.quantity(v)), _map_mode(view)
end

# The mean of the values `q` in each pixel, weighted with the mass or the volume of the particles
function _particle_mean(view::_ParticleView, v::Symbol, q)
    if view.weighting === :voronoi
        Σ, Σq = view.cells(q)
        return Σq ./ Σ
    end
    weight = view.weighting === :volume ? :volume : :mass
    weight in view.names || throw(ArgumentError(
        "projection (particles): weighting=:$(view.weighting) on '$v' needs a :$weight column" *
        (weight === :volume ? " (e.g. AREPO/GADGET gas); use weighting=:mass for particles without one." : ".")))
    w = _weights(view, weight)
    return view.divide(view.deposit(ifelse.(w .== 0, 0.0, q .* w)), _deposited(view, weight))
end

# The mean velocity along a camera axis, or its spread; `u` is that velocity of every particle
function _camera_map(view::_ParticleView, v::Symbol, u)
    mean = _particle_mean(view, v, u)
    v in (:vlos, :vcamx, :vcamy) && return mean, _map_mode(view)
    view.weighting === :voronoi && throw(ArgumentError(
        "projection (particles): :$v is not available with weighting=:voronoi; " *
        "use weighting=:sph or :mass for velocity dispersions."))
    return _spread(mean, _particle_mean(view, v, u .^ 2)), _map_mode(view)
end

# Clamped at zero: round-off can leave -1e-19 in a pixel with a single particle, and its root is NaN
_spread(mean, mean_of_squares) = sqrt.(max.(mean_of_squares .- mean .^ 2, 0.0))

# All maps of one view, with their units and the words for `maps_mode`. With `keep_going` a quantity
# that these particles do not have gives NaN and a warning, so that the other maps of the call are not
# lost. A name that Mera does not know is a mistake in the call and stops it.
function _particle_maps(view::_ParticleView, dataobject, selected_vars, units, npixels::NTuple{2,Int};
                        camera_velocity=nothing, keep_going::Bool=false, verbose::Bool=false, show_progress::Bool=false)
    maps = SortedDict(); maps_unit = SortedDict(); maps_mode = SortedDict()
    means = Dict{Symbol,Matrix{Float64}}()                      # in code units, for the dispersions
    failed = Symbol[]
    function store!(v, m, how)
        factor, unit_name = _map_unit(dataobject, v, selected_vars, units)
        maps[v] = m .* factor; maps_unit[v] = unit_name; maps_mode[v] = how
    end
    function attempt(make, v, what)
        keep_going || return make()
        try
            make()
        catch e
            (e isa InterruptException || !_is_quantity(dataobject, v)) && rethrow()
            push!(failed, v)
            # the message, not only its type: a refusal is mostly a mistake with a known fix
            println("[Mera][projection_particles] Warning: Failed to $what '$v'. Inserting NaN map.\n  ",
                    first(split(sprint(showerror, e), "\n")))
            maps[v] = fill(NaN, npixels); maps_unit[v] = :unknown; maps_mode[v] = :failed
        end
    end

    dispersions  = intersect(selected_vars, _SIGMA_NAMES)
    needed_means = Set(v for σ in dispersions for v in _SIGMA_TO_V[σ])
    for v in _progress_loop(selected_vars, show_progress)
        (v in _SIGMA_NAMES || v in _PIXEL_MAPS || v === :npart) && continue
        attempt(v, "project variable") do
            m, how = v in _CAM_KINEMATICS ? _camera_map(view, v, camera_velocity(v)) : _particle_map(view, v)
            v in needed_means && (means[v] = how === :sum ? _particle_mean(view, v, view.quantity(v)) : m)
            store!(v, m, how)
        end
    end
    # A dispersion is a width, so it is made from the weighted MEANS of v and v², also with mode=:sum
    for σ in dispersions
        attempt(σ, "compute velocity dispersion") do
            v, v2 = _SIGMA_TO_V[σ]
            haskey(means, v) && haskey(means, v2) ||
                error("Missing velocity component maps for dispersion calculation.")
            store!(σ, _spread(means[v], means[v2]), _map_mode(view))
        end
    end
    (isempty(failed) || !verbose) ||
        println("[Mera][projection_particles] Summary: $(length(failed)) variable(s) failed during projection: $failed")
    return maps, maps_unit, maps_mode
end

# ∫ρ dl and ∫ρq dl through the moving-mesh cells for every pixel, where `q` is a quantity per particle
# (`nothing`: only the first). `a` and `b` are the positions in the image, `z` those along the line of
# sight, which runs from `from` to `to`; `box` as in `_voronoi_los`.
#
# The step along the line follows the STRUCTURE it crosses, not the pixel. A step of one pixel walks
# straight over whole cells wherever cells are smaller than a pixel, and how often it does depends on
# how the line runs through the mesh: the total changed by about 8 % with the viewing angle. Half the
# median cell size samples every cell the line passes through.
function _voronoi_columns(q, dataobject, a, b, z, column, names, edges_a, edges_b, from::Real, to::Real;
                          pixsize::Real, box=nothing, nlos, max_threads::Int, verbose::Bool)
    owner = _valid_length.(column(:volume))                 # stars and dark matter have no volume
    V, ρ  = column(:volume)[owner], column(:rho)[owner]
    :fraction in names && (ρ = ρ .* column(:fraction)[owner])                   # of a cut cell the part inside
    reach = _voronoi_reach(V, _cells_fill_region(dataobject), dataobject.boxlen)
    n = nlos === nothing ? clamp(round(Int, (to - from) / min(pixsize, 0.5 * median(V)^(1/3))), 1, 4096) : max(1, nlos)
    verbose && println("Voronoi LOS samples (nlos): ", n, nlos === nothing ? "" : " (set by keyword)")
    return _voronoi_los(a[owner], b[owner], z[owner], ρ, q === nothing ? ρ : q[owner], reach,
                        edges_a, edges_b, from, to, n; max_threads=max_threads, box=box)
end

# Particle maps along a box axis. Each particle counts in the pixel it lies in, or its kernel spreads
# it over several.
function _particle_maps_along_axis(dataobject::PartDataType, selected_vars::Vector{Symbol}, units, res::Int,
                                   lmax::Real, direction::Symbol, ranges, data_centerm, mask;
                                   slab, cut_center, weighting::Symbol, mode::Symbol, nlos,
                                   sph_alpha::Real, sph_scale::Real, sph_neighbours::Int, sph_kernel::SPHKernel, sph_kernel_note::AbstractString,
                                   ref_time::Real, max_threads::Int, verbose::Bool, show_progress::Bool)
    boxlen  = dataobject.boxlen
    pixsize = boxlen / res                                                  # in code units
    if verbose
        println("Effective resolution: $res^2")
        px_val, px_unit = humanize(pixsize, dataobject.scale, 3, "length")
        println("Pixel size: $px_val [$px_unit]")
        pxmin = _particle_resolution(dataobject)
        if pxmin !== nothing
            pxmin_val, pxmin_unit = humanize(pxmin[1], dataobject.scale, 3, "length")
            println("Simulation min.: $pxmin_val [$pxmin_unit]$(pxmin[2])")
        end
        weighting === :sph && _print_sph_setup(dataobject.data, sph_kernel, sph_kernel_note, pixsize;
                                               α=sph_alpha, scale=sph_scale, neighbours=sph_neighbours)
        println()
    end

    # The image axes a and b, and the line of sight l. The window is the range rounded outwards to
    # whole pixels, and the bins are exactly these pixels.
    a, b, l = direction === :z ? (1, 2, 3) : direction === :y ? (1, 3, 2) : (2, 3, 1)
    first_edge(k) = floor(Int, ranges[2k-1] * res)
    last_edge(k)  = ceil(Int, ranges[2k] * res)
    edges(k) = range(first_edge(k), stop=last_edge(k), length=last_edge(k) - first_edge(k) + 1) ./ res .* boxlen
    edges_a, edges_b = edges(a), edges(b)
    npixels = (length(edges_a) - 1, length(edges_b) - 1)
    _check_map_size(npixels..., pixsize, dataobject)
    extent  = [first_edge(a), last_edge(a), first_edge(b), last_edge(b)] .* boxlen ./ res
    extent_center = extent .- data_centerm[[a, a, b, b]] .* boxlen
    # along the line of sight: the range, and the slab of `thickness` in it
    middle = cut_center[l] * boxlen + slab.offset
    from = max(ranges[2l-1] * boxlen, middle - slab.depth / 2)
    to   = min(ranges[2l] * boxlen, middle + slab.depth / 2)

    # the particles inside these limits and the mask
    position = (:x, :y, :z)
    all_columns = IndexedTables.columns(dataobject.data)
    inside(k, low, high) = low .<= getproperty(all_columns, position[k]) .<= high
    keep = inside(a, ranges[2a-1] * boxlen, ranges[2a] * boxlen) .&
           inside(b, ranges[2b-1] * boxlen, ranges[2b] * boxlen) .& inside(l, from, to)
    if length(mask) > 1
        length(mask) == length(keep) || error("[Mera] ", now(), " : array-mask length: $(length(mask)) does not match with data-table length: $(length(keep))")
        keep .&= collect(Bool, mask)
        verbose && println(":mask provided by function\n")
    end
    particles = _subset_table(dataobject.data, keep)
    names     = propertynames(particles.columns)
    column(name) = select(particles, name)
    quantity(v)  = getvar(dataobject, v, filtered_db=particles, center=data_centerm, ref_time=ref_time)

    pa, pb = column(position[a]), column(position[b])
    smoothing = weighting === :sph ?
        _sph_smoothing_lengths(names, column, pixsize; α=sph_alpha, scale=sph_scale, neighbours=sph_neighbours) : nothing
    deposit(w) = weighting === :sph ?
        _sph_deposit(pa, pb, w, smoothing, edges_a, edges_b; max_threads=max_threads, kernel=sph_kernel) :
        _hist2d(pa, pb, w, edges_a, edges_b, :left; max_threads=max_threads).weights
    cells(q) = _voronoi_columns(q, dataobject, pa, pb, column(position[l]), column, names, edges_a, edges_b, from, to;
                                pixsize=pixsize, nlos=nlos, max_threads=max_threads, verbose=verbose)
    divide(sums, weights) = sums ./ weights                                 # NaN in a pixel without particles

    view = _ParticleView(deposit, cells, quantity, column, divide, names, weighting, mode, pixsize^2, to - from)
    maps, maps_unit, maps_mode = _particle_maps(
        view, dataobject, selected_vars, units, npixels; verbose=verbose, show_progress=show_progress,
        keep_going=!(lowercase(get(ENV, "MERA_PROJECTION_STRICT", "false")) in ("1", "true", "yes")))
    for v in intersect(selected_vars, _PIXEL_MAPS)
        maps[v], maps_unit[v] = _pixel_map(v, dataobject, selected_vars, units, extent_center, pixsize, npixels)
        maps_mode[v] = :nothing
    end

    ratio = (extent[2] - extent[1]) / (extent[4] - extent[3])
    return PartMapsType(maps, maps_unit, SortedDict(), maps_mode, lmax, dataobject.lmin, lmax, ref_time, ranges,
                        extent, extent_center, ratio, res, pixsize, boxlen, dataobject.scale, dataobject.info)
end


# =====================================================================================
#  Off-axis particle projection: any line of sight
# -------------------------------------------------------------------------------------
#  Particles are points (no cell footprint), so the rotated positions are deposited with the fast
#  CIC/NGP kernel; `binning=:overlap` and `:exact` (cell footprints) fall back to :cic. What a map
#  holds is decided by the same function as for a view along a box axis (`_particle_map`).
# =====================================================================================
function projection_offaxis_particles(dataobject, selected_vars, units, res, weighting,
                                       ranges, data_centerm, range_unit, mask,
                                       los, up, theta, phi, inclination, azimuth, position_angle, axis, angle_unit, binning, direction,
                                       boxlen, lmin, lmax, scale, ref_time, verbose, nlos=nothing, max_threads=Threads.nthreads();
                                       slab, cut_center, axes_origin, angmom_radius=nothing, mode::Symbol=:standard,
                                       fov_half=nothing, sph_alpha::Real=2.5, sph_kernel::Union{Symbol,SPHKernel}=:cubic,
                                       sph_scale::Real=1.0, sph_neighbours::Int=32,
                                       sph_kernel_note::AbstractString="")

    # Radius and angle maps stay axis-only: they describe the pixel's own geometry, and an
    # off-axis pixel is a slanted column with no single radius. Dispersions are different: each
    # is built from two ordinary getvar fields that project like any other scalar.
    for v in selected_vars
        v in _PIXEL_MAPS &&
            error("projection: off-axis particle projection does not support the map-only " *
                  "variable :$v: it is a property of the pixel's own geometry, and an off-axis " *
                  "pixel is a slanted column with no single value. Use direction=:x/:y/:z.")
    end
    # Points have no footprint, so the two footprint kernels have nothing to integrate over and
    # fall back to :cic. That is the right physics, but it used to happen silently: a caller asking
    # for :exact got :cic and was told nothing, while the tutorial listed all four as if they
    # applied. Say so once per session instead.
    bin = binning
    if binning === :overlap || binning === :exact
        bin = :cic
        hint(:particle_binning_footprint,
             "binning=:$binning has no meaning for point particles; using :cic.",
             ":overlap and :exact integrate a cell's footprint over the pixels it covers.",
             "A particle is a point: it has no footprint, so there is nothing to integrate.",
             "Use :cic (default, bilinear) or :ngp (nearest pixel) to say which you meant.";
             verbose=verbose)
    end
    if !(bin in (:cic, :ngp))
        throw(ArgumentError("binning must be :cic, :ngp, :overlap or :exact, got :$binning"))
    end

    # --- camera orientation ---
    Lvec = nothing
    if direction === :faceon || direction === :edgeon || axis === :angmom || axis === :L
        # The camera must be set by the SAME particles that get drawn. `parttypes` and any user
        # mask are already folded into `mask` by the caller, so orienting on the unmasked object
        # would point `parttypes=[:dm], :faceon` at the stars as well as the dark matter.
        # `data_centerm` is already resolved to the box's fractional units, so the centre is read
        # as :standard while a bare `angmom_radius` still means the projection's `range_unit`.
        Lvec = angmom(dataobject; center=data_centerm, range_unit=:standard,
                      radius=angmom_radius, radius_unit=range_unit, ref_time=ref_time,
                      mask=(length(mask) > 1 ? collect(Bool.(mask)) : nothing))
    end
    losv, uph = resolve_los(los=los, theta=theta, phi=phi, direction=direction,
                            inclination=inclination, azimuth=azimuth,
                            axis=axis, angle_unit=angle_unit, up=up, L=Lvec)
    # position_angle = image roll about the line of sight (sky position angle / camera roll)
    roll = position_angle === nothing ? 0.0 : float(position_angle) * _angle_factor(angle_unit)
    cam_right, cam_up, cam_w = build_camera_basis(losv, uph; roll=roll)

    # --- centred physical positions (code units), pivot = box centre ---
    pivot = [ (ranges[1]+ranges[2])/2, (ranges[3]+ranges[4])/2, (ranges[5]+ranges[6])/2 ]
    px = getvar(dataobject, :x, center=pivot)
    py = getvar(dataobject, :y, center=pivot)
    pz = getvar(dataobject, :z, center=pivot)
    x_cam = px .* cam_right[1] .+ py .* cam_right[2] .+ pz .* cam_right[3]
    y_cam = px .* cam_up[1]    .+ py .* cam_up[2]    .+ pz .* cam_up[3]
    z_cam = px .* cam_w[1]     .+ py .* cam_w[2]     .+ pz .* cam_w[3]

    npart = length(x_cam)
    sel = trues(npart)
    if length(mask) > 1
        length(mask) == npart || error("[Mera]: mask length $(length(mask)) ≠ particle count $npart")
        sel = collect(Bool.(mask))
    end
    # `z_cam` is measured from the pivot, the middle of the ranges, and the slab from `center`
    middle = sum((cut_center .- pivot) .* cam_w) * boxlen + slab.offset
    isfinite(slab.depth) && (sel = sel .& (abs.(z_cam .- middle) .<= slab.depth / 2))
    # subregion clip on WORLD coords (px,py,pz about the sub-box-centre pivot), NOT the rotated camera
    # coords: clipping a rotated coord (x_cam/y_cam/z_cam) against an axis-aligned half-extent drops
    # in-box corner particles and silently loses mass (the same bug fixed on the hydro path). Skip an
    # axis whose requested range already covers the loaded data (dataobject.ranges): no extra crop.
    dr = dataobject.ranges; tol = 1e-10
    full_x = ranges[1] <= dr[1] + tol && ranges[2] >= dr[2] - tol
    full_y = ranges[3] <= dr[3] + tol && ranges[4] >= dr[4] - tol
    full_z = ranges[5] <= dr[5] + tol && ranges[6] >= dr[6] - tol
    full_x || (sel = sel .& (abs.(px) .<= (ranges[2]-ranges[1]) * boxlen / 2))
    full_y || (sel = sel .& (abs.(py) .<= (ranges[4]-ranges[3]) * boxlen / 2))
    full_z || (sel = sel .& (abs.(pz) .<= (ranges[6]-ranges[5]) * boxlen / 2))

    pixsize = boxlen / res
    # camera-plane extent always auto-fits the rotated footprint of the KEPT particles (+1 px pad),
    # so every selected particle lands on the grid and the total is conserved (matches the hydro path).
    if any(sel)
        pad = pixsize
        x0 = minimum(@view x_cam[sel]) - pad; x1 = maximum(@view x_cam[sel]) + pad
        y0 = minimum(@view y_cam[sel]) - pad; y1 = maximum(@view y_cam[sel]) + pad
    else
        half = boxlen / 2
        x0, x1, y0, y1 = -half, half, -half, half
    end
    if fov_half !== nothing
        # `fov` fixes the frame: symmetric about `center` and the same at every angle. Fitted to
        # the particles instead, a disc that does not fill the sphere came back smaller than the
        # window and off-centre, and the square crop then cut stars away. Never smaller than the
        # data, so every particle still lands on the grid.
        hw = fov_half + pixsize
        hx = max(hw, -x0, x1); hy = max(hw, -y0, y1)
        # an even pixel count, as on the grid path, so a star map nests in the gas map's frame
        nx = 2 * max(1, ceil(Int, hx / pixsize)); ny = 2 * max(1, ceil(Int, hy / pixsize))
        x0 = -nx * pixsize / 2; y0 = -ny * pixsize / 2
    else
        nx = max(1, round(Int, (x1 - x0) / pixsize))
        ny = max(1, round(Int, (y1 - y0) / pixsize))
    end
    _check_map_size(nx, ny, pixsize, dataobject)
    x1 = x0 + nx * pixsize; y1 = y0 + ny * pixsize
    grid_extent = (x0, x1, y0, y1); grid_resolution = (nx, ny)
    extent = [x0, x1, y0, y1]

    float64(x) = convert(Vector{Float64}, x)            # no copy of what is one already
    xc, yc = float64(x_cam[sel]), float64(y_cam[sel])

    if verbose
        println("Off-axis LOS = ", round.(cam_w, digits=4), "  (binning=:", bin,
                ", weighting=:", weighting, ")")
        println("Effective resolution: $(res)^2  →  map size: $nx x $ny")
        weighting === :sph && _print_sph_setup(dataobject.data, _sph_kernel(sph_kernel), sph_kernel_note, pixsize;
                                               α=sph_alpha, scale=sph_scale, neighbours=sph_neighbours)
        println()
    end

    names  = propertynames(dataobject.data.columns)
    stored = Dict{Symbol,Vector{Float64}}()
    column(name) = get!(() -> float64(select(dataobject.data, name)[sel]), stored, name)
    quantity(v)  = float64(getvar(dataobject, v, center=data_centerm, ref_time=ref_time)[sel])

    # The kernel and the nearest generator are ROTATION-INVARIANT, which is why the samplers of the
    # box-axis view work unchanged on the camera-frame coordinates: the kernel is spherically
    # symmetric (its projection is the same on any plane), and a rotation preserves distances. So
    # there is no separate off-axis algorithm, only rotated inputs.
    edges_x, edges_y = range(x0, x1, length=nx+1), range(y0, y1, length=ny+1)
    smoothing = weighting === :sph ?
        _sph_smoothing_lengths(names, column, pixsize; α=sph_alpha, scale=sph_scale, neighbours=sph_neighbours) : nothing
    each = ones(Float64, length(xc))
    function deposit_points(w; count_grid=nothing)
        sums, counts = zeros(Float64, nx, ny), zeros(Float64, nx, ny)
        deposit_rotated_cells_to_grid!(sums, counts, xc, yc, w, each, grid_extent, grid_resolution;
                                       binning=bin, count_grid=count_grid)
        return sums
    end
    deposit(w) = weighting === :sph ?
        _sph_deposit(xc, yc, w, smoothing, edges_x, edges_y; max_threads=max_threads, kernel=sph_kernel) :
        deposit_points(w)

    function cells(q)
        # Cells that fill their region reach anywhere, so the samples have to stay inside the loaded
        # region (see `_voronoi_los`): the requested ranges cut to the data's, about the same pivot
        # as the positions.
        box = nothing
        if _cells_fill_region(dataobject)
            lower = [max(ranges[2d-1], dr[2d-1]) for d in 1:3]
            upper = [min(ranges[2d],   dr[2d])   for d in 1:3]
            box = (Tuple(((lower .+ upper) ./ 2 .- pivot) .* boxlen), Tuple((upper .- lower) ./ 2 .* boxlen),
                   Tuple(Float64.(cam_right)), Tuple(Float64.(cam_up)), Tuple(Float64.(cam_w)))
        end
        zc = float64(z_cam[sel])
        return _voronoi_columns(q, dataobject, xc, yc, zc, column, names, edges_x, edges_y,
                                minimum(zc) - pixsize, maximum(zc) + pixsize; pixsize=pixsize, box=box,
                                nlos=nlos, max_threads=max_threads, verbose=verbose)
    end

    # The velocity along a camera axis, in code units. The one along the line of sight is negated for
    # the same reason as in the hydro path: cam_w points toward the observer, while observational work
    # counts a positive radial velocity as RECEDING. The two in the image plane carry no such sign.
    function camera_velocity(v)
        n = v in (:vlos, :σlos) ? -cam_w : v in (:vcamx, :σcamx) ? cam_right : cam_up
        return n[1] .* column(:vx) .+ n[2] .* column(:vy) .+ n[3] .* column(:vz)
    end

    # The depth of the region is the path through its middle. The box of the ranges, the sphere of `fov`
    # and the slab of `thickness` each limit it.
    path_in_box = minimum((ranges[2k] - ranges[2k-1]) * boxlen / abs(cam_w[k]) for k in 1:3)
    depth = min(path_in_box, 2 * something(fov_half, Inf), slab.depth)
    # a pixel without particles holds 0 in a point map and NaN in a map of kernels or cells
    divide = weighting === :sph ? ((sums, weights) -> sums ./ weights) : _moments_mean
    view = _ParticleView(deposit, cells, quantity, column, divide, names, weighting, mode, pixsize^2, depth)
    maps, maps_unit, maps_mode = _particle_maps(view, dataobject, selected_vars, units, (nx, ny);
                                                camera_velocity=camera_velocity)

    # `:npart` counts how many particles fed each pixel, with the same stencil as the values. For
    # points this is the number that matters most: a pixel holding one star has no spread, so its
    # sigma is exactly zero, and its "mean" is that one star (Chapter on stars).
    if :npart in selected_vars
        maps[:npart] = zeros(Float64, nx, ny); maps_unit[:npart] = :standard; maps_mode[:npart] = :sum
        deposit_points(each; count_grid=maps[:npart])
    end

    ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
    cextent = _centred_extent(extent, axes_origin, pivot, boxlen, cam_right, cam_up)
    return PartMapsType(maps, maps_unit, SortedDict(), maps_mode, lmax, lmin, lmax, ref_time,
                        ranges, extent, cextent, ratio, res, pixsize, boxlen, scale,
                        dataobject.info,
                        collect(cam_w), collect(cam_up), collect(cam_right), collect(float.(cut_center)))
end
