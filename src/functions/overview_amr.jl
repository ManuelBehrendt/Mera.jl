# overview_amr.jl
#
# The AMR structure of a RAMSES output, from the amr file headers alone.
#
# Every amr file starts with a header that lists, for every level, how many grids of each
# domain the file holds: the grids of its own domain, and copies of grids of neighbouring
# domains. The readers use these numbers to jump to their own block. Here they are collected
# over all files, which gives the number of cells per level, how the cells are spread over the
# domains, and how much of every file the readers jump over. No cell is read, so this takes
# seconds for any size of simulation.

"""
    amroverview(info::InfoType; max_threads=Threads.nthreads(), verbose=true)

Describe the AMR structure of a RAMSES output from the amr file headers alone, without
reading any cells.

Every amr file lists, for every level, how many grids of each domain it holds. Collected over
all files, these numbers give the cells per level, how the cells are spread over the domains,
and how much of every file belongs to other domains. It takes seconds even for a simulation
with thousands of files, so call it before you decide which `lmax` to load.

Each grid holds 8 cells. A cell is a leaf when it is not refined further, so the leaf cells of
level `l` are `8 * grids(l) - grids(l+1)`.

# Keywords
- `max_threads`: threads used to read the headers.
- `verbose`: print the table.

# Returns
A `NamedTuple`:
- `table`: an `IndexedTable` with one row per level from `levelmin` to the finest level with
  grids, and the columns
  - `:level`, `:cellsize` (code units, like [`amroverview`](@ref) of loaded data),
  - `:grids`: grids of this level, summed over the domains,
  - `:cells`: leaf cells of this level,
  - `:cells_upto`: cells you get with `gethydro(info, lmax=level)`,
  - `:domains`: domains that own grids at this level,
  - `:copies`: grids of this level that the files hold as copies of other domains' grids,
  - `:emptyblocks`: share of the blocks of this level that are empty, over all files.
- `grids`: `ncpu × nlevelmax` matrix, own grids of every domain and level.
- `copies`: `ncpu × nlevelmax` matrix, copies held by the file of every domain.
- `emptyblocks`: `ncpu × nlevelmax` matrix, empty blocks in the file of every domain.
- `info`: the `InfoType` the overview was made from.

Plot it with [`amrplot`](@ref).

# Examples
```julia
info = getinfo(300, "/path/to/simulation")
ov = amroverview(info)
ov.table                                  # cells per level
sum(ov.table.columns.cells)               # leaf cells of the whole output

# how many cells would lmax = 10 give?
filter(r -> r.level == 10, ov.table)

using CairoMakie
amrplot(ov)
```
"""
function amroverview(info::InfoType; max_threads::Int=Threads.nthreads(), verbose::Bool=true)
    verbose = checkverbose(verbose)
    info.simcode == "RAMSES" ||
        error("amroverview(info) reads RAMSES amr files; this output is $(info.simcode). " *
              "Load the data and call amroverview on it instead.")
    info.ndim == 3 || error("amroverview(info) supports 3-D outputs only.")

    ncpu  = info.ncpu
    nlev  = info.grid_info.nlevelmax
    nb    = info.grid_info.nboundary
    amr   = createpath(info.output, info.path).amr

    grids  = zeros(Int, ncpu, nlev)
    copies = zeros(Int, ncpu, nlev)
    empty  = zeros(Int, ncpu, nlev)

    # Each task reads whole files and writes only the columns of its own files, so the
    # matrices need no lock. Files are handed out one at a time, which balances slow disks.
    next = Threads.Atomic{Int}(1)
    ntasks = clamp(max_threads, 1, max(Threads.nthreads(), 1))
    @sync for _ in 1:min(ntasks, ncpu)
        Threads.@spawn begin
            numbl = zeros(Int32, ncpu, nlev)
            numbound = zeros(Int32, nb, nlev)
            while (icpu = Threads.atomic_add!(next, 1)) <= ncpu
                _amr_header_counts!(numbl, numbound, getproc2string(amr, icpu), nb)
                for l in 1:nlev
                    own = Int(numbl[icpu, l])
                    held = sum(Int, view(numbl, :, l))
                    nzero = count(iszero, view(numbl, :, l))
                    if nb > 0
                        held += sum(Int, view(numbound, :, l))
                        nzero += count(iszero, view(numbound, :, l))
                    end
                    grids[icpu, l]  = own
                    copies[icpu, l] = held - own
                    empty[icpu, l]  = nzero
                end
            end
        end
    end

    table = _amr_level_table(grids, copies, empty, info.levelmin, info.boxlen, ncpu + nb)
    verbose && _print_amroverview(table, ncpu)
    return (table=table, grids=grids, copies=copies, emptyblocks=empty, info=info)
end

# The grid counts of one amr file: own and copied grids of every domain, and the boundary
# grids. The header layout is the one the readers skip (see read_grid_counts).
function _amr_header_counts!(numbl, numbound, path::AbstractString, nb::Integer)
    f = FortranFile(path)
    try
        skiplines(f, 21)
        read(f, numbl)
        if nb > 0
            skiplines(f, 3)              # numbtot, then two records before the boundary grids
            read(f, numbound)
        end
    finally
        close(f)
    end
    return nothing
end

# The cells that a read down to a level gives, for every level of a RAMSES output. RAMSES writes the number
# of grids of the whole run per level into the header of every file, so the first file is enough. A grid has
# 8 cells: such a read takes the leaf cells of the coarser levels and all cells of the last one, also the
# refined ones. `nothing` for other codes, and when the header cannot be read.
function _cells_upto(info)
    isdefined(info, :simcode) && info.simcode == "RAMSES" && info.ndim == 3 || return nothing
    grids = try
        _grids_per_level(info.fnames.amr * "out00001", Int(info.grid_info.nlevelmax))
    catch
        return nothing
    end
    leaves = 8 .* grids[1:end-1] .- grids[2:end]
    return cumsum([0; leaves]) .+ 8 .* grids
end

# The first row of the record numbtot(10, nlevelmax), which follows the own and copied grids (see
# _amr_header_counts!). RAMSES can be built to count with 8 bytes; the length of the record tells.
function _grids_per_level(path::AbstractString, nlevelmax::Int)
    f = FortranFile(path)
    try
        skiplines(f, 22)
        bytes = read(f.io, Int32)
        T = bytes == 40nlevelmax ? Int32 : bytes == 80nlevelmax ? Int64 : error("unexpected amr header in $path")
        return Int.(read!(f.io, Matrix{T}(undef, 10, nlevelmax))[1, :])
    finally
        close(f)
    end
end

# One row per level, from levelmin to the finest level that has grids.
function _amr_level_table(grids, copies, empty, levelmin::Integer, boxlen::Real, nblocks::Integer)
    ncpu, nlev = size(grids)
    G = vec(sum(grids, dims=1))
    lfine = something(findlast(>(0), G), levelmin)
    levels = collect(levelmin:max(lfine, levelmin))

    leaf(l)  = 8G[l] - (l < nlev ? G[l+1] : 0)
    upto(l)  = sum(leaf(k) for k in 1:l-1; init=0) + 8G[l]

    cells    = [leaf(l) for l in levels]
    cupto    = [upto(l) for l in levels]
    domains  = [count(>(0), view(grids, :, l)) for l in levels]
    ncopies  = [sum(view(copies, :, l)) for l in levels]
    eshare   = [sum(view(empty, :, l)) / (ncpu * nblocks) for l in levels]
    cellsize = [boxlen / 2^l for l in levels]

    return table(levels, cellsize, G[levels], cells, cupto, domains, ncopies, eshare,
                 names=[:level, :cellsize, :grids, :cells, :cells_upto, :domains,
                        :copies, :emptyblocks])
end

function _print_amroverview(t, ncpu)
    println("AMR structure from the headers of ", ncpu, " amr files (no cells read)")
    # the headers are the column names of the returned table
    @printf("%6s %12s %14s %14s %9s %14s %12s\n", "level", "cellsize", "cells",
            "cells_upto", "domains", "copies", "emptyblocks")
    for r in rows(t)
        @printf("%6d %12.4g %14d %14d %9d %14d %11.1f%%\n", r.level, r.cellsize, r.cells,
                r.cells_upto, r.domains, r.copies, 100r.emptyblocks)
    end
    @printf("leaf cells in total: %d\n", sum(select(t, :cells)))
    return nothing
end


# ── Plotting (provided by the Makie package extension MeraMakieExt) ───────────
"""
    amrplot(ov; unit=:standard, size=(1500, 480)) -> Makie.Figure

Plot an AMR overview made by [`amroverview(info)`](@ref amroverview):

1. leaf cells per level, and the cells you get when you load up to that level;
2. the own cells of every domain at every level, which shows how the work is spread;
3. per level, the grids of the own domain against the copies of other domains' grids that
   the files hold, which the readers jump over.

`unit` sets the unit of the cell sizes on the first panel, e.g. `:pc` or `:kpc`;
`:standard` keeps code units.

Needs a Makie backend (`using CairoMakie`).

```julia
using Mera, CairoMakie
info = getinfo(300, "/path/to/simulation")
fig = amrplot(amroverview(info, verbose=false), unit=:pc)
save("amr_structure.png", fig)
```
"""
amrplot(ov::NamedTuple; kwargs...) = _plot_amr(ov; kwargs...)
_plot_amr(ov; kwargs...) =
    error("amrplot needs a Makie backend, load one first: `using CairoMakie` (or GLMakie).")
