# Which files hold the data of a region.
#
# RAMSES lays a Hilbert curve through the box and gives each file one piece of it: file f owns the
# keys from walls[f] up to walls[f+1]. The 2 x 2 x 2 cells of a grid lie together in one file, the
# one that owns the centre of the grid. A cell can therefore lie in another file than the one that
# owns its place in the box, and the files of a small region cannot be told from its place alone.

# A region that is at least this many grids wide is covered with grids of one level, and every file
# that owns a piece of the curve inside the cover is read. More grids fit the region more closely.
const GRIDS_ACROSS = 8

"""
    _files_in_region(info, ranges; lmax=info.levelmax, drift=0) -> Vector{Int}

Internal. The numbers of the files that can hold data inside `ranges` (fractions of the box) at
levels up to `lmax`: the owners of all grids that reach into the region. Particles move after their
grid was chosen, by less than one cell; `drift=1` therefore adds the grids up to one cell away, on
the other side of a periodic box too.

Every file is named for the whole box, and where the walls do not divide one Hilbert curve among
the files: another `ordering` than 'hilbert', or more domains than files (`overload`). A region that
no grid reaches into, such as one outside of the box, gets the first file, to read an empty table.
"""
function _files_in_region(info, ranges; lmax=info.levelmax, drift=0)
    walls, nlevelmax = info.grid_info.bound_key, info.grid_info.nlevelmax
    lo, hi = ranges[1:2:5], ranges[2:2:6]
    hilbert = walls[end] >= (1 - 1e-14) * 8.0^(nlevelmax + 1)       # false for NaN (bisection) too
    (!hilbert || (all(<=(0), lo) && all(>=(1), hi))) && return collect(1:info.ncpu)

    needed = falses(info.ncpu)
    # the info file gives the walls with 15 digits: exact up to 1e15 (levelmax 15), rounded above
    rounding(key) = key < 1e15 ? 0.0 : 1e-14key
    file(key) = RamsesWriter.domain_of_key(key, walls)
    need_files!(from, to) = needed[file(from - rounding(from)):file(to + rounding(to))] .= true

    for level in 1:lmax
        n = 2^(level - 1)                                       # grids per box side
        lowest  = floor.(Int, lo .* n .- drift / 2)             # a cell is half a grid wide
        highest = floor.(Int, hi .* n .+ drift / 2)
        drift == 0 && (highest = min.(highest, n - 1))
        cover = maximum(highest .- lowest) >= GRIDS_ACROSS
        cover || level >= info.levelmin || continue             # coarser grids hold no leaf cells
        for k in lowest[3]:highest[3], j in lowest[2]:highest[2], i in lowest[1]:highest[1]
            centre = (mod.((i, j, k), n) .+ 0.5) ./ n .* info.boxlen
            if cover
                from, to = RamsesWriter.cell_key_range(centre, level - 1, info.boxlen, 1, nlevelmax)
                need_files!(from, prevfloat(to))
            else
                key = RamsesWriter.point_key(centre, info.boxlen, 1, nlevelmax)
                need_files!(key, key)
            end
        end
        cover && break                                          # all finer grids lie inside the cover
    end
    return any(needed) ? findall(needed) : [1]
end

"""
    _require_files(path, files; text=false)

Internal. Stop with a clear message if the output folder does not hold all `files` (file numbers) of
one kind; `path` is the start of their names, and `text` says that they end in `.txt` and a number
instead of `.out` and a number. A copy of a large output with only the files of one region can be
completed with it.
"""
function _require_files(path, files; text=false)
    names  = [text ? getproc2string(path, true, f) : getproc2string(path, f) for f in files]
    listed = Set(f for d in unique(dirname.(names)) if isdir(d) for f in readdir(d))
    lost   = files[[!(basename(name) in listed) for name in names]]
    isempty(lost) && return nothing
    folder = dirname(path)
    basename(folder) == "group_00001" && (folder = dirname(folder))
    error("[Mera]: $(length(lost)) of the $(length(files)) files needed here are missing in $folder: ",
          basename(path), text ? "txt" : "out", ", number ", _number_ranges(lost), ". Without them the data could be incomplete.")
end

# [1, 2, 3, 7] as "1-3, 7"
function _number_ranges(numbers)
    ranges = UnitRange{Int}[]
    for n in numbers
        if !isempty(ranges) && n == last(ranges[end]) + 1
            ranges[end] = first(ranges[end]):n
        else
            push!(ranges, n:n)
        end
    end
    return join((length(r) == 1 ? "$(first(r))" : "$(first(r))-$(last(r))" for r in ranges), ", ")
end
