"""
    createpath(output::Real, path::String; namelist::String="") -> FileNamesType

The names of all files of a RAMSES output, with their folder. `namelist` names the namelist file
if it is not in the output folder.
"""
function createpath(output::Real, path::String; namelist::String="")
    number = lpad(output, 5, '0')
    folder = joinpath(path, "output_$number")
    # An output written in IO groups keeps its files in group_GGGGG/ subfolders, those written
    # once per output in group_00001/. The names below then point there, and getproc2string
    # finds each rank's own folder.
    dir = _iogroup_dir(folder, "info_$number.txt")
    file(name) = joinpath(dir, name)

    fnames = FileNamesType()
    fnames.output           = folder
    fnames.info             = file("info_$number.txt")
    fnames.amr              = file("amr_$number.")            # one file per domain, see getproc2string
    fnames.hydro            = file("hydro_$number.")
    fnames.hydro_descriptor = file("hydro_file_descriptor.txt")
    fnames.gravity          = file("grav_$number.")
    fnames.particles        = file("part_$number.")
    fnames.part_descriptor  = file("part_file_descriptor.txt")
    fnames.rt               = file("rt_$number.")
    fnames.rt_descriptor    = file("rt_file_descriptor.txt")   # newer version
    fnames.rt_descriptor_v0 = file("info_rt_$number.txt")      # older version
    fnames.clumps           = file("clump_$number.")
    fnames.sinks            = file("sink_$number.csv")
    fnames.timer            = file("timer_$number.txt")
    fnames.header           = file("header_$number.txt")
    fnames.compilation      = file("compilation.txt")
    fnames.makefile         = file("makefile.txt")
    fnames.patchfile        = file("patches.txt")
    fnames.namelist         = namelist in ("", "./") ? file("namelist.txt") : namelist
    return fnames
end

function createpath!(dataobject::InfoType; namelist::String="")
    dataobject.fnames = createpath(dataobject.output, dataobject.path, namelist=namelist)
    return dataobject
end

# ---- IO groups --------------------------------------------------------------------------
# RAMSES built with IOGROUPSIZE = n writes the files of rank r into output_NNNNN/group_GGGGG/,
# G = (r-1)÷n + 1 (amr/output_amr.f90), and the files written once per output into group_00001/.
# The same rule as the RAMSES writer's `rank_dir`.

# the folder that holds the once-per-output files: the output itself, or its group_00001/. A copy of
# the info file on top does not make it a plain output: RAMSES looks for it there before a restart.
function _iogroup_dir(outdir::AbstractString, info_file::AbstractString)
    g1 = joinpath(outdir, "group_00001")
    isfile(joinpath(g1, info_file)) || return outdir
    lock(() -> delete!(_IOGROUP_SIZE, outdir), _IOGROUP_LOCK)    # files may have been added since
    return g1
end

# ranks per group, asked for once per call that reads an output (the readers ask from several threads)
const _IOGROUP_SIZE = Dict{String,Int}()
const _IOGROUP_LOCK = ReentrantLock()
_iogroup_size(outdir::AbstractString) =
    lock(() -> get!(() -> _count_iogroup(outdir), _IOGROUP_SIZE, outdir), _IOGROUP_LOCK)

# File r in group G means (G-1)n < r <= Gn. The smallest n for which that is true finds every file
# that is there, also in a copy that holds only some of them.
function _count_iogroup(outdir)
    n = 0
    for folder in readdir(outdir)
        group = match(r"^group_(\d{5})$", folder)
        group === nothing && continue
        for file in readdir(joinpath(outdir, folder))
            rank = match(r"\.(?:out|txt)(\d{5})$", file)
            rank === nothing || (n = max(n, cld(parse(Int, rank[1]), parse(Int, group[1]))))
        end
    end
    return n
end

# a file name in group_00001/ moved to the group folder of rank `icpu`
function _iogroup_path(path::String, icpu::Integer)
    gdir = dirname(path)
    basename(gdir) == "group_00001" || return path
    outdir = dirname(gdir)
    n = _iogroup_size(outdir)
    n > 0 || return path
    return joinpath(outdir, "group_" * lpad((icpu - 1) ÷ n + 1, 5, '0'), basename(path))
end

# The file of domain `icpu`: a path from createpath, then "out" and the number, or "txt" for a text file.
getproc2string(path::String, icpu::Integer) = string(_iogroup_path(path, icpu), "out", lpad(icpu, 5, '0'))
getproc2string(path::String, textfile::Bool, icpu::Int) = string(_iogroup_path(path, icpu), "txt", lpad(icpu, 5, '0'))
