# ====================================================================================
# Shared by the FAIR records of codes other than RAMSES: where a run keeps its files, the
# physics summary every code fills in, and the parameter-file parser several codes share.
# ====================================================================================

# the path of a folder without a separator at its end, so that `dirname` gives the folder around it
_folder_path(path::AbstractString) = joinpath(splitpath(path)...)

# the folder of the snapshot (`info.path` may name the folder or the file itself) and its parent
function _snapshot_dirs(dir::AbstractString)
    dir = _folder_path(isfile(dir) ? dirname(dir) : dir)
    parent = dirname(dir)
    return parent == dir ? [dir] : [dir, parent]
end

# the files of these names in these folders, in that order
_files_named(dirs, names) = [joinpath(d, n) for d in dirs for n in names]

# the files in these folders whose names match `pattern`, e.g. Athena++'s athinput.<problem>
_files_matching(dirs, pattern::Regex) =
    [joinpath(d, f) for d in dirs if isdir(d) for f in sort(readdir(d)) if occursin(pattern, f)]

# the summary with every cross-code key; a key no source names stays `nothing` (unknown)
function _physics_summary(pairs::Pair...)
    s = OrderedDict{String,Any}(k => nothing for k in _PHYSICS_KEYS)
    for (k, v) in pairs
        haskey(s, k) || error("[Mera]: \"$k\" is not a physics summary key.")
        s[k] = v
    end
    return s
end

# a process that is on: its settings, without the unknown ones; `true` when none are known
function _on(pairs::Pair...)
    d = OrderedDict{String,Any}(k => v for (k, v) in pairs if v !== nothing)
    return isempty(d) ? true : d
end

# the physics record: the summary and the parameters behind it, without the empty ones
function _physics_record(summary, extras::Pair...)
    d = OrderedDict{String,Any}("summary" => summary)
    for (k, v) in extras
        (v === nothing || isempty(v)) || (d[k] = v)
    end
    return d
end

# the first value that is known
_known(xs...) = (i = findfirst(!isnothing, xs); i === nothing ? nothing : xs[i])

# a parameter value from text: yes/no and true/false, integers, floats (also 1d-3), else the text
function _param_value(raw::AbstractString)
    s = strip(raw)
    l = lowercase(s)
    l in ("yes", "true", ".true.") && return true
    l in ("no", "false", ".false.") && return false
    v = tryparse(Int, s)
    v === nothing || return v
    v = tryparse(Float64, replace(s, r"(?<=[0-9.])[dD](?=[-+]?\d)" => "e"))
    return v === nothing ? String(s) : v
end

# the first of these files that exists
_first_file(dirs, name) = (fs = filter(isfile, _files_named(dirs, (name,))); isempty(fs) ? nothing : first(fs))

# `key value value ...` or `key = value` lines, under `[Section]` headers when there are any:
# PLUTO's pluto.ini, ORION2's orion2.ini, GADGET's parameter files. `#` and `%` start comments.
function _ini_sections(file)
    (file === nothing || !isfile(file)) && return nothing
    out = OrderedDict{String,Any}()
    dest = out
    for line in eachline(file)
        s = strip(first(split(line, ('#', '%'))))
        isempty(s) && continue
        m = match(r"^\[(.+)\]$", s)
        if m !== nothing
            dest = out[strip(m.captures[1])] = OrderedDict{String,Any}()
            continue
        end
        parts = split(s, (' ', '\t', '='); keepempty=false)
        vals = _param_value.(parts[2:end])
        dest[parts[1]] = length(vals) == 1 ? only(vals) : vals
    end
    return out
end

# the DOI of a BibTeX entry
_bibtex_doi(b::AbstractString) = match(r"doi\s*=\s*\{([^}]+)\}", b).captures[1]
