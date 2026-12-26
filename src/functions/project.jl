# =====================================================================================
#  project: high-level one-call projection (load if needed + project, with smart defaults)
# -------------------------------------------------------------------------------------
#  `project("/sim", 100, :rho)` chains getinfo → gethydro (reading only the variables `var` needs) → projection, and
#  caps the auto-resolution so a high-`lmax` run doesn't silently allocate a huge map.
#  Returns the same map object as `projection`.
# =====================================================================================

# auto pixel resolution: 2^lmax, capped so huge AMR levels don't allocate enormous maps.
_smart_res(lmax::Integer; cap::Int=1024) = min(2^clamp(Int(lmax), 0, 31), cap)

"""
    project(data, var [, unit]; res=auto, kwargs...)                      # already-loaded hydro/particles
    project(info::InfoType, var [, unit]; vars=auto, lmax=…, kwargs...)   # load hydro, then project
    project(path::AbstractString, output::Integer, var [, unit]; kwargs...)  # getinfo + load + project

**One-call projection.** A high-level convenience that loads the data (when given an `InfoType` or a
`path`+`output`) and projects in a single call.

* **Smart resolution**: if neither `res` nor `pxsize` is given, `res` is `2^lmax` *capped at 1024*, so a
  deep AMR run doesn't silently allocate an enormous map (pass `res=` to override; a note is printed when capped).
* **Loading**: reads only the variables that `var`, the weighting and the view need, or the full hydro
  state if Mera cannot tell; `vars=[:rho]` names them yourself.
* All other keywords (`direction`, `los`, `center`, `range_unit`, `weighting`, `mode`, `pxsize`, …) are
  forwarded to [`projection`](@ref); the return value is the same map object.

`verbose=true` prints what is read and a note when the default resolution is coarser than the
finest level.
"""
function project(data::HydroPartType, var::Symbol, unit::Symbol=:standard;
                 res=nothing, verbose::Bool=true, kwargs...)
    verbose = checkverbose(verbose)
    res === nothing && get(kwargs, :pxsize, nothing) !== nothing &&
        return projection(data, var, unit; verbose=verbose, kwargs...)
    r = res === nothing ? _smart_res(data.lmax) : res
    if res === nothing && verbose && 2^clamp(Int(data.lmax),0,31) > r
        @info "project: auto-resolution capped at res=$r (2^lmax = $(2^data.lmax)); pass res= to override"
    end
    return projection(data, var, unit; res=r, verbose=verbose, kwargs...)
end

# Resolve the minimal set of physical hydro variables needed to project `var`, accounting
# for the weighting (`:mass`→`:rho`) and, for `:faceon`/`:edgeon`/`axis=:angmom`, the angular momentum
# used to orient the disk (→ velocities). Returns `nothing` ("read everything") whenever the
# need is uncertain, e.g. when the var resolves to something not stored in this output. `direction`
# is untyped because off-axis callers may pass a 3-vector.
function _project_autovars(info::InfoType, var::Symbol; direction=:z, axis=nothing, weighting=:mass, kwargs...)
    w = weighting isa AbstractVector ? first(weighting) : weighting
    seeds = Symbol[var, :mass]                              # the mass is always mapped along
    w isa Symbol && push!(seeds, w)
    (direction === :faceon || direction === :edgeon || axis === :angmom || axis === :L) && push!(seeds, :l)
    req = getvar_requirements(:hydro, seeds)
    (isempty(req) || !all(in(info.variable_list), req)) && return nothing
    return req
end

function project(info::InfoType, var::Symbol, unit::Symbol=:standard;
                 vars=nothing, lmax::Integer=info.levelmax, verbose::Bool=true, res=nothing, kwargs...)
    verbose = checkverbose(verbose)
    readvars = vars === nothing ? _project_autovars(info, var; kwargs...) :
               (vars isa Symbol ? [vars] : collect(vars))
    if verbose && vars === nothing
        readvars === nothing ? (@info "project: reading all hydro variables (could not auto-narrow for :$var)") :
                               (@info "project: auto-reading only $(readvars) for :$var (pass vars= to override)")
    end
    data = readvars === nothing ? gethydro(info; lmax=lmax, verbose=verbose, show_progress=false) :
           gethydro(info, readvars; lmax=lmax, verbose=verbose, show_progress=false)
    return project(data, var, unit; res=res, verbose=verbose, kwargs...)
end

function project(path::AbstractString, output::Integer, var::Symbol, unit::Symbol=:standard;
                 verbose::Bool=true, kwargs...)
    info = getinfo(output, path; verbose=false)
    return project(info, var, unit; verbose=verbose, kwargs...)
end
