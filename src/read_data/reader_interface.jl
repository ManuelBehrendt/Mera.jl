# ====================================================================================
# Reader-interface registry (multi-code dispatch)
#
# Each simulation-code frontend registers itself once (see read_data/register_readers.jl)
# with the entry functions it provides. The public entry points (getinfo, gethydro,
# getparticles, getgravity, getrt, getclumps) route through this registry instead of
# hand-written per-code branches, and a code's capabilities are DERIVED from what its
# reader registered — so error messages and the docs capability matrix cannot drift
# from the code.
#
# The RAMSES frontend is special: it is registered for capability queries, but the
# entry points run their native RAMSES body directly (rdr.code === :ramses never
# delegates). An InfoType whose simcode is not registered at all (e.g. loaded from an
# old mera-file) is treated as RAMSES-native for backward compatibility.
#
# Adding a new code = one reader file + one register_reader! call. An optional
# `detect` predicate hooks the new code into detect_simcode's auto-detection.
# ====================================================================================

# The complete set of registrable entry points.
const _READER_CAPABILITIES = (:info, :hydro, :particles, :gravity, :rt, :clumps, :groups, :logs, :physics,
                              :input_files, :outputs, :output_files)

struct SimReader
    code::Symbol                  # registry key, e.g. :pluto (the getinfo `code=` value)
    name::String                  # display name, e.g. "PLUTO (static uniform grid)"
    simcodes::Vector{String}      # InfoType.simcode values served, e.g. ["GADGET","AREPO",…]
    detect::Union{Function,Nothing}  # path::String -> Bool (auto-detection hook; optional)
    priority::Int                 # detection order for the hooks (lower runs first)
    note::String                  # shown in unsupported-capability errors (may be "")
    select_vars::Bool             # `gethydro(info, vars=…)` reaches the frontend (see below)
    funcs::Dict{Symbol,Function}  # capability => entry function
end

const _READERS = Dict{Symbol,SimReader}()
const _SIMCODE_TO_READER = Dict{String,Symbol}()

# Report the composition a foreign snapshot ended up with. X and mu decide :nH and :T, no format
# records them, and the fallback is the RAMSES convention. Printed once per getinfo so the number is
# visible rather than assumed; readers that determine their own value show it here instead.
function _composition_notice(info, verbose::Bool)
    verbose || return nothing
    try
        mu = info.scale.K / info.scale.T_mu
        X  = info.scale.nH / (info.unit_d / info.constants.mH)
        dX  = isapprox(X, 0.76;    rtol=1e-6)
        dmu = isapprox(mu, 1/0.76; rtol=1e-6)
        dX && dmu && return println("[Mera]: composition not recorded by this format; using X = 0.76, " *
                                    "mu = 1.32 (RAMSES convention) for :nH and :T. " *
                                    "Change with setcomposition!(info; X_frac=…, mu=…).")
        println("[Mera]: composition in use: X = $(round(X, digits=4)), mu = $(round(mu, digits=4))" *
                (dX ? " (X is the default; the format does not record one)" : ""))
    catch
    end
    return nothing
end

"""
    _can_select_columns(info) -> Bool

Whether `gethydro(info; vars=…)` will actually be honoured for this snapshot's code.

True for native RAMSES, which reads a column subset itself, and for a frontend that declared
`select_vars=true`. False otherwise, where asking for a subset raises rather than quietly
returning everything. Callers that request a subset as an OPTIMISATION (quicklook) must check
this first and fall back to a full read, or they break on every reader that cannot narrow.
"""
function _can_select_columns(info::InfoType)
    rdr = _reader_by_simcode(info.simcode)
    return rdr === nothing || rdr.code === :ramses || rdr.select_vars
end

"""
    register_reader!(code::Symbol; simcodes, name="", detect=nothing, priority=100,
                     note="", info=nothing, hydro=nothing, particles=nothing, groups=nothing,
                     gravity=nothing, rt=nothing, clumps=nothing, logs=nothing,
                     physics=nothing, input_files=nothing, outputs=nothing, output_files=nothing)

Register a simulation-code frontend. This is the public extension point for a reader of
another code (see the page "Adding a Reader for Another Simulation Code"). `code` is the symbol accepted by
`getinfo(...; code=…)`; `simcodes` lists the `InfoType.simcode` strings the reader
serves. Entry-function contracts:

- `info(output::Int, path::String; verbose::Bool)` → `InfoType`
- `hydro(info::InfoType; xrange, yrange, zrange, center, range_unit, verbose)` → `HydroDataType`
- `particles(info::InfoType; xrange, yrange, zrange, center, range_unit, verbose)` → `PartDataType`
- `gravity` / `rt` / `clumps`: analogous to `hydro`.

Wrap a function in a closure if it does not accept the full keyword set. The public
entry points also pass any EXTRA user keywords through to the frontend (e.g.
`getparticles(info; families=[0])` reaches `getparticles_gadget`), so a frontend with
code-specific options just declares them; unknown keywords raise its MethodError.
A capability left `nothing` marks the code as not supporting it — the public entry
points then raise a clear error, `supports` returns `false`, and the docs capability
matrix shows a gap. `detect` (optional) is tried by `detect_simcode` before the
built-in detection chain.

`select_vars=true` declares that the `hydro` entry point implements COLUMN SELECTION: it
accepts `vars=[…]` and reads only what those columns need. `gethydro` then forwards the
user's `vars`. By default it refuses a `vars=` it cannot honour, rather than silently
returning every variable. Only claim this when the reader really reads less. A format whose
records interleave every field cannot.

`logs` is the optional function that reads the run-time log files of the code, like the other
capability functions (`info`, `hydro`, `particles`, ...).

`physics` is the optional function `info -> OrderedDict` that describes which physics a run
used, for [`simulationrecord`](@ref). It returns a `"summary"` with the keys `hydro`, `mhd`,
`gravity`, `particles`, `radiative_transfer`, `cooling`, `star_formation`, `feedback` and
`sinks` (each `false`, `true`, a dictionary of settings, or `nothing` when unknown), and may add
the code's own parameters next to it.

`input_files` is the optional function `info -> Vector{String}` that names the files defining a
run: its parameters, its build settings, its code patches. Sidecars and
[`simulationrecord`](@ref) record each of them by name with its SHA-256, so a result can be traced
to the exact setup. List the files your code writes; the ones that do not exist for a given run
are skipped. Without this function no input files are recorded.

`outputs` is the optional function `path -> Vector{Int}` that lists the output numbers of the run
in a folder, for [`timeseries`](@ref), [`getmovie`](@ref) and the folder form of
[`simulationrecord`](@ref). `output_files` is the optional function `info -> Vector{String}` that
names the files (or folders) of one output, so the record can give its size on disk.
"""
function register_reader!(code::Symbol; simcodes::Vector{String},
                          name::String=String(code),
                          detect::Union{Function,Nothing}=nothing,
                          priority::Int=100, note::String="",
                          select_vars::Bool=false,
                          info::Union{Function,Nothing}=nothing,
                          hydro::Union{Function,Nothing}=nothing,
                          particles::Union{Function,Nothing}=nothing,
                          groups::Union{Function,Nothing}=nothing,
                          gravity::Union{Function,Nothing}=nothing,
                          rt::Union{Function,Nothing}=nothing,
                          clumps::Union{Function,Nothing}=nothing,
                          logs::Union{Function,Nothing}=nothing,
                          physics::Union{Function,Nothing}=nothing,
                          input_files::Union{Function,Nothing}=nothing,
                          outputs::Union{Function,Nothing}=nothing,
                          output_files::Union{Function,Nothing}=nothing)
    isempty(simcodes) && error("register_reader!: `simcodes` must name at least one InfoType.simcode string.")
    funcs = Dict{Symbol,Function}()
    for (cap, f) in pairs((info=info, hydro=hydro, particles=particles, groups=groups,
                           gravity=gravity, rt=rt, clumps=clumps, logs=logs, physics=physics,
                           input_files=input_files, outputs=outputs, output_files=output_files))
        f === nothing || (funcs[cap] = f)
    end
    for s in simcodes
        owner = get(_SIMCODE_TO_READER, s, code)
        owner === code || error("register_reader!: simcode \"$s\" is already registered to :$owner.")
    end
    _READERS[code] = SimReader(code, name, simcodes, detect, priority, note, select_vars, funcs)
    for s in simcodes
        _SIMCODE_TO_READER[s] = code
    end
    return nothing
end

# Remove a reader (used by tests to clean up dummy registrations).
function unregister_reader!(code::Symbol)
    rdr = pop!(_READERS, code, nothing)
    rdr === nothing && return nothing
    for s in rdr.simcodes
        get(_SIMCODE_TO_READER, s, nothing) === code && delete!(_SIMCODE_TO_READER, s)
    end
    return nothing
end

# Reader by getinfo `code=` symbol; hard error listing what is registered.
function _reader(code::Symbol)
    rdr = get(_READERS, code, nothing)
    rdr === nothing && error("[Mera]: unknown code :$code (registered: :" *
        join(sort(collect(keys(_READERS))), ", :", " and :") * ").")
    return rdr
end

# Reader serving a simcode string; `nothing` when unknown (→ treat as RAMSES-native).
_reader_by_simcode(simcode::AbstractString) =
    get(_READERS, get(_SIMCODE_TO_READER, simcode, Symbol("")), nothing)

# Registered detection hooks, in priority order (used by detect_simcode).
_detect_hooks() = sort!([r for r in values(_READERS) if r.detect !== nothing],
                        by=r -> r.priority)

# Whether a frontend function declares the keyword `k`, so a RAMSES-named keyword can be handed
# on where the reader supports it and refused where it does not.
_accepts_kw(f, k::Symbol) = any(m -> k in Base.kwarg_decl(m), methods(f))

# The public function behind a capability, "gethydro" for :hydro. What only the records and overviews
# ask a reader for (:physics, :outputs, ...) has none and goes by its symbol.
function _capability_name(cap::Symbol)
    getter = Symbol("get", cap)
    return isdefined(@__MODULE__, getter) ? string(getter) : ":$cap"
end

# Consistent unsupported-capability error.
function _capability_error(rdr::SimReader, cap::Symbol, fname::String)
    names = [_capability_name(c) for c in _READER_CAPABILITIES if haskey(rdr.funcs, c)]
    have = join(filter(startswith("get"), names), ", ")
    msg = "[Mera]: $fname is not available for $(rdr.name) data (simcode " *
          join("\"" .* rdr.simcodes .* "\"", "/") * "). Available: $have."
    isempty(rdr.note) || (msg *= " " * rdr.note)
    error(msg)
end

# Guard for entry points that have no delegation path (getgravity/getrt/getclumps):
# error early when the data comes from a registered non-RAMSES reader lacking `cap`.
function _require_capability(info::InfoType, cap::Symbol, fname::String)
    rdr = _reader_by_simcode(info.simcode)
    (rdr === nothing || rdr.code === :ramses) && return nothing   # native path
    haskey(rdr.funcs, cap) || _capability_error(rdr, cap, fname)
    return nothing
end

"""
    supports(info::InfoType, what::Symbol) -> Bool

Whether the reader that produced `info` provides the entry point `what`
(one of `:info, :hydro, :particles, :gravity, :rt, :clumps`). This is a
capability of the READER, not of the snapshot — e.g. `supports(info, :hydro)`
is `true` for any RAMSES run even if that run wrote no hydro files.

```julia
info = getinfo(300, "sim/")        # e.g. a PLUTO run
supports(info, :hydro)             # true
supports(info, :gravity)           # false
```
"""
function supports(info::InfoType, what::Symbol)
    what in _READER_CAPABILITIES ||
        error("[Mera]: supports: unknown capability :$what (use one of :" *
              join(_READER_CAPABILITIES, ", :") * ").")
    rdr = _reader_by_simcode(info.simcode)
    rdr === nothing && (rdr = _READERS[:ramses])   # unknown simcode → RAMSES-native
    return haskey(rdr.funcs, what)
end

"""
    capabilities(info::InfoType) -> Vector{Symbol}

The entry points the reader that produced `info` provides, e.g.
`[:info, :hydro, :particles]` for PLUTO data. See [`supports`](@ref).
"""
function capabilities(info::InfoType)
    rdr = _reader_by_simcode(info.simcode)
    rdr === nothing && (rdr = _READERS[:ramses])
    return [c for c in _READER_CAPABILITIES if haskey(rdr.funcs, c)]
end

# Markdown capability matrix, generated from the registry (used by the docs build;
# internal — call as Mera.capability_matrix()).
function capability_matrix()
    readers = sort!(collect(values(_READERS)), by=r -> (r.code === :ramses ? 0 : 1, r.code))
    io = IOBuffer()
    print(io, "| Code (`getinfo` key) | simcode |")
    for c in _READER_CAPABILITIES
        print(io, " `$(_capability_name(c))` |")
    end
    print(io, "\n|---|---|", repeat("---|", length(_READER_CAPABILITIES)), "\n")
    for r in readers
        print(io, "| $(r.name) (`:$(r.code)`) | ", join("`" .* r.simcodes .* "`", ", "), " |")
        for c in _READER_CAPABILITIES
            print(io, haskey(r.funcs, c) ? " ✓ |" : " — |")
        end
        print(io, "\n")
    end
    return String(take!(io))
end

# ------------------------------------------------------------------------------------
# Which code wrote this output?
#
# `getinfo(...; code=:auto)` and the time-series discovery both ask this. On this branch the
# answer is RAMSES unless a REGISTERED frontend claims the path first — which is exactly the
# seam the other-code readers use. Each of them adds its own signature test (a `.athdf` file,
# a GADGET-flavoured HDF5, `grid.out` + `dbl.out`, …) on the `multicode` branch:
#
#     ] add https://github.com/ManuelBehrendt/Mera.jl#multicode
#
# Keeping the hook mechanism here, rather than a hard-coded chain, is what lets those
# frontends attach without editing this function.
# ------------------------------------------------------------------------------------
function detect_simcode(path::String)
    for rdr in _detect_hooks()
        rdr.detect(path) && return rdr.code
    end
    return :ramses
end

# The output numbers of the run in `path`, sorted, from the reader that recognises the folder.
function _run_outputs(path::String)
    rdr = _reader(detect_simcode(path))
    list = get(rdr.funcs, :outputs, nothing)
    list === nothing && error("[Mera]: $(rdr.name) cannot list the outputs of a run in \"$path\".")
    return sort!(collect(Int, list(path)))
end

# Which `family` values are stars and which dark matter, per simulation code. RAMSES numbers its
# families 1 = DM, 2 = star. A reader whose code numbers them differently adds its own entry when
# it is loaded, e.g. `_FAMILY_CODES["MYCODE"] = (stars=[4], dm=[1])`, or a function of the info
# when the meaning depends on the run. Unknown codes use RAMSES's.
const _FAMILY_CODES = Dict{String,Any}("RAMSES" => (stars=[2], dm=[1]))
function _family_codes(info)
    fc = get(_FAMILY_CODES, string(info.simcode), _FAMILY_CODES["RAMSES"])
    return fc isa Function ? fc(info) : fc
end
