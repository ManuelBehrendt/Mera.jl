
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
#   :hsml          — SPH gas (GADGET, GIZMO): the smoothing length the simulation itself used.
#                    GADGET's kernel reaches zero at r = h (Springel 2005, eq. 4), Mera's M4
#                    kernel at r = 2h (`_m4kernel(q)` is zero from q = 2), so Mera's h is half
#                    of the stored value. Preferred over :volume, which only estimates it.
#   :volume        — gas cells. h = α·(3V/4π)^⅓ resolves each Voronoi cell's own footprint.
#                    α = 2.5 (h = 1.55·V^⅓). A volume gives one size, but a cell can be flat:
#                    the background of ArepoBullet is columns of cells 4–8 times wider than
#                    thick, and with the SPH standard h = 1.2·V^⅓ (Price 2012, α ≈ 1.93) their
#                    map still showed the lattice. On a lattice of 4:1 cells the ripple is 20 %
#                    at α = 1.5, 2.7 % at 1.93 and 0.05 % at 2.5; mass is conserved at any α.
#   :subfind_hsml  — COLLISIONLESS particles, which have no volume. SUBFIND already computed a
#                    local smoothing length for its density estimate, and Mera reads it for all
#                    six PartTypes. Used AS IS: it is a smoothing length, not a radius derived
#                    from a volume, so the α that tunes the volume form does not belong on it.
#                    Where it is 0 (particles SUBFIND did not reach) the neighbours decide.
#   neighbours     — any other particles (RAMSES dark matter, stars, tracers): h is half the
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
    # Particles smear over a footprint, so two threads can hit the same pixel — give each its own
    # accumulator and reduce afterwards. The reduction runs in a FIXED chunk order, so the result
    # is reproducible run to run for a given thread count (it differs from the serial sum only by
    # floating-point association, ~1e-16 relative).
    bnds  = [((t-1)*np) ÷ nt for t in 1:nt+1]
    parts = [zeros(Float64, n1, n2) for _ in 1:nt]
    Threads.@threads for t in 1:nt
        lo = bnds[t] + 1; hi = bnds[t+1]
        lo <= hi && _sph_deposit_chunk!(parts[t], xs, ys, ws, hs, lo:hi, n1, n2, lo1, d1, lo2, d2, tab)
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
# the limit is √3/2·V^(1/3), the centre-to-corner distance of a cube of the cell's volume; see the
# measurements at the :voronoi branch of `projection`. Cells without a volume (stars and dark
# matter of a moving-mesh file) keep NaN and never count.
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
# line of sight and assign each sample to the nearest generator (KD-tree) — the exact piecewise-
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
    # and those LOS steps removes the KD-tree query outright and cannot change the result — on a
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
    # disjoint set of pixels owns the matching output entries outright — no atomics, no locks, no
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
                # empty space and inflate the mass — measured ~6x on a real TNG cutout.
                #
                # It must not be applied to space-filling data: reff = (3V/4π)^(1/3) is the radius
                # of a sphere of the cell's volume, but a cell is not a sphere. For a cube of side
                # s, reff ≈ 0.620·s while the half-diagonal is 0.866·s, so capping discards each
                # cell's own CORNERS. On a quasi-regular mesh those line up into a lattice of holes
                # — 3.3 % of pixels on ArepoBullet, which is exactly space-filling (ΣV/boxlen³ = 1).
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

# Convert `parttypes` (e.g. [:stars], [:dm]) into a boolean particle selection that is folded into the
# tested `mask=` path of projection (histogram weights are multiplied by the :mask column, zeroing
# excluded particles — works for both the axis-aligned and the off-axis routines). Family-aware:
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

- `binning::Symbol = :cic`: point particles are deposited by `:cic` or `:ngp`; `:overlap` and
  `:exact` fall back to `:cic`.
- `weighting::Symbol = :auto`: a symbol, not an array. `:auto` smooths gas that carries its own
  size (an `:hsml` or `:volume` column: SPH and moving-mesh codes) with `:sph`, and deposits all
  other particles with `:mass`, so the same call gives a smooth gas map on every code; Mera says
  once per session when it picks `:sph`. `:mass` or `:volume` deposit each particle at its
  position. For gas cells with a `:volume` (moving-mesh and SPH codes), `:sph` smears each over a
  kernel of size `sph_alpha`·(3V/4π)^⅓ (`sph_alpha = 2.5`), and `:voronoi` samples each line of
  sight through the nearest cell, with `nlos` samples. `:sph` also works for collisionless
  particles with a `:subfind_hsml` column.
- `sph_kernel = :auto`: the kernel of `:sph`, a name (`:cubic`, the M4 spline of GADGET-2/3,
  `:quintic`, `:wendland2`, `:wendland4`, `:wendland6`) or an [`SPHKernel`](@ref), also one you
  define. `:auto` takes the kernel the run recorded (GADGET-4 writes it in its Config) and
  `:cubic` otherwise. Each particle is spread as the column through its kernel along the line of
  sight. Every kernel has the same support, so a stored smoothing length keeps its meaning, and
  the map keeps the mass with any of them.
- `sph_scale::Real = 1.0`: multiplies every smoothing length, whatever its source (`:hsml`,
  `:volume`, `:subfind_hsml` or the neighbours): above 1 a smoother map, below 1 a sharper one.
- `sph_neighbours::Int = 32`: how many neighbours set the length of particles that carry none.
- `mode::Symbol = :standard`: the mass-weighted mean per pixel; `:sum` gives the total, so
  `projection(part, :mass, :Msol; mode=:sum)` is a mass map.
- `parttypes = [:all]`: `[:stars]` or `[:dm]` projects one family, which also sets the
  orientation of `:faceon`/`:edgeon`.
- `thickness`, `thickness_unit`, `offset`, `offset_unit`: project a slab of this depth along the
  line of sight, moved by `offset`; particles have no `depth`, `split`, `refine` or `nmax`.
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
                            #parttypes::Array{Symbol,1}=[:stars],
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
                                #parttypes=parttypes,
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
    _check_projection_units(vars, units)
    _check_projection_not_empty(dataobject, "particles")

    # Camera-plane field of view, exactly as for the grid projection: a cubic world-space window
    # is not rotation-invariant, so `fov` selects a SPHERE instead and the frame is fixed at every
    # viewing angle. Points carry no footprint, so only the framing differs here — not the deposit.
    if fov !== nothing
        # a mask applies to the object the caller holds, so filter first and cut the sphere out of
        # the filtered data; passing it to the inner call instead gives it the wrong length
        premasked, inner_mask = _fov_premask(dataobject, mask)
        src, win, fov_code, rsel = _fov_selection(premasked, fov, fov_unit, aperture, center)
        # the frame half-width in code units, so the inner call can hold the frame fixed
        fov_half = rsel / (fov_unit === :standard ? 1.0 / dataobject.boxlen :
                                                    getunit(dataobject.info, fov_unit))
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
                    px_unit = getunit(dataobject.info, pxsize[2])
                end
            end
        end
        pxsize[1] > 0 || throw(ArgumentError("pxsize must be a positive length, got $(pxsize[1])"))
        px_scale = pxsize[1] / px_unit
        res = boxlen/px_scale
    end
    res = ceil(Int, res) # be sure to have Integer
    
    
    sd_names = [:sd, :Σ, :surfacedensity]
    density_names = [:density, :rho, :ρ]

    # checks to use maps instead of projections
    rcheck = [:r_cylinder, :r_sphere]
    anglecheck = [:ϕ]
    ranglecheck = [rcheck..., anglecheck...]

    # for velocity dispersion add necessary velocity components
    # ========================================================
    σcheck = [:σx, :σy, :σz, :σ, :σr_cylinder, :σϕ_cylinder,
              :σr_sphere, :σθ_sphere, :σϕ_sphere]
    rσanglecheck = [rcheck...,σcheck...,anglecheck...]

    σ_to_v = SortedDict(  :σx => [:vx, :vx2],
                          :σy => [:vy, :vy2],
                          :σz => [:vz, :vz2],
                          :σ  => [:v,  :v2],
                          :σr_cylinder => [:vr_cylinder, :vr_cylinder2],
                          :σϕ_cylinder => [:vϕ_cylinder, :vϕ_cylinder2],
                          :σr_sphere   => [:vr_sphere,   :vr_sphere2],
                          :σθ_sphere   => [:vθ_sphere,   :vθ_sphere2],
                          :σϕ_sphere   => [:vϕ_sphere,   :vϕ_sphere2] )

    # the velocity components a requested dispersion needs; with mode=:sum their mass-weighted
    # means are kept apart in σ_mean, because the component maps themselves are sums
    σ_deps_aa = Set{Symbol}(v for s in selected_vars if s in σcheck for v in σ_to_v[s])
    σ_mean = Dict{Symbol,Matrix{Float64}}()

    for i in σcheck
        idx = findall(x->x==i, selected_vars) #[1]
        if length(idx) >= 1
            selected_v = σ_to_v[i]
            for j in selected_v
                jdx = findall(x->x==j, selected_vars)
                if length(jdx) == 0
                    append!(selected_vars, [j])
                end
            end
        end
    end
    # ========================================================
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
    if weighting == :mass
        use_sd_map = Mera.checkformaps(selected_vars, ranglecheck)
        # only add :sd if there are also other variables than in ranglecheck
        if !in(:sd, selected_vars) && use_sd_map
            append!(selected_vars, [:sd])
        end

        if !in(:mass, colnames(dataobject.data))
            error("""[Mera]: For mass weighting variable "mass" is necessary.""")
        end
    end


    # convert given ranges and print overview on screen
    ranges = Mera.prepranges(dataobject.info,range_unit, verbose, xrange, yrange, zrange, center, dataranges=dataobject.ranges)

    data_centerm = Mera.prepdatacenter(dataobject.info, center, range_unit, data_center, data_center_unit)

    # Off-axis branch (arbitrary line of sight). The axis-aligned histogram path below
    # is left unchanged; it runs whenever no off-axis specifier is given.

    # parttypes (stars/dm) → boolean selection, combined with any user mask and routed through the
    # tested :mask machinery (axis-aligned) or the `sel` clip (off-axis). Previously `parttypes` was
    # accepted but never read, so projection(part, :sd, parttypes=[:stars]) silently returned the
    # all-particle map. Done here (before the off-axis dispatch) so both paths honour it.
    ptsel = _parttype_select(dataobject, parttypes)
    if ptsel !== nothing
        if length(mask) > 1
            length(mask) == length(ptsel) || error("[Mera] ", now(), " : array-mask length: $(length(mask)) does not match with data-table length: $(length(ptsel))")
            mask = collect(Bool, mask) .& ptsel
        else
            mask = ptsel
        end
    end

    if is_offaxis(los=los, theta=theta, phi=phi, inclination=inclination, azimuth=azimuth, position_angle=position_angle, direction=direction)
        return projection_offaxis_particles(dataobject, selected_vars, units, res, weighting,
                                            ranges, data_centerm, range_unit, mask,
                                            los, up, theta, phi, inclination, azimuth, position_angle, axis, angle_unit, binning, direction,
                                            boxlen, dataobject.lmin, lmax, scale, ref_time, verbose, nlos, max_threads;
                                            thickness=thickness, thickness_unit=thickness_unit,
                                            offset=offset, offset_unit=offset_unit,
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

    xmin, xmax, ymin, ymax, zmin, zmax = ranges


    # rebin data on the maximum used grid
    r1 = floor(Int, ranges[1] * res) + 1
    r2 = ceil(Int, ranges[2] * res)  + 1
    r3 = floor(Int, ranges[3] * res) + 1
    r4 = ceil(Int, ranges[4] * res)  + 1
    r5 = floor(Int, ranges[5] * res) + 1
    r6 = ceil(Int, ranges[6] * res)  + 1

    
    pixsize = dataobject.boxlen / res # in code units
    if verbose
        println("Effective resolution: $res^2")
        px_val, px_unit = humanize(pixsize, dataobject.scale, 3, "length")
        println("Pixel size: $px_val [$px_unit]")
        pxmin = _particle_resolution(dataobject)
        if pxmin !== nothing
            pxmin_val, pxmin_unit = humanize(pxmin[1], dataobject.scale, 3, "length")
            println("Simulation min.: $pxmin_val [$pxmin_unit]$(pxmin[2])")
        end
        weighting == :sph && _print_sph_setup(dataobject.data, sph_kernel, sph_kernel_note, pixsize;
                                              α=sph_alpha, scale=sph_scale, neighbours=sph_neighbours)
        println()
    end




    var_a = :x
    var_b = :y
    rl = data_centerm .* dataobject.boxlen

    # Bin edges are the pixel edges r-1 … r-1 of the window, the same interval `extent` reports,
    # one full pixel per bin. Starting at r1 instead left the first row and column unbinned.
    if direction == :z
        # range on maximum used grid
        newrange1 = range(r1-1, stop=r2-1, length=(r2-r1)+1) ./ res .* dataobject.boxlen
        newrange2 = range(r3-1, stop=r4-1, length=(r4-r3)+1) ./ res .* dataobject.boxlen

        var_a = :x
        var_b = :y
        extent=[r1-1,r2-1,r3-1,r4-1] .* dataobject.boxlen ./ res
        ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
        extent_center= [extent[1]-rl[1], extent[2]-rl[1], extent[3]-rl[2], extent[4]-rl[2]]
        length1_center = data_centerm[1] * boxlen - extent[1]
        length2_center = data_centerm[2] * boxlen - extent[3]


    elseif direction == :y
        # range on maximum used grid
        newrange1 = range(r1-1, stop=r2-1, length=(r2-r1)+1) ./ res .* dataobject.boxlen
        newrange2 = range(r5-1, stop=r6-1, length=(r6-r5)+1) ./ res .* dataobject.boxlen

        var_a = :x
        var_b = :z
        extent=[r1-1,r2-1,r5-1,r6-1] .* dataobject.boxlen ./ res
        ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
        extent_center= [extent[1]-rl[1], extent[2]-rl[1], extent[3]-rl[3], extent[4]-rl[3]]
        length1_center = data_centerm[1] * boxlen - extent[1]
        length2_center = data_centerm[3] * boxlen - extent[3]

    elseif direction == :x
        # range on maximum used grid
        newrange1 = range(r3-1, stop=r4-1, length=(r4-r3)+1) ./ res .* dataobject.boxlen
        newrange2 = range(r5-1, stop=r6-1, length=(r6-r5)+1) ./ res .* dataobject.boxlen
        var_a = :y
        var_b = :z
        extent=[r3-1,r4-1,r5-1,r6-1] .* dataobject.boxlen ./ res
        ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
        extent_center= [extent[1]-rl[2], extent[2]-rl[2], extent[3]-rl[3], extent[4]-rl[3]]
        length1_center = data_centerm[2] * boxlen - extent[1]
        length2_center = data_centerm[3] * boxlen - extent[3]
    end


    length1=length( newrange1) - 1
    length2=length( newrange2) - 1
    map = zeros(Float64, length1, length2, length(selected_vars)  )
    map_weight = zeros(Float64, length1 , length2   );

    rows = length(dataobject.data)
    mera_mask_inserted = false
    if length(mask) > 1
        if length(mask) !== rows
            error("[Mera] ",now()," : array-mask length: $(length(mask)) does not match with data-table length: $(rows)")
        else
            if in(:mask, colnames(dataobject.data))
                if verbose
                    println(":mask provided by datatable")
                    println()
                end
            else
                Nafter = IndexedTables.ncols(dataobject.data)
                dataobject.data = IndexedTables.insertcolsafter(dataobject.data, Nafter, :mask => mask)
                if verbose
                    println(":mask provided by function")
                    println()
                end
                mera_mask_inserted = true
            end
        end
    end



    # Columnwise, not row-wise: a row-wise `filter` rebuilds a NamedTuple per particle and cost
    # ~80 allocations each on a 12-column gas table (see `_subset_table`).
    _cols = IndexedTables.columns(dataobject.data)
    _bl   = dataobject.boxlen
    _keep = (_cols.x .>= (xmin * _bl)) .& (_cols.x .<= (xmax * _bl)) .&
            (_cols.y .>= (ymin * _bl)) .& (_cols.y .<= (ymax * _bl)) .&
            (_cols.z .>= (zmin * _bl)) .& (_cols.z .<= (zmax * _bl))
    filtered_data = _subset_table(dataobject.data, _keep)


    closed=:left

    maps = SortedDict( )
    maps_mode = SortedDict( )
    maps_unit = SortedDict( )
    # Enable strict failure mode if requested via environment variable.
    strict_projection = lowercase(get(ENV, "MERA_PROJECTION_STRICT", "false")) in ["1","true","yes"]
    failed_projection_vars = Symbol[]
    for i_var in _progress_loop(selected_vars, show_progress)
        if !in(i_var, rσanglecheck)  # exclude velocity dispersion symbols and radius/angle maps
            try
                if weighting == :mass
                    if in(i_var, sd_names)
                        if length(mask) == 1
                            global h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass), newrange1, newrange2, closed; max_threads=max_threads)
                        else
                            global h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass) .* select(filtered_data, :mask), newrange1, newrange2, closed; max_threads=max_threads)
                        end
                        selected_unit, unit_name= getunit(dataobject, i_var, selected_vars, units, uname=true)
                        if selected_unit != 1.
                            maps[Symbol(i_var)] = h.weights ./ (dataobject.info.boxlen / res )^2 .* selected_unit
                        else
                            maps[Symbol(i_var)] = h.weights ./ (dataobject.info.boxlen / res )^2
                        end
                        maps_unit[Symbol( string(i_var)  )] = unit_name
                        maps_mode[Symbol( string(i_var)  )] = :mass_weighted
                    elseif in(i_var, density_names)
                        if length(mask) == 1
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass), newrange1, newrange2, closed; max_threads=max_threads)
                        else
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass) .* select(filtered_data, :mask), newrange1, newrange2, closed; max_threads=max_threads)
                        end
                        selected_unit, unit_name= getunit(dataobject, i_var, selected_vars, units, uname=true)
                        if selected_unit != 1.
                            maps[Symbol(i_var)] = h.weights ./ ( (dataobject.info.boxlen / res )^3 * res) .* selected_unit
                        else
                            maps[Symbol(i_var)] = h.weights ./ ( (dataobject.info.boxlen / res )^3 * res)
                        end
                        maps_unit[Symbol( string(i_var)  )] = unit_name
                        maps_mode[Symbol( string(i_var)  )] = :mass_weighted
                    elseif mode === :sum
                        # per-pixel TOTAL of the quantity itself, not a weighted mean. A particle
                        # has no volume, so for :mass this is the mass in the pixel and the map
                        # sums to the mass of everything projected.
                        qv = getvar(dataobject, i_var, filtered_db=filtered_data, center=data_centerm, direction=direction, ref_time=ref_time)
                        wv = length(mask) == 1 ? qv : qv .* select(filtered_data, :mask)
                        h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), wv, newrange1, newrange2, closed; max_threads=max_threads)
                        selected_unit, unit_name= getunit(dataobject, i_var, selected_vars, units, uname=true)
                        maps[Symbol(i_var)] = selected_unit != 1. ? h.weights .* selected_unit : h.weights
                        # a dispersion needs the mass-weighted MEAN of its components, not the sum
                        if i_var in σ_deps_aa
                            mw = length(mask) == 1 ? select(filtered_data, :mass) : select(filtered_data, :mass) .* select(filtered_data, :mask)
                            hq = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), qv .* mw, newrange1, newrange2, closed; max_threads=max_threads)
                            hm = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), mw, newrange1, newrange2, closed; max_threads=max_threads)
                            μ = hq.weights ./ hm.weights      # the same division as mode=:standard
                            σ_mean[Symbol(i_var)] = selected_unit != 1. ? μ .* selected_unit : μ
                        end
                        maps_unit[Symbol( string(i_var) )] = unit_name
                        maps_mode[Symbol( string(i_var) )] = :sum
                    else
                        if length(mask) == 1
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), getvar(dataobject, i_var, filtered_db=filtered_data, center=data_centerm, direction=direction, ref_time=ref_time) .* select(filtered_data, :mass), newrange1, newrange2, closed; max_threads=max_threads)
                            h_mass = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass), newrange1, newrange2, closed; max_threads=max_threads)
                        else
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), getvar(dataobject, i_var, filtered_db=filtered_data, center=data_centerm, direction=direction, ref_time=ref_time) .* select(filtered_data, :mass) .* select(filtered_data, :mask), newrange1, newrange2, closed; max_threads=max_threads)
                            h_mass = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass) .* select(filtered_data, :mask), newrange1, newrange2, closed; max_threads=max_threads)
                        end
                        selected_unit, unit_name= getunit(dataobject, i_var, selected_vars, units, uname=true)
                        if selected_unit != 1.
                            maps[Symbol(i_var)] = h.weights ./ h_mass.weights .* selected_unit
                        else
                            maps[Symbol(i_var)] = h.weights ./ h_mass.weights
                        end
                        maps_unit[Symbol( string(i_var) )] = unit_name
                        maps_mode[Symbol( string(i_var) )] = :mass_weighted
                    end
                elseif weighting == :volume
                    if in(i_var, sd_names)
                        if length(mask) == 1
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass), newrange1, newrange2, closed; max_threads=max_threads)
                        else
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass) .* select(filtered_data, :mask), newrange1, newrange2, closed; max_threads=max_threads)
                        end
                        selected_unit, unit_name= getunit(dataobject, i_var, selected_vars, units, uname=true)
                        if selected_unit != 1.
                            maps[Symbol(i_var)] = h.weights ./ (dataobject.info.boxlen / res )^2 .* selected_unit
                        else
                            maps[Symbol(i_var)] = h.weights ./ (dataobject.info.boxlen / res )^2
                        end
                        maps_unit[Symbol( string(i_var)  )] = unit_name
                        maps_mode[Symbol( string(i_var)  )] = :volume_weighted
                    elseif in(i_var, density_names)
                        if length(mask) == 1
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass), newrange1, newrange2, closed; max_threads=max_threads)
                        else
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :mass) .* select(filtered_data, :mask), newrange1, newrange2, closed; max_threads=max_threads)
                        end
                        selected_unit, unit_name= getunit(dataobject, i_var, selected_vars, units, uname=true)
                        if selected_unit != 1.
                            maps[Symbol(i_var)] = h.weights ./ ( (dataobject.info.boxlen / res )^3 * res) .* selected_unit
                        else
                            maps[Symbol(i_var)] = h.weights ./ ( (dataobject.info.boxlen / res )^3 * res)
                        end
                        maps_unit[Symbol( string(i_var)  )] = unit_name
                        maps_mode[Symbol( string(i_var)  )] = :volume_weighted
                    else
                        # volume-weighted mean of an intensive quantity: Σ(q·V) / Σ(V).
                        # Mirrors the mass-weighted branch (with :volume as the weight); needs a
                        # :volume column, e.g. AREPO/GADGET gas cells. (The previous code deposited
                        # Σq and divided by a volume constant — neither a mean nor conserved.)
                        in(:volume, propertynames(filtered_data.columns)) || throw(ArgumentError(
                            "projection (particles): weighting=:volume on '$(i_var)' needs a :volume column " *
                            "(e.g. AREPO/GADGET gas); use weighting=:mass for particles without one."))
                        if length(mask) == 1
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), getvar(dataobject, i_var, filtered_db=filtered_data, center=data_centerm, direction=direction, ref_time=ref_time) .* select(filtered_data, :volume), newrange1, newrange2, closed; max_threads=max_threads)
                            h_vol = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :volume), newrange1, newrange2, closed; max_threads=max_threads)
                        else
                            h = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), getvar(dataobject, i_var, filtered_db=filtered_data, center=data_centerm, direction=direction, ref_time=ref_time) .* select(filtered_data, :volume) .* select(filtered_data, :mask), newrange1, newrange2, closed; max_threads=max_threads)
                            h_vol = _hist2d(select(filtered_data, var_a), select(filtered_data, var_b), select(filtered_data, :volume) .* select(filtered_data, :mask), newrange1, newrange2, closed; max_threads=max_threads)
                        end
                        selected_unit, unit_name= getunit(dataobject, i_var, selected_vars, units, uname=true)
                        if selected_unit != 1.
                            maps[Symbol(i_var)] = h.weights ./ h_vol.weights .* selected_unit
                        else
                            maps[Symbol(i_var)] = h.weights ./ h_vol.weights
                        end
                        maps_unit[Symbol( string(i_var)  )] = unit_name
                        maps_mode[Symbol( string(i_var)  )] = :volume_weighted
                    end
                elseif weighting == :sph
                    # SPH-kernel deposition: smear each point over an M4 kernel instead of
                    # depositing it. h comes from :volume for gas cells (resolving each Voronoi
                    # cell's footprint) or from :subfind_hsml for collisionless particles —
                    # see `_sph_smoothing_lengths` at the top of this file, including the moiré
                    # caveat for lattice-born boundary particles. Mass-conserving either way.
                    hs = _sph_smoothing_lengths(propertynames(filtered_data.columns),
                                                s -> select(filtered_data, s), pixsize; α=sph_alpha,
                                                scale=sph_scale, neighbours=sph_neighbours)
                    xa = select(filtered_data, var_a); xb = select(filtered_data, var_b)
                    mw = length(mask) == 1 ? select(filtered_data, :mass) :
                                             select(filtered_data, :mass) .* select(filtered_data, :mask)
                    selected_unit, unit_name = getunit(dataobject, i_var, selected_vars, units, uname=true)
                    if in(i_var, sd_names)
                        grid = _sph_deposit(xa, xb, mw, hs, newrange1, newrange2; max_threads=max_threads, kernel=sph_kernel)      # Σmass per pixel (smoothed)
                        sd = grid ./ pixsize^2                                          # → surface density [code]
                        maps[Symbol(i_var)] = selected_unit != 1. ? sd .* selected_unit : sd
                    else
                        q   = getvar(dataobject, i_var, filtered_db=filtered_data, center=data_centerm, direction=direction, ref_time=ref_time)
                        num = _sph_deposit(xa, xb, q .* mw, hs, newrange1, newrange2; max_threads=max_threads, kernel=sph_kernel)   # Σ(q·m·W)
                        den = _sph_deposit(xa, xb, mw,      hs, newrange1, newrange2; max_threads=max_threads, kernel=sph_kernel)   # Σ(m·W)
                        m   = num ./ den                                               # mass-weighted ⟨q⟩
                        maps[Symbol(i_var)] = selected_unit != 1. ? m .* selected_unit : m
                    end
                    maps_unit[Symbol(string(i_var))] = unit_name
                    maps_mode[Symbol(string(i_var))] = :sph
                elseif weighting == :voronoi
                    # Voronoi (nearest-generator) deposition: sample each pixel's line of sight through
                    # the nearest mesh-generating point (its Voronoi cell). Sharp, cell-respecting; the
                    # genuine moving-mesh field rather than an SPH blob. Axis-aligned; needs :rho.
                    in(:volume, propertynames(filtered_data.columns)) || throw(ArgumentError(
                        "projection (particles): weighting=:voronoi needs :rho/:volume columns (AREPO/GADGET gas)."))
                    # Off-axis :voronoi IS supported — `is_offaxis` routes those calls to
                    # projection_offaxis_particles long before this branch, so this only fires on a
                    # `direction` that is not an axis at all. The old message claimed "no off-axis
                    # yet", which was untrue and sent people to a workaround they did not need.
                    direction in (:x, :y, :z) || throw(ArgumentError(
                        "projection (particles): direction=:$direction is not an axis — use :x, :y or :z, " *
                        "or give a line of sight (los=/inclination=/azimuth=) for an off-axis view."))
                    lo, hi = direction == :z ? (zmin, zmax) : direction == :y ? (ymin, ymax) : (xmin, xmax)
                    lo *= dataobject.boxlen; hi *= dataobject.boxlen
                    pa = select(filtered_data, var_a); pb = select(filtered_data, var_b)
                    plos = select(filtered_data, direction); dens = select(filtered_data, :rho)
                    # How far a cell may legitimately reach from its generator. Cells that fill
                    # their region reach anywhere (see `_voronoi_reach`); for the others, NOT the
                    # equal-volume sphere radius (3V/4π)^(1/3) = 0.620·V^(1/3): a Voronoi cell is not
                    # a sphere, and capping there discards the cell's own CORNERS. √3/2·V^(1/3) is the
                    # centre-to-corner distance of a cube of the same volume — the furthest a point
                    # inside a cube-like cell can be from its generator. Measured over a reach sweep
                    # on both a space-filling box (ArepoBullet) and a cutout (TNGHalo), this is the
                    # value that simultaneously removes the holes and best conserves mass:
                    #   reach ×V^(1/3)   ArepoBullet holes / Σm     TNGHalo Σm
                    #     0.620 (r_eff)      3.3 %   / 0.733          0.802
                    #     0.866 (√3/2)       0.0 %   / 0.993          1.039   ← both best
                    #     ∞     (no cap)     0.0 %   / 1.018          1.057
                    Vc   = select(filtered_data, :volume)
                    reff = _voronoi_reach(Vc, _cells_fill_region(dataobject), dataobject.boxlen)
                    isstd = in(i_var, sd_names)
                    vals = isstd ? dens : getvar(dataobject, i_var, filtered_db=filtered_data, center=data_centerm, direction=direction, ref_time=ref_time)
                    if length(mask) != 1                                          # honour the particle mask
                        mk = select(filtered_data, :mask) .> 0
                        pa = pa[mk]; pb = pb[mk]; plos = plos[mk]; dens = dens[mk]; reff = reff[mk]; isstd || (vals = vals[mk])
                        Vc = Vc[mk]
                    end
                    # Step along the ray at the scale of the STRUCTURE it crosses, not the pixel — the
                    # same rule the off-axis path uses. Stepping at `pixsize` walks straight over whole
                    # cells whenever cells are smaller than a pixel, and how often it does depends on
                    # how the ray happens to line up with the mesh; on the off-axis path that showed up
                    # as an ~8 % variation of the total with viewing angle. Half the median cell size
                    # samples every cell the ray passes through.
                    nlos_used = nlos === nothing ?
                        clamp(round(Int, (hi - lo) / min(pixsize, 0.5 * median(Vc) ^ (1/3))), 1, 4096) :
                        max(1, nlos)
                    verbose && println("Voronoi LOS samples (nlos): ", nlos_used,
                                       nlos === nothing ? "" : " (set by keyword)")
                    colρ, colρv = _voronoi_los(pa, pb, plos, dens, vals, reff, newrange1, newrange2, lo, hi, nlos_used;
                                               max_threads=max_threads)
                    selected_unit, unit_name = getunit(dataobject, i_var, selected_vars, units, uname=true)
                    m = isstd ? colρ : (colρv ./ colρ)                           # sd = ∫ρ dl ; intensive = ∫ρv dl / ∫ρ dl
                    maps[Symbol(i_var)] = selected_unit != 1. ? m .* selected_unit : m
                    maps_unit[Symbol(string(i_var))] = unit_name
                    maps_mode[Symbol(string(i_var))] = :voronoi
                else
                    # particle projection supports weighting=:mass, :volume, :sph or :voronoi. The
                    # former code had an `elseif mode == :sum` branch here, but particle projection has
                    # no `mode` kwarg, so `mode` was undefined: any other weighting threw
                    # UndefVarError(:mode), swallowed by the try/catch into a silent NaN map. Fail clearly.
                    throw(ArgumentError("projection (particles): unsupported weighting=$(weighting); use :mass (default), :volume, :sph, or :voronoi."))
                end
            catch e
                push!(failed_projection_vars, i_var)
                if strict_projection
                    rethrow(e)
                else
                    # Include the MESSAGE, not just the type. A refusal here is usually a caller
                    # mistake with a specific fix ("weighting=:sph needs :subfind_hsml"), and
                    # printing only `ArgumentError` threw that guidance away.
                    println("[Mera][projection_particles] Warning: Failed to project variable " *
                            "'$(i_var)'. Inserting NaN map.\n  " *
                            first(split(sprint(showerror, e), "\n")))
                    # create placeholder NaN map
                    if !haskey(maps, Symbol(i_var))
                        maps[Symbol(i_var)] = fill(NaN, length1, length2)
                    end
                    maps_unit[Symbol( string(i_var)  )] = :unknown
                    maps_mode[Symbol( string(i_var)  )] = :failed
                end
            end
        end
    end # for selected_vars
    if !isempty(failed_projection_vars) && !strict_projection && verbose
        println("[Mera][projection_particles] Summary: $(length(failed_projection_vars)) variable(s) failed during projection: $(failed_projection_vars)")
    end



    # create velocity dispersion maps, after all other maps are created
    counter = 0
    for ivar in selected_vars
        counter = counter + 1

        if in(ivar, σcheck)
                try
                    selected_unit, unit_name= getunit(dataobject, ivar, selected_vars, units, uname=true)
                    selected_v = σ_to_v[ivar]
                    # Ensure dependencies exist
                    if !(haskey(maps, selected_v[1]) && haskey(maps, selected_v[2]))
                        throw(ErrorException("Missing velocity component maps for dispersion calculation."))
                    end
                    iv  = get(σ_mean, selected_v[1], maps[selected_v[1]])
                    iv_unit = maps_unit[Symbol( string(selected_v[1])  )]
                    iv2 = get(σ_mean, selected_v[2], maps[selected_v[2]])
                    iv2_unit = maps_unit[Symbol( string(selected_v[2])  )]
                    if iv_unit == iv2_unit
                        diff_iv = iv2 .- iv .^2
                        diff_iv[ diff_iv .< 0. ] .= 0.
                        if iv_unit == unit_name
                            maps[Symbol(ivar)] = sqrt.( diff_iv )
                        elseif iv_unit == :standard
                            maps[Symbol(ivar)] = sqrt.( diff_iv )  .* selected_unit
                        elseif iv_unit == :km_s
                            maps[Symbol(ivar)] = sqrt.( diff_iv )  ./ dataobject.info.scale.km_s
                        end
                    else
                        if iv_unit == :km_s && unit_name == :standard
                            iv = iv ./ dataobject.info.scale.km_s
                        elseif iv_unit == :standard && unit_name == :km_s
                            iv = iv .* dataobject.info.scale.km_s
                        end
                        if iv2_unit == :km_s && unit_name == :standard
                            iv2 = iv2 ./ dataobject.info.scale.km_s.^2
                        elseif iv2_unit == :standard && unit_name == :km_s
                            iv2 = iv2 .* dataobject.info.scale.km_s.^2
                        end
                        diff_iv = iv2 .- iv .^2
                        diff_iv[ diff_iv .< 0. ] .= 0.
                        maps[Symbol(ivar)] = sqrt.( diff_iv )
                    end
                    maps_unit[Symbol( string(ivar)  )] = unit_name
                catch e
                    push!(failed_projection_vars, ivar)
                    if strict_projection
                        rethrow(e)
                    else
                        println("[Mera][projection_particles] Warning: Failed to compute velocity " *
                                "dispersion '$(ivar)'. Inserting NaN map.\n  " *
                                first(split(sprint(showerror, e), "\n")))
                        maps[Symbol(ivar)] = fill(NaN, length1, length2)
                        maps_unit[Symbol( string(ivar)  )] = :unknown
                        maps_mode[Symbol( string(ivar)  )] = :failed
                    end
                end
        end
    end



    # create radius map
    for ivar in selected_vars
        if in(ivar, rcheck)
            selected_unit, unit_name= getunit(dataobject, ivar, selected_vars, units, uname=true)
            map_R = zeros(Float64, length1, length2 );
            for i = 1:(length1)
                for j = 1:(length2)
                    x = i * dataobject.boxlen / res

                    y = j * dataobject.boxlen / res
                    radius = sqrt( ((x-length1_center)  )^2 + ( (y-length2_center) )^2)
                    map_R[i,j] = radius * selected_unit
                end
            end

            maps[Symbol(ivar)] = map_R
            maps_unit[Symbol( string(ivar)  )] = unit_name
        end
    end


    # create ϕ-angle map
    for ivar in selected_vars
        if in(ivar, anglecheck)
            map_ϕ = zeros(Float64, length1, length2 );
            for i = 1:(length1)
                for j = 1:(length2)
                    x = i * dataobject.boxlen / res  - length1_center
                    y = j * dataobject.boxlen / res  - length2_center
                    if x > 0. && y >= 0.
                        map_ϕ[i,j] = atan(y / x)
                    elseif x > 0. && y < 0.
                        map_ϕ[i,j] = atan(y / x) + 2. * pi
                    elseif x < 0.
                        map_ϕ[i,j] = atan(y / x) + pi
                    elseif x==0 && y > 0
                        map_ϕ[i,j] = pi/2.
                    elseif x==0 && y < 0
                        map_ϕ[i,j] = 3. * pi/2.
                    end
                end
            end

            maps[Symbol(ivar)] = map_ϕ
            maps_unit[Symbol( string(ivar)  )] = :radian
        end
    end


    if mera_mask_inserted # delete column :mask
        dataobject.data = select(dataobject.data, Not(:mask))
    end

    maps_lmax = SortedDict( )
    return PartMapsType(maps, maps_unit, maps_lmax, maps_mode, lmax, dataobject.lmin, lmax, ref_time, ranges, extent, extent_center, ratio, res, pixsize, boxlen, dataobject.scale, dataobject.info)


end


# =====================================================================================
#  Off-axis particle projection engine (Phase A — particle path)
# -------------------------------------------------------------------------------------
#  Particles are points (no cell footprint), so the rotated positions are deposited with
#  the fast CIC/NGP kernel; `binning=:overlap` (a cell-footprint mode) falls back to :cic.
#  Mirrors the axis particle weighting semantics:
#    weighting=:mass   → :sd/density = Σmass/(area|vol); other vars = mass-weighted average
#    weighting=:volume → :sd = Σmass/area; density/other = Σ(...)/(pixel volume)
#  Reuses the A1 camera basis + A2 deposit; conservative for the extensive (mass) maps.
# =====================================================================================
function projection_offaxis_particles(dataobject, selected_vars, units, res, weighting,
                                       ranges, data_centerm, range_unit, mask,
                                       los, up, theta, phi, inclination, azimuth, position_angle, axis, angle_unit, binning, direction,
                                       boxlen, lmin, lmax, scale, ref_time, verbose, nlos=nothing, max_threads=Threads.nthreads();
                                       thickness=nothing, thickness_unit=nothing,
                                       offset=nothing, offset_unit=nothing,
                                       angmom_radius=nothing, mode::Symbol=:standard,
                                       fov_half=nothing, sph_alpha::Real=2.5, sph_kernel::Union{Symbol,SPHKernel}=:cubic,
                                       sph_scale::Real=1.0, sph_neighbours::Int=32,
                                       sph_kernel_note::AbstractString="")

    sd_names      = [:sd, :Σ, :surfacedensity]
    density_names = [:density, :rho, :ρ]
    rcheck = [:r_cylinder, :r_sphere]; anglecheck = [:ϕ]
    σcheck = _SIGMA_NAMES
    # Radius and angle maps stay axis-only: they describe the pixel's own geometry, and an
    # off-axis pixel is a slanted column with no single radius. Dispersions are different: each
    # is built from two ordinary getvar fields that project like any other scalar.
    for v in selected_vars
        if v in rcheck || v in anglecheck
            error("projection: off-axis particle projection does not support the map-only " *
                  "variable :$v: it is a property of the pixel's own geometry, and an off-axis " *
                  "pixel is a slanted column with no single value. Use direction=:x/:y/:z.")
        end
    end
    σ_want = [v for v in selected_vars if v in σcheck]
    σ_deps = isempty(σ_want) ? Symbol[] : unique(vcat((_SIGMA_TO_V[v] for v in σ_want)...))
    σ_raw  = Dict{Symbol,Matrix{Float64}}()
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

    # --- camera orientation (A1) ---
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
    # A cutting plane through POINT particles catches nothing: a particle has no extent, so a
    # zero-thickness plane is empty by construction. The useful analogue is a projection of a
    # SLAB: `thickness` sets its depth along the line of sight and `offset` moves it, the same
    # way `offset` moves the plane in offaxis_slice.
    if thickness !== nothing || offset !== nothing
        cu(u) = u === :standard ? 1.0/boxlen : getunit(dataobject.info, u)
        zoff = offset === nothing ? 0.0 :
               float(offset) / cu(offset_unit === nothing ? range_unit : offset_unit)
        if thickness !== nothing
            float(thickness) > 0 ||
                error("projection: `thickness` must be positive; a zero-thickness slab through " *
                      "point particles is empty by construction. Got $thickness")
            half = 0.5 * float(thickness) / cu(thickness_unit === nothing ? range_unit : thickness_unit)
            sel = sel .& (abs.(z_cam .- zoff) .<= half)
        end
    end
    # subregion clip on WORLD coords (px,py,pz about the sub-box-centre pivot), NOT the rotated camera
    # coords: clipping a rotated coord (x_cam/y_cam/z_cam) against an axis-aligned half-extent drops
    # in-box corner particles and silently loses mass (the same bug fixed on the hydro path). Skip an
    # axis whose requested range already covers the loaded data (dataobject.ranges) — no extra crop.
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
    x1 = x0 + nx * pixsize; y1 = y0 + ny * pixsize
    grid_extent = (x0, x1, y0, y1); grid_resolution = (nx, ny)
    extent = [x0, x1, y0, y1]

    xc = Float64.(x_cam[sel]); yc = Float64.(y_cam[sel])
    massv = Float64.(getvar(dataobject, :mass)[sel])
    ones_w = ones(Float64, length(xc))

    # Line-of-sight velocity for off-axis kinematics :vlos / :σlos (code units).
    # Negated for the same reason as in the hydro path: cam_w points toward the observer, while
    # observational work counts a positive radial velocity as RECEDING. See projection_hydro.jl.
    # The two in-plane components come from the same construction, along image x (cam_right) and
    # image y (cam_up). They carry no observational sign convention, so they are not negated.
    camvel = Dict{Symbol,Vector{Float64}}()
    if any(v -> v in selected_vars, _CAM_KINEMATICS)
        vx = getvar(dataobject, :vx); vy = getvar(dataobject, :vy); vz = getvar(dataobject, :vz)
        proj(a) = Float64.((vx .* a[1] .+ vy .* a[2] .+ vz .* a[3])[sel])
        ((:vlos  in selected_vars) || (:σlos  in selected_vars)) && (camvel[:los]  = -proj(cam_w))
        ((:vcamx in selected_vars) || (:σcamx in selected_vars)) && (camvel[:camx] =  proj(cam_right))
        ((:vcamy in selected_vars) || (:σcamy in selected_vars)) && (camvel[:camy] =  proj(cam_up))
    end
    cam_axis_of = Dict(:vlos => :los, :σlos => :los, :vcamx => :camx,
                       :σcamx => :camx, :vcamy => :camy, :σcamy => :camy)
    req_unit(iv) = (k = findfirst(==(iv), selected_vars);
                    (k !== nothing && length(units) >= k) ? units[k] : :standard)

    if verbose
        println("Off-axis LOS = ", round.(cam_w, digits=4), "  (binning=:", bin,
                ", weighting=:", weighting, ")")
        println("Effective resolution: $(res)^2  →  map size: $nx x $ny")
        weighting == :sph && _print_sph_setup(dataobject.data, _sph_kernel(sph_kernel), sph_kernel_note, pixsize;
                                              α=sph_alpha, scale=sph_scale, neighbours=sph_neighbours)
        println()
    end

    pixel_area    = pixsize^2
    pixel_vol_fac = (boxlen / res)^3 * res          # mirrors the axis density normalisation
    maps = SortedDict(); maps_unit = SortedDict(); maps_mode = SortedDict()

    # `:npart` counts how many particles fed each pixel, filled by the SAME deposit as the value.
    # For points this is the number that matters most: a pixel holding one star has no spread, so
    # its sigma is exactly zero, and its "mean" is that one star (Chapter on stars).
    npart_map = (:npart in selected_vars) ? zeros(Float64, nx, ny) : nothing
    npart_filled = Ref(false)      # `deposit` runs once per variable; the count is wanted once
    deposit(vals, wts) = begin
        g = zeros(Float64, nx, ny); w = zeros(Float64, nx, ny)
        cg = (npart_map !== nothing && !npart_filled[]) ? npart_map : nothing
        deposit_rotated_cells_to_grid!(g, w, xc, yc, vals, wts, grid_extent, grid_resolution;
                                       binning=bin, count_grid=cg)
        cg === nothing || (npart_filled[] = true)
        return g, w
    end

    # ── footprint kernels off-axis ──────────────────────────────────────────────────────────
    # Both are ROTATION-INVARIANT, which is why the axis-aligned samplers work unchanged on the
    # camera-frame coordinates: the M4 kernel is spherically symmetric (its projection is the same
    # on any plane), and a nearest-neighbour query is unaffected by rotation because a rotation
    # preserves distances. So there is no separate off-axis algorithm — only the rotated inputs.
    e1 = range(x0, x1, length = nx + 1)
    e2 = range(y0, y1, length = ny + 1)
    if weighting === :sph || weighting === :voronoi
        cols = propertynames(dataobject.data.columns)
        # :voronoi genuinely needs the cell volume — it is a nearest-GENERATOR rule with a reach
        # cap of (√3/2)·V^(1/3), which has no meaning for a particle that owns no cell. :sph only
        # needs a smoothing length, and collisionless particles can supply one via :subfind_hsml.
        if weighting === :voronoi
            :volume in cols || throw(ArgumentError(
                "projection (particles): weighting=:voronoi needs a :volume column " *
                "(AREPO/GADGET gas) — it assigns each pixel to the nearest cell GENERATOR, " *
                "which is undefined for particles that own no cell. Use :mass or, with a " *
                ":subfind_hsml column, :sph."))
        end
        Vc = :volume in cols ? Float64.(getvar(dataobject, :volume)[sel]) : Float64[]
        if weighting === :sph
            hs = _sph_smoothing_lengths(cols,
                     s -> Float64.(getvar(dataobject, s)[sel]), pixsize; α=sph_alpha,
                     scale=sph_scale, neighbours=sph_neighbours)
            for ivar in selected_vars
                # camera-frame velocities (:vlos, :σlos, :vcamx, …) are not getvar fields; they
                # come from `camvel` above. Kernel-weighted by mass, like any intensive field,
                # and the dispersion from the second moment.
                if ivar in _CAM_KINEMATICS
                    usym   = req_unit(ivar)
                    vscale = usym === :standard ? 1.0 : getunit(dataobject.info, usym)
                    q   = camvel[cam_axis_of[ivar]]
                    den = _sph_deposit(xc, yc, massv,      hs, e1, e2; max_threads=max_threads, kernel=sph_kernel)
                    num = _sph_deposit(xc, yc, q .* massv, hs, e1, e2; max_threads=max_threads, kernel=sph_kernel)
                    m = if ivar === :vlos || ivar === :vcamx || ivar === :vcamy
                        num ./ den
                    else
                        num2 = _sph_deposit(xc, yc, q .^ 2 .* massv, hs, e1, e2; max_threads=max_threads, kernel=sph_kernel)
                        sqrt.(max.(num2 ./ den .- (num ./ den) .^ 2, 0.0))
                    end
                    maps[ivar] = m .* vscale; maps_unit[ivar] = usym; maps_mode[ivar] = :sph
                    continue
                end
                su, un = getunit(dataobject, ivar, selected_vars, units, uname=true)
                if ivar in sd_names
                    m = _sph_deposit(xc, yc, massv, hs, e1, e2; max_threads=max_threads, kernel=sph_kernel) ./ pixel_area
                else
                    q   = Float64.(getvar(dataobject, ivar, center=data_centerm, ref_time=ref_time)[sel])
                    num = _sph_deposit(xc, yc, q .* massv, hs, e1, e2; max_threads=max_threads, kernel=sph_kernel)
                    den = _sph_deposit(xc, yc, massv,      hs, e1, e2; max_threads=max_threads, kernel=sph_kernel)
                    m   = num ./ den
                end
                maps[ivar] = su != 1. ? m .* su : m
                maps_unit[ivar] = un; maps_mode[ivar] = :sph
            end
        else
            zc   = Float64.(z_cam[sel])
            dens = Float64.(getvar(dataobject, :rho)[sel])
            filled = _cells_fill_region(dataobject)
            reff = _voronoi_reach(Vc, filled, boxlen)   # as on the axis path
            # with unlimited reach, keep the samples inside the loaded region (see `_voronoi_los`):
            # the requested ranges cut to the data's, about the same pivot as the positions
            vbox = nothing
            if filled
                dr = dataobject.ranges
                blo = [max(ranges[2d-1], dr[2d-1]) for d in 1:3]
                bhi = [min(ranges[2d],   dr[2d])   for d in 1:3]
                vbox = (Tuple(((blo .+ bhi) ./ 2 .- pivot) .* boxlen), Tuple((bhi .- blo) ./ 2 .* boxlen),
                        Tuple(Float64.(cam_right)), Tuple(Float64.(cam_up)), Tuple(Float64.(cam_w)))
            end
            lo   = minimum(zc) - pixsize; hi = maximum(zc) + pixsize
            # Step along the ray at the scale of the STRUCTURE it crosses, not the pixel. With
            # dl = pixsize the ray steps over whole cells whenever the cells are smaller than a
            # pixel, and how often it does depends on how the ray aligns with the mesh — which
            # made the total vary by ~8 % with viewing angle. Half the median cell size keeps the
            # integral sampling every cell it passes through.
            dl_cell = 0.5 * median(Vc) ^ (1/3)
            nlos_used = nlos === nothing ?
                clamp(round(Int, (hi - lo) / min(pixsize, dl_cell)), 1, 4096) : max(1, nlos)
            verbose && println("Voronoi LOS samples (nlos): ", nlos_used,
                               nlos === nothing ? "" : " (set by keyword)")
            for ivar in selected_vars
                if ivar in _CAM_KINEMATICS                 # column-weighted mean velocity only
                    ivar in (:vlos, :vcamx, :vcamy) || throw(ArgumentError(
                        "projection (particles): :$ivar is not available with weighting=:voronoi; " *
                        "use weighting=:sph or :mass for velocity dispersions."))
                    usym   = req_unit(ivar)
                    vscale = usym === :standard ? 1.0 : getunit(dataobject.info, usym)
                    colρ, colρv = _voronoi_los(xc, yc, zc, dens, camvel[cam_axis_of[ivar]], reff, e1, e2,
                                               lo, hi, nlos_used; max_threads=max_threads, box=vbox)
                    maps[ivar] = (colρv ./ colρ) .* vscale
                    maps_unit[ivar] = usym; maps_mode[ivar] = :voronoi
                    continue
                end
                su, un = getunit(dataobject, ivar, selected_vars, units, uname=true)
                isstd = ivar in sd_names
                vals  = isstd ? dens :
                        Float64.(getvar(dataobject, ivar, center=data_centerm, ref_time=ref_time)[sel])
                colρ, colρv = _voronoi_los(xc, yc, zc, dens, vals, reff, e1, e2, lo, hi, nlos_used;
                                           max_threads=max_threads, box=vbox)
                m = isstd ? colρ : (colρv ./ colρ)
                maps[ivar] = su != 1. ? m .* su : m
                maps_unit[ivar] = un; maps_mode[ivar] = :voronoi
            end
        end
        if npart_map !== nothing
            maps[:npart] = npart_map
            maps_unit[:npart] = :standard
            maps_mode[:npart] = :sum
        end
        ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
        return PartMapsType(maps, maps_unit, SortedDict(), maps_mode, lmax, lmin, lmax, ref_time,
                            ranges, extent, copy(extent), ratio, res, pixsize, boxlen, scale,
                            dataobject.info,
                            collect(cam_w), collect(cam_up), collect(cam_right), collect(float.(pivot)))
    end

    for ivar in selected_vars
        # ---- off-axis line-of-sight kinematics (mass-weighted), stars/particles ----
        if ivar in _CAM_KINEMATICS
            usym   = req_unit(ivar)
            vscale = usym === :standard ? 1.0 : getunit(dataobject.info, usym)
            vcomp  = camvel[cam_axis_of[ivar]]
            g1, w1 = deposit(vcomp, massv)
            if ivar === :vlos || ivar === :vcamx || ivar === :vcamy
                m = _moments_mean(g1, w1) .* vscale
            else
                g2, _ = deposit(vcomp .^ 2, massv)
                m = _moments_dispersion(g1, g2, w1) .* vscale
            end
            maps[ivar] = m; maps_unit[ivar] = usym; maps_mode[ivar] = :mass_weighted
            continue
        end

        # a dispersion is assembled after the loop from its two component maps
        ivar in σcheck && continue

        if ivar in sd_names
            g, _ = deposit(ones_w, massv)            # Σ mass per pixel
            m = g ./ pixel_area
            mmode = weighting === :volume ? :volume_weighted : :mass_weighted
        elseif ivar in density_names
            g, _ = deposit(ones_w, massv)
            m = g ./ pixel_vol_fac
            mmode = weighting === :volume ? :volume_weighted : :mass_weighted
        else
            vals = Float64.(getvar(dataobject, ivar, center=data_centerm, ref_time=ref_time)[sel])
            if weighting === :volume
                g, _ = deposit(vals, ones_w)         # Σ value
                m = g ./ pixel_vol_fac
                mmode = :volume_weighted
            elseif mode === :sum
                # the per-pixel TOTAL of the quantity itself. A particle carries no volume, so
                # only a sum over the particles in the pixel is meaningful: for :mass this is the
                # mass in the pixel, and the map sums to the mass of everything projected.
                g, _ = deposit(vals, ones_w)         # Σ value
                m = g
                mmode = :sum
                # a dispersion still needs the mass-weighted mean of its components
                if ivar in σ_deps
                    gμ, wμ = deposit(vals, massv)
                    μ = zeros(Float64, nx, ny)
                    nzμ = wμ .> 0
                    μ[nzμ] = gμ[nzμ] ./ wμ[nzμ]
                    σ_raw[ivar] = μ
                end
            else
                g, w = deposit(vals, massv)          # Σ value·mass  /  Σ mass
                m = zeros(Float64, nx, ny)
                nz = w .> 0
                m[nz] = g[nz] ./ w[nz]
                mmode = :mass_weighted
            end
        end
        # raw (code-unit) component mean, for the dispersions assembled below
        ivar in σ_deps && !haskey(σ_raw, ivar) && (σ_raw[ivar] = copy(m))

        selected_unit, unit_name = getunit(dataobject, ivar, selected_vars, units, uname=true)
        maps[ivar]      = selected_unit != 1.0 ? m .* selected_unit : m
        maps_unit[ivar] = unit_name
        maps_mode[ivar] = mmode
    end

    # ---- velocity dispersions in the BOX frame (see the hydro path for the reasoning) --------
    for ivar in σ_want
        c1, c2 = _SIGMA_TO_V[ivar]
        (haskey(σ_raw, c1) && haskey(σ_raw, c2)) || continue
        selected_unit, unit_name = getunit(dataobject, ivar, selected_vars, units, uname=true)
        maps[ivar]      = sqrt.(max.(σ_raw[c2] .- σ_raw[c1] .^ 2, 0.0)) .* selected_unit
        maps_unit[ivar] = unit_name
        maps_mode[ivar] = :mass_weighted
    end

    ratio = (extent[2]-extent[1]) / (extent[4]-extent[3])
    if npart_map !== nothing
        maps[:npart] = npart_map
        maps_unit[:npart] = :standard
        maps_mode[:npart] = :sum
    end
    return PartMapsType(maps, maps_unit, SortedDict(), maps_mode, lmax, lmin, lmax, ref_time,
                        ranges, extent, copy(extent), ratio, res, pixsize, boxlen, scale,
                        dataobject.info,
                        collect(cam_w), collect(cam_up), collect(cam_right), collect(float.(pivot)))
end
