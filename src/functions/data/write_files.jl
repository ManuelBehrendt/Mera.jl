# ====================================================================================
# Files that are complete
#
# When the disk gets full, Julia's `write` returns a smaller number and raises no error, and neither
# JLD2 nor WriteVTK looks at that number: the file passes for a good one until somebody reads it. Mera
# writes its files through the functions below. If a part did not reach the disk, they stop with an
# error and leave no incomplete file behind.
# ====================================================================================

function _not_written(path::AbstractString, rest::AbstractString="The incomplete file was removed.")
    folder = dirname(abspath(path))
    error("[Mera]: ", basename(path), " could not be written: the disk is full or your quota is used up (",
          Base.format_bytes(diskstat(folder).available), " are free in ", folder, "). ", rest)
end

# Did a write to the disk fail? (A SystemError also reports a file that cannot be opened.)
_write_failed(e) = e isa SystemError && e.prefix in ("write", "flush", "close", "truncate")

# A file open for writing that counts the bytes it is given.
mutable struct _CountedFile <: IO
    io::IOStream
    bytes::Int
end

function Base.unsafe_write(file::_CountedFile, p::Ptr{UInt8}, n::UInt)
    file.bytes += n
    unsafe_write(file.io, p, n) == n || throw(SystemError("write"))     # a compressor would try again for ever
    return Int(n)
end
Base.write(file::_CountedFile, byte::UInt8) = (file.bytes += 1; write(file.io, byte))
Base.position(file::_CountedFile) = file.bytes
Base.flush(file::_CountedFile) = flush(file.io)
Base.isopen(file::_CountedFile) = isopen(file.io)
Base.iswritable(::_CountedFile) = true
Base.isreadable(::_CountedFile) = false

# Write the file `path` with `f(io)`.
function _write_file(f, path::AbstractString)
    io = open(path, "w")                                    # from here on, what was in the file is gone
    complete = false
    try
        file = _CountedFile(io, 0)
        f(file)
        flush(io)
        whole = !isfile(path) || position(io) == file.bytes     # a pipe or a device has no position
        close(io)                                               # a network disk may say only here that it is full
        complete = whole
    catch e
        _write_failed(e) || rethrow()
    finally
        if !complete
            try close(io) catch end
            isfile(path) && rm(path; force=true)
        end
    end
    complete || _not_written(path)
    return path
end

# Write `entries`, pairs of a name and a value, to the JLD2 file `path`; `mode="a+"` adds them to it.
function _write_jld2(path::AbstractString, entries; mode::AbstractString="w", compress=false)
    if !isfile(path)
        _fill_jld2(path, "w", entries, compress) || _not_written(path)
        return path
    end
    file = realpath(path)                                   # the file behind a link, the link stays
    folder = dirname(file)
    beside(f) = mktempdir(tmp -> f(joinpath(tmp, basename(file))), folder)
    if mode == "w"
        # the older file stays until the new one is complete
        _is_open(file) && error("[Mera]: $path is open in this session. Close it before you replace it.")
        beside() do new
            _fill_jld2(new, "w", entries, compress) ||
                _not_written(path, "The older file of this name is still there. Remove it if you need its room.")
            Base.Filesystem.rename(new, file)
        end
    else
        # Adding to a file changes its table of contents, so a full disk can spoil all that is in it. When
        # there may be too little room, a file beside it shows first whether the entries fit.
        fits = Base.summarysize(entries) < diskstat(folder).available ||
               beside(new -> _fill_jld2(new, "w", entries, compress))
        fits || _not_written(path, "Nothing was added to the file, it is as it was before.")
        _fill_jld2(file, mode, entries, compress) || _not_written(path, "The file may be damaged now.")
    end
    return path
end

# Write the entries and tell whether all of them reached the disk. JLD2 gives the file its full length, so
# what did not fit is a hole, which reads as zeros, and the file system knows where the holes are; or JLD2
# fails with an EOFError when it reads back a part for its checksum. (`IOStream`, because with JLD2's
# memory map a full disk can end Julia with a bus error.)
function _fill_jld2(path::AbstractString, mode::AbstractString, entries, compress)
    from = mode == "w" ? 0 : filesize(path)
    f = JLD2.jldopen(path, mode; compress=compress, iotype=IOStream, typemap=_writing_typemap)
    complete = false
    try
        # JLD2 first looks through the types in the file, and warns about each one of an older version
        Base.CoreLogging.with_logger(() -> JLD2.prewrite(f), Base.CoreLogging.NullLogger())
        for (name, value) in entries
            f[name] = value
        end
        close(f)
        complete = !_has_hole(path, from) || (compress === false && _holds(path, entries))
    catch e
        _write_failed(e) || e isa EOFError || rethrow()
    finally
        if !complete
            _abandon(f)
            mode == "w" && rm(path; force=true)
        end
    end
    return complete
end

# Has somebody opened the file with JLD2 and not closed it? Reading it would still give the old content.
_is_open(file::AbstractString) = get(JLD2.OPEN_FILES, file, WeakRef()).value !== nothing

# Let go of a JLD2 file that cannot be completed. Otherwise it keeps its room on the disk, and JLD2 tries
# to complete it once more when Julia cleans up.
function _abandon(f::JLD2.JLDFile)
    try close(f.io) catch end
    try
        f.n_times_opened = 0
        delete!(JLD2.OPEN_FILES, f.path)
    catch end
    return nothing
end

# Is a part of the file, from byte `from` on, a hole that takes no room on the disk?
function _has_hole(path::AbstractString, from::Integer=0)
    Sys.iswindows() && return false                         # a file is never longer there than what it stores
    seek_hole = Sys.isapple() ? 3 : 4
    return open(path) do io
        hole = ccall(:lseek, Clong, (Cint, Clong, Cint), fd(io), from, seek_hole)
        0 <= hole < filesize(io) || return false            # -1: this file system cannot tell
        seek(io, hole)
        return all(iszero, read(io, 4096))
    end
end

# On a file system that compresses (ZFS), a long run of zeros in the data is a hole too: do the entries
# come back with the values they were written with?
function _holds(path::AbstractString, entries)
    return try
        JLD2.jldopen(f -> all(_same_values(value, f[name]) for (name, value) in entries), path)
    catch
        false
    end
end

# Do two objects hold the same numbers? (`==` compares most of Mera's types by identity.)
_same_values(a::Union{Number,Missing}, b) = isequal(a, b)
_same_values(a::AbstractArray{<:Union{Number,Missing}}, b) = isequal(a, b)
_same_values(a::Union{AbstractArray,Tuple}, b) =
    length(a) == length(b) && all(_same_values(x, y) for (x, y) in zip(a, b))
_same_values(a::AbstractDict, b) = all(haskey(b, k) && _same_values(v, b[k]) for (k, v) in a)
_same_values(a::IndexedTables.AbstractIndexedTable, b) = _same_values(Tuple(columns(a)), Tuple(columns(b)))
_same_values(a::Union{AbstractString,Symbol,Type,Module,Function,Nothing}, b) = true
_same_values(a, b) = nfields(a) == nfields(b) &&
    all(!isdefined(a, k) || _same_values(getfield(a, k), getfield(b, k)) for k in 1:nfields(a))

# HDF5 can crash Julia when the disk gets full while it writes, so there must be room for all `bytes`.
function _need_room(path::AbstractString, bytes::Integer)
    folder = dirname(abspath(path))
    disk = diskstat(folder)
    free = disk.available + filesize(path)                  # an old file makes room when it is replaced
    (bytes < free || disk.total == 0) && return nothing     # total 0: this disk does not say how large it is
    error("[Mera]: ", basename(path), " can need up to ", Base.format_bytes(bytes), ", and ",
          Base.format_bytes(free), " are free in ", folder, ". Make room there or write to another disk.")
end

# Write `file` with `write(path)` in a folder beside its place, and move it there, with its sidecar,
# when it is complete. If a step fails or is interrupted, what was there before stays as it was.
function _write_and_replace(write, file::AbstractString)
    folder = dirname(abspath(file))
    mktempdir(folder) do tmp
        write(joinpath(tmp, basename(file)))
        for name in readdir(tmp)                                  # the file, then its sidecar
            Base.Filesystem.rename(joinpath(tmp, name), joinpath(folder, name))
        end
    end
    return file
end
