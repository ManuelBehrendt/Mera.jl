# ====================================================================================
# Chombo / PLUTO-AMR reader (reader_chombo.jl) — uses HDF5
#
# Reads the Chombo box-structured AMR HDF5 format (PLUTO-AMR, Orion, ...) into Mera's
# standard AMR HydroDataType: the level hierarchy flattened to a LEAF cell list with columns
# (:level,:cx,:cy,:cz, :rho,:vx,:vy,:vz,:p) in the RAMSES coordinate convention, so the
# analysis layer (getvar/projection/...) runs unchanged. Leaf extraction: a coarse cell is
# kept only if NOT covered by a finer level. Chombo level-0 of N0 cells maps to Mera level
# log2(N0); each finer level adds one (ref_ratio=2). Vars mapped per code (PLUTO rho/vx1/prs;
# Orion density/momentum/energy -> derived velocity & pressure).
# ====================================================================================


# component name (PLUTO or Orion) → (canonical symbol, kind) where kind is :direct, :rho,
# :mom (momentum → divide by density), :energy (→ pressure), or :skip
const _CHOMBO_MAP = Dict(
    "rho"=>(:rho,:rho), "density"=>(:rho,:rho),
    "vx1"=>(:vx,:direct), "vx2"=>(:vy,:direct), "vx3"=>(:vz,:direct),
    "X-momentum"=>(:vx,:mom), "Y-momentum"=>(:vy,:mom), "Z-momentum"=>(:vz,:mom),
    "prs"=>(:p,:direct), "energy-density"=>(:p,:energy),
    "bx1"=>(:bx,:direct), "bx2"=>(:by,:direct), "bx3"=>(:bz,:direct),  # PLUTO-AMR MHD (untested: no MHD fixture yet)
    # ORION2 MHD: B in units where the magnetic energy density is B²/2 (Gauss = √(4π)·B), as
    # in RAMSES; checked on the TurbBoxLowRes sample, whose isothermal gas has a constant
    # thermal energy per mass only once B²/2 is taken off the total energy (test 52)
    "X-magnfield"=>(:bx,:direct), "Y-magnfield"=>(:by,:direct), "Z-magnfield"=>(:bz,:direct),
    "gravitational-potential"=>(:gpot,:direct),       # self-gravity potential → :gpot (code-blind)
)

# --- read one Chombo level: leaf mask + per-component cell grids -----------------------
struct _Level
    lo::NTuple{3,Int}; n::NTuple{3,Int}; dx::Float64
    grids::Dict{Int,Array{Float64,3}}   # component index → dense level grid
    exists::BitArray{3}
end

# Read one level. `window`, when given, is `(s, ranges)` with `s = 1/2^rlevel`: cell data is read
# ONLY for the boxes whose normalised extent intersects `ranges` (yt-style box I/O pruning). The
# `exists` mask is always built from the (cheap) box geometry, so the leaf/covered logic across
# levels stays exact; out-of-window boxes keep zero grid values and are dropped by the caller's
# per-cell filter. A full-box read (`window === nothing`) keeps the fast single bulk read.
function _read_level(g, ncomp::Int; window=nothing)
    pd = read(attributes(g)["prob_domain"])          # a Chombo "box" compound → NamedTuple
    # A 2-D Chombo file has no k box bounds at all. Without this the reader reached for `lo_k`
    # and died with a FieldError naming an internal field, which tells a user nothing. Mera is
    # three-dimensional throughout, so the honest answer is to say so and stop.
    hasproperty(pd, :lo_k) || error(
        "[Mera]: this is a 2-D Chombo file (its boxes carry only i and j bounds). " *
        "Mera analyses three-dimensional data, so it cannot read it. " *
        "The yt KelvinHelmholtz sample is 2-D; IsothermalSphere is 3-D.")
    lo = (Int(pd.lo_i), Int(pd.lo_j), Int(pd.lo_k))
    n = (Int(pd.hi_i)-lo[1]+1, Int(pd.hi_j)-lo[2]+1, Int(pd.hi_k)-lo[3]+1)
    dx = Float64(read(attributes(g)["dx"]))
    boxes = g["boxes"][]; off = g["data:offsets=0"][]
    dataset = g["data:datatype=0"]
    fulldata = window === nothing ? dataset[] : nothing          # one bulk read for the full path
    grids = Dict{Int,Array{Float64,3}}(c => zeros(Float64, n...) for c in 0:ncomp-1)
    exists = falses(n...)
    for (bi, b) in enumerate(boxes)
        bnx = b.hi_i-b.lo_i+1; bny = b.hi_j-b.lo_j+1; bnz = b.hi_k-b.lo_k+1
        nc = bnx*bny*bnz; start = Int(off[bi])
        i0 = b.lo_i-lo[1]; j0 = b.lo_j-lo[2]; k0 = b.lo_k-lo[3]
        exists[i0+1:i0+bnx, j0+1:j0+bny, k0+1:k0+bnz] .= true
        if window !== nothing
            s, r = window                                        # cell position = (i0+a)·s, a = 1…bnx
            ((i0+bnx)*s >= r[1] && (i0+1)*s <= r[2] &&
             (j0+bny)*s >= r[3] && (j0+1)*s <= r[4] &&
             (k0+bnz)*s >= r[5] && (k0+1)*s <= r[6]) || continue # box outside window → skip its data
        end
        blk = window === nothing ? (@view fulldata[start+1 : start+nc*ncomp]) :
                                   dataset[start+1 : start+nc*ncomp]   # per-box hyperslab read
        for c in 0:ncomp-1
            sub = reshape(@view(blk[c*nc + 1 : (c+1)*nc]), (bnx, bny, bnz))   # i fastest, then j, k
            grids[c][i0+1:i0+bnx, j0+1:j0+bny, k0+1:k0+bnz] .= sub
        end
    end
    return _Level(lo, n, dx, grids, exists)
end

# covered[L] = coarse cells that have a child at level L+1 (built from the finer exists/lo)
function _covered(coarse::_Level, fine::_Level, ref::Int)
    cov = falses(coarse.n...)
    flo = fine.lo; clo = coarse.lo; cn = coarse.n
    fi = findall(fine.exists)
    @inbounds for I in fi
        gi = (I[1]-1)+flo[1]; gj = (I[2]-1)+flo[2]; gk = (I[3]-1)+flo[3]
        ci = fld(gi, ref)-clo[1]+1; cj = fld(gj, ref)-clo[2]+1; ck = fld(gk, ref)-clo[3]+1
        (1<=ci<=cn[1] && 1<=cj<=cn[2] && 1<=ck<=cn[3]) && (cov[ci,cj,ck] = true)
    end
    return cov
end

"""
    getinfo_chombo(output, path; gamma=nothing, verbose=true)

Read the metadata of a Chombo HDF5 output: component names, level count and grid layout,
returned as an `InfoType`.

The adiabatic index, which ORION2 files need to turn their energy density into pressure, is not
in the file: Mera takes the `gamma` keyword, else a `gamma` entry in `pluto.ini` or `orion2.ini`
beside the output, else a number assigned in the problem's `init.c`/`init.cpp`, else 5/3.

The Chombo-specific entry point behind [`getinfo`](@ref), which dispatches here when it
detects a Chombo file. Prefer `getinfo`, which keeps your script code-agnostic.
"""
function getinfo_chombo(output::Int, path::String; gamma=nothing, verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = _chombo_file(output, path)
    h5open(fn, "r") do f
        a = attributes(f)
        ncomp = Int(read(a["num_components"])); nlev = Int(read(a["num_levels"]))
        comps = [String(read(a["component_$i"])) for i in 0:ncomp-1]
        time = Float64(read(a["time"]))
        n0 = let pd = read(attributes(f["level_0"])["prob_domain"]); Int(pd.hi_i)-Int(pd.lo_i)+1 end
        base = round(Int, log2(n0))
        2^base == n0 || error("Chombo reader: level-0 size $n0 must be a power of two.")
        dx0 = Float64(read(attributes(f["level_0"])["dx"]))

        # Refuse a 2-D file HERE, not later. getinfo used to assert ndim = 3 without looking,
        # so a 2-D snapshot passed inspection, printed a confident 3-D summary, and only failed
        # when gethydro reached for a k bound that was never there.
        let pd = read(attributes(f["level_0"])["prob_domain"])
            hasproperty(pd, :lo_k) || error(
                "[Mera]: $(basename(fn)) is a 2-D Chombo file (its boxes carry only i and j " *
                "bounds). Mera analyses three-dimensional data, so it cannot read it. " *
                "The yt KelvinHelmholtz sample is 2-D; IsothermalSphere is 3-D.")
        end

        info = InfoType(); info.descriptor = _external_descriptor()
        info.output = output; info.path = abspath(path); info.simcode = "CHOMBO"
        info.Narraysize = 0; info.ndim = 3
        info.levelmin = base; info.levelmax = base + nlev - 1
        info.boxlen = n0 * dx0                       # physical domain (code length = cm)
        info.time = time; info.gamma = _pluto_gamma(path, gamma, verbose)
        info.aexp = 1.0; info.H0 = 1.0; info.omega_m = 1.0; info.omega_l = 0.0; info.omega_k = 0.0; info.omega_b = 0.0
        info.unit_l = 1.0; info.unit_d = 1.0; info.unit_t = 1.0; info.unit_v = 1.0; info.unit_m = 1.0
        info.hydro = true; info.gravity = false; info.particles = false
        info.rt = false; info.clumps = false; info.sinks = false
        # canonical hydro variables we will expose (mapped from the components present)
        vlist = Symbol[]
        for c in comps
            haskey(_CHOMBO_MAP, c) || continue
            sym = _CHOMBO_MAP[c][1]; sym in vlist || push!(vlist, sym)
        end
        info.variable_list = vlist; info.nvarh = length(vlist)
        info.gravity_variable_list = Symbol[]; info.particles_variable_list = Symbol[]
        info.rt_variable_list = Symbol[]; info.clumps_variable_list = Symbol[]; info.sinks_variable_list = Symbol[]
        info.ncpu = 1
        info.mtime = Dates.unix2datetime(round(Int, mtime(fn))); info.ctime = info.mtime
        createconstants!(info); createscales!(info)
        _fill_undefined!(info)
        if verbose
            println("Code: CHOMBO  (PLUTO-AMR / Orion format)")
            println("output: ", output, "  time: ", round(time, sigdigits=5), " [code units]")
            println("AMR levels ", info.levelmin, "–", info.levelmax, "  boxlen = ", info.boxlen)
            println("components: (", join(comps, ", "), ")")
            println("variables: (", join(string.(vlist), ", "), ")")
            println("-------------------------------------------------------")
        end
        return info
    end
end

"""
    gethydro_chombo(info; xrange, yrange, zrange, center, range_unit=:standard, verbose=true)

Read cell data from a Chombo HDF5 output into a `HydroDataType`, optionally restricted to a
spatial range.

The Chombo-specific entry point behind [`gethydro`](@ref), which dispatches here for Chombo
data. Prefer `gethydro`, which keeps your script code-agnostic.
"""
function gethydro_chombo(info::InfoType;
                         xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                         center=[0., 0., 0.], range_unit::Symbol=:standard, verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = _chombo_file(round(Int, info.output), info.path)
    h5open(fn, "r") do f
        a = attributes(f)
        ncomp = Int(read(a["num_components"])); nlev = Int(read(a["num_levels"]))
        comps = [String(read(a["component_$i"])) for i in 0:ncomp-1]
        # spatial window (box-normalised); read only intersecting boxes per level when set
        ranges, fullbox = _external_ranges(info, xrange, yrange, zrange, center, range_unit)
        levels = [_read_level(f["level_$L"], ncomp;
                              window = fullbox ? nothing : (1.0/2.0^(info.levelmin + L), ranges))
                  for L in 0:nlev-1]
        ref = 2

        # which component index supplies each canonical symbol, and how to combine
        rho_c = findfirst(c -> get(_CHOMBO_MAP, c, (:none,:none))[2] === :rho, comps)
        vel = Dict{Symbol,Tuple{Int,Symbol}}()      # :vx => (comp_index, :direct|:mom)
        prs = nothing
        for (ci, c) in enumerate(comps)
            haskey(_CHOMBO_MAP, c) || continue
            sym, kind = _CHOMBO_MAP[c]
            if kind === :direct || kind === :mom
                vel[sym] = (ci-1, kind)
            elseif kind === :energy
                prs = ci-1
            end
        end

        lvlcol = Int32[]; cxcol = Int32[]; cycol = Int32[]; czcol = Int32[]
        cols = Dict(s => Float64[] for s in info.variable_list)
        for (Li, lv) in enumerate(levels)
            rlevel = info.levelmin + (Li-1)
            cov = Li < nlev ? _covered(lv, levels[Li+1], ref) : falses(lv.n...)
            leaf = lv.exists .& .!cov
            idx = findall(leaf)
            isempty(idx) && continue
            for I in idx
                push!(lvlcol, rlevel)
                push!(cxcol, I[1]); push!(cycol, I[2]); push!(czcol, I[3])
            end
            rho_here = rho_c === nothing ? nothing : [lv.grids[rho_c-1][I] for I in idx]
            for s in info.variable_list
                if s === :rho
                    append!(cols[s], rho_here)
                elseif haskey(vel, s)
                    ci, kind = vel[s]
                    v = [lv.grids[ci][I] for I in idx]
                    kind === :mom && (v = v ./ rho_here)        # momentum → velocity
                    append!(cols[s], v)
                elseif s === :p && prs !== nothing
                    # energy-density → gas pressure: (γ-1)(E - ½ρv² - ½B²); ORION2's total
                    # energy holds no gravitational term
                    E = [lv.grids[prs][I] for I in idx]
                    vx = haskey(vel,:vx) ? [lv.grids[vel[:vx][1]][I] for I in idx] : zero(E)
                    vy = haskey(vel,:vy) ? [lv.grids[vel[:vy][1]][I] for I in idx] : zero(E)
                    vz = haskey(vel,:vz) ? [lv.grids[vel[:vz][1]][I] for I in idx] : zero(E)
                    vel[:vx][2] === :mom && (vx = vx ./ rho_here; vy = vy ./ rho_here; vz = vz ./ rho_here)
                    B2 = zero(E)
                    for b in (:bx, :by, :bz)
                        haskey(vel, b) && (B2 .+= [lv.grids[vel[b][1]][I] for I in idx] .^ 2)
                    end
                    append!(cols[s], (info.gamma-1) .* (E .- 0.5 .* rho_here .* (vx.^2 .+ vy.^2 .+ vz.^2) .- 0.5 .* B2))
                else
                    append!(cols[s], zeros(length(idx)))
                end
            end
        end

        allcols = Any[lvlcol, cxcol, cycol, czcol]
        names = Symbol[:level, :cx, :cy, :cz]
        for s in info.variable_list; push!(allcols, cols[s]); push!(names, s); end
        if !fullbox                                         # exact per-cell clip (box prune is conservative)
            keep = _external_keep(ranges, lvlcol, cxcol, cycol, czcol)
            verbose && println("[Mera]: load-time range selection → ", count(keep), "/",
                               length(lvlcol), " leaf cells")
            all(keep) || (allcols = _select_cols(allcols, keep))
        end
        data = sorted_table(allcols...; names=names, pkey=[:level,:cx,:cy,:cz])

        h = HydroDataType(); h.data = data; h.info = info
        h.lmin = info.levelmin; h.lmax = info.levelmax; h.boxlen = info.boxlen
        h.ranges = ranges
        h.selected_hydrovars = collect(1:length(info.variable_list))
        h.used_descriptors = Dict{Any,Any}(); h.smallr = 0.; h.smallc = 0.; h.scale = info.scale
        verbose && println("[Mera]: CHOMBO AMR → ", length(allcols[1]), " leaf cells, levels ",
                           info.levelmin, "–", info.levelmax, ", vars ", join(string.(info.variable_list), ", "))
        return h
    end
end
