# How the hydro, gravity and rt readers find their data in the RAMSES files.
#
# For every level, the amr file and the hydro, gravity and rt files hold one block per domain:
# the ncpu domains, then the boundary regions. A file holds the grids of its own domain and
# copies of a few neighbouring grids, so most of its blocks are empty. An empty block still has
# two short records (ilevel and ncache) in the hydro-type files. Skipping record by record costs
# one seek per record: for 5120 domains about 10^4 seeks per level and file, which took half of
# the reading time of a large run.
#
# The size of every block follows from `ngridfile`, which the reader takes from the amr file
# header. So each level needs one seek to the file's own block, and one to the next level. At
# both places the reader checks that the file looks as expected. If it does not, the reader
# reads the whole file again, record by record, as before.

# Switch off to read every file record by record (the tests compare both ways).
const READ_OWN_BLOCKS = Ref(true)

# Files that had to be read again record by record, since the session started.
const FILES_READ_RECORD_BY_RECORD = Threads.Atomic{Int}(0)

# A record of `n` bytes on disk: the data between two 4-byte markers.
recordbytes(n::Integer) = Int64(n) + 8

# Longer records are split into subrecords, which the sizes below do not describe.
const MAX_RECORD_BYTES = 2^31 - 9

# Records of one amr block: ind_grid, next, prev; xg; father and the 2ndim neighbours;
# son, cpu map and refinement flag for each of the twotondim cells.
amr_block_records(ndim, twotondim) = 3 + ndim + 1 + 2ndim + 3twotondim

# Bytes of an amr block with `n` grids: Float64 positions, the rest Int32.
amr_block_bytes(n, ndim, twotondim) =
    n == 0 ? Int64(0) : (amr_block_records(ndim, twotondim) - ndim) * recordbytes(4n) + ndim * recordbytes(8n)

# Bytes of a hydro-type block with `n` grids: ilevel and ncache, then `nrec` Float64 records.
var_block_bytes(n, nrec) = 2recordbytes(4) + (n == 0 ? Int64(0) : nrec * recordbytes(8n))

# Bytes of the blocks before domain `icpu` and of all blocks, at level `ilevel`.
function level_offsets(blockbytes, ngridfile, icpu, ilevel)
    before = total = Int64(0)
    for j in axes(ngridfile, 1)
        b = blockbytes(ngridfile[j, ilevel])
        j < icpu && (before += b)
        total += b
    end
    return before, total
end

# The leading record marker at byte `pos`, or `nothing` at the end of the file.
function marker_at(io::IO, pos::Integer)
    seek(io, pos)
    try
        return read(io, Int32)
    catch err
        err isa EOFError || rethrow()
        return nothing
    end
end

# The records ilevel and ncache that begin a hydro-type block at byte `pos`, or `nothing`.
function block_header(io::IO, pos::Integer)
    seek(io, pos)
    try
        m1 = read(io, Int32); lev = read(io, Int32); m2 = read(io, Int32)
        m3 = read(io, Int32); n = read(io, Int32); m4 = read(io, Int32)
        return (m1, m2, m3, m4) == (4, 4, 4, 4) ? (lev, n) : nothing
    catch err
        err isa EOFError || rethrow()
        return nothing
    end
end

fits_one_record(ngridfile, ilevel) = 8 * Int64(maximum(view(ngridfile, :, ilevel))) <= MAX_RECORD_BYTES

function read_amr_block!(f, ngrid, ndim, twotondim, xg, son)
    skiplines(f, 3)                         # ind_grid, next, prev
    for idim in 1:ndim
        xg[:, idim] = read(f, (Float64, ngrid))
    end
    skiplines(f, 1 + 2ndim)                 # father, neighbours
    for ind in 1:twotondim
        son[:, ind] = read(f, (Int32, ngrid))
    end
    skiplines(f, 2twotondim)                # cpu map, refinement flags
    return nothing
end

function read_var_records!(f, ngrid, twotondim, nvar, var_corr, vara)
    for ind in 1:twotondim, ivar in 1:nvar
        if var_corr[ivar] != 0
            vara[:, ind, var_corr[ivar]] = read(f, (Float64, ngrid))
        else
            skiplines(f, 1)
        end
    end
    return nothing
end

"""
    read_amr_level!(f, ngridfile, icpu, ilevel, ndim, twotondim, xg, son, fast) -> Bool

Read the grid centres `xg` and son indices `son` of domain `icpu` at level `ilevel` from the amr
file `f`, which stands at the start of that level, and leave `f` at the start of the next level.

With `fast`, jump to the domain's block. Return `false` if the file does not look as expected
there; `f` then stands anywhere. Without `fast`, go record by record.
"""
function read_amr_level!(f, ngridfile, icpu, ilevel, ndim, twotondim, xg, son, fast::Bool)
    ngrid = ngridfile[icpu, ilevel]
    if fast
        fits_one_record(ngridfile, ilevel) || return false
        start = position(f.io)
        before, total = level_offsets(n -> amr_block_bytes(n, ndim, twotondim), ngridfile, icpu, ilevel)
        # the level begins with its first nonempty block, whose first record holds 4n bytes
        j1 = findfirst(>(0), view(ngridfile, :, ilevel))
        j1 === nothing || marker_at(f.io, start) == 4 * ngridfile[j1, ilevel] || return false
        if ngrid > 0
            marker_at(f.io, start + before) == 4ngrid || return false
            seek(f.io, start + before)
            read_amr_block!(f, ngrid, ndim, twotondim, xg, son)
            position(f.io) == start + before + amr_block_bytes(ngrid, ndim, twotondim) || return false
        end
        seek(f.io, start + total)
        return true
    end
    for j in axes(ngridfile, 1)
        n = ngridfile[j, ilevel]
        n == 0 && continue
        if j == icpu
            read_amr_block!(f, n, ndim, twotondim, xg, son)
        else
            skiplines(f, amr_block_records(ndim, twotondim))
        end
    end
    return true
end

"""
    read_var_level!(f, ngridfile, icpu, ilevel, twotondim, nvar, var_corr, vara, fast) -> Bool

Read the variables of domain `icpu` at level `ilevel` from a hydro, gravity or rt file `f`, which
stands at the start of that level, and leave `f` at the start of the next level. The file holds
`nvar` variables per cell; variable `ivar` goes to `vara[:, :, var_corr[ivar]]`, or is skipped if
`var_corr[ivar] == 0`.

With `fast`, jump to the domain's block. Return `false` if the file does not look as expected
there; `f` then stands anywhere. Without `fast`, go record by record.
"""
function read_var_level!(f, ngridfile, icpu, ilevel, twotondim, nvar, var_corr, vara, fast::Bool)
    ngrid = ngridfile[icpu, ilevel]
    nrec = twotondim * nvar
    if fast
        fits_one_record(ngridfile, ilevel) || return false
        start = position(f.io)
        before, total = level_offsets(n -> var_block_bytes(n, nrec), ngridfile, icpu, ilevel)
        block_header(f.io, start) == (ilevel, ngridfile[1, ilevel]) || return false
        block_header(f.io, start + before) == (ilevel, ngrid) || return false
        if ngrid > 0
            read_var_records!(f, ngrid, twotondim, nvar, var_corr, vara)
            position(f.io) == start + before + var_block_bytes(ngrid, nrec) || return false
        end
        seek(f.io, start + total)
        return true
    end
    for j in axes(ngridfile, 1)
        n = ngridfile[j, ilevel]
        skiplines(f, 2)                     # ilevel, ncache
        n == 0 && continue
        if j == icpu
            read_var_records!(f, n, twotondim, nvar, var_corr, vara)
        else
            skiplines(f, nrec)
        end
    end
    return true
end

# Undo the cells a file added to the thread's arrays, to read the file again.
function drop_cells!(vars, pos, cpus, n, read_cpu)
    resize!(vars, size(vars, 1), n)
    resize!(pos, size(pos, 1), n)
    read_cpu && resize!(cpus, n)
    return nothing
end
