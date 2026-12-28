# The cells the hydro, gravity and rt readers keep, column by column, and the table built from them.
#
# Each thread appends its cells to one column per quantity. A column is a list of large chunks of
# fixed capacity: a chunk takes memory only where it is written, and it never moves once filled.
# For the table, only the key columns are joined, to find the sorted order. Every other column is
# written from its chunks straight to its sorted place, and each chunk is dropped once copied. So
# the cells are not held twice (as read and as joined) nor three times (as joined and as sorted).

const CHUNK_VALUES = Ref(2^20)          # values per chunk: 8 MiB for Float64 or Int (tests use few)

const Chunks{T} = Vector{Vector{T}}

# How many values chunk number k takes. The first ones are small: Julia counts reserved memory too, and
# a load of a few cells would spend its time on garbage collection if it reserved large chunks.
chunk_capacity(k, chunk) = min(chunk, 2^12 << min(k - 1, 40))

function push_chunked!(c::Chunks{T}, x, chunk::Int) where {T}
    if isempty(c) || length(c[end]) == chunk_capacity(length(c), chunk)
        push!(c, sizehint!(T[], chunk_capacity(length(c) + 1, chunk)))
    end
    push!(c[end], x)
    return c
end

nvalues(c::Chunks) = sum(length, c; init=0)

# Keep the first n values.
function truncate_chunks!(c::Chunks, n::Integer)
    k = 0
    while n > 0
        k += 1
        n -= length(c[k])
    end
    resize!(c, k)
    n < 0 && resize!(c[k], length(c[k]) + n)
    return c
end

mutable struct CellColumns
    vars::Vector{Chunks{Float64}}   # one column per variable read
    pos::Vector{Chunks{Int}}        # cx, cy, cz, and the level with read_level
    cpus::Chunks{Int}               # with read_cpu: the file each cell comes from
    chunk::Int                      # values per chunk
end

CellColumns(nvar::Integer, read_level::Bool) =
    CellColumns([Vector{Float64}[] for _ in 1:nvar], [Vector{Int}[] for _ in 1:(read_level ? 4 : 3)],
                Vector{Int}[], CHUNK_VALUES[])

ncells(c::CellColumns) = nvalues(c.pos[1])
ncells(parts::Vector{CellColumns}) = sum(ncells, parts; init=0)

# Undo the cells a file added, to read the file again.
function drop_cells!(c::CellColumns, n::Integer)
    foreach(v -> truncate_chunks!(v, n), c.vars)
    foreach(v -> truncate_chunks!(v, n), c.pos)
    nvalues(c.cpus) > n && truncate_chunks!(c.cpus, n)
    return c
end

# The cells of level `ilevel` that `ranges` (fractions of the box) reaches into, first and last along x, y and z.
level_bounds(ranges, ilevel) = LevelType((floor(Int, r * 2^ilevel) + 1 for r in ranges)...)

# The centres of the 8 cells of a grid, measured from the centre of the grid. The order is that of
# RAMSES: x changes first, then y, then z.
cell_offsets(ilevel) = [(cell[dim] - 0.5) / 2^ilevel for cell in vec(CartesianIndices((0:1, 0:1, 0:1))), dim in 1:3]

"""
    collect_cells!(c, ilevel, lmax, xg, son, corner, bounds, vara, cpu, read_cpu)

Add to `c` the cells of one level of one file that are leaves (no son, or `ilevel == lmax`) and
lie inside `bounds`: their integer position, the level, the variables `vara[grid, cell, var]` and,
with `read_cpu`, the number `cpu`. The order is that of RAMSES: cell by cell, grid by grid.
`xg` holds the centres of the grids in units of the box, and `corner` the place where the box begins.
"""
function collect_cells!(c::CellColumns, ilevel, lmax, xg, son, corner, b::LevelType, vara, cpu, read_cpu::Bool)
    ngrid, ncell = size(son)
    xc, nx = cell_offsets(ilevel), 2^ilevel
    read_level = length(c.pos) == 4
    chunk = c.chunk
    @inbounds for ind in 1:ncell, i in 1:ngrid
        son[i, ind] > 0 && ilevel < lmax && continue
        ix = floor(Int, (xg[i, 1] + xc[ind, 1] - corner[1]) * nx) + 1
        iy = floor(Int, (xg[i, 2] + xc[ind, 2] - corner[2]) * nx) + 1
        iz = floor(Int, (xg[i, 3] + xc[ind, 3] - corner[3]) * nx) + 1
        (b.imin <= ix <= b.imax && b.jmin <= iy <= b.jmax && b.kmin <= iz <= b.kmax) || continue
        push_chunked!(c.pos[1], ix, chunk); push_chunked!(c.pos[2], iy, chunk); push_chunked!(c.pos[3], iz, chunk)
        read_level && push_chunked!(c.pos[4], ilevel, chunk)
        read_cpu && push_chunked!(c.cpus, cpu, chunk)
        for v in eachindex(c.vars)
            push_chunked!(c.vars[v], vara[i, ind, v], chunk)
        end
    end
    return c
end

# One column of all parts as a single list of chunks, in thread order.
function gather_chunks(parts::Vector{CellColumns}, ::Type{T}, f) where {T}
    out = Vector{T}[]
    for p in parts
        append!(out, f(p))
    end
    return out
end

# The chunks joined into one vector; each chunk is dropped once copied.
function join_chunks!(chunks::Vector{Vector{T}}) where {T}
    out = Vector{T}(undef, nvalues(chunks))
    i = 0
    for k in eachindex(chunks)
        n = length(chunks[k])
        copyto!(out, i + 1, chunks[k], 1, n)
        i += n
        chunks[k] = T[]
    end
    return out
end

# The chunks written to their sorted places, on up to `nthreads` threads: value number g goes to
# out[place[g]]. Each chunk is dropped once copied.
function place_chunks!(chunks::Vector{Vector{T}}, place::Vector{Int}, nthreads::Integer) where {T}
    out = Vector{T}(undef, length(place))
    start = cumsum([0; length.(chunks)])        # chunk k holds values start[k]+1 … start[k+1]
    next = Threads.Atomic{Int}(1)
    @sync for _ in 1:clamp(nthreads, 1, max(length(chunks), 1))
        Threads.@spawn while (k = Threads.atomic_add!(next, 1)) <= length(chunks)
            g = start[k]
            @inbounds for x in chunks[k]
                out[place[g += 1]] = x
            end
            chunks[k] = T[]
        end
    end
    return out
end

# Julia frees dropped chunks only in a full collection, and a young one does not reach them: they
# were made during the read. Without collections, the table phase holds the chunks and the finished
# columns at once. A full collection takes some 10 to 100 ms, so it runs once this much is dropped,
# and a small load, which takes a few ms, leaves its chunks to Julia.
const FREE_EVERY_BYTES = Ref(2^29)      # 512 MiB (tests use 0)

"""
    cells_table(parts, var_corr, var_i_list, read_cpu, isamr; names, max_threads) -> IndexedTable

The table of a hydro, gravity or rt reader, from the cells the threads collected in `parts`:
the columns level (AMR only), cpu (with `read_cpu`), cx, cy, cz and the variables in the order
of `var_i_list`, sorted by level, cx, cy, cz. Bit for bit the table of
[`sorted_table`](@ref) on the same columns, but each column is built once, from its chunks
straight into sorted order, and the chunks are freed column by column. `parts` is emptied.
"""
function cells_table(parts::Vector{CellColumns}, var_corr, var_i_list, read_cpu::Bool, isamr::Bool;
                     names, max_threads::Integer=Threads.nthreads())
    # the columns as chunk lists, in table order
    cols = Vector{Vector}()
    isamr && push!(cols, gather_chunks(parts, Int, p -> p.pos[4]))
    read_cpu && push!(cols, gather_chunks(parts, Int, p -> p.cpus))
    for j in 1:3
        push!(cols, gather_chunks(parts, Int, p -> p.pos[j]))
    end
    for i in var_i_list
        push!(cols, gather_chunks(parts, Float64, p -> p.vars[var_corr[i]]))
    end
    empty!(parts)

    names = collect(Symbol, names)
    pkey = isamr ? [:level, :cx, :cy, :cz] : [:cx, :cy, :cz]
    ikey = [findfirst(==(k), names) for k in pkey]
    nthreads = min(max_threads, Threads.nthreads())
    columns = Vector{AbstractVector}(undef, length(cols))
    bytes = nvalues(cols[ikey[1]]) * sizeof(Int)      # of one column (Int and Float64 alike)
    dropped = 0
    function free!()
        dropped += bytes
        dropped >= FREE_EVERY_BYTES[] || return
        GC.gc(true)
        dropped = 0
    end

    for j in ikey
        columns[j] = join_chunks!(cols[j])
        free!()
    end
    keys = StructArray(NamedTuple{Tuple(pkey)}(Tuple(columns[ikey])))
    place = nothing
    if !issorted(keys)
        perm = sortperm(keys)                # the order `table` itself would use, also among equal keys
        keys = nothing
        free!()
        place = invperm(perm)
        for j in ikey
            columns[j] = columns[j][perm]
            free!()
        end
        perm = nothing
    end
    keys = nothing
    for j in setdiff(eachindex(cols), ikey)
        columns[j] = place === nothing ? join_chunks!(cols[j]) : place_chunks!(cols[j], place, nthreads)
        free!()
    end
    return table(columns...; names=names, pkey=pkey, presorted=true, copy=false)
end

# Read one Fortran record of `length(a)` values straight into `a`, which may be a column view.
function read_record!(f::FortranFile, a::AbstractVector{T}) where {T}
    nbytes = length(a) * sizeof(T)
    n = read(f.io, Int32)
    n == nbytes || error("[Mera]: a record holds $n bytes where $nbytes were expected; " *
                         "the file is not laid out as Mera reads it")
    read!(f.io, a)
    read(f.io, Int32) == n || error("[Mera]: a record's end marker does not match its start")
    return a
end
