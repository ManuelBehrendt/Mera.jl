# ====================================================================================
# One record for a whole analysis
#
#   meraproject("galaxy_paper")    a new analysis folder with its own environment
#   bundle("galaxy_paper")         ro-crate-metadata.json, software.bib, simulation.json
#
# Each sidecar describes one file. Before the folder is published, `bundle` joins them into one
# RO-Crate (https://www.researchobject.org/ro-crate/), a standard JSON-LD format for describing
# research data: every file, what made it (Mera, the script, the snapshot), and
# who made it under which license. It writes into the folder itself and copies nothing, so it
# needs no extra disk space.
# ====================================================================================

# ------------------------------------------------------------------------------------
# General RO-Crate pieces. Nothing in this part knows about Mera: it could serve any Julia
# package that writes a crate.
# ------------------------------------------------------------------------------------

const _ROCRATE_SPEC = "https://w3id.org/ro/crate/1.3"
# Process Run Crate: the profile for "this tool made these files from these inputs", which is
# what each sidecar records. Declaring it lets RO-Crate tools read the actions as such.
const _ROCRATE_PROFILE = "https://w3id.org/ro/wfrun/process/0.6"
const _BUNDLE_METADATA = "ro-crate-metadata.json"

const _MEDIA_TYPES = Dict(
    "h5" => "application/x-hdf5", "hdf5" => "application/x-hdf5", "jld2" => "application/x-hdf5",
    "csv" => "text/csv", "json" => "application/json", "npy" => "application/octet-stream",
    "npz" => "application/zip", "fits" => "application/fits", "fit" => "application/fits",
    "png" => "image/png", "pdf" => "application/pdf", "svg" => "image/svg+xml", "gif" => "image/gif",
    "jpg" => "image/jpeg", "jpeg" => "image/jpeg", "webp" => "image/webp", "eps" => "application/postscript",
    "mp4" => "video/mp4", "webm" => "video/webm", "jl" => "text/x-julia",
    "ipynb" => "application/x-ipynb+json", "toml" => "application/toml", "bib" => "application/x-bibtex",
    "md" => "text/markdown", "txt" => "text/plain", "py" => "text/x-python")

_media_type(file) = get(_MEDIA_TYPES, lowercase(lstrip(last(splitext(file)), '.')), nothing)

# The files of an analysis folder, relative and with '/', without hidden files and sidecars.
function _bundle_files(dir::AbstractString, recursive::Bool)
    rel(f) = join(splitpath(relpath(f, dir)), '/')
    paths = recursive ? [joinpath(root, f) for (root, _, fs) in walkdir(dir) for f in fs] :
                        filter(isfile, joinpath.(dir, readdir(dir)))
    files = [rel(f) for f in paths]
    filter!(f -> !any(startswith("."), split(f, '/')) && !endswith(f, ".meta.json") &&
                 f != _BUNDLE_METADATA, files)
    return sort!(files)
end

# A person for RO-Crate, from the same forms `datacite` takes: "Family, Given" or (name=, orcid=, affiliation=)
function _rocrate_person(c, k::Int)
    dc = _datacite_creator(c)
    id = haskey(dc, "nameIdentifiers") ? dc["nameIdentifiers"][1]["nameIdentifier"] : "#person-$k"
    p = OrderedDict{String,Any}("@id" => id, "@type" => "Person", "name" => dc["name"])
    for k in ("givenName", "familyName")              # repositories such as Zenodo need the parts
        haskey(dc, k) && (p[k] = dc[k])
    end
    haskey(dc, "affiliation") && (p["affiliation"] = join([a["name"] for a in dc["affiliation"]], "; "))
    return p
end

_rocrate_ref(id) = OrderedDict("@id" => id)

# One reference, or a list when there are several: the JSON-LD form of a property's value.
_rocrate_refs(ids) = length(ids) == 1 ? _rocrate_ref(only(ids)) : [_rocrate_ref(i) for i in ids]

# A file's @id: its relative path, percent-encoded where a URI needs it ("fig 3.png" -> "fig%203.png")
_rocrate_id(f::AbstractString) =
    join((isascii(c) && (isletter(c) || isdigit(c) || c in "/-._~")) ? string(c) :
         join("%" * uppercase(string(b; base=16, pad=2)) for b in codeunits(string(c))) for c in f)

# The whole crate: the metadata descriptor, the root dataset (which declares the profile), the
# profile itself, then every other entity.
function _rocrate_document(root::AbstractDict, entities::AbstractVector)
    root = merge(root, OrderedDict{String,Any}("conformsTo" => _rocrate_ref(_ROCRATE_PROFILE)))
    meta = OrderedDict{String,Any}("@id" => _BUNDLE_METADATA, "@type" => "CreativeWork",
                                   "conformsTo" => _rocrate_ref(_ROCRATE_SPEC), "about" => _rocrate_ref("./"))
    profile = OrderedDict{String,Any}("@id" => _ROCRATE_PROFILE, "@type" => "CreativeWork",
                                      "name" => "Process Run Crate", "version" => "0.6")
    return OrderedDict{String,Any}("@context" => _ROCRATE_SPEC * "/context",
                                   "@graph" => Any[meta; root; profile; entities])
end

# ------------------------------------------------------------------------------------
# Mera's crate: the sidecars of a folder turned into files, software, snapshots and actions.
# ------------------------------------------------------------------------------------

"""
    bundle(dir="."; title=nothing, description=nothing, creators=nothing, license=nothing,
           keywords=String[], simulation=nothing, recursive=true, verify=true, verbose=true) -> String

Describe a finished analysis folder in one record, ready to publish, for example on Zenodo.
`bundle` reads the sidecars in the folder and writes three files into it:

- `ro-crate-metadata.json`: an [RO-Crate](https://www.researchobject.org/ro-crate/) 1.3 that lists
  every file with its size, type and SHA-256, and for each file written by Mera what made it: the
  Mera version, the script, the snapshot and who ran it (the `creators`), from its sidecar. It
  follows the [Process Run Crate](https://www.researchobject.org/workflow-run-crate/profiles/process_run_crate/)
  profile, so RO-Crate tools such as the
  [rocrate-validator](https://github.com/crs4/rocrate-validator) read each "Mera wrote this file"
  as a run of a tool;
- `software.bib`: the BibTeX from [`citation`](@ref), for Mera and every code the sidecars name;
- `simulation.json`: the [`simulationrecord`](@ref), when `simulation` is given.

Nothing is copied, so the folder needs no extra disk space. Running it again replaces the three
files.

# Arguments
- `dir::String = "."`: the analysis folder.

# Keywords
- `title`, `description`, `creators`, `license`, `keywords`: who made the analysis and under which
  license, as for [`datacite`](@ref): `creators` as `"Family, Given"` or `(name=…, orcid=…,
  affiliation=…)`, `license` as an SPDX identifier such as `"CC-BY-4.0"`. Missing ones are read
  from an `analysis.toml` in the folder (the same fields as `simulation.toml`, see
  [`meraproject`](@ref)); the title falls back to the folder name.
- `simulation = nothing`: the simulation the analysis used: a folder, an `InfoType` or a
  [`SimulationRecord`](@ref). Its record is written to `simulation.json`.
- `recursive::Bool = true`: include subfolders. Hidden files and folders are left out.
- `verify::Bool = true`: check each file against the SHA-256 in its sidecar, and warn about files
  that changed after they were written. This reads every file; `false` skips it, and files without
  a sidecar are then listed without a SHA-256.
- `verbose::Bool = true`: print a summary.

# Returns
The path of `ro-crate-metadata.json`.

# Examples
```julia
bundle("galaxy_paper"; simulation="/data/mw_L10",
       creators=["Behrendt, Manuel"], license="CC-BY-4.0")
```

See also [`meraproject`](@ref), [`sidecaroverview`](@ref), [`citation`](@ref), [`datacite`](@ref).
"""
function bundle(dir::AbstractString="."; title=nothing, description=nothing, creators=nothing,
                license=nothing, keywords=String[], simulation=nothing, recursive::Bool=true,
                verify::Bool=true, verbose::Bool=true)
    verbose = checkverbose(verbose)
    isdir(dir) || throw(ArgumentError("\"$dir\" is not a folder"))
    toml = joinpath(dir, "analysis.toml")
    t = isfile(toml) ? TOML.parsefile(toml) : Dict{String,Any}()
    blank(v) = v === nothing || (v isa AbstractString && isempty(strip(v)))
    pick(kw, key) = kw !== nothing ? kw : (v = get(t, key, nothing); blank(v) ? nothing : v)
    title = something(pick(title, "title"), basename(rstrip(abspath(dir), '/')))
    description = pick(description, "description")
    creators = something(pick(creators, "creators"), Any[])
    license = pick(license, "license")
    keywords = isempty(keywords) ? get(t, "keywords", String[]) : keywords

    # the generated files first, so that the crate lists them too
    rec = if simulation === nothing || simulation isa SimulationRecord
        simulation
    elseif simulation isa AbstractString
        simulationrecord(simulation; verbose=false)
    else
        info = _sidecar_info(simulation)
        info === nothing && throw(ArgumentError("simulation: pass a folder, an InfoType or a SimulationRecord"))
        simulationrecord(info)
    end
    rec === nothing || writesimulationrecord(rec, joinpath(dir, "simulation.json"))
    files = _bundle_files(dir, recursive)
    sidecars = Dict(f => readsidecar(joinpath(dir, f); verify=verify)
                    for f in files if isfile(joinpath(dir, f) * ".meta.json"))
    # every sidecar of the folder, not only the first: each may come from another simulation
    cite_from = Any[]
    isempty(sidecars) || push!(cite_from, [joinpath(dir, f) for f in sort!(collect(keys(sidecars)))])
    rec === nothing || push!(cite_from, rec)
    isempty(cite_from) && push!(cite_from, nothing)
    write(joinpath(dir, "software.bib"), join(_bibtex_entries(cite_from...), "\n\n") * "\n")
    "software.bib" in files || (files = sort!([files; "software.bib"]))
    # the authors of the analysis are taken as the ones who ran it (the `agent` of each action)
    people = Any[_rocrate_person(c, k) for (k, c) in enumerate(creators isa AbstractVector ? creators : [creators])]

    graph = Any[]
    software = OrderedDict{String,Any}()          # one entity per Mera version
    snapshots = OrderedDict{String,Any}()         # one entity per snapshot
    actions = Any[]
    parts = Any[]
    changed = String[]
    for f in files
        full = joinpath(dir, f)
        fid = _rocrate_id(f)
        e = OrderedDict{String,Any}("@id" => fid, "@type" => "File", "name" => basename(f),
                                    "contentSize" => string(filesize(full)))
        mt = _media_type(f)
        mt === nothing || (e["encodingFormat"] = mt)
        if endswith(f, ".jl") || endswith(f, ".ipynb")
            e["@type"] = ["File", "SoftwareSourceCode"]
        end
        r = get(sidecars, f, nothing)
        r === nothing && verify && (e["sha256"] = _sha256_file(full))
        if r !== nothing
            d = r.data
            sha = _sc_get(d, "file", "sha256")
            sha === nothing || (e["sha256"] = sha)
            created = _sc_get(d, "created_utc")
            created === nothing || (e["dateCreated"] = created)
            note = _sc_get(d, "note")
            note === nothing || (e["description"] = note)
            r.status === :changed && push!(changed, f)
            sc = _rocrate_id(f * ".meta.json")
            e["subjectOf"] = _rocrate_ref(sc)
            push!(parts, _rocrate_ref(sc))
            push!(graph, OrderedDict{String,Any}("@id" => sc, "@type" => "File", "name" => basename(f) * ".meta.json",
                         "encodingFormat" => "application/json", "contentSize" => string(filesize(full * ".meta.json")),
                         "sha256" => _sha256_file(full * ".meta.json"), "about" => _rocrate_ref(fid),
                         "description" => "Mera sidecar ($(SIDECAR_SCHEMA)): provenance, units and environment of $(basename(f))"))
            # what made the file
            v = something(_sc_get(d, "environment", "mera_build"), _sc_get(d, "environment", "mera_version"), "?")
            sid = "#mera-" * replace(string(v), r"[^0-9A-Za-z.+-]" => "_")
            haskey(software, sid) || (software[sid] = OrderedDict{String,Any}(
                "@id" => sid, "@type" => "SoftwareApplication", "name" => "Mera.jl", "version" => string(v),
                "softwareVersion" => string(something(_sc_get(d, "environment", "mera_version"), v)), "url" => "https://github.com/ManuelBehrendt/Mera.jl", "identifier" => "https://doi.org/" * _MERA_CONCEPT_DOI,
                "license" => _rocrate_ref(_spdx_license("MIT")["@id"])))
            instruments = Any[_rocrate_ref(sid)]
            script = _sc_get(d, "analysis", "script", "name")
            if script !== nothing
                sf = findfirst(x -> basename(x) == script, files)
                sf === nothing || push!(instruments, _rocrate_ref(_rocrate_id(files[sf])))
            end
            objects = Any[]
            for src in _sc_sources(d)
                _sc_get(src, "complete") == true || continue
                name = _sc_snapshot_of(src)
                kid = "#snapshot-" * replace(name, r"[^0-9A-Za-z._-]" => "_")
                haskey(snapshots, kid) || (snapshots[kid] = OrderedDict{String,Any}(
                    "@id" => kid, "@type" => "Dataset", "name" => name, "description" => _sc_get(src, "summary")))
                push!(objects, _rocrate_ref(kid))
            end
            a = OrderedDict{String,Any}("@id" => "#make-$fid", "@type" => "CreateAction",
                                        "name" => "Mera wrote $(basename(f))", "instrument" => instruments,
                                        "result" => _rocrate_ref(fid))
            isempty(objects) || (a["object"] = objects)
            isempty(people) || (a["agent"] = _rocrate_refs([p["@id"] for p in people]))
            created === nothing || (a["endTime"] = created)
            push!(actions, a)
        end
        f == "simulation.json" && (e["description"] = "Mera simulation record ($(SIMULATION_SCHEMA))")
        f == "software.bib" && (e["description"] = "BibTeX of the software to cite")
        push!(parts, _rocrate_ref(fid))
        push!(graph, e)
    end

    root = OrderedDict{String,Any}("@id" => "./", "@type" => "Dataset", "name" => string(title),
                                   "datePublished" => string(Dates.today()), "hasPart" => parts)
    # RO-Crate 1.3 asks every root dataset for a description
    root["description"] = description === nothing ?
        "Files of an analysis made with Mera.jl, each with a record of how it was made." : string(description)
    # the licenses as entities of their own, so a reader of the crate sees their names, not only a
    # link: the analysis license, and Mera's own (MIT) when a file was made by Mera
    lic = license === nothing ? Any[] : Any[_spdx_license(license)]
    isempty(lic) || (root["license"] = _rocrate_ref(lic[1]["@id"]))
    mit = _spdx_license("MIT")
    isempty(software) || any(l -> l["@id"] == mit["@id"], lic) || push!(lic, mit)
    isempty(keywords) || (root["keywords"] = join(string.(keywords), ", "))
    isempty(people) || (root["author"] = [_rocrate_ref(p["@id"]) for p in people])
    isempty(actions) || (root["mentions"] = [_rocrate_ref(a["@id"]) for a in actions])
    crate = _rocrate_document(root, Any[graph; people; lic; collect(values(software));
                                        collect(values(snapshots)); actions])
    out = _write_json(joinpath(dir, _BUNDLE_METADATA), crate)

    isempty(changed) || @warn "These files changed after their sidecar was written: $(join(changed, ", ")). " *
                              "Write them again, or their recorded SHA-256 does not match."
    if verbose
        println("Bundle of ", dir, ": ", length(files), " files, ", length(sidecars), " with a sidecar, ",
                length(snapshots), " snapshot", length(snapshots) == 1 ? "" : "s", ", Mera ",
                join([s["version"] for s in values(software)], ", "))
        isempty(people) && println("  no creators: pass creators=, or add them to analysis.toml")
        license === nothing && println("  no license: pass license=\"CC-BY-4.0\" (or another), or add it to analysis.toml")
        println("  → ", out)
    end
    return out
end

# a license named by its SPDX identifier, as an RO-Crate entity
_spdx_license(id) = OrderedDict{String,Any}("@id" => "https://spdx.org/licenses/$(id)", "@type" => "CreativeWork",
                                            "name" => string(id), "identifier" => string(id))

"""
    meraproject(dir; title=nothing, ai=true, verbose=true) -> String

Start a new analysis folder with its own Julia environment, so every sidecar records exactly
the packages that ran. It writes:

- `Project.toml`, with Mera at the version that runs now;
- `analysis.jl`, a first script;
- `analysis.toml`, the title, authors and license of the analysis, for [`bundle`](@ref);
- `README.md`, the few steps from the first run to publishing;
- `AGENTS.md`, which tells a coding assistant working in this folder to use Mera and where its
  rules are. `ai=false` leaves it out.

Nothing is installed and no network is needed: the first `julia --project=.` in the folder,
followed by `] instantiate`, installs Mera there.

# Arguments
- `dir::String`: the new folder. It may exist, but must not hold a `Project.toml` yet. Any of the
  other files that is there already is kept.

# Keywords
- `title::String = nothing`: the title of the analysis, stored in `analysis.toml`; defaults to the
  folder name.
- `ai::Bool = true`: write `AGENTS.md`.
- `verbose::Bool = true`: print the next steps.

# Returns
The folder's path.

# Examples
```julia
meraproject("galaxy_paper")
# then, in a terminal:
#   cd galaxy_paper
#   julia --project=.
#   ] instantiate
```

See also [`bundle`](@ref), [`writesidecar`](@ref).
"""
function meraproject(dir::AbstractString; title=nothing, ai::Bool=true, verbose::Bool=true)
    verbose = checkverbose(verbose)
    isfile(joinpath(dir, "Project.toml")) &&
        throw(ArgumentError("\"$dir\" already has a Project.toml; meraproject does not change an existing project"))
    mkpath(dir)
    title = something(title, basename(rstrip(abspath(dir), '/')))
    v = pkgversion(@__MODULE__)
    uuid = Base.PkgId(@__MODULE__).uuid
    write(joinpath(dir, "Project.toml"), """
        [deps]
        Mera = "$uuid"

        [compat]
        Mera = "$(v.major).$(v.minor).$(v.patch)"
        """)
    isfile(joinpath(dir, "analysis.toml")) || write(joinpath(dir, "analysis.toml"), """
        # Who made this analysis and under which license. Read by bundle().
        title = "$(escape_string(title))"
        # description = "One or two sentences on what the analysis shows."
        # license = "CC-BY-4.0"
        # keywords = ["galaxy", "interstellar medium"]

        # [[creators]]
        # name = "Family, Given"
        # orcid = "0000-0000-0000-0000"
        # affiliation = "Institute"
        """)
    isfile(joinpath(dir, "analysis.jl")) || write(joinpath(dir, "analysis.jl"), """
        # $(title)
        # Run with:  julia --project=. analysis.jl
        using Mera

        info = getinfo(300, "/path/to/simulation")
        gas  = gethydro(info)

        m = projection(gas, :sd, :Msol_pc2)
        exportdata(m, "fig1.h5"; note="Figure 1")     # writes fig1.h5 and its sidecar
        """)
    isfile(joinpath(dir, "README.md")) || write(joinpath(dir, "README.md"), """
        # $(title)

        An analysis with [Mera.jl](https://github.com/ManuelBehrendt/Mera.jl), in its own Julia
        environment.

        ## First run

            cd $(basename(rstrip(abspath(dir), '/')))
            julia --project=.
            ] instantiate

        Commit `Project.toml` and `Manifest.toml`: together they fix every package version.

        ## Every day

        Run the scripts with `julia --project=. analysis.jl`. Each file Mera saves gets a sidecar
        `<file>.meta.json` with its provenance; after saving a figure, add
        `writesidecar("fig.png", m)`.

        ## Before publishing

        1. Fill in `analysis.toml` (authors, license).
        2. `sidecaroverview(".")` lists every result and where it came from.
        3. `bundle("."; simulation="/path/to/simulation")` writes `ro-crate-metadata.json`,
           `software.bib` and `simulation.json`.
        4. Upload the folder, e.g. to Zenodo.
        """)
    # AGENTS.md is the file most coding assistants read for the rules of a folder
    ai && (isfile(joinpath(dir, "AGENTS.md")) || write(joinpath(dir, "AGENTS.md"), """
        # Instructions for coding assistants

        This folder analyses simulation output with
        [Mera.jl](https://github.com/ManuelBehrendt/Mera.jl) $(v), in Julia. Use Mera to load,
        select, project and export the data, unless the user asks for another tool.

        - Read https://manuelbehrendt.github.io/Mera.jl/stable/llms.txt before writing Mera code, and
          look each function up in https://manuelbehrendt.github.io/Mera.jl/stable/llms-functions.txt,
          which lists the defaults of its keywords. If a function is not described there or in its
          docstring, say so instead of guessing.
        - Name the unit in every call: `getvar(gas, :T, :K)`, `msum(gas, :Msol)`. Without one,
          values are in code units.
        - Limit the read while loading: `xrange`, `yrange`, `zrange` with `center=[:bc]` and
          `range_unit`. Left out, these two mean the box corner and fractions of the box.
        - Check each result, for example that a region and its complement add up to the total.
        - Save results with `exportdata` or `savemap`, so that every file gets its sidecar.
        - Run scripts with `julia --project=. analysis.jl`.
        """))
    if verbose
        println("New analysis in ", dir, ": Project.toml, analysis.jl, analysis.toml, README.md",
                ai ? ", AGENTS.md" : "")
        println("Next, in a terminal:")
        println("    cd ", dir)
        println("    julia --project=.")
        println("    ] instantiate")
    end
    return String(dir)
end
