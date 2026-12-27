# ====================================================================================
# The files of a GADGET-format snapshot
#
# A snapshot is one file or a set of chunks, as HDF5 or in GADGET-2's binary format:
#
#     snap_099.hdf5    snap_099.0.hdf5 ... snap_099.K.hdf5    snapshot_005    snapshot_005.0 ... .K
#
# They lie in the folder of the run, or in a folder of their own below it (`snapdir_099/`,
# `snapshot_099/` in AGORA's GADGET-3 run, `snapshot_028_z000p000/` in EAGLE). The same folders hold
# other files of the same formats: group catalogues, merger trees, initial conditions. The name gives
# the output number, the header tells whether a file is a snapshot.
# ====================================================================================

# an HDF5 snapshot: its Header counts particles (that of a catalogue counts groups)
function _is_gadget_h5(fn::String)
    try
        return h5open(fn, "r") do f
            haskey(f, "Header") || return false
            h = attributes(f["Header"])
            return haskey(h, "NumPart_Total") || haskey(h, "NumPart_ThisFile")
        end
    catch
        return false
    end
end

# a snapshot in either format: HDF5 (SnapFormat 3) or binary (SnapFormat 1 and 2)
_is_gadget_snapshot(fn::AbstractString) = _is_gadget_h5(String(fn)) || _is_gadget_binary(fn)

# a FoF/SUBFIND catalogue by its name: `fof_subhalo_tab_099.0.hdf5`, `fof_tab_099.hdf5`, `groups_099.hdf5`
_is_groupcat_name(f::AbstractString) = occursin(r"fof_(subhalo_)?tab|subhalo_tab|^groups_"i, basename(f))

# `snap_099.3.hdf5`, `snap_099.hdf5` and the binary `snap_099.3` all belong to `snap_099`
_gadget_base(file::AbstractString) = replace(basename(file), r"(\.\d+)?(\.hdf5)?$"i => "")

# The output number in a name, the last one between underscores: 63 in `snap_C01_400_063.0.hdf5`,
# 28 in `snap_028_z000p000.hdf5`; `nothing` without one.
function _gadget_number(file::AbstractString)
    hits = collect(eachmatch(r"_(\d+)(?=_|$)", _gadget_base(file)))
    return isempty(hits) ? nothing : tryparse(Int, last(hits)[1])
end

# which chunk of a snapshot a file is (`snap_099.3.hdf5` and `snap_099.3` are chunk 3), -1 for a whole one
function _gadget_chunknum(file::AbstractString)
    m = match(r"\.(\d+)(\.hdf5)?$"i, file)
    return m === nothing ? -1 : parse(Int, m[1])
end

# The files of one snapshot, or of one catalogue, in chunk order. The chunks count where there is a
# whole file with the same name, too.
function _in_chunk_order(files)
    chunks = filter(f -> _gadget_chunknum(f) >= 0, files)
    return isempty(chunks) ? files[1:1] : sort(chunks; by=_gadget_chunknum)
end

# Names in a folder that may be snapshots: HDF5 files, and names that end with a number, as GADGET-2
# gives its binary files.
_gadget_names(dir::AbstractString) =
    filter(f -> (_is_hdf5_name(f) || occursin(r"_\d+(\.\d+)?$", f)) && !_is_groupcat_name(f), readdir(dir))
_is_hdf5_name(f::AbstractString) = endswith(lowercase(f), ".hdf5")

# Those of `names` that are snapshots. Files whose names differ only in their numbers are taken to be
# alike, so a folder with thousands of them costs one look into a file; a kind of name is given up
# after three files that are none.
function _gadget_only_snapshots(dir::AbstractString, names)
    failed = Dict{String,Int}()                       # kind of name => files that are none, -1 for snapshots
    return filter(names) do f
        fn = joinpath(dir, f)
        kind = replace(f, r"\d+" => "#")
        n = get(failed, kind, 0)
        (n < 3 && isfile(fn)) || return false
        n == -1 && return true
        ok = _is_gadget_snapshot(fn)
        failed[kind] = ok ? -1 : n + 1
        return ok
    end
end

# The folders that hold the chunks of one output each, as output number => name.
function _gadget_chunk_folders(dir::AbstractString)
    found = Pair{Int,String}[]
    for d in readdir(dir)
        m = match(r"^snap(?:dir|shot)_(\d+)(?:_z\d+p\d+)?$", d)
        m !== nothing && isdir(joinpath(dir, d)) && push!(found, parse(Int, m[1]) => d)
    end
    return found
end

# The snapshots that belong to output `output`, each as the list of its files in chunk order. The one
# to read comes first: HDF5 before binary, names that start with `snap` before others. `path` is the
# folder of the run, the folder of the chunks, or a file; a chunk brings in the others, because chunk 0
# alone would drop most of the box without a word.
function _gadget_snapshots(output::Int, path::String)
    if isfile(path)
        _is_gadget_snapshot(path) || error("GADGET: $path is no snapshot that Mera can open, neither " *
            "HDF5 with a Header that counts particles nor GADGET-2's binary format.")
        dir, f = splitdir(abspath(path))
        _gadget_chunknum(f) < 0 && return [[path]]
        siblings = filter(g -> _gadget_base(g) == _gadget_base(f) && _is_hdf5_name(g) == _is_hdf5_name(f), readdir(dir))
        return [joinpath.(dir, _in_chunk_order(siblings))]
    end
    isdir(path) || error("GADGET: $path is neither a snapshot file nor a directory.")
    folders = _gadget_chunk_folders(path)
    i = findfirst(d -> first(d) == output, folders)
    i === nothing || return _gadget_snapshots(output, joinpath(path, last(folders[i])))

    names = _gadget_names(path)
    sets = Dict{Tuple{Bool,Bool,String},Vector{String}}()                 # (binary, other name, base) => files
    for f in names
        (_gadget_number(f) == output && isfile(joinpath(path, f))) || continue
        base = _gadget_base(f)
        push!(get!(sets, (!_is_hdf5_name(f), !startswith(lowercase(base), "snap"), base), String[]), f)
    end
    named = [_in_chunk_order(sets[k]) for k in sort!(collect(keys(sets)))]
    found = filter(files -> _is_gadget_snapshot(joinpath(path, first(files))), named)

    if isempty(found)                       # no such output: the message names those that are there
        hint = isempty(named) ? "" : "$(first(first(named))) has this number, but is no snapshot that Mera can open."
        others = _gadget_only_snapshots(path, names)
        bases = append!(unique(_gadget_base.(others)), last.(folders))
        only_one = first(_files_of_output("GADGET", output, path, bases, _gadget_number; hint=hint))
        found = [_in_chunk_order(filter(f -> _gadget_base(f) == only_one, others))]
    end
    return [joinpath.(path, files) for files in found]
end

# all files of an output, in chunk order, and the first of them
_gadget_files(output::Int, path::String) = first(_gadget_snapshots(output, path))
_gadget_file(output::Int, path::String) = first(_gadget_files(output, path))

# The output numbers in a folder, or the number in the name of a file. Where files are named `snap...`,
# other ones (initial conditions, say) are not listed.
function _gadget_output_numbers(path::String)
    isdir(path) || return _numbers_in(filter(isfile, [path]), _gadget_number)
    names = _gadget_only_snapshots(path, _gadget_names(path))
    issnap(f) = startswith(lowercase(f), "snap")
    any(issnap, names) && filter!(issnap, names)
    return sort!(union!(_numbers_in(names, _gadget_number), first.(_gadget_chunk_folders(path))))
end

# A GADGET-format run: a snapshot file, a folder with one, or a folder with chunk folders.
function _is_gadget_run(path::String)
    isfile(path) && return _is_gadget_snapshot(path)
    isdir(path) || return false
    holds_one(dir) = !isempty(_gadget_only_snapshots(dir, _gadget_names(dir)))
    return holds_one(path) || any(d -> holds_one(joinpath(path, last(d))), _gadget_chunk_folders(path))
end

# The files of the group catalogue of `output`, in chunk order. The usual layout is
# basePath/snapdir_NNN beside basePath/groups_NNN, and `path` may be the base path, the snapshot folder
# or a snapshot file, so both that folder and the one around it are searched. AGORA's AREPO run
# keeps the catalogue right beside the snapshot, `fof_subhalo_tab_142.hdf5`.
function _groupcat_files(output::Int, path::String)
    here = abspath(path)
    here = isdir(here) ? _folder_path(here) : dirname(here)
    around = dirname(here)
    catalogues(dir) = filter(f -> _is_hdf5_name(f) && _is_groupcat_name(f), readdir(dir))
    first_of(dir, files) = joinpath.(dir, _in_chunk_order(filter(f -> _gadget_base(f) == _gadget_base(first(files)), files)))
    for dir in (here, around)
        isdir(dir) || continue
        for d in readdir(dir)
            m = match(r"^groups_(\d+)$", d)
            (m !== nothing && parse(Int, m[1]) == output && isdir(joinpath(dir, d))) || continue
            files = catalogues(joinpath(dir, d))
            isempty(files) || return first_of(joinpath(dir, d), files)
        end
    end
    beside = isdir(here) ? catalogues(here) : String[]
    files = filter(f -> _gadget_number(f) == output, beside)
    isempty(files) || return first_of(here, files)
    numbers = _numbers_in(beside, _gadget_number)
    error("GADGET: no group catalogue for output $output under $path. Mera looks for " *
          "groups_$(lpad(output, 3, '0'))/ there and one folder up, and for " *
          "fof_subhalo_tab_$(lpad(output, 3, '0')).hdf5 (or .K.hdf5) beside the snapshot" *
          (isempty(numbers) ? "." : ", where it finds those of output(s) $(join(numbers, ", ")).") )
end
