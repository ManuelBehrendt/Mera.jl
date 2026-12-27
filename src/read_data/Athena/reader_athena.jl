# ====================================================================================
# Athena++ reader (HDF5 ".athdf")
#
# A frontend for the Athena++ code (Stone et al. 2020). Reads an Athena++ HDF5 snapshot
# (`<basename>.outN.NNNNN.athdf`) — a set of logically-Cartesian MeshBlocks, each at an AMR
# `level` and `LogicalLocation` — into the SAME Mera structs the RAMSES reader produces: a
# `HydroDataType` whose cells follow Mera's `(:level, :cx, :cy, :cz, <vars…>)` convention, so
# the whole analysis layer (getvar / projection / profiles / subregion / filterdata / clumpfind)
# runs unchanged.
#
# Coordinate translation (the one thing that must be exactly right): a MeshBlock at Athena level
# `L`, logical location `(l1,l2,l3)` and block size `(nx1,nx2,nx3)` contributes cells with
#     ramses_level = level of the root grid + L       # the smallest cube of 2^level cells per side
#                                                     # that holds the root grid (`_enclosing_cube`)
#     cx = l1·nx1 + a   (a = 1…nx1, 1-based)          # global index on the level-L cell lattice
# — the same 1-based level-lattice indexing the PLUTO/RAMSES uniform-grid readers use. The file also
# holds the edges of every block (`x1f`, …), which `_athena_blocks` checks this rule against.
#
# Scope (v1): 3-D Cartesian, hydro (and MHD cell-centred fields). Variables are mapped from the
# Athena++ `VariableNames` to Mera's canonical symbols.
# ====================================================================================

# Athena++ variable name → Mera canonical symbol. A file of conserved variables (`variable = cons`)
# holds the momentum densities and the total energy density (`_ATHENA_CONSERVED`); the reader turns
# them into the velocities and the pressure.
const _ATHENA_VARMAP = Dict(
    "rho"=>:rho, "press"=>:p, "vel1"=>:vx, "vel2"=>:vy, "vel3"=>:vz,
    "Bcc1"=>:bx, "Bcc2"=>:by, "Bcc3"=>:bz, "phi"=>:gpot,        # self-gravity potential → :gpot
    "dens"=>:rho, "Etot"=>:p, "mom1"=>:vx, "mom2"=>:vy, "mom3"=>:vz,
    # --- chemistry species abundances (Athena writes them as `r<species>`) → canonical x-fractions.
    #     They land as direct columns, so getvar(:xHI)/:xH2/:xCO/… return them across codes.
    "rH"=>:xHI, "rH2"=>:xH2, "rH+"=>:xHII, "rH2+"=>:xH2II, "rH3+"=>:xH3II, "re"=>:xe, "r*e"=>:xe,
    "rHe+"=>:xHeII, "rC+"=>:xCII, "rCO"=>:xCO, "rCHx"=>:xCHx, "rOHx"=>:xOHx,
    "rHCO+"=>:xHCOII, "rO+"=>:xOII, "rSi+"=>:xSiII,
    # --- radiative-transfer fields. nr_radiation: Er/Fr*. six-ray chem radiation: per-frequency
    #     mean intensity ir_avg0..N → canonical photon groups :Np1..:Np(N+1) (RAMSES-RT convention).
    "Er"=>:Erad, "Fr1"=>:Frad_x, "Fr2"=>:Frad_y, "Fr3"=>:Frad_z,
    "ir_avg0"=>:Np1, "ir_avg1"=>:Np2, "ir_avg2"=>:Np3, "ir_avg3"=>:Np4,
    "ir_avg4"=>:Np5, "ir_avg5"=>:Np6, "ir_avg6"=>:Np7, "ir_avg7"=>:Np8)

const _ATHENA_CONSERVED = Dict("Etot"=>:energy, "mom1"=>:mom, "mom2"=>:mom, "mom3"=>:mom)

# The output number in the name of a snapshot, `<basename>.outN.NNNNN.athdf`.
function _athena_number(file::AbstractString)
    m = match(r"\.(\d+)\.athdf$"i, file)
    return m === nothing ? nothing : parse(Int, m.captures[1])
end

# Output numbers present in a directory of Athena++ snapshots, for timeseries/movies.
function _athena_output_numbers(path::String)
    isdir(path) || return Int[]
    return sort(unique(Int[n for n in map(_athena_number, readdir(path)) if n !== nothing]))
end

# The files of one output in a folder. A run writes one per <output> block of its athinput file
# (`blast.out1.00005.athdf`, `blast.out2.00005.athdf`), with different variables; the first is read.
_athena_files(output::Int, path::String) =
    _files_of_output("Athena++", output, path,
                     sort(filter(f -> endswith(lowercase(f), ".athdf"), readdir(path))), _athena_number)

# The snapshot file: a file given by its path, or that of the output in a folder.
function _athena_file(output::Int, path::String)
    (isfile(path) && endswith(lowercase(path), ".athdf")) && return path
    isdir(path) || error("Athena++: $path is neither a .athdf file nor a directory.")
    return joinpath(path, first(_athena_files(output, path)))
end

# The root grid, checked for what Mera needs: Cartesian cells that are all cubes of one size.
# Returns the cells per axis, the size of a cell and the lower corner of the domain.
function _athena_grid(f)
    a = attributes(f)
    coord = lowercase(String(read(a["Coordinates"])))
    coord == "cartesian" || error("Athena++ reader (v1): cartesian coordinates only; got $coord.")
    n = Tuple(Int.(read(a["RootGridSize"])))
    all(>(1), n) || error("Athena++ reader (v1): 3-D only; this run has a root grid of $(join(n, "×")) cells.")
    x = [Float64.(read(a["RootGridX$d"])) for d in 1:3]      # (min, max, ratio of neighbouring cells)
    all(r -> isapprox(r[3], 1; atol=1e-6), x) || error("Athena++ reader: the root grid is stretched " *
        "(RootGridX1 to X3 name the ratio of neighbouring cells); Mera needs cells of one size.")
    dx = _cubic_cell("Athena++", [(x[d][2] - x[d][1]) / n[d] for d in 1:3])
    return n, dx, Tuple(r[1] for r in x)
end

# The MeshBlocks: cells per axis, AMR level and logical location of each. The file also holds the
# edges of every block. They must be where the logical location puts them; a file with ghost zones, a
# slice or a sum along an axis has other blocks, and its cells would land in wrong places.
function _athena_blocks(f, dx::Float64, corner)
    a = attributes(f)
    nb = Tuple(Int.(read(a["MeshBlockSize"])))
    levels = Int.(read(f["Levels"]))
    ll = Int.(read(f["LogicalLocations"]))                    # (3, blocks)
    for d in 1:3
        haskey(f, "x$(d)f") || continue
        edges = Float64.(read(f["x$(d)f"]))                   # (cells + 1, blocks)
        for m in eachindex(levels)
            h = dx / 2.0^levels[m]
            lo = corner[d] + ll[d, m] * nb[d] * h
            far(x, expected) = abs(x - expected) > h / 4 + 1e-6 * abs(expected)      # x1f may be Float32
            (far(edges[1, m], lo) || far(edges[end, m], lo + nb[d] * h)) && error("Athena++ reader: " *
                "the MeshBlocks of this file do not fill their places in the grid along x$d. It holds " *
                "ghost zones, a slice or a sum along an axis; Mera needs the plain 3-D output.")
        end
    end
    return nb, levels, ll
end

# The adiabatic index of the run. Athena++ writes it into the input file (`<hydro> gamma` in
# athinput.<problem>), not into the .athdf; without it the thermal energy of a γ = 1.4 run came out
# 0.6 times too small. The `gamma` keyword wins; else read from the athinput beside the output or in
# the folder above, else 5/3.
function _athena_gamma(path::AbstractString, gamma, verbose::Bool)
    gamma === nothing || return Float64(gamma)
    for f in _files_matching(_snapshot_dirs(path), r"^athinput\.")
        g = get(something(_athinput(f), Dict()) |> d -> get(d, "hydro", Dict()), "gamma", nothing)
        g isa Real && return Float64(g)
    end
    verbose && println("[Mera]: no athinput file with <hydro> gamma beside the output; assuming " *
                       "gamma = 5/3. Pass gamma= to getinfo if the run used another value.")
    return 5 / 3
end

"""
    getinfo_athena(output::Int, path::String; unit_length=1.0, unit_density=1.0,
                   unit_velocity=1.0, gamma=nothing, verbose=true) -> InfoType

Read Athena++ HDF5 (`.athdf`) snapshot metadata for `output` in `path` (a directory holding the
`…NNNNN.athdf` file, or the file itself) into a Mera `InfoType` (`simcode = "Athena++"`). The
AMR level range maps to `levelmin`/`levelmax` (`levelmin == levelmax` ⇒ uniform grid). Feed the
result to [`gethydro`](@ref).

A run with several HDF5 outputs writes several files with one number. The first one is read and a
message names them all; give the path of another file to read that.

**Grid.** The root grid may have any shape with cells that are cubes of one size. If it is not a cube
of 2^L cells per side, it sits in the smallest one that holds it, and positions are measured from
its lower corner; `getinfo` says where that is.

**Adiabatic index.** Read from `<hydro> gamma` in the run's `athinput.<problem>` beside the output
(or in the folder above); the `.athdf` does not record it. `gamma=` gives it by hand. With neither,
γ = 5/3 is assumed, and a message says so.

**Units.** Athena++ data is in **code units**; supply the run's CGS `unit_length`/`unit_density`/
`unit_velocity` for physical `:kpc`/`:Msol`/… conversions (defaults treat the run as
dimensionless, see [`getinfo_pluto`](@ref) for the same convention).
"""
function getinfo_athena(output::Int, path::String; unit_length::Real=1.0, unit_density::Real=1.0,
                        unit_velocity::Real=1.0, gamma::Union{Real,Nothing}=nothing, verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = _athena_file(output, path)
    info = InfoType(); info.descriptor = _external_descriptor()
    h5open(fn, "r") do f
        a = attributes(f)
        n, dx, corner = _athena_grid(f)
        _athena_blocks(f, dx, corner)
        rootlevel, boxlen = _enclosing_cube(n, dx)
        maxlevel  = Int(read(a["MaxLevel"]))
        varnames = String.(read(a["VariableNames"]))
        info.output = output; info.path = abspath(path); info.simcode = "Athena++"
        info.Narraysize = 0; info.ndim = 3
        info.levelmin = rootlevel; info.levelmax = rootlevel + maxlevel
        info.boxlen = boxlen
        info.time = Float64(read(a["Time"])); info.gamma = _athena_gamma(path, gamma, verbose)
        info.aexp = 1.0; info.H0 = 1.0; info.omega_m = 1.0; info.omega_l = 0.0
        info.omega_k = 0.0; info.omega_b = 0.0
        info.unit_l = Float64(unit_length); info.unit_d = Float64(unit_density)
        info.unit_v = Float64(unit_velocity); info.unit_t = info.unit_l / info.unit_v
        info.unit_m = info.unit_d * info.unit_l^3
        _code_units_notice("Athena++", unit_length, unit_density, unit_velocity; verbose=verbose)
        info.hydro = true; info.gravity = false; info.particles = false
        info.rt = false; info.clumps = false; info.sinks = false
        info.variable_list = [get(_ATHENA_VARMAP, v, Symbol(v)) for v in varnames]
        info.nvarh = length(varnames)
        info.gravity_variable_list = Symbol[]; info.particles_variable_list = Symbol[]
        info.rt_variable_list = Symbol[]; info.clumps_variable_list = Symbol[]; info.sinks_variable_list = Symbol[]
        info.ncpu = Int(read(a["NumMeshBlocks"]))
        info.mtime = Dates.unix2datetime(round(Int, mtime(fn))); info.ctime = info.mtime
        if verbose
            printtime("", verbose)
            println("Code: ", info.simcode)
            println("output: ", output, "  time: ", round(info.time, sigdigits=5), " [code units]")
            println("root grid: ", join(n, "×"), " (level ", rootlevel, "), MaxLevel ", maxlevel,
                    " ⇒ levels ", info.levelmin, ":", info.levelmax, ", boxlen = ", info.boxlen)
            _domain_notice(n, rootlevel, corner)
            isdir(path) && _several_files_notice("Athena++", output, _athena_files(output, path), verbose)
            println("MeshBlocks: ", info.ncpu, "   variables: (", join(string.(info.variable_list), ", "), ")")
            println("-------------------------------------------------------")
        end
    end
    createconstants!(info); createscales!(info)
    _fill_undefined!(info)
    return info
end

# Type-stable cell fill (function barrier): the HDF5 datasets come back as `Any` from `read`,
# so the per-element work MUST happen behind a typed-argument function or it boxes every value
# (a real Athena++ AMR snapshot is ~1e7 cells × ~8 vars).
function _athena_fill_col!(col::Vector{Float64}, arr::AbstractArray{<:Real,5}, li::Int,
                           nblk::Int, nx1::Int, nx2::Int, nx3::Int)
    k = 0
    @inbounds for m in 1:nblk, c in 1:nx3, b in 1:nx2, a in 1:nx1
        k += 1
        col[k] = arr[a, b, c, m, li]
    end
end

# --- block I/O pruning: read only the MeshBlocks a spatial window intersects ---

# normalised bounding box [x0,x1,y0,y1,z0,z1] of MeshBlock at level L, logical loc (l1,l2,l3)
@inline function _athena_block_bbox(L::Int, l1::Int, l2::Int, l3::Int, nx1::Int, nx2::Int, nx3::Int)
    s = 1.0 / 2.0^L
    return ((l1*nx1)*s, (l1*nx1+nx1)*s, (l2*nx2)*s, (l2*nx2+nx2)*s, (l3*nx3)*s, (l3*nx3+nx3)*s)
end

# indices of the blocks whose bbox intersects `ranges` (inclusive; the per-cell filter is exact)
function _athena_select_blocks(ranges, nblk, nx1, nx2, nx3, ll, levels, rootlevel)
    sel = Int[]
    @inbounds for m in 1:nblk
        L = rootlevel + levels[m]
        x0, x1, y0, y1, z0, z1 = _athena_block_bbox(L, Int(ll[1,m]), Int(ll[2,m]), Int(ll[3,m]), nx1, nx2, nx3)
        (x1 >= ranges[1] && x0 <= ranges[2] && y1 >= ranges[3] && y0 <= ranges[4] &&
         z1 >= ranges[5] && z0 <= ranges[6]) && push!(sel, m)
    end
    return sel
end

# fill the index columns for a chosen subset of blocks (compacted, in `sel` order)
function _athena_fill_idx_sel!(cx, cy, cz, lvl, sel, nx1, nx2, nx3, ll, levels, rootlevel)
    k = 0
    @inbounds for m in sel
        L = Int32(rootlevel + levels[m]); l1 = Int(ll[1,m]); l2 = Int(ll[2,m]); l3 = Int(ll[3,m])
        for c in 1:nx3, b in 1:nx2, a in 1:nx1
            k += 1
            cx[k] = l1*nx1 + a; cy[k] = l2*nx2 + b; cz[k] = l3*nx3 + c; lvl[k] = L
        end
    end
end

# fill one variable column from a single-block hyperslab (nx1,nx2,nx3,1,nvar) at offset `pos`
function _athena_fill_col_block!(col::Vector{Float64}, slab::AbstractArray{<:Real,5}, li::Int,
                                 pos::Int, nx1::Int, nx2::Int, nx3::Int)
    k = pos
    @inbounds for c in 1:nx3, b in 1:nx2, a in 1:nx1
        k += 1
        col[k] = slab[a, b, c, 1, li]
    end
end

"""
    gethydro_athena(info::InfoType; xrange, yrange, zrange, center, range_unit, verbose=true) -> HydroDataType

Read an Athena++ HDF5 snapshot described by `info` (from [`getinfo_athena`](@ref)) into a
`HydroDataType` with columns `(:level, :cx, :cy, :cz, <vars…>)` in Mera's AMR convention, so the
analysis layer works on it unchanged. Each MeshBlock's cells are placed on the level lattice via
its `LogicalLocation` and `level`. From a file of conserved variables the velocities and the
pressure are computed.

`xrange`/`yrange`/`zrange` (+ `center`, `range_unit`) select a spatial window at load time
(the leaf-cell analogue of Athena++'s own `athdf(x1_min=…, x1_max=…)`), exactly as for the
RAMSES [`gethydro`](@ref); the returned object's `ranges` records it.
"""
function gethydro_athena(info::InfoType;
                         xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                         center=[0., 0., 0.], range_unit::Symbol=:standard, verbose::Bool=true)
    verbose = checkverbose(verbose)
    fn = _athena_file(round(Int, info.output), info.path)
    data = nothing; ncell = 0; vsyms = info.variable_list; ranges = [0., 1., 0., 1., 0., 1.]
    h5open(fn, "r") do f
        a = attributes(f)
        _, dx, corner = _athena_grid(f)
        (nx1, nx2, nx3), levels, ll = _athena_blocks(f, dx, corner)
        rootlevel = info.levelmin; nblk = length(levels)
        dsetnames = String.(read(a["DatasetNames"]))
        numvars   = Int.(read(a["NumVariables"]))            # variable count per dataset
        # map each global variable to its (dataset, local index), grouped per dataset
        varloc = Tuple{Int,Int}[]
        for (di, nv) in enumerate(numvars), li in 1:nv; push!(varloc, (di, li)); end
        dvars = [Tuple{Int,Int}[] for _ in dsetnames]        # dataset → [(global vi, local li)…]
        for (vi, (di, li)) in enumerate(varloc); push!(dvars[di], (vi, li)); end

        # Which blocks to read? A spatial window reads only the intersecting MeshBlocks (yt-style
        # block pruning); a full box keeps the fast bulk read of every block.
        fullbox = false; sel = Int[]
        ranges, fullbox = _external_ranges(info, xrange, yrange, zrange, center, range_unit)
        sel = fullbox ? collect(1:nblk) :
              _athena_select_blocks(ranges, nblk, nx1, nx2, nx3, ll, levels, rootlevel)
        nsel = length(sel); blockcells = nx1 * nx2 * nx3; ncell = nsel * blockcells

        cx = Vector{Int32}(undef, ncell); cy = similar(cx); cz = similar(cx); lvl = similar(cx)
        _athena_fill_idx_sel!(cx, cy, cz, lvl, sel, nx1, nx2, nx3, ll, levels, rootlevel)
        vcols = [Vector{Float64}(undef, ncell) for _ in vsyms]
        if fullbox
            for di in eachindex(dsetnames)                   # one full read per dataset (fast path)
                arr = read(f[dsetnames[di]])                 # (nx1,nx2,nx3,nblk,nvar_d)
                for (vi, li) in dvars[di]
                    _athena_fill_col!(vcols[vi], arr, li, nblk, nx1, nx2, nx3)
                end
            end
        else
            dsetobjs = [f[d] for d in dsetnames]             # dataset handles, sliced per block
            for (s, m) in enumerate(sel)                     # read ONLY the selected blocks
                pos = (s-1) * blockcells
                for di in eachindex(dsetobjs)
                    slab = dsetobjs[di][:, :, :, m:m, :]      # (nx1,nx2,nx3,1,nvar_d) hyperslab
                    for (vi, li) in dvars[di]
                        _athena_fill_col_block!(vcols[vi], slab, li, pos, nx1, nx2, nx3)
                    end
                end
            end
        end

        varnames = String.(read(a["VariableNames"]))
        _conserved_to_primitive!(Dict(zip(vsyms, vcols)),
            Dict(v => get(_ATHENA_CONSERVED, name, :direct) for (v, name) in zip(vsyms, varnames)), info.gamma, fn)

        cols = Any[lvl, cx, cy, cz]; names = Symbol[:level, :cx, :cy, :cz]
        for (vi, vsym) in enumerate(vsyms); push!(cols, vcols[vi]); push!(names, vsym); end
        if !fullbox                                          # block prune is conservative → exact per-cell filter
            keep = _external_keep(ranges, lvl, cx, cy, cz)
            verbose && println("[Mera]: load-time range selection → ", count(keep), "/", ncell,
                               " leaf cells in ", nsel, "/", nblk, " MeshBlocks")
            all(keep) || (cols = _select_cols(cols, keep))
        end
        ncell = length(cols[1])
        data = sorted_table(cols...; names=names, pkey=[:level, :cx, :cy, :cz])
    end
    h = HydroDataType()
    h.data = data; h.info = info; h.lmin = info.levelmin; h.lmax = info.levelmax; h.boxlen = info.boxlen
    h.ranges = ranges; h.selected_hydrovars = collect(1:length(vsyms))
    h.used_descriptors = Dict{Any,Any}(); h.smallr = 0.; h.smallc = 0.; h.scale = info.scale
    verbose && println("[Mera]: Athena++ hydro $(ncell) cells, vars ", join(string.(vsyms), ", "))
    return h
end
